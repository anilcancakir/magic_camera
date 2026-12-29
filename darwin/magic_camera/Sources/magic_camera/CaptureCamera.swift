import AVFoundation

/// What a session is opened with.
struct CameraSettings {
  let cameraId: String?
  let lens: String
  let resolution: String
  let video: Bool
  let audio: Bool

  /// The size of the frames that are analysed, which are the ones that are shown and recorded.
  let analysis: String

  let keepScreenOn: Bool

  init(_ map: [String: Any]) {
    cameraId = map["cameraId"] as? String
    lens = map["lens"] as! String
    resolution = map["resolution"] as! String
    video = map["video"] as! Bool
    audio = map["audio"] as! Bool
    analysis = map["analysis"] as! String
    keepScreenOn = map["keepScreenOn"] as! Bool
  }
}

/// The controls to change; what is null stays as it is.
struct CameraControls {
  let torch: Bool?
  let zoom: Double?
  let exposure: Double?
  let focus: CGPoint?
  let focusLocked: Bool?

  init(_ map: [String: Any]) {
    torch = map["torch"] as? Bool
    zoom = map["zoom"] as? Double
    exposure = map["exposure"] as? Double
    focus = (map["focus"] as? [String: Double]).map { CGPoint(x: $0["x"]!, y: $0["y"]!) }
    focusLocked = map["focusLocked"] as? Bool
  }
}

/// One camera with its three outputs. Everything but `session` as the object of a
/// notification is used on the queue of the cameras only: starting and stopping block.
final class CaptureCamera {
  let session = AVCaptureSession()

  private let frames = AVCaptureVideoDataOutput()
  private let photos = AVCapturePhotoOutput()
  private var sound: AVCaptureAudioDataOutput?
  private var microphone: AVCaptureDeviceInput?
  private var device: AVCaptureDevice?
  private var photoCatcher: PhotoCatcher?
  private var takesLargestPhotos = false

  private var isFront: Bool { device?.position == .front }

  // MARK: - Opening and closing

  /// Puts the session together, without starting it.
  func configure(_ settings: CameraSettings, pipeline: FramePipeline) throws -> AVCaptureDevice {
    guard let main = CaptureDevices.device(id: settings.cameraId, lens: settings.lens) else {
      throw CameraError(.noCamera, "The device has no such camera.")
    }

    let wanted = presets(settings)
    let device = CaptureDevices.widened(main, presets: wanted)
    let input = try AVCaptureDeviceInput(device: device)
    session.beginConfiguration()
    defer { session.commitConfiguration() }

    guard session.canAddInput(input) else {
      throw CameraError(.failed, "The camera was not accepted.")
    }
    session.addInput(input)
    session.sessionPreset = wanted.first(where: session.canSetSessionPreset) ?? .high

    // Flutter draws other formats with the colours of an older standard.
    frames.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]
    frames.alwaysDiscardsLateVideoFrames = true
    frames.setSampleBufferDelegate(pipeline, queue: pipeline.queue)
    guard session.canAddOutput(frames), session.canAddOutput(photos) else {
      throw CameraError(.failed, "The camera has no frames or no photos.")
    }
    session.addOutput(frames)
    session.addOutput(photos)
    takesLargestPhotos = settings.resolution == "max"

    #if os(iOS)
      if #available(iOS 16.0, *), session.isMultitaskingCameraAccessSupported {
        session.isMultitaskingCameraAccessEnabled = true
      }
    #endif

    self.device = device
    pipeline.isFront = isFront
    if settings.audio { try addMicrophone(pipeline: pipeline) }
    return device
  }

  func start(angle: Int) throws {
    turn(to: angle)

    if let device = device {
      // On iOS the preset has chosen the format by now, which decides the sizes of a photo.
      takeLargePhotos(of: device)

      // A camera keeps what its last user set.
      try device.lockForConfiguration()
      if device.isFocusModeSupported(.continuousAutoFocus) {
        device.focusMode = .continuousAutoFocus
      }
      #if os(iOS)
        // By itself the system takes the ultra-wide lens for something near or dark, and enlarges
        // its picture. The lens changes with the zoom only, so that 1 is the main one, half a second
        // after the change at the latest on an iPhone 11.
        if device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
          device.fallbackPrimaryConstituentDevices = []
          device.setPrimaryConstituentDeviceSwitchingBehavior(
            .restricted, restrictedSwitchingBehaviorConditions: [])
        }
        device.videoZoomFactor = max(
          CaptureDevices.mainZoom(of: device), device.minAvailableVideoZoomFactor)
        device.setExposureTargetBias(0)
      #endif
      device.unlockForConfiguration()
    }
    session.startRunning()
  }

  /// Returns when the camera is released.
  func stop() {
    session.stopRunning()
    frames.setSampleBufferDelegate(nil, queue: nil)
    sound?.setSampleBufferDelegate(nil, queue: nil)

    session.beginConfiguration()
    session.inputs.forEach(session.removeInput)
    session.outputs.forEach(session.removeOutput)
    session.commitConfiguration()
    device = nil
    microphone = nil
    sound = nil
  }

  func turn(to angle: Int) {
    for output in [frames, photos] as [AVCaptureOutput] {
      output.connection(with: .video)?.turn(to: angle, isFront: isFront)
    }
  }

  /// From the one that is wanted most.
  private func presets(_ settings: CameraSettings) -> [AVCaptureSession.Preset] {
    var wanted: [AVCaptureSession.Preset] = []
    // Photos and recordings come from the same frames: a larger analysis raises them with it, and
    // `max` keeps its own, which a smaller one would lower.
    if settings.resolution != "max" {
      switch settings.analysis {
      case "ultraHd": wanted = [.hd4K3840x2160, .hd1920x1080]
      case "fullHd": wanted = [.hd1920x1080]
      default: break
      }
    }
    switch settings.resolution {
    case "medium": break
    case "max": wanted += settings.video ? [.hd4K3840x2160, .hd1920x1080] : [.photo]
    default: wanted.append(.hd1920x1080)
    }
    wanted.append(.hd1280x720)
    return wanted
  }

  /// A photo has the size of the video unless more is asked for.
  private func takeLargePhotos(of device: AVCaptureDevice) {
    guard #available(iOS 16.0, macOS 13.0, *) else {
      photos.isHighResolutionCaptureEnabled = true
      return
    }

    // A sensor of 48 megapixels takes seconds for them all: those are for `max`.
    let sizes = device.activeFormat.supportedMaxPhotoDimensions.sorted { $0.width < $1.width }
    let modest = sizes.last { $0.width <= 4300 } ?? sizes.first
    guard let size = takesLargestPhotos ? sizes.last : modest else { return }

    // Setting it again would build the running pipeline anew.
    let now = photos.maxPhotoDimensions
    if now.width != size.width || now.height != size.height { photos.maxPhotoDimensions = size }
  }

  // MARK: - Abilities and controls

  func abilities() -> [String: Any] {
    guard let device = device else { return [:] }

    var abilities: [String: Any] = [
      "torch": device.hasTorch && device.isTorchModeSupported(.on),
      "flash": supports(.on),
      "focusPoint": device.isFocusPointOfInterestSupported,
      "focusLock": device.isFocusModeSupported(.locked),
      "video": true,
      "minZoom": 1.0, "maxZoom": 1.0, "minExposure": 0.0, "maxExposure": 0.0,
    ]
    #if os(iOS)
      let mainZoom = CaptureDevices.mainZoom(of: device)
      abilities["minZoom"] = Double(device.minAvailableVideoZoomFactor / mainZoom)
      abilities["maxZoom"] = Double(device.maxAvailableVideoZoomFactor / mainZoom)
      abilities["minExposure"] = Double(device.minExposureTargetBias)
      abilities["maxExposure"] = Double(device.maxExposureTargetBias)
    #endif
    return abilities
  }

  func set(_ controls: CameraControls, angle: Int) throws {
    guard let device = device else { throw CameraError.closed }

    try device.lockForConfiguration()
    defer { device.unlockForConfiguration() }

    if let torch = controls.torch { try setTorch(torch, on: device) }
    if let zoom = controls.zoom { try setZoom(zoom, on: device) }
    if let exposure = controls.exposure { try setExposure(exposure, on: device) }
    if controls.focus != nil || controls.focusLocked != nil {
      let point = controls.focus.map { Geometry.sensorPoint($0, angle: angle) }
      try setFocus(at: point, locked: controls.focusLocked ?? false, on: device)
    }
  }

  private func setTorch(_ isOn: Bool, on device: AVCaptureDevice) throws {
    guard device.hasTorch, device.isTorchModeSupported(isOn ? .on : .off) else {
      throw CameraError(.unsupported, "This camera has no torch.")
    }
    guard !isOn || device.isTorchAvailable else {
      throw CameraError(.failed, "The torch is too hot.")
    }

    device.torchMode = isOn ? .on : .off
  }

  private func setZoom(_ zoom: Double, on device: AVCaptureDevice) throws {
    #if os(iOS)
      device.videoZoomFactor = min(
        max(CGFloat(zoom) * CaptureDevices.mainZoom(of: device), device.minAvailableVideoZoomFactor),
        device.maxAvailableVideoZoomFactor)
    #else
      throw CameraError(.unsupported, "A Mac has no zoom.")
    #endif
  }

  private func setExposure(_ bias: Double, on device: AVCaptureDevice) throws {
    #if os(iOS)
      device.setExposureTargetBias(
        min(max(Float(bias), device.minExposureTargetBias), device.maxExposureTargetBias))
    #else
      throw CameraError(.unsupported, "A Mac has no exposure.")
    #endif
  }

  /// Without a lock the camera goes on focusing at the point. With one and a point it
  /// focuses there once and stays, with one alone it stays as it is.
  private func setFocus(at point: CGPoint?, locked: Bool, on device: AVCaptureDevice) throws {
    let modes: [AVCaptureDevice.FocusMode] =
      locked ? (point == nil ? [.locked] : [.autoFocus]) : [.continuousAutoFocus, .autoFocus]
    guard point == nil || device.isFocusPointOfInterestSupported,
      !locked || device.isFocusModeSupported(.locked),
      let mode = modes.first(where: device.isFocusModeSupported)
    else { throw CameraError(.unsupported, "This camera does not focus so.") }

    if let point = point {
      device.focusPointOfInterest = point
      if device.isExposurePointOfInterestSupported,
        device.isExposureModeSupported(.continuousAutoExposure)
      {
        device.exposurePointOfInterest = point
        device.exposureMode = .continuousAutoExposure
      }
    }
    device.focusMode = mode
  }

  // MARK: - Photos

  private func supports(_ flash: AVCaptureDevice.FlashMode) -> Bool {
    if #available(macOS 13.0, *) { return photos.supportedFlashModes.contains(flash) }
    return false
  }

  /// Answers the photo as the camera wrote it, on any queue.
  func takePhoto(flash: String, _ answer: @escaping Answer<Data>) {
    guard let device = device, let connection = photos.connection(with: .video),
      connection.isActive, session.isRunning
    else {
      answer(.failure(.closed))
      return
    }

    let modes: [String: AVCaptureDevice.FlashMode] = ["on": .on, "auto": .auto]
    let mode = modes[flash] ?? .off
    guard mode != .on || supports(.on) else {
      answer(.failure(CameraError(.unsupported, "This camera has no flash.")))
      return
    }

    // A Mac takes up the format of the preset only once the camera runs. Until then it
    // has that of its last user, whose sizes end the app here.
    takeLargePhotos(of: device)

    let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
    if #available(iOS 16.0, macOS 13.0, *) {
      settings.maxPhotoDimensions = photos.maxPhotoDimensions
    } else {
      settings.isHighResolutionPhotoEnabled = true
    }
    if #available(macOS 13.0, *), supports(mode) { settings.flashMode = mode }

    let catcher = PhotoCatcher(answer)
    photoCatcher = catcher
    photos.capturePhoto(with: settings, delegate: catcher)
  }

  // MARK: - Microphone

  var hasMicrophone: Bool { microphone != nil }

  /// Settings of an MP4 for the sound of this microphone.
  var soundSettings: [String: Any]? {
    sound?.recommendedAudioSettingsForAssetWriter(writingTo: .mp4)
  }

  func addMicrophone(pipeline: FramePipeline) throws {
    guard let device = AVCaptureDevice.default(for: .audio) else {
      throw CameraError(.unsupported, "The device has no microphone.")
    }

    let input = try AVCaptureDeviceInput(device: device)
    let output = AVCaptureAudioDataOutput()
    output.setSampleBufferDelegate(pipeline, queue: pipeline.queue)

    session.beginConfiguration()
    defer { session.commitConfiguration() }
    guard session.canAddInput(input), session.canAddOutput(output) else {
      throw CameraError(.failed, "The microphone was not accepted.")
    }
    session.addInput(input)
    session.addOutput(output)
    microphone = input
    sound = output
  }

  func removeMicrophone() {
    guard let input = microphone, let output = sound else { return }

    session.beginConfiguration()
    session.removeInput(input)
    session.removeOutput(output)
    session.commitConfiguration()
    microphone = nil
    sound = nil
  }
}

/// Waits for one photo. The output does not hold it, so the camera does.
private final class PhotoCatcher: NSObject, AVCapturePhotoCaptureDelegate {
  private var answer: Answer<Data>?

  init(_ answer: @escaping Answer<Data>) {
    self.answer = answer
  }

  private func finish(_ result: Result<Data, CameraError>) {
    answer?(result)
    answer = nil
  }

  func photoOutput(
    _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?
  ) {
    if let error = error {
      finish(.failure(.of(error)))
    } else if let data = photo.fileDataRepresentation() {
      finish(.success(data))
    } else {
      finish(.failure(CameraError(.failed, "The camera gave an empty photo.")))
    }
  }

  /// The last call, and the only one for a photo that was never taken.
  func photoOutput(
    _ output: AVCapturePhotoOutput,
    didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?
  ) {
    finish(.failure(error.map(CameraError.of) ?? CameraError(.failed, "No photo was taken.")))
  }
}
