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
  private let model: Fallback<MLComputeUnits, ObjectModel>
  private let memory: FrameMemory?

  /// Tries all units, then the graphics chip without the neural engine, then the processor, each
  /// with one picture.
  init(memory: FrameMemory? = nil, load: @escaping (MLComputeUnits) throws -> MLModel) throws {
    self.memory = memory
    model = try Fallback([.all, .cpuAndGPU, .cpuOnly]) { units in
      let model = try ObjectModel(load(units))
      _ = try model.find(.blank())
      return model
    }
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
