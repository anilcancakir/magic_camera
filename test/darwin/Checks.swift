import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

// What the test programs beside this file share.

private var failures = 0

func check(_ passed: Bool, _ description: String, _ found: @autoclosure () -> String = "") {
  failures += passed ? 0 : 1
  print("\(passed ? "ok  " : "FAIL") \(description)")
  if !passed && !found().isEmpty { print("     found \(found())") }
}

func endOfChecks() -> Never { exit(failures == 0 ? 0 : 1) }

/// A frame as the camera delivers it.
func frame(_ image: CIImage, width: Int, height: Int) -> CVPixelBuffer {
  var buffer: CVPixelBuffer?
  let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
  CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
  CIContext().render(image, to: buffer!)
  return buffer!
}

/// Red on the left half, blue on the right.
func redAndBlue(width: Int, height: Int) -> CIImage {
  let all = CGRect(x: 0, y: 0, width: width, height: height)
  let left = CGRect(x: 0, y: 0, width: width / 2, height: height)
  return CIImage(color: .red).cropped(to: left)
    .composited(over: CIImage(color: .blue).cropped(to: all))
}

/// Whether the pixel at a place of the image, 0 to 1 from the top left, is red.
func isRed(_ image: CGImage, _ x: Double, _ y: Double) -> Bool {
  var pixel = [UInt8](repeating: 0, count: 4)
  let context = CGContext(
    data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.draw(
    image,
    in: CGRect(
      x: -Double(image.width) * x, y: -Double(image.height) * (1 - y),
      width: Double(image.width), height: Double(image.height)))
  return pixel[0] > 150 && pixel[2] < 100
}
