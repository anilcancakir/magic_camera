import Accelerate
import CoreVideo
import Foundation

/// Follows the points of one frame after the other, each on a grey copy of its own.
final class FlowAnalyser: Analyser {
  private let tracker = FlowTracker()

  /// The lines read of the frame in grey, and the small copy that is followed. Kept from frame to
  /// frame.
  private var luma: [UInt8] = []
  private var small: [UInt8] = []

  func analyse(_ picture: Picture) throws -> Finding {
    guard case .frame(let buffer) = picture else {
      throw PictureError(message: "A photo has no points to follow.")
    }

    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else {
      throw PictureError(message: "The frame has no pixels.")
    }

    let width = CVPixelBufferGetWidth(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    let scale = min(Double(FlowTracker.side) / Double(min(width, height)), 1)
    let smallWidth = Int((Double(width) * scale).rounded())
    let smallHeight = Int((Double(height) * scale).rounded())
    // Lines enough for three to one of the small copy. All of a 4K frame, 30 times a second, warm a
    // phone more than all other work on its frames, and move no point by a pixel.
    let step = max(1, min(width, height) / (3 * FlowTracker.side))
    let lines = height / step
    if luma.count != width * lines || small.count != smallWidth * smallHeight {
      luma = [UInt8](repeating: 0, count: width * lines)
      small = [UInt8](repeating: 0, count: smallWidth * smallHeight)
    }

    var frame = vImage_Buffer(
      data: base, height: vImagePixelCount(lines), width: vImagePixelCount(width),
      rowBytes: CVPixelBufferGetBytesPerRow(buffer) * step)
    let found = try luma.withUnsafeMutableBytes { luma in
      try small.withUnsafeMutableBytes { small -> FlowFound in
        var grey = vImage_Buffer(
          data: luma.baseAddress, height: frame.height, width: frame.width, rowBytes: width)
        var copy = vImage_Buffer(
          data: small.baseAddress, height: vImagePixelCount(smallHeight),
          width: vImagePixelCount(smallWidth), rowBytes: smallWidth)
        // Blue, green, red: the brightness that the signals are read from too. One thread, since the
        // other detectors want theirs.
        try Self.check(
          vImageMatrixMultiply_ARGB8888ToPlanar8(
            &frame, &grey, [29, 150, 77, 0], 256, nil, 128, vImage_Flags(kvImageDoNotTile)))
        try Self.check(
          vImageScale_Planar8(&grey, &copy, nil, vImage_Flags(kvImageDoNotTile)))
        return tracker.follow(
          small.baseAddress!.assumingMemoryBound(to: UInt8.self), rowBytes: smallWidth,
          width: smallWidth, height: smallHeight)
      }
    }
    return .flow(found)
  }

  /// No point is where it was.
  func pictureTurned() { tracker.restart() }

  private static func check(_ status: vImage_Error) throws {
    guard status == kvImageNoError else {
      throw PictureError(message: "The frame could not be made smaller (\(status)).")
    }
  }
}
