import AVFoundation

/// The cameras of this device.
enum CaptureDevices {
  static func all() -> [AVCaptureDevice] {
    var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
    #if os(iOS)
      types += [.builtInUltraWideCamera, .builtInTelephotoCamera]
      if #available(iOS 17.0, *) { types.append(.external) }
    #else
      if #available(macOS 14.0, *) {
        types += [.external, .continuityCamera]
      } else {
        types.append(.externalUnknown)
      }
    #endif
    return AVCaptureDevice.DiscoverySession(
      deviceTypes: types, mediaType: .video, position: .unspecified
    ).devices
  }

  /// The camera with `id`, or without one the first that looks where `lens` says. A
  /// device without such a camera, as a Mac asked for the back one, gives the one it has.
  static func device(id: String?, lens: String) -> AVCaptureDevice? {
    let devices = all()
    if let id = id { return devices.first { $0.uniqueID == id } }

    return devices.first { self.lens(of: $0) == lens } ?? AVCaptureDevice.default(for: .video)
      ?? devices.first
  }

  static func lens(of device: AVCaptureDevice) -> String {
    switch device.position {
    case .front: return "front"
    case .back: return "back"
    default:
      // A Mac does not say where its own camera looks.
      return device.deviceType == .builtInWideAngleCamera ? "front" : "external"
    }
  }
}
