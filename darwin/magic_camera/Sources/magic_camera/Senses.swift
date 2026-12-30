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

    /// Where the turnings arrive, whatever the main thread does meanwhile.
    private static let arrivals: OperationQueue = {
      let queue = OperationQueue()
      queue.maxConcurrentOperationCount = 1
      queue.qualityOfService = .userInteractive
      return queue
    }()
    private static var isTurningKept = false
  #endif

  /// Empty where the device has no sensor.
  private static let turnings = TurnLog()

  /// Runs the sensor only while a detector reads it: for `gravity` as it is now, and three times as
  /// often for `turning`, of which every sample is kept.
  static func use(gravity: Bool, turning: Bool) {
    #if os(iOS)
      let isWanted = gravity || turning
      guard motion.isDeviceMotionAvailable,
        motion.isDeviceMotionActive != isWanted || isTurningKept != turning
      else { return }

      if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
      isTurningKept = turning
      turnings.clear()
      if turning {
        motion.deviceMotionUpdateInterval = 1 / 100
        motion.startDeviceMotionUpdates(to: arrivals) { sample, _ in
          // Without one there is an error, and nothing to keep.
          guard let sample = sample else { return }

          let rate = sample.rotationRate
          turnings.add(Turning(at: sample.timestamp, x: rate.x, y: rate.y, z: rate.z))
        }
      } else if gravity {
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates()
      }
    #endif
  }

  /// The turnings that came after `last`, which is on the sensor's own clock, all without one. In
  /// rows of 4 as the channel carries them: ms on the camera's `clock`, then rad/s about the axes of
  /// the upright picture.
  static func turns(
    after last: TimeInterval?, on clock: (any CMSyncProtocol)?, quarterTurns: Int, isFront: Bool
  ) -> (rows: [Double], last: TimeInterval?) {
    let samples = turnings.after(last)
    let rows = samples.flatMap {
      [time($0.at, on: clock) * 1000]
        + pictureTurning(
          x: $0.x, y: $0.y, z: $0.z, quarterTurns: quarterTurns, isFront: isFront)
    }
    return (rows, samples.last?.at ?? last)
  }

  /// What the camera's `clock` shows at `seconds` after the boot of the device.
  ///
  /// The motion sensor counts from the boot, without the time asleep, which is what the host's clock
  /// does. The times of the frames are on the clock of the capture session: that is the host's too
  /// for a camera alone, and can be the one of the microphone with sound. Null is the host's.
  static func time(_ seconds: TimeInterval, on clock: (any CMSyncProtocol)?) -> TimeInterval {
    guard let clock = clock else { return seconds }

    let host = CMClockGetHostTimeClock()
    let time = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
    return host.convertTime(time, to: clock).seconds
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
