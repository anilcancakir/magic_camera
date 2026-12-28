// Tests corners and links on the same pictures and numbers as LinksTest.kt. ci.yml has the
// command; the argument is the directory of the fixtures.

import Foundation

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("links")

func picture(_ name: String) -> Grey {
  let bytes = [UInt8](try! Data(contentsOf: fixtures.appendingPathComponent("\(name).pgm")))
  let header = "P5\n270 360\n255\n".utf8.count
  return Grey(width: 270, height: 360, pixels: (0..<270 * 360).map { Int(bytes[header + $0]) })
}

/// The share of the links whose end lies within `reach` pixels of where `truth` puts it.
func right(_ points: [Float], _ reach: Double, _ truth: (Double, Double) -> (Double, Double)) -> Double {
  var right = 0
  for i in stride(from: 0, to: points.count, by: 4) {
    let (x, y) = truth(Double(points[i]) * 270, Double(points[i + 1]) * 360)
    if hypot(x - Double(points[i + 2]) * 270, y - Double(points[i + 3]) * 360) <= reach { right += 1 }
  }
  return points.isEmpty ? 0 : Double(right) / Double(points.count / 4)
}

/// As tool/make_link_fixtures.py moves the wall.
func turned(_ x: Double, _ y: Double) -> (Double, Double) {
  let angle = 7 * Double.pi / 180
  let dx = x - 135
  let dy = y - 180
  return (
    135 + 30 + 1.08 * (dx * cos(angle) - dy * sin(angle)),
    180 - 18 + 1.08 * (dx * sin(angle) + dy * cos(angle)))
}

var random = SeededRandom(seed: 1)
let drawn = (0..<5).map { _ in random.next(1000) }
check(drawn == [774, 153, 196, 870, 34], "the seeded numbers", "\(drawn)")
check(
  FeatureReader.pattern.count == 1024 && FeatureReader.pattern.reduce(0, +) == -48,
  "the sampling pattern", "\(FeatureReader.pattern.count) \(FeatureReader.pattern.reduce(0, +))")

let started = Date()
let wall = FeatureReader.read(picture("wall"))
let moved = FeatureReader.read(picture("moved"))
check(wall.count == 1200 && moved.count == 1200, "corners", "\(wall.count) \(moved.count)")

let link = Linking.link(wall, moved, width: 270, height: 360)
print("     \(link.count / 4) points, \(right(link, 3, turned)) right, \(Date().timeIntervalSince(started)) s")
check(link.count / 4 == 200, "a moved picture links", "\(link.count / 4)")
check(right(link, 3, turned) > 0.95, "to the right places", "\(right(link, 3, turned))")

let layers = FeatureReader.read(picture("layers"))
let layersMoved = FeatureReader.read(picture("layers_moved"))
let both = Linking.link(layers, layersMoved, width: 270, height: 360)
let two = right(both, 3) { x, y in (y >= 180 ? x - 34 : x - 9, y) }
check(both.count / 4 == 200 && two > 0.95, "two surfaces", "\(both.count / 4) \(two)")

let other = Linking.link(wall, FeatureReader.read(picture("other")), width: 270, height: 360)
check(other.count / 4 < 10, "another scene does not link", "\(other.count / 4)")

// The memory: the last three frames, the key frames and the pinned one.
let memory = FrameMemory()
let others = FeatureReader.read(picture("other"))
let first = memory.add(wall, width: 270, height: 360)
check(first.isKey && first.links.isEmpty, "the first frame is a key frame without links")
let second = memory.add(moved, width: 270, height: 360)
check(
  second.frame > first.frame && !second.isKey && second.links.map { $0.frame } == [first.frame],
  "the second links to the first")
for _ in 0..<6 { _ = memory.add(others, width: 270, height: 360) }
let back = memory.add(moved, width: 270, height: 360)
check(
  back.links.map { $0.frame } == [first.frame], "a key frame is found again",
  "\(back.links.map { $0.frame })")
memory.pin([back.frame])
for _ in 0..<6 { _ = memory.add(others, width: 270, height: 360) }
let pinned = memory.add(wall, width: 270, height: 360)
check(
  pinned.links.contains { $0.frame == back.frame }, "a pinned frame stays",
  "\(pinned.links.map { $0.frame })")
let dropped = (0..<200).compactMap { _ in memory.add(others, width: 270, height: 360).dropped }
check(memory.keyCount == 60, "no more than 60 key frames", "\(memory.keyCount)")
// 216 frames made 72 key frames, and each that went was said once.
check(Set(dropped).count == 12, "a dropped key frame is said", "\(dropped.count)")

// A small mark has few of the points, so none is left out to it.
let marked = FrameMemory()
let mark = marked.add(wall, width: 270, height: 360)
marked.pin([mark.frame])
let all = marked.add(moved, width: 270, height: 360).links[0].points.count / 4
check(all > 200, "a link to a pinned frame carries every point", "\(all)")

endOfChecks()
