// Draws the regions and reads the text that a plan of the replay names, from the frames of its movie
// and with the package's own code for both. ../README.md has the command.

import AVFoundation
import Foundation

/// What replay.dart planned. An area is left, top, width and height, from 0 to 1.
struct Plan: Decodable {
  struct Region: Decodable {
    let at: Double
    let area: [Double]
    let width: Int
    let height: Int
    let pad: Int
    let quality: Int
    let line: Int

    /// Left, top, right and bottom of each, in pixels of the answer.
    let outlines: [Int]

    /// Left, top, the size of a dot and the number of each.
    let plates: [Int]
  }

  struct View: Decodable {
    let at: Double
    let area: [Double]
  }

  struct Track: Decodable {
    let id: Int
    let views: [View]
  }

  let regions: [Region]
  let text: [Track]
}

extension PictureArea {
  init(_ area: [Double]) {
    self.init(left: area[0], top: area[1], right: area[0] + area[2], bottom: area[1] + area[3])
  }
}

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("\(message)\n".utf8))
  exit(1)
}

func fours(_ numbers: [Int]) -> [[Int]] {
  stride(from: 0, to: numbers.count, by: 4).map { Array(numbers[$0..<($0 + 4)]) }
}

/// What `work` answers, and how many ms it took.
func timed<Value>(_ work: () throws -> Value) rethrows -> (Value, String) {
  let started = DispatchTime.now().uptimeNanoseconds
  let value = try work()
  let took = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
  return (value, String(format: "%.1f ms", took))
}

let arguments = CommandLine.arguments
let squeeze = arguments.count == 5 ? Double(arguments[4]) : TextReading.squeeze
guard arguments.count == 4 || arguments.count == 5, let squeeze = squeeze else {
  fail("usage: pictures <movie> <plan.json> <directory> [squeeze]")
}

let plan = try JSONDecoder().decode(
  Plan.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[2])))
let directory = URL(fileURLWithPath: arguments[3])

let generator = AVAssetImageGenerator(
  asset: AVURLAsset(url: URL(fileURLWithPath: arguments[1])))
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero

func picture(at seconds: Double) throws -> CGImage {
  try generator.copyCGImage(
    at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
}

for (n, region) in plan.regions.enumerated() {
  try autoreleasepool {
    let image = try picture(at: region.at)
    let drawing = Drawing(
      width: region.width, height: region.height, pad: region.pad, line: region.line,
      outlines: fours(region.outlines).map {
        PixelRect(left: $0[0], top: $0[1], right: $0[2], bottom: $0[3])
      },
      plates: fours(region.plates).map { Plate(x: $0[0], y: $0[1], dot: $0[2], number: $0[3]) })
    let (jpeg, took) = try timed {
      try image.part(PictureArea(region.area)).drawn(drawing, quality: region.quality)
    }
    try jpeg.write(to: directory.appendingPathComponent("region_\(n).jpg"))
    print(
      "region \(n): \(region.width) x \(region.height + region.pad), \(jpeg.count) bytes, \(took)")
  }
}

for track in plan.text {
  var written = ""
  for (n, view) in track.views.enumerated() {
    try autoreleasepool {
      let part = try picture(at: view.at).part(PictureArea(view.area))
      let (lines, took) = try timed {
        try TextReading.lines(in: part, words: [], languages: [], squeeze: squeeze)
      }
      for line in lines {
        written += "\(n)\t\(String(format: "%.2f", line.confidence))\t\(line.text)\n"
      }
      print("track \(track.id), view \(n): \(lines.count) lines, \(took)")
    }
  }
  try Data(written.utf8).write(to: directory.appendingPathComponent("track_\(track.id).txt"))
}
