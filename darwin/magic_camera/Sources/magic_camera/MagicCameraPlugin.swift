import AVFoundation

#if os(iOS)
  import Flutter
  import UIKit
#else
  import AppKit
  import FlutterMacOS
#endif

/// Camera's half on iOS and macOS, on the `magic_camera` channel.
///
/// It opens one camera at a time and reports what it sees with the id of that opening.
/// What the reports mean is decided in Dart.
public final class MagicCameraPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let registrar: FlutterPluginRegistrar
  private let cameras = DispatchQueue(label: "magic_camera.cameras", qos: .userInitiated)
  private let pins = DispatchQueue(label: "magic_camera.pins", qos: .userInitiated)
  private let files = CameraFiles()
  private let analysers: AnalyserFactory
  private let notices = Notices()

  /// The one that may report.
  private var current: CameraSession?

  /// The one that opens as soon as the current one has released its camera.
  private var next: CameraSession?

  private init(channel: FlutterMethodChannel, registrar: FlutterPluginRegistrar) {
    self.channel = channel
    self.registrar = registrar
    analysers = AnalyserFactory(models: ModelStore(directory: files.models)) { asset in
      // The key counts from the bundle, not from its resources, which differ on a Mac.
      let url = Bundle.main.bundleURL.appendingPathComponent(registrar.lookupKey(forAsset: asset))
      return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    super.init()

    // The engine is torn down while the app ends, and a frame that reaches its textures
    // after that would crash it.
    #if os(iOS)
      let willTerminate = UIApplication.willTerminateNotification
    #else
      let willTerminate = NSApplication.willTerminateNotification
    #endif
    notices.listen(willTerminate) { [weak self] _ in self?.closeAll() }
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: "magic_camera", binaryMessenger: messenger)
    let plugin = MagicCameraPlugin(channel: channel, registrar: registrar)
    registrar.addMethodCallDelegate(plugin, channel: channel)

    // Only a published plugin is told that its engine goes away.
    #if os(iOS)
      registrar.publish(plugin)
    #endif
  }

  #if os(iOS)
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
      channel.setMethodCallHandler(nil)
      closeAll()
    }
  #else
    /// macOS tells no plugin that its engine goes away, it only lets go of it.
    deinit { closeAll() }
  #endif

  // MARK: - The channel

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "reset": reset(result)
    case "cameras": listCameras(result)
    case "device": result(Senses.device)
    case "permission":
      permission(
        for: arguments["kind"] as! String == "microphone" ? .audio : .video,
        ask: arguments["ask"] as! Bool, result)
    case "open": open(arguments, result)
    case "close": close(arguments["id"] as! Int, result)
    case "setDetectors":
      withSession(arguments, result) {
        $0.setDetectors(Self.detectors(in: arguments), Self.answer(result))
      }
    case "set":
      withSession(arguments, result) { $0.set(CameraControls(arguments), Self.answer(result)) }
    case "capture":
      withSession(arguments, result) { $0.capture(CaptureOrder(arguments), Self.answer(result)) }
    case "startRecording":
      withSession(arguments, result) {
        $0.startRecording(
          audio: arguments["audio"] as! Bool, limit: arguments["maxDuration"] as? Int,
          Self.answer(result))
      }
    case "stopRecording":
      withSession(arguments, result) { $0.stopRecording(Self.answer(result)) }
    case "read": read(arguments, result)
    case "pin":
      let key = arguments["follow"] as! Int
      let frames = arguments["frames"] as! [Int]
      // A frame may be linking right now, which the main thread must not wait for.
      pins.async { FrameMemories.shared.memory(for: key).pin(frames) }
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private static func answer(_ result: @escaping FlutterResult) -> Answer<Any?> {
    return { answer in
      switch answer {
      case .success(let value): result(value)
      case .failure(let error):
        result(FlutterError(code: error.code.rawValue, message: error.message, details: nil))
      }
    }
  }

  private static func detectors(in arguments: [String: Any]) -> [DetectorSettings] {
    (arguments["detectors"] as! [[String: Any]]).map(DetectorSettings.init)
  }

  private func withSession(
    _ arguments: [String: Any], _ result: @escaping FlutterResult, _ use: (CameraSession) -> Void
  ) {
    guard let session = current, session.id == arguments["id"] as! Int else {
      Self.answer(result)(.failure(.closed))
      return
    }

    use(session)
  }

  // MARK: - Without a session

  private func reset(_ result: @escaping FlutterResult) {
    let answer = Self.answer(result)
    closeAll {
      FrameMemories.shared.clear()
      answer(Result { try self.files.deleteUnfinished() }.map { nil }.mapError(CameraError.of))
    }
  }

  private func listCameras(_ result: @escaping FlutterResult) {
    cameras.async {
      let list = CaptureDevices.all().map {
        ["id": $0.uniqueID, "name": $0.localizedName, "lens": CaptureDevices.lens(of: $0)]
      }
      DispatchQueue.main.async { result(list) }
    }
  }

  private func permission(for kind: AVMediaType, ask: Bool, _ result: @escaping FlutterResult) {
    switch AVCaptureDevice.authorizationStatus(for: kind) {
    case .authorized: result("granted")
    case .notDetermined:
      guard ask else {
        result("undetermined")
        return
      }
      AVCaptureDevice.requestAccess(for: kind) { isGranted in
        DispatchQueue.main.async { result(isGranted ? "granted" : "denied") }
      }
    default: result("denied")
    }
  }

  /// Answers one result for every detector that reads something from a photo.
  private func read(_ arguments: [String: Any], _ result: @escaping FlutterResult) {
    let answer = Self.answer(result)
    let analysers = self.analysers
    let detectors = Self.detectors(in: arguments).filter {
      $0.kind != .frames && $0.kind != .signals
    }
    let path = arguments["path"] as? String
    let bytes = (arguments["bytes"] as? FlutterStandardTypedData)?.data

    DispatchQueue.global(qos: .userInitiated).async {
      let results = Result { () -> Any? in
        guard let data = try bytes ?? path.map({ try Data(contentsOf: URL(fileURLWithPath: $0)) }),
          let picture = Picture.stored(data)
        else { throw CameraError(.failed, "The file is no picture.") }

        // One that cannot run says why, and the others still answer.
        return detectors.map { detector -> [String: Any?] in
          let finding = Result { try analysers.analyser(for: detector).analyse(picture) }
          var map = (try? finding.get().map) ?? ["reason": detector.issue]
          map["detector"] = detector.key
          return map
        }
      }
      DispatchQueue.main.async { answer(results.mapError(CameraError.of)) }
    }
  }

  // MARK: - Sessions

  private func open(_ arguments: [String: Any], _ result: @escaping FlutterResult) {
    let answer = Self.answer(result)
    let session = CameraSession(
      id: arguments["id"] as! Int, settings: CameraSettings(arguments),
      detectors: Self.detectors(in: arguments),
      tools: SessionTools(
        cameras: cameras, textures: textures, view: registrar.viewController?.view,
        analysers: analysers, files: files))
    session.onReport = { [weak self, weak session] method, arguments in
      guard let self = self, let session = session, self.current === session else { return }
      self.channel.invokeMethod(method, arguments: arguments)
    }

    next = session
    let begin = { [weak self] in
      guard let self = self, self.next === session else {
        answer(.failure(.closed))
        return
      }
      self.next = nil
      self.current = session
      session.open(answer)
    }

    // A movie of the session before is still reported in its name.
    if let current = current {
      current.close(delivering: true, then: begin)
    } else {
      begin()
    }
  }

  private var textures: FlutterTextureRegistry {
    #if os(iOS)
      return registrar.textures()
    #else
      return registrar.textures
    #endif
  }

  private func close(_ id: Int, _ result: @escaping FlutterResult) {
    if next?.id == id { next = nil }
    guard let session = current, session.id == id else {
      cameras.async { DispatchQueue.main.async { result(nil) } }
      return
    }

    current = nil
    session.close { result(nil) }
  }

  private func closeAll(then: @escaping () -> Void = {}) {
    next = nil
    let session = current
    current = nil
    guard let session = session else {
      cameras.async { DispatchQueue.main.async(execute: then) }
      return
    }

    session.close(then: then)
  }
}
