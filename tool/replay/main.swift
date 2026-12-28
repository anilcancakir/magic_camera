// Reads a movie at the times of a detections file and writes how the frames link and how sharp each
// box is, with the package's own code for features, links, frame memory and sharpness. README.md has
// the command.

import AVFoundation
import Foundation

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("\(message)\n".utf8))
  exit(1)
}

/// The bytes of `image` as red, green, blue and alpha.
func pixels(of image: CGImage) -> [UInt8] {
  let width = image.width
  let height = image.height
  var bytes = [UInt8](repeating: 0, count: width * height * 4)
  bytes.withUnsafeMutableBytes { memory in
    let context = CGContext(
      data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
  }
  return bytes
}

/// The brightness of the pixel that starts at `at`, as the package reads it from a frame.
func luma(_ bytes: [UInt8], _ at: Int) -> Int {
  (77 * Int(bytes[at]) + 150 * Int(bytes[at + 1]) + 29 * Int(bytes[at + 2])) >> 8
}

/// The grey copy that features are read from, as the package makes it of a frame.
func grey(of bytes: [UInt8], width: Int, height: Int) -> Grey {
  Grey.of(width: width, height: height, side: featureSide) { x, y in
    luma(bytes, (y * width + x) * 4)
  }
}

let arguments = CommandLine.arguments
if arguments.count != 4 { fail("usage: links <movie> <detections.json> <links.json>") }

let detections =
  try JSONSerialization.jsonObject(
    with: Data(contentsOf: URL(fileURLWithPath: arguments[2]))) as? [String: Any]
guard let times = detections?["at"] as? [NSNumber] else {
  fail("The detections have no list of times under \"at\".")
}
guard let found = detections?["det"] as? [[[NSNumber]]], found.count == times.count else {
  fail("The detections have no list of boxes for each time under \"det\".")
}

let movie = AVURLAsset(url: URL(fileURLWithPath: arguments[1]))
let generator = AVAssetImageGenerator(asset: movie)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero

let memory = FrameMemory()
var frames: [[String: Any]] = []
var took: [Double] = []
for (time, things) in zip(times, found) {
  try autoreleasepool {
    let at = CMTime(seconds: time.doubleValue, preferredTimescale: 600)
    let image = try generator.copyCGImage(at: at, actualTime: nil)
    // Decoding the movie is not part of what a camera's frame costs.
    let bytes = pixels(of: image)
    let started = DispatchTime.now().uptimeNanoseconds
    let copy = grey(of: bytes, width: image.width, height: image.height)
    let linked = memory.add(FeatureReader.read(copy), width: copy.width, height: copy.height)
    let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
    took.append(milliseconds)
    let boxes = things.flatMap { thing -> [Float] in
      let edges = thing.prefix(4).map { $0.floatValue }
      return [edges[0], edges[1], edges[2] - edges[0], edges[3] - edges[1]]
    }
    let width = image.width
    let sharpness = boxSharpness(boxes, width: width, height: image.height) { x, y in
      luma(bytes, (y * width + x) * 4)
    }
    frames.append([
      "frame": linked.frame, "key": linked.isKey, "width": copy.width, "height": copy.height,
      "fullWidth": width, "fullHeight": image.height, "linked": milliseconds,
      "sharpness": sharpness.map(Double.init),
      "links": linked.links.map { link -> [String: Any] in
        ["frame": link.frame, "points": link.points.map(Double.init)]
      },
    ])
  }
}

try JSONSerialization.data(withJSONObject: ["frames": frames])
  .write(to: URL(fileURLWithPath: arguments[3]))
took.sort()
func percentile(_ share: Double) -> Double {
  took.isEmpty ? 0 : took[min(took.count - 1, Int(Double(took.count) * share))]
}
print(
  String(
    format: "%d frames linked, features and links p50 %.1f ms, p95 %.1f ms", frames.count,
    percentile(0.5), percentile(0.95)))
