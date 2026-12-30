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

    #if os(iOS)
      notices.listen(UIApplication.didReceiveMemoryWarningNotification) { [weak self] _ in
        self?.dropReady()
      }
    #endif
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
    case "prepare": prepare(arguments, result)
    case "read": read(arguments, result)
    case "pin":
      let key = arguments["follow"] as! Int
      let frames = arguments["frames"] as! [Int]
      // A frame may be linking right now, which the main thread must not wait for.
      pins.async { FrameMemories.shared.memory(for: key).pin(frames) }
      result(nil)
    case "keep": Pictures.shared.keep(KeepOrder(arguments), Self.reply(result) { $0 })
    case "render":
      Pictures.shared.render(
        RenderOrder(arguments),
        Self.reply(result) { $0.map(FlutterStandardTypedData.init(bytes:)) })
    case "readText":
      Pictures.shared.readText(
        picture: arguments["picture"] as! Int,
        area: PictureArea(arguments["area"] as! [String: Double]),
        words: arguments["words"] as! [String], languages: arguments["languages"] as! [String],
        Self.reply(result) { $0?.map(\.map) })
    default: result(FlutterMethodNotImplemented)
    }
  }

  /// Answers from any queue, with what `carry` makes of the value for the channel.
  private static func reply<Value>(
    _ result: @escaping FlutterResult, _ carry: @escaping (Value) -> Any?
  ) -> (Result<Value, Error>) -> Void {
    let answer = Self.answer(result)
    return { found in
      DispatchQueue.main.async { answer(found.map(carry).mapError(CameraError.of)) }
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
    dropReady()
    closeAll {
      FrameMemories.shared.clear()
      Pictures.shared.clear()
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
  /// A detector that does not load is left to the camera that opens with it, which reports why.
  private func prepare(_ arguments: [String: Any], _ result: @escaping FlutterResult) {
    let analysers = self.analysers
    let detectors = Self.detectors(in: arguments)
    DispatchQueue.global(qos: .userInitiated).async {
      detectors.forEach { try? analysers.prepare($0) }
      DispatchQueue.main.async { result(nil) }
    }
  }

  private func dropReady() {
    let ready = analysers.ready
    DispatchQueue.global(qos: .utility).async { ready.drop() }
  }

  private func read(_ arguments: [String: Any], _ result: @escaping FlutterResult) {
    let answer = Self.answer(result)
    let analysers = self.analysers
    let detectors = Self.detectors(in: arguments).filter {
      $0.kind != .frames && $0.kind != .signals && $0.kind != .flow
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
    let detectors = Self.detectors(in: arguments)
    if arguments["prepareText"] as! Bool, detectors.contains(where: { $0.follow != nil }) {
      TextReading.prepare()
    }
    let session = CameraSession(
      id: arguments["id"] as! Int, settings: CameraSettings(arguments), detectors: detectors,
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

// MARK: - The pictures of tracks, as the channel carries them

extension PictureArea {
  fileprivate init(_ map: [String: Double]) {
    self.init(
      left: map["left"]!, top: map["top"]!, right: map["left"]! + map["width"]!,
      bottom: map["top"]! + map["height"]!)
  }
}

extension KeepOrder {
  fileprivate init(_ map: [String: Any]) {
    self.init(
      follow: map["follow"] as! Int, frame: map["frame"] as? Int, number: map["as"] as? Int,
      cuts: (map["crops"] as! [[String: Any]]).map {
        Cut(
          from: $0["from"] as! Int, number: $0["as"] as! Int,
          area: PictureArea($0["area"] as! [String: Double]), maxSide: $0["maxSide"] as! Int)
      },
      drop: map["drop"] as! [Int])
  }
}

extension RenderOrder {
  fileprivate init(_ map: [String: Any]) {
    /// Four numbers for each.
    func fours(_ key: String) -> [[Int]] {
      let list = map[key] as! FlutterStandardTypedData
      var numbers = [Int32](repeating: 0, count: Int(list.elementCount))
      _ = numbers.withUnsafeMutableBytes { list.data.copyBytes(to: $0) }
      return stride(from: 0, to: numbers.count, by: 4).map { at in
        numbers[at..<(at + 4)].map(Int.init)
      }
    }
    self.init(
      picture: map["picture"] as! Int, area: PictureArea(map["area"] as! [String: Double]),
      drawing: Drawing(
        width: map["width"] as! Int, height: map["height"] as! Int, pad: map["pad"] as! Int,
        line: map["line"] as! Int,
        outlines: fours("outlines").map {
          PixelRect(left: $0[0], top: $0[1], right: $0[2], bottom: $0[3])
        },
        plates: fours("plates").map { Plate(x: $0[0], y: $0[1], dot: $0[2], number: $0[3]) }),
      quality: map["quality"] as! Int)
  }
}

extension TextLine {
  /// As the channel carries it.
  fileprivate var map: [String: Any] {
    [
      "text": text, "confidence": confidence,
      "left": Double(bounds.minX), "top": Double(bounds.minY), "width": Double(bounds.width),
      "height": Double(bounds.height),
    ]
  }
}
