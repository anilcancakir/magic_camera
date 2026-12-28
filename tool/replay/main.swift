// Reads a movie at the times of a detections file and writes how the frames link, with the
// package's own code for features, links and frame memory. README.md has the command.

import AVFoundation
import Foundation

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("\(message)\n".utf8))
  exit(1)
}

/// `image` as the grey copy that features are read from.
func grey(of image: CGImage) -> Grey {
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
  return Grey.of(width: width, height: height, side: featureSide) { x, y in
    let at = (y * width + x) * 4
    return (77 * Int(bytes[at]) + 150 * Int(bytes[at + 1]) + 29 * Int(bytes[at + 2])) >> 8
  }
}

let arguments = CommandLine.arguments
if arguments.count != 4 { fail("usage: links <movie> <detections.json> <links.json>") }

let detections = try JSONSerialization.jsonObject(
  with: Data(contentsOf: URL(fileURLWithPath: arguments[2])))
guard let times = (detections as? [String: Any])?["at"] as? [NSNumber] else {
  fail("The detections have no list of times under \"at\".")
}

let movie = AVURLAsset(url: URL(fileURLWithPath: arguments[1]))
let generator = AVAssetImageGenerator(asset: movie)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero

let memory = FrameMemory()
var frames: [[String: Any]] = []
for time in times {
  try autoreleasepool {
    let at = CMTime(seconds: time.doubleValue, preferredTimescale: 600)
    let image = try generator.copyCGImage(at: at, actualTime: nil)
    let started = DispatchTime.now().uptimeNanoseconds
    let copy = grey(of: image)
    let linked = memory.add(FeatureReader.read(copy), width: copy.width, height: copy.height)
    frames.append([
      "frame": linked.frame, "key": linked.isKey, "width": copy.width, "height": copy.height,
      "linked": Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6,
      "links": linked.links.map { link -> [String: Any] in
        ["frame": link.frame, "points": link.points.map(Double.init)]
      },
    ])
  }
}

try JSONSerialization.data(withJSONObject: ["frames": frames])
  .write(to: URL(fileURLWithPath: arguments[3]))
print("\(frames.count) frames linked")
