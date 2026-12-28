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

  /// The frames are BGRA.
  private static func grey(of buffer: CVPixelBuffer, side: Int) throws -> Grey {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else {
      throw PictureError(message: "The frame has no pixels.")
    }

    let bytes = base.assumingMemoryBound(to: UInt8.self)
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    return Grey.of(
      width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), side: side
    ) { x, y in
      let at = y * rowBytes + x * 4
      return (29 * Int(bytes[at]) + 150 * Int(bytes[at + 1]) + 77 * Int(bytes[at + 2])) >> 8
    }
  }
}
