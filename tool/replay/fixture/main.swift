// Writes a small movie that pans over the drawn wall of test/fixtures/links, and the detections
// of two things on it, for the replay's check in ci.yml:
//
//   fixture <wall.pgm> <directory>

import AVFoundation
import Foundation

let arguments = CommandLine.arguments
let wall = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: arguments[1])))
let header = "P5\n270 360\n255\n".utf8.count
let into = URL(fileURLWithPath: arguments[2])
let url = into.appendingPathComponent("movie.mp4")
try? FileManager.default.removeItem(at: url)

let width = 208
let height = 304
let count = 12
let rate = 5

let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
let input = AVAssetWriterInput(
  mediaType: .video,
  outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
  ])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(
  assetWriterInput: input,
  sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
  ])
writer.add(input)
precondition(writer.startWriting())
writer.startSession(atSourceTime: .zero)

/// The camera's left edge on the wall in frame `i`: 5 pixels further each.
func left(_ i: Int) -> Int { 4 + 5 * i }

for i in 0..<count {
  while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.01) }
  var made: CVPixelBuffer?
  CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
  let buffer = made!
  CVPixelBufferLockBaseAddress(buffer, [])
  let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
  let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
  for y in 0..<height {
    for x in 0..<width {
      let grey = wall[header + (y + 20) * 270 + x + left(i)]
      let at = y * rowBytes + x * 4
      base[at] = grey
      base[at + 1] = grey
      base[at + 2] = grey
      base[at + 3] = 255
    }
  }
  CVPixelBufferUnlockBaseAddress(buffer, [])
  precondition(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: Int32(rate))))
}
input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
precondition(writer.status == .completed)

/// Two things at fixed places of the wall.
let things = [(x: 70.0, y: 70.0), (x: 140.0, y: 210.0)]
let detections: [String: Any] = [
  "fps": rate,
  "at": (0..<count).map { Double($0) / Double(rate) },
  "det": (0..<count).map { i in
    things.map { thing -> [Double] in
      let x = (thing.x - Double(left(i))) / Double(width)
      let y = thing.y / Double(height)
      return [x, y, x + 50.0 / Double(width), y + 60.0 / Double(height), 0.9, 0]
    }
  },
]
try JSONSerialization.data(withJSONObject: detections)
  .write(to: into.appendingPathComponent("detections.json"))
