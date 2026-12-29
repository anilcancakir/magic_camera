import AVFoundation

#if os(iOS)
  import CoreMotion
  import UIKit
#endif

/// Where down is, how warm the device is and which one it is. Main thread only. None of it asks
/// the person for a permission: the device's motion needs none, unlike its activity or its steps.
enum Senses {
  #if os(iOS)
    /// One for the process, as Apple asks.
    private static let motion = CMMotionManager()
  #endif

  /// Runs the sensor only while a detector reads it.
  static func useGravity(_ isWanted: Bool) {
    #if os(iOS)
      guard motion.isDeviceMotionAvailable, motion.isDeviceMotionActive != isWanted else { return }

      if isWanted {
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates()
      } else {
        motion.stopDeviceMotionUpdates()
      }
    #endif
  }

  /// In the axes of the upright picture, null where the device has no sensor.
  static func gravity(quarterTurns: Int, isFront: Bool) -> [Double]? {
    #if os(iOS)
      guard let pull = motion.deviceMotion?.gravity else { return nil }

      return pictureGravity(
        x: pull.x, y: pull.y, z: pull.z, quarterTurns: quarterTurns, isFront: isFront)
    #else
      return nil
    #endif
  }

  /// The angle across the upright picture of `size`, null on a Mac, which does not tell it.
  static func lensAngle(of device: AVCaptureDevice, picture size: CGSize) -> Double? {
    #if os(iOS)
      // Straightening the lines of a wide lens cuts the edges off.
      let format = device.activeFormat
      let angle =
        device.isGeometricDistortionCorrectionEnabled
        ? format.geometricDistortionCorrectedVideoFieldOfView : format.videoFieldOfView
      return angleAcross(
        Double(angle), zoom: Double(device.videoZoomFactor),
        width: Double(size.width), height: Double(size.height))
    #else
      return nil
    #endif
  }

  static var heat: String {
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: return "normal"
    case .fair: return "light"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "serious"
    }
  }

  /// The model, the system and the battery, for `Camera.host`.
  static var device: [String: Any?] {
    #if os(iOS)
      let name = "hw.machine"
      let system = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
      let wasMonitoring = UIDevice.current.isBatteryMonitoringEnabled
      UIDevice.current.isBatteryMonitoringEnabled = true
      let level = UIDevice.current.batteryLevel
      UIDevice.current.isBatteryMonitoringEnabled = wasMonitoring
      // Negative where it does not tell, as in a simulator.
      let battery: Double? = level < 0 ? nil : Double(level)
    #else
      let name = "hw.model"
      let system = "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
      let battery: Double? = nil
    #endif
    var length = 0
    sysctlbyname(name, nil, &length, nil, 0)
    var model = [CChar](repeating: 0, count: max(length, 1))
    sysctlbyname(name, &model, &length, nil, 0)
    return ["model": String(cString: model), "system": system, "battery": battery]
  }
}
