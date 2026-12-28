import CoreText
import Foundation
import Vision

/// One line of text.
struct TextLine {
  let text: String

  /// From 0 to 1 in the picture that was read, from its top left.
  let bounds: CGRect
  let confidence: Double
}

/// Reads text with Vision, one picture at a time and behind everything else.
enum TextReading {
  static let queue = DispatchQueue(label: "magic_camera.text", qos: .utility)

  /// The part of its width that a picture is squeezed to before it is read. From system 27 on the
  /// accurate recogniser is reported to leave out lines of camera frames at their full width, and to
  /// find them at 0.8. Bounds are parts of the picture, which a squeeze does not change.
  static let squeeze: Double = {
    if #available(iOS 27.0, macOS 27.0, *) { return 0.8 }
    return 1
  }()

  /// Vision refuses a picture with a shorter side.
  private static let leastSide = 3

  /// Used on `queue`.
  private static var isPrepared = false

  /// Has the recogniser loaded in the background, which can take very long the first time.
  static func prepare() {
    queue.async {
      guard !isPrepared else { return }

      // What fails here fails again when a text is read, and is told then.
      isPrepared =
        (try? autoreleasepool { try lines(in: sample(), words: [], languages: []) }) != nil
    }
  }

  /// The lines of `image`, `words` being expected. `languages` are BCP 47 tags; without one that
  /// Vision reads it is the device's own. `squeeze` is there to be measured.
  static func lines(
    in image: CGImage, words: [String], languages: [String], squeeze: Double = Self.squeeze
  ) throws -> [TextLine] {
    let picture = try squeezed(image, to: squeeze)
    guard min(picture.width, picture.height) >= leastSide else { return [] }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.customWords = words
    let supported = try request.supportedRecognitionLanguages()
    let wanted = [languages, Locale.preferredLanguages]
      .map { matching($0, among: supported) }
      .first { !$0.isEmpty }
    if let wanted = wanted { request.recognitionLanguages = wanted }

    try VNImageRequestHandler(cgImage: picture).perform([request])
    return (request.results ?? []).compactMap { line in
      line.topCandidates(1).first.map {
        TextLine(
          text: $0.string, bounds: Geometry.flipped(line.boundingBox),
          confidence: Double($0.confidence))
      }
    }
  }

  /// Those of `supported` that read `wanted`, in the order of `wanted`: `tr` and `tr-CY` are read as
  /// `tr-TR`. One that differs in its script is another language to read.
  static func matching(_ wanted: [String], among supported: [String]) -> [String] {
    func isScript(_ tag: String) -> Bool {
      tag.split(separator: "-").dropFirst().first?.count == 4
    }
    var found: [String] = []
    for tag in wanted {
      let language = tag.split(separator: "-").first.map(String.init) ?? tag
      let match =
        supported.first { $0 == tag }
        ?? supported.first { tag.hasPrefix("\($0)-") || $0.hasPrefix("\(tag)-") }
        ?? supported.first { !isScript($0) && $0.hasPrefix("\(language)-") }
      if let match = match, !found.contains(match) { found.append(match) }
    }
    return found
  }

  private static func squeezed(_ image: CGImage, to share: Double) throws -> CGImage {
    guard share < 1 else { return image }

    let width = max(1, Int((Double(image.width) * share).rounded()))
    let context = try canvas(width: width, height: image.height)
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: image.height))
    return try finished(context)
  }

  /// Dark letters on white: the part that reads them is loaded only once some are found.
  private static func sample() throws -> CGImage {
    let context = try canvas(width: 480, height: 120)
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 480, height: 120))
    // Without attributes a text is black, in 12 points.
    context.scaleBy(x: 4, y: 4)
    context.textPosition = CGPoint(x: 10, y: 10)
    CTLineDraw(
      CTLineCreateWithAttributedString(
        NSAttributedString(string: "Sample 123") as CFAttributedString),
      context)
    return try finished(context)
  }

  private static func canvas(width: Int, height: Int) throws -> CGContext {
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: pictureColours, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PictureError(message: "No memory for a picture.") }

    return context
  }

  private static func finished(_ context: CGContext) throws -> CGImage {
    guard let image = context.makeImage() else {
      throw PictureError(message: "No memory for a picture.")
    }
    return image
  }
}
