import AVFoundation
import CoreImage

#if os(iOS)
  import Flutter
  import UIKit
#else
  import FlutterMacOS
#endif

/// What one session needs of the plugin.
struct SessionTools {
  /// Shared by all sessions, so that one camera is released before the next opens.
  let cameras: DispatchQueue
  let textures: FlutterTextureRegistry
  let view: PlatformView?
  let analysers: AnalyserFactory
  let files: CameraFiles
}

struct CaptureOrder {
  let crop: CGRect?
  let maxSide: Int?
  let quality: Int
  let flash: String
  let mirror: Bool

  init(_ map: [String: Any]) {
    crop = (map["crop"] as? [String: Double]).map {
      CGRect(x: $0["left"]!, y: $0["top"]!, width: $0["width"]!, height: $0["height"]!)
    }
    maxSide = map["maxSide"] as? Int
    quality = map["quality"] as! Int
    flash = map["flash"] as! String
    mirror = map["mirror"] as! Bool
  }
}

/// One opening of a camera, from the permission to the release.
///
/// Its state lives on the main thread, `CaptureCamera` on the queue of the cameras and
/// `FramePipeline` on its own. Once closed it never opens again.
final class CameraSession {
  private enum Phase {
    case opening, live, closed
  }

  private final class Recording {
    var startAnswer: Answer<Any?>?
    var stopAnswer: Answer<Any?>?
    var failure: CameraError?
    var reason = "interrupted"
    var isEnding = false

    /// Whether the microphone came for this recording, and goes with it. Used on the
    /// queue of the cameras.
    var borrowsMicrophone = false

    init(startAnswer: @escaping Answer<Any?>) {
      self.startAnswer = startAnswer
    }
  }

  let id: Int

  /// Called with a method and its arguments, `id` included.
  var onReport: ((String, [String: Any?]) -> Void)?

  private let settings: CameraSettings
  private let tools: SessionTools
  private let camera = CaptureCamera()
  private let pipeline = FramePipeline()
  private let texture = PictureTexture()
  private let screen = ScreenHold()

  private var phase = Phase.opening
  private var textureId: Int64 = 0
  private var device: AVCaptureDevice?
  private var abilities: [String: Any] = [:]
  private var size = CGSize.zero
  private var rotation: Rotation?
  private var interruptions: InterruptionNotices?
  private var resumption: ResumeNotices?
  private var heatNotices: Notices?

  private var wantedDetectors: [DetectorSettings]
  private var detectors: [String: RunningDetector] = [:]
  private var earlyIssues: [[String: Any?]] = []

  /// What the times of the frames are on, null for the clock of the device.
  private var clock: CMClock?

  /// The last turning that each detector told, by its key, on the sensor's clock.
  private var toldTurnings: [String: TimeInterval] = [:]

  private var openAnswer: Answer<Any?>?
  private var captureAnswer: Answer<Any?>?
  private var recording: Recording?
  private var afterRecording: [() -> Void] = []

  /// Whether nobody wants the movie that is being ended.
  private var isAbandoned = false

  init(
    id: Int, settings: CameraSettings, detectors: [DetectorSettings], tools: SessionTools
  ) {
    self.id = id
    self.settings = settings
    self.tools = tools
    wantedDetectors = detectors
  }

  // MARK: - Opening

  /// Answers with the picture once the first frame is there.
  func open(_ answer: @escaping Answer<Any?>) {
    openAnswer = answer
    textureId = tools.textures.register(texture)

    Self.askFor(.video) { isGranted in
      guard self.phase == .opening else { return }
      guard isGranted else {
        self.failOpening(CameraError(.denied, "The camera is not allowed."))
        return
      }
      guard self.settings.audio else {
        self.configure()
        return
      }

      Self.askFor(.audio) { isGranted in
        guard self.phase == .opening else { return }
        guard isGranted else {
          self.failOpening(CameraError(.microphoneDenied, "The microphone is not allowed."))
          return
        }
        self.configure()
      }
    }
  }

  private func configure() {
    var lastSize = CGSize.zero
    pipeline.onFrame = { [weak self, texture] buffer in
      let size = CGSize(
        width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
      let isResized = size != lastSize
      lastSize = size

      let isNew = texture.show(buffer)
      guard isNew || isResized else { return }
      DispatchQueue.main.async {
        if isNew { texture.announced() }
        self?.show(resizedTo: isResized ? size : nil)
      }
    }

    tools.cameras.async {
      do {
        let device = try self.camera.configure(self.settings, pipeline: self.pipeline)
        let abilities = self.camera.abilities()
        DispatchQueue.main.async { self.start(device, abilities: abilities) }
      } catch {
        DispatchQueue.main.async { self.failOpening(.of(error)) }
      }
    }
  }

  private func start(_ device: AVCaptureDevice, abilities: [String: Any]) {
    guard phase == .opening else { return }

    self.device = device
    self.abilities = abilities
    interruptions = InterruptionNotices(of: camera.session, device: device) { [weak self] in
      self?.interrupt($0)
    }

    let rotation = Rotation(of: device, in: tools.view)
    rotation.onChange = { [weak self] angle in
      guard let self = self else { return }
      self.tools.cameras.async { self.camera.turn(to: angle) }
    }
    self.rotation = rotation
    use(wantedDetectors) {}

    let angle = rotation.angle
    tools.cameras.async {
      do {
        try self.camera.start(angle: angle)
        self.readClock()
      } catch {
        DispatchQueue.main.async { self.failOpening(.of(error)) }
      }
    }

    // A camera that another process holds can stay silent without any notice.
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
      self?.failOpening(CameraError(.failed, "The camera sent no picture."))
    }
  }

  /// Called on the queue of the cameras once the session runs and whenever its inputs changed: a
  /// microphone can bring another clock.
  private func readClock() {
    let clock = camera.session.clock
    DispatchQueue.main.async { self.clock = clock }
  }

  private func failOpening(_ error: CameraError) {
    guard phase == .opening else { return }

    let answer = openAnswer
    openAnswer = nil
    shutDown { answer?(.failure(error)) }
  }

  private func show(resizedTo newSize: CGSize?) {
    guard phase != .closed else { return }

    tools.textures.textureFrameAvailable(textureId)
    rotation?.refresh()
    guard let newSize = newSize else { return }

    size = newSize
    guard phase == .opening else {
      report("picture", picture)
      return
    }

    phase = .live
    if settings.keepScreenOn { screen.keepOn() }
    openAnswer?(.success(picture.merging(opened) { $1 }))
    openAnswer = nil
    for issue in earlyIssues { report("detector", issue) }
    earlyIssues = []
    watchHeat()
  }

  /// Tells the present heat, and then every change.
  private func watchHeat() {
    let tell = { [weak self] in
      guard let self = self, self.phase == .live else { return }
      self.report("heat", ["heat": Senses.heat])
    }
    // Apple posts the notification only to a process that has read the state before it listens.
    tell()
    let notices = Notices()
    notices.listen(ProcessInfo.thermalStateDidChangeNotification) { _ in
      DispatchQueue.main.async(execute: tell)
    }
    heatNotices = notices
  }

  private var picture: [String: Any?] {
    [
      "width": Int(size.width), "height": Int(size.height), "quarterTurns": 0, "mirrored": false,
      // The frames that are shown are the ones that are analysed.
      "analysisWidth": Int(size.width), "analysisHeight": Int(size.height),
    ]
  }

  private var opened: [String: Any?] {
    [
      "textureId": textureId,
      "cameraId": device.map(CaptureDevices.id),
      "lens": device.map(CaptureDevices.lens),
      "abilities": abilities,
    ]
  }

  // MARK: - Closing

  /// Answers when the camera is released. A movie that is being written is reported
  /// before that when it is `delivered`, and deleted otherwise.
  func close(delivering: Bool = false, then: @escaping () -> Void) {
    isAbandoned = !delivering
    resumption = nil
    let released = { delivering ? self.whenRecordingEnded(then) : then() }
    guard phase != .closed else {
      tools.cameras.async { DispatchQueue.main.async(execute: released) }
      return
    }

    endRecording(because: "interrupted")
    shutDown(then: released)
  }

  private func interrupt(_ interruption: Interruption) {
    if phase == .opening {
      failOpening(
        CameraError(interruption == .inUse ? .inUse : .interrupted, interruption.rawValue))
    }
    guard phase == .live, let device = device else { return }

    var hasReported = false
    var isOver = false
    resumption = ResumeNotices(after: interruption, device: device) { [weak self] in
      isOver = true
      if hasReported { self?.report("resumable") }
    }

    let release = Self.holdBackground()
    endRecording(because: "interrupted")
    shutDown {
      self.whenRecordingEnded {
        self.report("interrupted", ["reason": interruption.rawValue])
        hasReported = true
        if isOver { self.report("resumable") }
        release()
      }
    }
  }

  private func shutDown(then: @escaping () -> Void) {
    phase = .closed
    screen.letGo()
    interruptions = nil
    heatNotices = nil
    rotation = nil
    detectors = [:]
    Senses.use(gravity: false, turning: false)
    tools.textures.unregisterTexture(textureId)

    openAnswer?(.failure(.closed))
    openAnswer = nil
    captureAnswer?(.failure(.closed))
    captureAnswer = nil

    pipeline.use([]) { RawFrame.shared.rest() }
    tools.cameras.async {
      self.camera.stop()
      DispatchQueue.main.async(execute: then)
    }
  }

  /// Keeps the app running until the returned closure is called: a movie needs a
  /// moment to end after the app has left the screen.
  private static func holdBackground() -> () -> Void {
    #if os(iOS)
      var task = UIBackgroundTaskIdentifier.invalid
      let release = {
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
      }
      task = UIApplication.shared.beginBackgroundTask(expirationHandler: release)
      return release
    #else
      return {}
    #endif
  }

  // MARK: - Detectors

  func setDetectors(_ settings: [DetectorSettings], _ answer: @escaping Answer<Any?>) {
    guard phase == .live else {
      answer(.failure(.closed))
      return
    }

    use(settings) { answer(.success(nil)) }
  }

  /// Keeps the detectors whose settings stay the same.
  private func use(_ settings: [DetectorSettings], then: @escaping () -> Void) {
    let old = detectors
    detectors = [:]
    for one in settings {
      let running = old[one.key].flatMap { $0.settings.runsLike(one) ? $0 : nil }
      running?.pace(as: one)
      detectors[one.key] =
        running
        ?? RunningDetector(
          one, factory: tools.analysers,
          onFinding: { [weak self] detector, finding, time in
            DispatchQueue.main.async { self?.found(finding, by: detector, at: time) }
          },
          onIssue: { [weak self] detector, reason in
            DispatchQueue.main.async { self?.heard(reason, of: detector) }
          })
    }
    Senses.use(
      gravity: settings.contains { $0.kind == .signals },
      turning: settings.contains { $0.kind == .flow })
    toldTurnings = toldTurnings.filter { detectors[$0.key] != nil }
    pipeline.use(Array(detectors.values)) { DispatchQueue.main.async(execute: then) }
  }

  private func found(_ finding: Finding, by detector: RunningDetector, at time: TimeInterval) {
    guard phase == .live, detectors[detector.settings.key] === detector else {
      // Dart never hears of its frame, so it does not answer for it.
      if case .objects(let found) = finding, let frame = found.followed?.frame.frame,
        let follow = detector.settings.follow,
        RawFrame.shared.take(for: follow, frame: frame) != nil
      {
        RawFrame.shared.release()
      }
      return
    }

    var result = finding.map
    result["detector"] = detector.settings.key
    result["at"] = time * 1000
    if case .signals = finding { result.merge(sensed) { $1 } }
    if case .flow = finding { result.merge(turned(for: detector.settings.key)) { $1 } }
    if case .frame = finding {
      report("frame", result)
    } else {
      report("result", result)
    }
  }

  /// What the signals say beside the picture.
  private var sensed: [String: Any?] {
    [
      "gravity": Senses.gravity(
        quarterTurns: rotation?.quarterTurns ?? 0, isFront: device?.position == .front),
      "lensAngle": device.flatMap { Senses.lensAngle(of: $0, picture: size) },
      "frames": pipeline.delivered,
    ]
  }

  /// What the followed points say beside the picture: how the device turned since the last time.
  private func turned(for key: String) -> [String: Any?] {
    let turns = Senses.turns(
      after: toldTurnings[key], on: clock, quarterTurns: rotation?.quarterTurns ?? 0,
      isFront: device?.position == .front)
    toldTurnings[key] = turns.last
    let angle = device.flatMap { Senses.lensAngle(of: $0, picture: size) }
    return [
      "turns": FlutterStandardTypedData(float64: turns.rows.withUnsafeBytes { Data($0) }),
      "focal": angle.map {
        pictureFocal(angle: $0, width: Double(size.width), height: Double(size.height))
      },
    ]
  }

  private func heard(_ reason: String?, of detector: RunningDetector) {
    guard detectors[detector.settings.key] === detector else { return }

    let issue: [String: Any?] = ["detector": detector.settings.key, "reason": reason]
    if phase == .live {
      report("detector", issue)
    } else {
      // Dart knows of no detector before the opening is answered.
      earlyIssues.append(issue)
    }
  }

  // MARK: - Controls and photos

  func set(_ controls: CameraControls, _ answer: @escaping Answer<Any?>) {
    guard phase == .live, let angle = rotation?.angle else {
      answer(.failure(.closed))
      return
    }

    tools.cameras.async {
      let result = Result { try self.camera.set(controls, angle: angle) }
      DispatchQueue.main.async { answer(result.map { nil }.mapError(CameraError.of)) }
    }
  }

  func capture(_ order: CaptureOrder, _ answer: @escaping Answer<Any?>) {
    guard phase == .live else {
      answer(.failure(.closed))
      return
    }
    guard captureAnswer == nil else {
      answer(.failure(CameraError(.busy, "A photo is being taken.")))
      return
    }

    captureAnswer = answer
    let size = self.size
    let files = tools.files
    tools.cameras.async {
      self.camera.takePhoto(flash: order.flash) { photo in
        DispatchQueue.global(qos: .userInitiated).async {
          let result = Result { try Self.write(photo.get(), order, picture: size, files) }
          DispatchQueue.main.async { self.captured(result) }
        }
      }
    }
  }

  private func captured(_ result: Result<(URL, JPEGPicture), Error>) {
    guard let answer = captureAnswer else {
      // The camera closed meanwhile, and Dart has its answer.
      if case .success(let (url, _)) = result { MovieWriter.delete(url) }
      return
    }

    captureAnswer = nil
    answer(
      result.map { ["path": $0.path, "width": $1.width, "height": $1.height] }
        .mapError(CameraError.of))
  }

  private static func write(
    _ photo: Data, _ order: CaptureOrder, picture: CGSize, _ files: CameraFiles
  ) throws -> (URL, JPEGPicture) {
    guard let image = CIImage(data: photo, options: [.applyOrientationProperty: true]) else {
      throw CameraError(.failed, "The camera gave a photo that cannot be read.")
    }

    let written = try JPEGPicture(
      image,
      crop: Geometry.photoRect(photo: image.extent.size, picture: picture, crop: order.crop),
      maxSide: order.maxSide, quality: order.quality, mirror: order.mirror)
    let url = try files.newPhoto()
    try written.data.write(to: url)
    return (url, written)
  }

  // MARK: - Recording

  /// Answers once the first frame is written. `limit` is in milliseconds.
  func startRecording(audio: Bool, limit: Int?, _ answer: @escaping Answer<Any?>) {
    guard phase == .live else {
      answer(.failure(.closed))
      return
    }
    guard recording == nil else {
      answer(.failure(CameraError(.busy, "A recording runs already.")))
      return
    }

    let recording = Recording(startAnswer: answer)
    self.recording = recording
    guard audio else {
      write(recording, audio: false, limit: limit)
      return
    }

    Self.askFor(.audio) { isGranted in
      guard self.recording === recording, !recording.isEnding else { return }
      guard isGranted else {
        self.fail(recording, CameraError(.microphoneDenied, "The microphone is not allowed."))
        return
      }
      self.write(recording, audio: true, limit: limit)
    }
  }

  private func write(_ recording: Recording, audio: Bool, limit: Int?) {
    let onEvent = { (event: FramePipeline.MovieEvent) in
      DispatchQueue.main.async { self.heard(event, of: recording) }
    }

    tools.cameras.async {
      do {
        if audio && !self.camera.hasMicrophone {
          try self.camera.addMicrophone(pipeline: self.pipeline)
          recording.borrowsMicrophone = true
          self.readClock()
        }
        let movie = try MovieWriter(
          url: self.tools.files.newMovie(),
          soundSettings: audio ? self.camera.soundSettings ?? MovieWriter.plainSound : nil,
          limit: limit)
        self.pipeline.startWriting(movie, onEvent: onEvent)
      } catch {
        DispatchQueue.main.async { self.fail(recording, .of(error)) }
      }
    }
  }

  private func heard(_ event: FramePipeline.MovieEvent, of recording: Recording) {
    guard self.recording === recording else { return }

    switch event {
    case .started:
      recording.startAnswer?(.success(nil))
      recording.startAnswer = nil
    case .failed(let error):
      recording.failure = error
      endRecording(because: "interrupted")
    case .full:
      endRecording(because: "maxDuration")
    case .broken:
      endRecording(because: "interrupted")
    }
  }

  func stopRecording(_ answer: @escaping Answer<Any?>) {
    guard let recording = recording else {
      answer(.failure(phase == .live ? CameraError(.failed, "No recording runs.") : .closed))
      return
    }
    guard recording.stopAnswer == nil else {
      answer(.failure(CameraError(.busy, "The recording is ending already.")))
      return
    }

    recording.stopAnswer = answer
    endRecording(because: "stop")
  }

  /// Goes through the queue of the cameras, behind a start that is still on its way.
  private func endRecording(because reason: String) {
    guard let recording = recording, !recording.isEnding else { return }

    recording.isEnding = true
    recording.reason = reason
    tools.cameras.async {
      self.pipeline.finishWriting { movie in
        DispatchQueue.main.async { self.ended(recording, with: movie) }
      }
    }
  }

  /// Ends a recording that never got as far as a movie.
  private func fail(_ recording: Recording, _ error: CameraError) {
    guard self.recording === recording, !recording.isEnding else { return }

    recording.failure = error
    ended(recording, with: nil)
  }

  private func ended(_ recording: Recording, with movie: MovieWriter.Movie?) {
    self.recording = nil
    if phase == .live {
      tools.cameras.async {
        guard recording.borrowsMicrophone else { return }

        self.camera.removeMicrophone()
        self.readClock()
      }
    }

    let result = deliver(movie, failure: recording.failure)
    let hasStarted = recording.startAnswer == nil
    recording.startAnswer?(.failure(recording.failure ?? .closed))
    if let answer = recording.stopAnswer {
      answer(result.map { $0 })
    } else if hasStarted && !isAbandoned {
      let nothing: [String: Any?] = ["path": nil, "width": 0, "height": 0, "duration": 0]
      let recorded = (try? result.get()) ?? nothing
      report("recorded", recorded.merging(["reason": recording.reason]) { $1 })
    }

    let waiting = afterRecording
    afterRecording = []
    for then in waiting { then() }
  }

  private func deliver(
    _ movie: MovieWriter.Movie?, failure: CameraError?
  ) -> Result<[String: Any?], CameraError> {
    guard let movie = movie else {
      return .failure(failure ?? CameraError(.failed, "Nothing playable was recorded."))
    }
    guard !isAbandoned else {
      MovieWriter.delete(movie.url)
      return .failure(.closed)
    }

    return Result {
      [
        "path": try tools.files.keep(movie.url).path,
        "width": movie.width, "height": movie.height, "duration": movie.duration,
      ]
    }.mapError(CameraError.of)
  }

  private func whenRecordingEnded(_ then: @escaping () -> Void) {
    if recording == nil {
      then()
    } else {
      afterRecording.append(then)
    }
  }

  // MARK: -

  private func report(_ method: String, _ arguments: [String: Any?] = [:]) {
    onReport?(method, arguments.merging(["id": id]) { $1 })
  }

  /// Shows the system's question when the person has not answered it yet.
  private static func askFor(_ kind: AVMediaType, _ answer: @escaping (Bool) -> Void) {
    AVCaptureDevice.requestAccess(for: kind) { isGranted in
      DispatchQueue.main.async { answer(isGranted) }
    }
  }
}

extension AVCaptureSession {
  /// The one that the times of its frames are on.
  fileprivate var clock: CMClock? {
    if #available(iOS 15.4, macOS 12.3, *) { return synchronizationClock }
    return masterClock
  }
}

extension Finding {
  /// As the channel carries it, without the names of the session and the detector.
  var map: [String: Any?] {
    switch self {
    case .codes(let codes): return ["codes": codes]
    case .labels(let labels): return ["labels": labels]
    case .frame(let picture):
      return [
        "bytes": FlutterStandardTypedData(bytes: picture.data), "width": picture.width,
        "height": picture.height,
      ]
    case .objects(let found):
      // Typed lists, not a map for every object.
      var map: [String: Any?] = [
        "boxes": FlutterStandardTypedData(float32: found.boxes.withUnsafeBytes { Data($0) }),
        "scores": FlutterStandardTypedData(float32: found.scores.withUnsafeBytes { Data($0) }),
        "indices": FlutterStandardTypedData(int32: found.indices.withUnsafeBytes { Data($0) }),
        "took": found.took, "unit": found.unit,
      ]
      if let followed = found.followed {
        map["frame"] = followed.frame.frame
        map["key"] = followed.frame.isKey
        map["dropped"] = followed.frame.dropped
        map["width"] = followed.width
        map["height"] = followed.height
        map["fullWidth"] = followed.fullWidth
        map["fullHeight"] = followed.fullHeight
        map["boxSharpness"] = FlutterStandardTypedData(
          float32: followed.boxSharpness.withUnsafeBytes { Data($0) })
        map["linked"] = followed.took
        map["links"] = followed.frame.links.map { link -> [String: Any] in
          [
            "frame": link.frame,
            "points": FlutterStandardTypedData(float32: link.points.withUnsafeBytes { Data($0) }),
          ]
        }
      }
      return map
    case .signals(let found):
      return [
        "sharpness": found.sharpness, "brightness": found.brightness,
        "sideways": found.motion.sideways, "up": found.motion.up, "scale": found.motion.scale,
        "confidence": found.motion.confidence,
      ]
    case .flow(let found):
      return [
        "numbers": FlutterStandardTypedData(int32: found.numbers.withUnsafeBytes { Data($0) }),
        "points": FlutterStandardTypedData(float32: found.points.withUnsafeBytes { Data($0) }),
      ]
    }
  }
}
