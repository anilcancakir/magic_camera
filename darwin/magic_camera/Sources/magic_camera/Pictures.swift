import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What Dart wants done with the kept pictures, in this order: keep, cut, drop.
struct KeepOrder {
  struct Cut {
    let from: Int
    let number: Int
    let area: PictureArea

    /// The longest side in pixels.
    let maxSide: Int
  }

  /// Which raw frame Dart answers for, null for none.
  let follow: Int
  let frame: Int?

  /// The number to keep that frame under, null for not at all.
  let number: Int?
  let cuts: [Cut]
  let drop: [Int]
}

/// The part `area` of a kept picture, drawn.
struct RenderOrder {
  let picture: Int
  let area: PictureArea
  let drawing: Drawing
  let quality: Int
}

/// The pictures of tracks, by the numbers Dart gave them, as JPEGs only. They outlive an opening.
///
/// The camera's frames are upright and unmirrored on Apple already, and so is every picture here.
/// Answers come on its own queues or that of the text.
final class Pictures {
  static let shared = Pictures()

  private struct Kept {
    let jpeg: Data

    /// The part of the upright picture it shows.
    let area: PictureArea
  }

  private static let quality = 90

  /// Keeps the order of the channel.
  private let queue = DispatchQueue(label: "magic_camera.pictures", qos: .userInitiated)

  /// Apart from it: the raw frame waits for `keep`, which must not wait for what is drawn.
  private let drawing = DispatchQueue(label: "magic_camera.drawing", qos: .userInitiated)
  private var kept: [Int: Kept] = [:]

  /// Answers whether the frame is kept, true when none was to be.
  func keep(_ order: KeepOrder, _ answer: @escaping (Result<Bool, Error>) -> Void) {
    // Taken now: its second must not run out because the queue is behind.
    var raw = order.frame.flatMap { RawFrame.shared.take(for: order.follow, frame: $0) }
    if order.number == nil, raw != nil {
      RawFrame.shared.release()
      raw = nil
    }
    let frame = raw
    queue.async { answer(Result { try self.carryOut(order, frame) }) }
  }

  func render(_ order: RenderOrder, _ answer: @escaping (Result<Data?, Error>) -> Void) {
    queue.async {
      guard let picture = self.kept[order.picture] else {
        answer(.success(nil))
        return
      }

      self.drawing.async {
        answer(
          Result {
            try autoreleasepool {
              try CGImage.stored(picture.jpeg)
                .part(order.area.within(picture.area))
                .drawn(order.drawing, quality: order.quality)
            }
          })
      }
    }
  }

  /// Reads on the queue of the text, so that nothing here waits for it.
  func readText(
    picture: Int, area: PictureArea, words: [String], languages: [String],
    _ answer: @escaping (Result<[TextLine]?, Error>) -> Void
  ) {
    queue.async {
      guard let kept = self.kept[picture] else {
        answer(.success(nil))
        return
      }

      TextReading.queue.async {
        answer(
          Result {
            try autoreleasepool {
              let part = try CGImage.stored(kept.jpeg).part(area.within(kept.area))
              return try TextReading.lines(in: part, words: words, languages: languages)
            }
          })
      }
    }
  }

  func clear() {
    RawFrame.shared.clear()
    queue.async { self.kept = [:] }
  }

  // MARK: - On the queue

  private func carryOut(_ order: KeepOrder, _ frame: CVPixelBuffer?) throws -> Bool {
    // 1. First, because no other frame is analysed before the raw one is free.
    let jpeg = frame.flatMap { frame in
      autoreleasepool {
        try? JPEGPicture(CIImage(cvPixelBuffer: frame), maxSide: nil, quality: Self.quality).data
      }
    }
    if frame != nil { RawFrame.shared.release() }
    if let number = order.number, let jpeg = jpeg { kept[number] = Kept(jpeg: jpeg, area: .whole) }

    // 2. One that fails keeps nothing else from being done, and is told at the end.
    var failure: Error?
    for (from, cuts) in Dictionary(grouping: order.cuts, by: { $0.from }) {
      // Dart orders it before it hears that the picture was never kept.
      guard let source = kept[from] else { continue }
      do {
        try autoreleasepool { try cut(cuts, of: source) }
      } catch {
        failure = error
      }
    }
    for number in order.drop { kept[number] = nil }

    // 3. Dart forgets a picture that is answered with false. After an error it would go on
    // believing in one that could not be written.
    if order.number != nil, jpeg == nil { return false }
    if let failure = failure { throw failure }
    return true
  }

  /// The picture is read once for all of its cuts, which takes longer than a cut.
  private func cut(_ cuts: [KeepOrder.Cut], of source: Kept) throws {
    let picture = try CGImage.stored(source.jpeg, isReadAtOnce: cuts.count > 1)
    var failure: Error?
    for cut in cuts {
      do {
        try autoreleasepool {
          let part = try picture.part(cut.area.within(source.area))
          let drawing = Drawing.fitted(width: part.width, height: part.height, maxSide: cut.maxSide)
          kept[cut.number] = Kept(
            jpeg: try part.drawn(drawing, quality: Self.quality), area: cut.area)
        }
      } catch {
        failure = error
      }
    }
    if let failure = failure { throw failure }
  }
}

/// The colours of every picture that leaves the package.
let pictureColours = CGColorSpace(name: CGColorSpace.sRGB)!

extension CGImage {
  /// The picture of a JPEG, whose pixels are read whenever they are drawn, or once and now.
  static func stored(_ jpeg: Data, isReadAtOnce: Bool = false) throws -> CGImage {
    let options =
      [
        kCGImageSourceShouldCache: isReadAtOnce, kCGImageSourceShouldCacheImmediately: isReadAtOnce,
      ] as CFDictionary
    guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, options)
    else { throw PictureError(message: "A kept picture cannot be read.") }

    return image
  }

  /// The whole pixels that show `area` of this upright picture.
  func part(_ area: PictureArea) throws -> CGImage {
    let rect = area.bufferRect(turns: 0, mirrored: false, width: width, height: height)
    guard
      let part = cropping(
        to: CGRect(x: rect.left, y: rect.top, width: rect.width, height: rect.height))
    else { throw PictureError(message: "A picture could not be cut.") }

    return part
  }

  /// This picture as `drawing` says, as a JPEG.
  func drawn(_ drawing: Drawing, quality: Int) throws -> Data {
    try drawing.compose(pixels(), turns: 0, mirrored: false).jpeg(quality: quality)
  }

  private func pixels() throws -> Pixels {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let isDrawn = bytes.withUnsafeMutableBytes { memory -> Bool in
      guard
        let context = CGContext(
          data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: pictureColours,
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }

      context.interpolationQuality = .none
      context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard isDrawn else { throw PictureError(message: "No memory for a picture.") }

    return Pixels(width: width, height: height, bytes: bytes)
  }
}

extension Pixels {
  func jpeg(quality: Int) throws -> Data {
    let jpeg = NSMutableData()
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: pictureColours,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
      let file = CGImageDestinationCreateWithData(
        jpeg, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw PictureError(message: "The picture could not be written as a JPEG.") }

    let options = [kCGImageDestinationLossyCompressionQuality: Double(quality) / 100]
    CGImageDestinationAddImage(file, image, options as CFDictionary)
    guard CGImageDestinationFinalize(file) else {
      throw PictureError(message: "The picture could not be written as a JPEG.")
    }
    return jpeg as Data
  }
}
