import CoreML
import Foundation
import Vision

/// One detector as Dart describes it.
struct DetectorSettings: Equatable {
  enum Kind: String {
    case codes, labels, model, frames, objects, signals, flow
  }

  let key: String
  let kind: Kind

  /// Seconds.
  var every: TimeInterval
  let formats: [String]?
  let asset: String?
  let maxSide: Int?
  let quality: Int?

  /// The number of the `FrameMemory` that links its frames, for objects that are followed.
  let follow: Int?

  init(_ map: [String: Any]) {
    key = map["key"] as! String
    kind = Kind(rawValue: map["kind"] as! String)!
    every = Double(map["every"] as! Int) / 1000
    formats = map["formats"] as? [String]
    asset = map["asset"] as? String
    maxSide = map["maxSide"] as? Int
    quality = map["quality"] as? Int
    follow = map["follow"] as? Int
  }

  /// What Dart is told when this detector does not run.
  var issue: String { kind == .model || kind == .objects ? "modelFailed" : "unsupportedPlatform" }

  /// Whether `other` runs what this one does, however often.
  func runsLike(_ other: DetectorSettings) -> Bool {
    var paced = other
    paced.every = every
    return paced == self
  }
}

/// What one picture held, before any threshold of the app.
enum Finding {
  case codes([[String: Any]])
  case labels([[String: Any]])
  case frame(JPEGPicture)
  case objects(ObjectsFound)
  case signals(SignalsFound)
  case flow(FlowFound)
}

/// Looks at one picture at a time, never on two threads at once.
protocol Analyser {
  func analyse(_ picture: Picture) throws -> Finding

  /// Called before the first picture that the camera turns another way than the one before.
  func pictureTurned()
}

extension Analyser {
  /// Most look at each picture alone.
  func pictureTurned() {}
}

struct AnalyserFactory {
  let models: ModelStore

  /// Where a Flutter asset is on this device.
  let locate: (String) -> URL?

  let ready = ReadyObjects()

  /// Loads the model of a detector of objects ahead of the camera. The others start fast enough.
  func prepare(_ settings: DetectorSettings) throws {
    guard settings.kind == .objects else { return }
    let source = try self.source(of: settings)
    try ready.prepare(source) { try load(source) }
  }

  private func load(_ source: URL) throws -> ObjectAnalyser.Loaded {
    try ObjectAnalyser.Loaded { try self.models.model(at: source, units: $0) }
  }

  /// What a detector finds in a stored picture. A model that was prepared stays for the camera.
  func finding(of settings: DetectorSettings, in picture: Picture) throws -> Finding {
    if settings.kind == .objects,
      let finding = try ready.lend(source(of: settings), { try ObjectAnalyser($0).analyse(picture) })
    {
      return finding
    }

    return try analyser(for: settings).analyse(picture)
  }

  /// Ready to run: a system classifier and a model take half a second for the first
  /// picture, so they get a black one here. Throws `ReadyObjects.NotWanted` when `isWanted`
  /// says no after the waiting for a model that was being prepared.
  func analyser(
    for settings: DetectorSettings, isWanted: () -> Bool = { true }
  ) throws -> Analyser {
    let analyser: Analyser
    switch settings.kind {
    case .codes:
      return CodeAnalyser(formats: settings.formats)
    case .frames:
      return FrameAnalyser(maxSide: settings.maxSide, quality: settings.quality ?? 80)
    case .signals:
      return SignalAnalyser(side: settings.maxSide ?? 160)
    case .flow:
      return FlowAnalyser()
    case .objects:
      // It tries each unit with a picture itself.
      let source = try self.source(of: settings)
      let memory = settings.follow.map(FrameMemories.shared.memory(for:))
      return ObjectAnalyser(
        memory: memory, try ready.take(source, isWanted: isWanted) ?? load(source))
    case .labels:
      analyser = try LabelAnalyser()
    case .model:
      analyser = try ModelAnalyser(models.model(at: source(of: settings)))
    }

    _ = try analyser.analyse(.blank())
    return analyser
  }

  private func source(of settings: DetectorSettings) throws -> URL {
    guard let asset = settings.asset, let source = locate(asset) else {
      throw PictureError(message: "The app has no asset \(settings.asset ?? "for the model").")
    }
    return source
  }
}

final class CodeAnalyser: Analyser {
  /// UPC-A is an EAN-13 that starts with a 0, and Vision knows it as that only.
  private static let symbologies: [String: [VNBarcodeSymbology]] = [
    "qr": [.qr],
    "ean13": [.ean13],
    "ean8": [.ean8],
    "upcA": [.ean13],
    "upcE": [.upce],
    "code128": [.code128],
    "code39": [.code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum],
    "code93": [.code93, .code93i],
    "itf": [.itf14, .i2of5, .i2of5Checksum],
    "codabar": [.codabar],
    "dataMatrix": [.dataMatrix],
    "pdf417": [.pdf417],
    "aztec": [.aztec],
  ]

  private static let names: [VNBarcodeSymbology: String] = {
    var names: [VNBarcodeSymbology: String] = [:]
    for (name, symbologies) in symbologies where name != "upcA" {
      for symbology in symbologies { names[symbology] = name }
    }
    return names
  }()

  private let request = VNDetectBarcodesRequest()

  init(formats: [String]?) {
    let wanted = formats ?? Array(Self.symbologies.keys)
    request.symbologies = Array(Set(wanted.flatMap { Self.symbologies[$0] ?? [] }))
    #if targetEnvironment(simulator)
      // The later ones need hardware that a simulator does not have.
      request.revision = VNDetectBarcodesRequestRevision1
    #endif
  }

  func analyse(_ picture: Picture) throws -> Finding {
    guard !request.symbologies.isEmpty else { return .codes([]) }

    try picture.perform(request)
    return .codes((request.results ?? []).compactMap(Self.describe))
  }

  /// Null for a code whose content is no text.
  private static func describe(_ code: VNBarcodeObservation) -> [String: Any]? {
    guard let value = code.payloadStringValue, let format = names[code.symbology] else {
      return nil
    }

    let bounds = Geometry.flipped(code.boundingBox)
    let corners = [code.topLeft, code.topRight, code.bottomRight, code.bottomLeft]
      .map(Geometry.flipped)
    return [
      "value": value,
      "format": format,
      "bounds": [
        "left": Double(bounds.minX), "top": Double(bounds.minY),
        "width": Double(bounds.width), "height": Double(bounds.height),
      ],
      "corners": corners.flatMap { [Double($0.x), Double($0.y)] },
    ]
  }
}

/// Labels below this are noise that would only fill the channel.
private let leastConfidence: Float = 0.05

private func label(_ name: String, _ index: Int, _ confidence: Float) -> [String: Any]? {
  guard confidence >= leastConfidence else { return nil }

  return ["label": name, "index": index, "confidence": Double(confidence)]
}

/// The system's own classifier.
final class LabelAnalyser: Analyser {
  private let request = VNClassifyImageRequest()
  private let indices: [String: Int]

  init() throws {
    let names = try request.supportedIdentifiers()
    indices = Dictionary(zip(names, 0...), uniquingKeysWith: { first, _ in first })
  }

  func analyse(_ picture: Picture) throws -> Finding {
    try picture.perform(request)
    return .labels(
      (request.results ?? []).compactMap {
        label($0.identifier, indices[$0.identifier] ?? -1, $0.confidence)
      })
  }
}

/// A classifier of the app: one that names its classes, or one that answers a row of
/// numbers whose places Dart has the names for.
final class ModelAnalyser: Analyser {
  private let request: VNCoreMLRequest
  private let indices: [String: Int]

  init(_ model: MLModel) throws {
    request = VNCoreMLRequest(model: try VNCoreMLModel(for: model))
    let names = (model.modelDescription.classLabels ?? []).map { "\($0)" }
    indices = Dictionary(zip(names, 0...), uniquingKeysWith: { first, _ in first })
  }

  func analyse(_ picture: Picture) throws -> Finding {
    try picture.perform(request)

    if let classes = request.results as? [VNClassificationObservation], !classes.isEmpty {
      return .labels(
        classes.compactMap { label($0.identifier, indices[$0.identifier] ?? -1, $0.confidence) })
    }
    if let output = request.results?.first as? VNCoreMLFeatureValueObservation,
      let numbers = output.featureValue.multiArrayValue
    {
      return .labels(
        (0..<numbers.count).compactMap { label("", $0, numbers[$0].floatValue) })
    }
    throw PictureError(message: "The model is not a classifier.")
  }
}

/// The frame itself, as a small JPEG.
final class FrameAnalyser: Analyser {
  private let maxSide: Int?
  private let quality: Int

  init(maxSide: Int?, quality: Int) {
    self.maxSide = maxSide
    self.quality = quality
  }

  func analyse(_ picture: Picture) throws -> Finding {
    .frame(try JPEGPicture(picture.image, maxSide: maxSide, quality: quality))
  }
}

/// A frame of the camera on its way to a detector's queue, whose closure would otherwise keep it
/// from the camera until the detector is done.
private final class OfferedFrame {
  private var buffer: CVPixelBuffer?

  init(_ buffer: CVPixelBuffer) {
    self.buffer = buffer
  }

  /// Once.
  func take() -> CVPixelBuffer {
    defer { buffer = nil }
    return buffer!
  }
}

/// A detector of a session: it takes the frames it has time for.
final class RunningDetector {
  /// Main thread only after the start; its interval may change.
  private(set) var settings: DetectorSettings

  /// What it was made as, for its own queue.
  private let made: DetectorSettings
  private let gate: FrameGate
  private let queue: DispatchQueue
  private var analyser: Analyser?
  private var hasIssue = false

  /// The turn of the last picture, in degrees. Used on the detector's queue.
  private var lastAngle: Int?

  /// Called on the detector's own queue, for every frame it analysed, with when the camera took
  /// it in seconds.
  private let onFinding: (RunningDetector, Finding, TimeInterval) -> Void

  /// Called there with the reason it does not run, and with null when it does again.
  private let onIssue: (RunningDetector, String?) -> Void

  init(
    _ settings: DetectorSettings, factory: AnalyserFactory,
    onFinding: @escaping (RunningDetector, Finding, TimeInterval) -> Void,
    onIssue: @escaping (RunningDetector, String?) -> Void
  ) {
    self.settings = settings
    made = settings
    self.onFinding = onFinding
    self.onIssue = onIssue
    gate = FrameGate(every: settings.every)
    queue = DispatchQueue(label: "magic_camera.detector", qos: .userInitiated)

    // Weak, so that one whose session closed during the loading is gone and takes no model.
    queue.async { [weak self] in
      let analyser = Result {
        try factory.analyser(for: settings, isWanted: { self != nil })
      }
      guard let self = self else { return }

      do {
        self.analyser = try analyser.get()
        self.gate.leave()
      } catch {
        // The gate stays shut: what cannot load is tried again by the next session.
        onIssue(self, settings.issue)
      }
    }
  }

  func pace(as next: DetectorSettings) {
    settings = next
    gate.every = next.every
  }

  /// Takes the frame, or drops it, and answers which. `time` is in seconds, `angle` the degrees that
  /// the camera turned the frame by.
  @discardableResult
  func offer(_ buffer: CVPixelBuffer, at time: TimeInterval, angle: Int = 0) -> Bool {
    // One that follows waits until Dart has answered for the frame before. That comes first, so
    // that a frame it cannot take does not count for its interval.
    let follows = made.follow != nil
    guard !follows || RawFrame.shared.claim() else { return false }
    guard gate.enter(at: time) else {
      if follows { RawFrame.shared.release() }
      return false
    }

    let offered = OfferedFrame(buffer)
    queue.async {
      defer { self.gate.leave() }
      autoreleasepool { self.analyse(offered, at: time, angle: angle) }
    }
    return true
  }

  private func analyse(_ offered: OfferedFrame, at time: TimeInterval, angle: Int) {
    var isHeld = false
    defer { if made.follow != nil && !isHeld { RawFrame.shared.release() } }
    guard let analyser = analyser else { return }
    let issue = made.issue
    if angle != lastAngle { analyser.pictureTurned() }
    lastAngle = angle

    do {
      let buffer: CVPixelBuffer
      if made.follow == nil {
        buffer = offered.take()
      } else {
        buffer = try RawFrame.shared.copy(offered.take())
      }
      let finding = try analyser.analyse(.frame(buffer))
      // Before Dart hears of it, which answers with this number.
      if let follow = made.follow, case .objects(let found) = finding, let followed = found.followed
      {
        RawFrame.shared.hold(for: follow, frame: followed.frame.frame)
        isHeld = true
      }
      if hasIssue { onIssue(self, nil) }
      hasIssue = false
      onFinding(self, finding, time)
    } catch {
      if !hasIssue { onIssue(self, issue) }
      hasIssue = true
    }
  }
}
