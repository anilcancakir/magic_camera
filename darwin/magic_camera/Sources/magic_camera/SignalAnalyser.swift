import CoreVideo
import Foundation

/// What one frame says about itself.
struct SignalsFound {
  let sharpness: Double
  let brightness: Double
  let motion: Motion
}

/// Reads the signals of one frame after the other: the motion is from the one before.
final class SignalAnalyser: Analyser {
  private let side: Int
  private var previous: [Grey]?

  init(side: Int) {
    self.side = side
  }

  func analyse(_ picture: Picture) throws -> Finding {
    guard case .frame(let buffer) = picture else {
      throw PictureError(message: "A photo has no signals.")
    }

    let grey = try Self.grey(of: buffer, side: side)
    let pyramid = grey.pyramid
    let motion = previous.map { Motion.between($0, pyramid) } ?? .none
    previous = pyramid
    return .signals(
      SignalsFound(sharpness: grey.sharpness, brightness: grey.brightness, motion: motion))
  }

  static func grey(of buffer: CVPixelBuffer, side: Int) throws -> Grey {
    try reading(buffer) { width, height, luma in
      Grey.of(width: width, height: height, side: side, luma: luma)
    }
  }

  /// The detail of each of `boxes`, left, top, width and height of each, as `boxSharpness` reads it.
  static func sharpness(of boxes: [Float], in buffer: CVPixelBuffer) throws -> [Float] {
    try reading(buffer) { width, height, luma in
      boxSharpness(boxes, width: width, height: height, luma: luma)
    }
  }

  /// Hands on the size and the brightness of each pixel. The frames are BGRA.
  @inline(__always)
  private static func reading<Read>(
    _ buffer: CVPixelBuffer, _ read: (Int, Int, (Int, Int) -> Int) -> Read
  ) throws -> Read {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else {
      throw PictureError(message: "The frame has no pixels.")
    }

    let bytes = base.assumingMemoryBound(to: UInt8.self)
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    return read(CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)) { x, y in
      let at = y * rowBytes + x * 4
      return (29 * Int(bytes[at]) + 150 * Int(bytes[at + 1]) + 77 * Int(bytes[at + 2])) >> 8
    }
  }
}
