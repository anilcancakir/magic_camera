import CoreImage
import CoreML
import Foundation

/// What a detection model found in one picture, as the channel carries it.
struct ObjectsFound {
  /// Left, top, width and height of each.
  let boxes: [Float]
  let scores: [Float]
  let indices: [Int32]

  /// How long the model ran, in ms.
  let took: Double

  /// `neural`, `graphics` or `processor`.
  let unit: String

  /// How the frame links to earlier ones, for a detector that follows.
  var followed: Followed?
}

struct Followed {
  let frame: FrameLinks

  /// Of the grey copy, in pixels.
  let width: Int
  let height: Int

  /// Of the frame itself.
  let fullWidth: Int
  let fullHeight: Int

  /// Of the box of each object alone.
  let boxSharpness: [Float]

  /// How long reading and linking took, in ms.
  let took: Double
}

/// The app's own detection model. The picture is prepared here and not by Vision, whose default
/// cuts its edges away.
final class ObjectAnalyser: Analyser {
  /// A model that has run once.
  struct Loaded {
    fileprivate let model: Fallback<MLComputeUnits, ObjectModel>

    /// Tries all units, then the graphics chip without the neural engine, then the processor,
    /// each with one picture.
    init(_ load: @escaping (MLComputeUnits) throws -> MLModel) throws {
      model = try Fallback([.all, .cpuAndGPU, .cpuOnly]) { units in
        let model = try ObjectModel(load(units))
        _ = try model.find(.blank())
        return model
      }
    }
  }

  private let model: Fallback<MLComputeUnits, ObjectModel>
  private let memory: FrameMemory?

  init(memory: FrameMemory? = nil, _ loaded: Loaded) {
    self.memory = memory
    model = loaded.model
  }

  func analyse(_ picture: Picture) throws -> Finding {
    let (found, took) = try model.run { try $0.find(picture) }
    let boxes = found.flatMap {
      [Float($0.box.minX), Float($0.box.minY), Float($0.box.width), Float($0.box.height)]
    }
    return .objects(
      ObjectsFound(
        boxes: boxes,
        scores: found.map { $0.score },
        indices: found.map { Int32(clamping: $0.index) },
        took: took, unit: Self.name(of: model.unit), followed: try follow(picture, boxes)))
  }

  private func follow(_ picture: Picture, _ boxes: [Float]) throws -> Followed? {
    guard let memory = memory, case .frame(let buffer) = picture else { return nil }

    let started = DispatchTime.now().uptimeNanoseconds
    let grey = try SignalAnalyser.grey(of: buffer, side: featureSide)
    let frame = memory.add(FeatureReader.read(grey), width: grey.width, height: grey.height)
    let took = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
    return Followed(
      frame: frame, width: grey.width, height: grey.height,
      fullWidth: CVPixelBufferGetWidth(buffer), fullHeight: CVPixelBufferGetHeight(buffer),
      boxSharpness: try SignalAnalyser.sharpness(of: boxes, in: buffer), took: took)
  }

  /// What the model was asked to run on. Core ML may still place single operations elsewhere.
  private static func name(of units: MLComputeUnits) -> String {
    switch units {
    case .cpuOnly: return "processor"
    case .cpuAndGPU: return "graphics"
    default: return hasNeuralEngine ? "neural" : "graphics"
    }
  }

  private static let hasNeuralEngine: Bool = {
    if #available(iOS 17.0, macOS 14.0, *) {
      return MLModel.availableComputeDevices.contains {
        if case .neuralEngine = $0 { return true }
        return false
      }
    }
    return true
  }()
}

/// The detection model an app asked for before its camera opens. Only the last one is held, until
/// one camera takes it: a model runs on one thread at a time.
final class ReadyObjects {
  /// A camera that closed while it waited.
  struct NotWanted: Error {}

  /// Locked for moments only, never while a model loads or runs.
  private let state = NSCondition()

  /// Null while there is a `busy` one.
  private var ready: (source: URL, model: ObjectAnalyser.Loaded)?

  /// Where the model comes from that loads now or reads a stored picture.
  private var busy: URL?

  /// Blocks while it loads, unless that model is held already.
  func prepare(_ source: URL, _ load: () throws -> ObjectAnalyser.Loaded) throws {
    state.lock()
    while busy != nil { state.wait() }
    guard ready?.source != source else {
      state.unlock()
      return
    }
    ready = nil
    busy = source
    state.unlock()

    var loaded: ObjectAnalyser.Loaded?
    defer { hold(loaded, from: source) }
    loaded = try load()
  }

  /// Waits while that model loads, so that a camera which opens meanwhile does not load it a
  /// second time. Null when another model or none is held. Throws `NotWanted` when `isWanted`
  /// says no after the waiting, and leaves the model to the next camera.
  func take(_ source: URL, isWanted: () -> Bool = { true }) throws -> ObjectAnalyser.Loaded? {
    state.lock()
    defer { state.unlock() }
    while busy == source { state.wait() }
    guard isWanted() else { throw NotWanted() }
    guard let held = ready, held.source == source else { return nil }
    ready = nil
    return held.model
  }

  /// Runs `use` with the model and holds it again afterwards: a stored picture must not use up
  /// what waits for the camera. Null, without a run, when another model or none is held.
  func lend<Answer>(
    _ source: URL, _ use: (ObjectAnalyser.Loaded) throws -> Answer
  ) throws -> Answer? {
    guard let model = borrow(source) else { return nil }
    defer { hold(model, from: source) }
    return try use(model)
  }

  /// One that loads at the moment stays: a camera is about to need it.
  func drop() {
    state.lock()
    defer { state.unlock() }
    ready = nil
  }

  private func borrow(_ source: URL) -> ObjectAnalyser.Loaded? {
    state.lock()
    defer { state.unlock() }
    while busy == source { state.wait() }
    guard let held = ready, held.source == source else { return nil }
    ready = nil
    busy = source
    return held.model
  }

  /// Ends what made `source` busy.
  private func hold(_ model: ObjectAnalyser.Loaded?, from source: URL) {
    state.lock()
    defer { state.unlock() }
    ready = model.map { (source, $0) }
    busy = nil
    state.broadcast()
  }
}

/// One loaded model with what its input needs.
private final class ObjectModel {
  private static let context = CIContext(options: [
    .workingColorSpace: NSNull(), .cacheIntermediates: false,
  ])

  private let model: MLModel
  private let input: String
  private let width: Int
  private let height: Int
  private let outputs: [String]
  private var buffer: CVPixelBuffer

  init(_ model: MLModel) throws {
    self.model = model
    let inputs = model.modelDescription.inputDescriptionsByName
    guard let image = inputs.first(where: { $0.value.imageConstraint != nil }),
      let constraint = image.value.imageConstraint
    else { throw PictureError(message: "The model takes no picture.") }

    input = image.key
    width = constraint.pixelsWide
    height = constraint.pixelsHigh
    outputs = model.modelDescription.outputDescriptionsByName.keys.sorted()

    var made: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &made)
    guard let buffer = made else { throw PictureError(message: "No memory for a picture.") }
    self.buffer = buffer
  }

  /// The things in `picture`, and how long the model ran in ms.
  func find(_ picture: Picture) throws -> ([Found], Double) {
    let image = picture.image
    let letterbox = Letterbox(
      width: Int(image.extent.width), height: Int(image.extent.height), inputWidth: width,
      inputHeight: height)
    draw(image, into: letterbox.content)

    let features = try MLDictionaryFeatureProvider(
      dictionary: [input: MLFeatureValue(pixelBuffer: buffer)])
    let started = DispatchTime.now().uptimeNanoseconds
    let answer = try model.prediction(from: features)
    let took = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6

    let arrays = outputs.compactMap { answer.featureValue(for: $0)?.multiArrayValue }
    guard let rows = arrays.first(where: { isDetections($0.shape.map { $0.intValue }) }) else {
      throw PictureError(message: "The model has no output of detections.")
    }

    let found = decodeDetections(count: rows.shape[1].intValue, letterbox: letterbox) {
      rows[[0, NSNumber(value: $0), NSNumber(value: $1)]].floatValue
    }
    return (found, took)
  }

  /// `image` scaled into `content`, counted from the top left, on grey.
  private func draw(_ image: CIImage, into content: CGRect) {
    let extent = image.extent
    // Core Image counts from the bottom left.
    let bottom = CGFloat(height) - content.maxY
    let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
      .concatenating(
        CGAffineTransform(
          scaleX: content.width / extent.width, y: content.height / extent.height)
      )
      .concatenating(CGAffineTransform(translationX: content.minX, y: bottom))
    let placed = image.clampedToExtent()
      .transformed(by: transform)
      .cropped(to: CGRect(x: content.minX, y: bottom, width: content.width, height: content.height))
    let grey = CGFloat(letterboxGrey) / 255
    let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    let whole = placed.composited(
      over: CIImage(color: CIColor(red: grey, green: grey, blue: grey)).cropped(to: canvas))
    Self.context.render(whole, to: buffer, bounds: canvas, colorSpace: nil)
  }
}
