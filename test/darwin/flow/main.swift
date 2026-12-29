// Tests the points that are followed from one picture to the next and the turning beside them, on
// made pictures whose movement is known. ci.yml has the command; the argument `time` measures what a
// picture takes instead, which a build without -O says nothing about.

import CoreMedia
import CoreVideo
import Foundation

// MARK: - Made pictures

let width = 360
let height = 640

/// Smooth noise of several sizes, so that a place between two pixels has an exact value.
struct Texture {
  private let lattice: [Double]
  private static let side = 256
  private static let sizes = [(6.0, 0.35), (13.0, 0.35), (37.0, 0.3)]

  init(seed: UInt64) {
    var random = SeededRandom(seed: seed)
    lattice = (0..<Self.side * Self.side).map { _ in Double(random.next(1000)) / 1000 }
  }

  func grey(_ x: Double, _ y: Double) -> Double {
    var sum = 0.0
    for (size, weight) in Self.sizes { sum += weight * noise(x / size + 90, y / size + 90) }
    return min(max((sum - 0.5) * 420 + 125, 0), 255)
  }

  private func noise(_ x: Double, _ y: Double) -> Double {
    let left = x.rounded(.down)
    let top = y.rounded(.down)
    func eased(_ part: Double) -> Double { part * part * (3 - 2 * part) }
    func at(_ dx: Int, _ dy: Int) -> Double {
      lattice[
        ((Int(top) + dy) & (Self.side - 1)) * Self.side + ((Int(left) + dx) & (Self.side - 1))]
    }
    let across = eased(x - left)
    let down = eased(y - top)
    return (at(0, 0) * (1 - across) + at(1, 0) * across) * (1 - down)
      + (at(0, 1) * (1 - across) + at(1, 1) * across) * down
  }
}

/// Where the camera stands before the texture: a place of it is turned and grown around the middle of
/// the picture, then shifted.
struct Stand {
  var x = 0.0
  var y = 0.0
  var turn = 0.0
  var scale = 1.0

  func picture(_ place: (Double, Double)) -> (Double, Double) {
    let (fromX, fromY) = (place.0 - Double(width) / 2, place.1 - Double(height) / 2)
    return (
      scale * (cos(turn) * fromX - sin(turn) * fromY) + Double(width) / 2 + x,
      scale * (sin(turn) * fromX + cos(turn) * fromY) + Double(height) / 2 + y
    )
  }

  func texture(_ place: (Double, Double)) -> (Double, Double) {
    let fromX = (place.0 - Double(width) / 2 - x) / scale
    let fromY = (place.1 - Double(height) / 2 - y) / scale
    return (
      cos(turn) * fromX + sin(turn) * fromY + Double(width) / 2,
      -sin(turn) * fromX + cos(turn) * fromY + Double(height) / 2
    )
  }
}

let wall = Texture(seed: 7)
let other = Texture(seed: 99)

func seen(_ stand: Stand, of texture: Texture = wall) -> [UInt8] {
  (0..<width * height).map { at in
    let place = stand.texture((Double(at % width) + 0.5, Double(at / width) + 0.5))
    return UInt8(texture.grey(place.0, place.1).rounded())
  }
}

/// `picture` with a rectangle (left, top, right, bottom) laid over it.
func covered(_ picture: [UInt8], _ area: (Int, Int, Int, Int), by cover: (Int) -> UInt8) -> [UInt8]
{
  var picture = picture
  for y in area.1..<area.3 {
    for x in area.0..<area.2 { picture[y * width + x] = cover(y * width + x) }
  }
  return picture
}

extension FlowTracker {
  func follow(_ picture: [UInt8]) -> FlowFound {
    picture.withUnsafeBufferPointer {
      follow($0.baseAddress!, rowBytes: width, width: width, height: height)
    }
  }
}

extension FlowFound {
  /// In pixels of the made picture, by number.
  var places: [Int32: (Double, Double)] {
    Dictionary(
      uniqueKeysWithValues: numbers.enumerated().map { at, number in
        (
          number,
          (Double(points[2 * at]) * Double(width), Double(points[2 * at + 1]) * Double(height))
        )
      })
  }
}

// MARK: - Following

/// How far the points that went on lie from where the camera's stand puts them, from the smallest.
func errors(_ before: FlowFound, _ from: Stand, _ now: FlowFound, _ to: Stand) -> [Double] {
  let old = before.places
  return now.places.compactMap { number, place in
    guard let was = old[number] else { return nil }
    let expected = to.picture(from.texture(was))
    return hypot(place.0 - expected.0, place.1 - expected.1)
  }.sorted()
}

/// Follows a walk whose step is the same from each picture to the next.
func walk(_ name: String, pictures: Int, _ stand: (Double) -> Stand) {
  let tracker = FlowTracker()
  var before = tracker.follow(seen(stand(0)))
  var all: [Double] = []
  var kept = 1.0
  var born = Set(before.numbers)
  var newest = before.numbers.max() ?? 0
  var isRising = true
  for step in 1..<pictures {
    let now = tracker.follow(seen(stand(Double(step))))
    let found = errors(before, stand(Double(step - 1)), now, stand(Double(step)))
    all += found
    kept = min(kept, Double(found.count) / Double(before.numbers.count))
    let fresh = Set(now.numbers).subtracting(before.numbers)
    isRising = isRising && fresh.isDisjoint(with: born) && (fresh.min() ?? .max) > newest
    born.formUnion(fresh)
    newest = max(newest, fresh.max() ?? newest)
    before = now
  }
  all.sort()
  guard !all.isEmpty else {
    check(false, "\(name): points are followed")
    return
  }
  let median = all[all.count / 2]
  let late = all[all.count * 95 / 100]
  print(
    String(
      format:
        "     %@: median %.3f px, 95%% under %.3f, worst %.2f, at least %.0f%% go on, %d points",
      name, median, late, all[all.count - 1], kept * 100, before.numbers.count))
  check(median < 0.3 && late < 1, "\(name): the points are where the picture went")
  check(kept > 0.6 && before.numbers.count > 200, "\(name): most of them go on")
  check(isRising, "\(name): no number comes twice, and they rise")
}

func testFollowing() {
  walk("still", pictures: 4) { _ in Stand() }
  walk("a slow sweep", pictures: 8) { Stand(x: 3.3 * $0, y: -2.7 * $0) }
  walk("a fast sweep", pictures: 8) { Stand(x: 25 * $0) }
  walk("a fast sweep across", pictures: 8) { Stand(x: -17.7 * $0, y: 17.7 * $0) }
  walk("a turn", pictures: 8) { Stand(turn: 0.03 * $0) }
  walk("coming nearer", pictures: 8) { Stand(scale: pow(1.03, $0)) }
  walk("going away", pictures: 8) { Stand(scale: pow(0.97, $0)) }
  walk("all at once", pictures: 8) {
    Stand(x: 9 * $0, y: 6 * $0, turn: -0.02 * $0, scale: pow(1.015, $0))
  }
}

func testCorners() {
  let found = FlowTracker().follow(seen(Stand()))
  var held: [Int: Int] = [:]
  for (x, y) in found.places.values { held[Int(y) / 30 * 100 + Int(x) / 30, default: 0] += 1 }
  check(
    held.values.max() == 2 && held.count > 200, "a cell holds two corners at most", "\(held.count)")
  let places = Array(found.places.values)
  var nearest = Double.infinity
  for (at, one) in places.enumerated() {
    for two in places[(at + 1)...] { nearest = min(nearest, hypot(one.0 - two.0, one.1 - two.1)) }
  }
  check(nearest > 7.99, "two never lie together", "\(nearest)")
  check(
    FlowTracker().follow([UInt8](repeating: 90, count: width * height)).numbers.isEmpty,
    "one flat colour has none")
}

func testLosses() {
  let area = (90, 150, 270, 390)
  func isUnder(_ place: (Double, Double)) -> Bool {
    // The points whose whole window is under the cover.
    place.0 > 98 && place.0 < 262 && place.1 > 158 && place.1 < 382
  }
  let strange = seen(Stand(), of: other)
  let covers: [(String, (Int) -> UInt8)] = [
    ("a flat cover", { _ in 125 }), ("a dark cover", { _ in 8 }),
    ("another thing", { strange[$0] }),
  ]
  for (name, cover) in covers {
    let tracker = FlowTracker()
    let before = tracker.follow(seen(Stand()))
    let now = tracker.follow(covered(seen(Stand(x: 2)), area, by: cover))
    let old = before.places
    let under = old.filter { isUnder($0.value) }
    let left = under.filter { now.places[$0.key] != nil }.count
    // Out of reach of the patch in the smallest size, which is 60 pixels of the full one to a side.
    let beside = old.filter { $0.value.0 < 30 || $0.value.0 > 330 }
    let stayed = beside.filter { now.places[$0.key] != nil }.count
    // A few of another thing look alike by chance.
    check(
      under.count > 50 && left * 20 <= under.count, "\(name) takes its points",
      "\(left) of \(under.count)")
    check(
      beside.count > 20 && stayed * 10 > beside.count * 9, "\(name) leaves the others",
      "\(stayed) of \(beside.count)")
  }

  let tracker = FlowTracker()
  let before = tracker.follow(seen(Stand()))
  let now = tracker.follow(strange)
  let went = Set(now.numbers).intersection(before.numbers).count
  check(went * 50 <= before.numbers.count, "nothing goes on into another picture", "\(went)")

  let leaving = FlowTracker()
  let first = leaving.follow(seen(Stand())).places
  let second = leaving.follow(seen(Stand(x: 25))).places
  check(
    first.filter { $0.value.0 > 336 }.allSatisfy { second[$0.key] == nil }
      && second.values.allSatisfy { $0.0 > 0 && $0.0 < 360 && $0.1 > 0 && $0.1 < 640 },
    "a point that leaves the picture is gone")
}

func testStartingAnew() {
  let tracker = FlowTracker()
  let first = tracker.follow(seen(Stand()))
  // The picture between these two was dropped.
  let later = tracker.follow(seen(Stand(x: 12, y: 8)))
  let found = errors(first, Stand(), later, Stand(x: 12, y: 8))
  check(
    found.count > first.numbers.count * 7 / 10 && found[found.count / 2] < 0.3,
    "the points go on over a dropped picture")

  tracker.restart()
  let anew = tracker.follow(seen(Stand(x: 12, y: 8)))
  check(
    anew.numbers.count > 200 && anew.numbers.min()! > later.numbers.max()!,
    "after a restart all of them are new")

  let turned = [UInt8](seen(Stand()).reversed())
  let across = turned.withUnsafeBufferPointer {
    tracker.follow($0.baseAddress!, rowBytes: height, width: height, height: width)
  }
  check(
    across.numbers.count > 100 && across.numbers.min()! > anew.numbers.max()!,
    "and in a picture of another size")
  check(
    FlowTracker().follow(seen(Stand())).numbers.min()! > across.numbers.max()!,
    "a second tracker goes on with the numbers")
}

// MARK: - The sensor

func testAxes() {
  // The device's right, up and out of the screen are turned about one by one. Told is about which axis
  // of the picture that is, by hand, for the picture's top at the device's top, right, bottom and left.
  let back: [[[Double]]] = [
    [[1, 0, 0], [0, -1, 0], [0, 0, -1]],
    [[0, -1, 0], [-1, 0, 0], [0, 0, -1]],
    [[-1, 0, 0], [0, 1, 0], [0, 0, -1]],
    [[0, 1, 0], [1, 0, 0], [0, 0, -1]],
  ]
  let front: [[[Double]]] = [
    [[-1, 0, 0], [0, -1, 0], [0, 0, 1]],
    [[0, -1, 0], [1, 0, 0], [0, 0, 1]],
    [[1, 0, 0], [0, 1, 0], [0, 0, 1]],
    [[0, 1, 0], [-1, 0, 0], [0, 0, 1]],
  ]
  for (isFront, all) in [(false, back), (true, front)] {
    for turns in 0..<4 {
      let found = [(1.0, 0.0, 0.0), (0, 1, 0), (0, 0, 1)].map {
        pictureTurning(x: $0.0, y: $0.1, z: $0.2, quarterTurns: turns, isFront: isFront)
      }
      check(
        found == all[turns],
        "the axes of the \(isFront ? "front" : "back") camera, \(turns) quarter turns",
        "\(found)")
    }
  }
  let fast = pictureTurning(x: 3, y: -4, z: 12, quarterTurns: 0, isFront: false)
  check(
    zip(fast, [3, 4, -12]).allSatisfy { abs($0 - $1) < 1e-9 }, "the rate stays in rad/s", "\(fast)")
  check(
    pictureTurning(x: 0, y: 0, z: 0, quarterTurns: 1, isFront: true) == [0, 0, 0],
    "a device that lies still turns about nothing")
}

func testTurnLog() {
  let log = TurnLog()
  for at in 1...5 { log.add(Turning(at: Double(at), x: 0, y: 0, z: 0)) }
  check(log.after(nil).map(\.at) == [1, 2, 3, 4, 5], "a first report gets every sample")
  check(
    log.after(3).map(\.at) == [4, 5] && log.after(5).isEmpty, "a later one those since the last")
  log.clear()
  check(log.after(nil).isEmpty, "a sensor that starts again has none")
  for at in 0..<5000 { log.add(Turning(at: Double(at), x: 0, y: 0, z: 0)) }
  check(
    log.after(nil).count == TurnLog.most && log.after(nil).last?.at == 4999,
    "without a reader the oldest go")
}

func testClocks() {
  let host = CMClockGetHostTimeClock()
  check(
    abs(CMClockGetTime(host).seconds - ProcessInfo.processInfo.systemUptime) < 0.05,
    "the host's clock counts from the boot as the sensor does")
  check(
    Senses.time(100, on: nil) == 100 && abs(Senses.time(100, on: host) - 100) < 1e-6,
    "a camera on the host's clock has the sensor's times")

  // A clock of its own, as a microphone brings one: at 100 s after the boot it shows 5.
  var timebase: CMTimebase?
  CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: host, timebaseOut: &timebase)
  CMTimebaseSetRateAndAnchorTime(
    timebase!, rate: 1, anchorTime: CMTime(seconds: 5, preferredTimescale: 1_000_000_000),
    immediateSourceTime: CMTime(seconds: 100, preferredTimescale: 1_000_000_000))
  let own = Senses.time(101.25, on: timebase!)
  check(abs(own - 6.25) < 1e-6, "another clock gets them moved onto it", "\(own)")
}

func testFocal() {
  // 90 degrees across: half the width is as long as the way to the picture.
  let focal = pictureFocal(angle: 90, width: 1080, height: 1920)
  check(
    abs(focal[0] - 0.5) < 1e-9 && abs(focal[1] - 0.28125) < 1e-9, "the focal length in both sides",
    "\(focal)")
}

// MARK: - From the camera's frame

/// A frame as the camera delivers it, three times as large as the made picture. The wall is drawn in
/// blocks of 3 pixels, which the grey copy makes one again.
func cameraFrame(_ picture: [UInt8]) -> CVPixelBuffer {
  var made: CVPixelBuffer?
  let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
  CVPixelBufferCreate(
    nil, 3 * width, 3 * height, kCVPixelFormatType_32BGRA, attributes, &made)
  let buffer = made!
  CVPixelBufferLockBaseAddress(buffer, [])
  defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
  let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
  let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
  for y in 0..<3 * height {
    for x in 0..<3 * width {
      let grey = picture[y / 3 * width + x / 3]
      for part in 0..<3 { bytes[y * rowBytes + 4 * x + part] = grey }
      bytes[y * rowBytes + 4 * x + 3] = 255
    }
  }
  return buffer
}

func flow(_ finding: Finding?) -> FlowFound? {
  if case .flow(let found) = finding { return found }
  return nil
}

func testAnalyser() throws {
  let analyser = FlowAnalyser()
  let first = flow(try analyser.analyse(.frame(cameraFrame(seen(Stand())))))!
  let second = flow(try analyser.analyse(.frame(cameraFrame(seen(Stand(x: 7, y: -4))))))!
  let found = errors(first, Stand(), second, Stand(x: 7, y: -4))
  check(
    found.count > 200 && found[found.count / 2] < 0.3 && found[found.count * 95 / 100] < 1,
    "a frame of the camera is followed", "\(found.count)")

  let still = CGContext(
    data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!.makeImage()!
  check((try? analyser.analyse(.photo(still))) == nil, "a photo has no points to follow")
}

func testDetector() {
  let done = DispatchSemaphore(value: 0)
  var last: FlowFound?
  let detector = RunningDetector(
    DetectorSettings(["key": "flow", "kind": "flow", "every": 33]),
    factory: AnalyserFactory(models: ModelStore(directory: FileManager.default.temporaryDirectory))
    {
      _ in nil
    },
    onFinding: { _, finding, _ in
      last = flow(finding)
      done.signal()
    },
    onIssue: { _, reason in check(reason == nil, "the detector runs") })
  let buffer = cameraFrame(seen(Stand()))
  var time = 0.0
  func offer(turned angle: Int) -> FlowFound? {
    for _ in 0..<100 {
      time += 1
      detector.offer(buffer, at: time, angle: angle)
      if done.wait(timeout: .now() + 0.2) == .success { return last }
    }
    return nil
  }
  let first = offer(turned: 0)
  let second = offer(turned: 0)
  let third = offer(turned: 180)
  check(
    first.map { !$0.numbers.isEmpty } == true && first?.numbers == second?.numbers,
    "a camera that does not turn keeps its points")
  check(
    (third?.numbers.min() ?? 0) > (second?.numbers.max() ?? .max),
    "one that turned half round, to the same size, starts anew")
}

// MARK: - The time of a picture

func measure() throws {
  let stands = (0..<20).map { Stand(x: 6 * Double($0), y: -4 * Double($0)) }
  let frames = stands.map { cameraFrame(seen($0)) }
  // There and back again, so that the film has no cut.
  let order = Array(0..<20) + (1..<19).reversed()
  let analyser = FlowAnalyser()
  var took: [Double] = []
  var points = 0
  for at in 0..<220 {
    let start = DispatchTime.now().uptimeNanoseconds
    let found = flow(try analyser.analyse(.frame(frames[order[at % order.count]])))!
    // The first ones wake the processor.
    if at >= 20 { took.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
    points = found.numbers.count
  }
  took.sort()
  print(
    String(
      format: "a picture of 1080 by 1920 with %d points: median %.2f ms, 95%% under %.2f, of %d",
      points, took[took.count / 2], took[took.count * 95 / 100], took.count))
}

if CommandLine.arguments.dropFirst().first == "time" {
  try measure()
  exit(0)
}

testFollowing()
testCorners()
testLosses()
testStartingAnew()
testAxes()
testTurnLog()
testClocks()
testFocal()
try testAnalyser()
testDetector()
endOfChecks()
