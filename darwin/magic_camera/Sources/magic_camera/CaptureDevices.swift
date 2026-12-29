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

  /// The main and the ultra-wide lens of this side as one camera, which lets `main` zoom out.
  /// `main` itself where the phone has no such pair, where the pair does not take the largest of
  /// `presets` that `main` takes, and for the largest photos, which only a lens of its own gives.
  /// The telephoto lens stays out: it does not focus on something near.
  static func widened(
    _ main: AVCaptureDevice, presets: [AVCaptureSession.Preset]
  ) -> AVCaptureDevice {
    #if os(iOS)
      guard main.deviceType == .builtInWideAngleCamera, !presets.contains(.photo),
        let pair = AVCaptureDevice.default(
          .builtInDualWideCamera, for: .video, position: main.position),
        presets.first(where: pair.supportsSessionPreset)
          == presets.first(where: main.supportsSessionPreset)
      else { return main }

      return pair
    #else
      return main
    #endif
  }

  /// The one `device` is known by: `all` lists the lenses and not what they are together.
  static func id(of device: AVCaptureDevice) -> String {
    #if os(iOS)
      let main = device.constituentDevices.first { $0.deviceType == .builtInWideAngleCamera }
      return (main ?? device).uniqueID
    #else
      return device.uniqueID
    #endif
  }

  #if os(iOS)
    /// The system's zoom factor at which the main lens shows its whole picture. The system counts
    /// from the widest lens, the package from the main one, as Android does.
    static func mainZoom(of device: AVCaptureDevice) -> CGFloat {
      guard device.constituentDevices.first?.deviceType == .builtInUltraWideCamera,
        let factor = device.virtualDeviceSwitchOverVideoZoomFactors.first
      else { return 1 }

      return CGFloat(truncating: factor)
    }
  #endif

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
