// Tests the detectors and the JPEG on pictures, without a camera. ci.yml has the
// command; the argument is the directory of the fixtures.

import CoreImage
import CoreText
import Foundation
import ImageIO

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
let cache = FileManager.default.temporaryDirectory
  .appendingPathComponent("magic_camera-\(UUID().uuidString)")
let factory = AnalyserFactory(
  models: ModelStore(directory: cache),
  locate: { fixtures.appendingPathComponent($0) })

func settings(_ kind: String, _ more: [String: Any] = [:]) -> DetectorSettings {
  DetectorSettings(["key": kind, "kind": kind, "every": 0].merging(more) { $1 })
}

func labels(_ finding: Finding) -> [String: Double] {
  guard case .labels(let labels) = finding else { return [:] }
  return Dictionary(
    uniqueKeysWithValues: labels.map { ($0["label"] as! String, $0["confidence"] as! Double) })
}

func stored(_ name: String) throws -> Picture {
  Picture.stored(try Data(contentsOf: fixtures.appendingPathComponent(name)))!
}

// MARK: - Codes

func codes(_ kind: String, _ message: String, formats: [String]?) throws -> [[String: Any]] {
  let filter = CIFilter(name: kind)!
  filter.setValue(Data(message.utf8), forKey: "inputMessage")
  let code = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 4, y: 4))
  // Its lower left corner is 100 pixels from the left and 500 from the bottom.
  let picture = code.transformed(by: CGAffineTransform(translationX: 100, y: 500))
    .composited(
      over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 900, height: 900)))
  let analyser = try factory.analyser(
    for: settings("codes", formats.map { ["formats": $0] } ?? [:]))
  guard
    case .codes(let codes) = try analyser.analyse(
      .frame(frame(picture, width: 900, height: 900)))
  else { return [] }
  return codes
}

let found = try codes("CIQRCodeGenerator", "https://example.com/1", formats: ["qr"])
check(
  found.first?["value"] as? String == "https://example.com/1"
    && found.first?["format"] as? String == "qr",
  "a QR code in a frame is read", "\(found)")

let bounds = found.first?["bounds"] as? [String: Double] ?? [:]
let corners = found.first?["corners"] as? [Double] ?? []
check(
  (0.1...0.14).contains(bounds["left"] ?? 1) && (bounds["top"] ?? 1) < 0.35
    && corners.count == 8 && corners[1] < corners[7],
  "its place is counted from the top left", "\(bounds) \(corners)")
check(
  try codes("CIQRCodeGenerator", "https://example.com/1", formats: ["ean13"]).isEmpty,
  "a format that was not asked for is not read")
check(
  try codes("CICode128BarcodeGenerator", "MAGIC-128", formats: nil).first?["format"] as? String
    == "code128",
  "without formats every one is read")

// MARK: - Labels

let food = try factory.analyser(for: settings("labels"))
for name in ["foodbig_113589.jpg", "foodbig_116208.jpg"] {
  let confidence = labels(try food.analyse(stored(name)))["food"] ?? 0
  check(confidence >= 0.2, "\(name) shows food", "\(confidence)")
}
let other = labels(try food.analyse(stored("other_7386.jpg")))
check((other["food"] ?? 0) < 0.2, "other_7386.jpg shows none", "\(other)")
check(other.values.allSatisfy { $0 >= 0.05 }, "labels under 0.05 are left out")

// MARK: - The app's own model

let red = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 300))
let own = settings("model", ["asset": "red_or_blue.mlmodel"])
for attempt in ["compiled", "from the cache"] {
  let model = try factory.analyser(for: own)
  let result = labels(try model.analyse(.frame(frame(red, width: 300, height: 300))))
  check((result["red"] ?? 0) > 0.5, "the app's own model, \(attempt)", "\(result)")
}

// A test of its own store: the checks below count what is in the shared one.
let numbered = try AnalyserFactory(
  models: ModelStore(directory: cache.appendingPathExtension("numbered")),
  locate: { fixtures.appendingPathComponent($0) }
).analyser(for: settings("model", ["asset": "red_green_blue.mlmodel"]))
if case .labels(let numbers) = try numbered.analyse(.frame(frame(red, width: 300, height: 300))) {
  check(
    numbers.count == 1 && numbers[0]["label"] as? String == "" && numbers[0]["index"] as? Int == 0,
    "a model without class names answers with places only", "\(numbers)")
} else {
  check(false, "a model without class names answers with labels")
}
try FileManager.default.removeItem(at: cache.appendingPathExtension("numbered"))

let compiled = try FileManager.default.contentsOfDirectory(
  at: cache, includingPropertiesForKeys: nil)
check(compiled.count == 1, "it is compiled once", "\(compiled)")
try FileManager.default.removeItem(at: compiled[0].appendingPathComponent("coremldata.bin"))
check((try? factory.analyser(for: own)) != nil, "a broken compilation is made again")
check(
  (try? factory.analyser(for: settings("model", ["asset": "other_7386.jpg"]))) == nil,
  "a file that is no model is refused")

// MARK: - The app's own detection model

/// A frame of `width` by `height` with red over the given shares of it, on white.
func redArea(_ width: Int, _ height: Int, _ area: CGRect) -> CVPixelBuffer {
  let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
  // Core Image counts from the bottom left.
  let red = CIImage(color: .red).cropped(
    to: CGRect(
      x: area.minX * Double(width), y: (1 - area.maxY) * Double(height),
      width: area.width * Double(width), height: area.height * Double(height)))
  return frame(red.composited(over: white), width: width, height: height)
}

func objects(_ finding: Finding) -> ObjectsFound? {
  guard case .objects(let found) = finding else { return nil }
  return found
}

/// Within what one pixel of the model's input can tell.
func lies(_ found: ObjectsFound?, at area: CGRect) -> Bool {
  guard let found = found, found.boxes.count == 4 else { return false }
  let expected = [area.minX, area.minY, area.width, area.height]
  return zip(found.boxes, expected).allSatisfy { abs(Double($0) - Double($1)) < 0.03 }
    && found.scores == [1] && found.indices == [1]
}

let area = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.25)
let models = ModelStore(directory: cache.appendingPathExtension("objects"))
let detection = AnalyserFactory(
  models: models,
  locate: { fixtures.appendingPathComponent("objects").appendingPathComponent($0) })
for file in ["red_area.mlmodel", "red_area.mlpackage.tar"] {
  let model = try detection.analyser(for: settings("objects", ["asset": file]))
  for (width, height) in [(640, 360), (360, 640)] {
    let found = objects(try model.analyse(.frame(redArea(width, height, area))))
    check(
      lies(found, at: area), "\(file) finds the red in a \(width)x\(height) frame",
      "\(found.map { "\($0.boxes) \($0.scores) \($0.indices)" } ?? "nothing")")
    check(
      (found?.took ?? -1) >= 0 && ["neural", "graphics", "processor"].contains(found?.unit ?? ""),
      "it says how long it ran and on what")
  }
  let none = objects(try model.analyse(.frame(redArea(640, 360, .zero))))
  check(none?.scores.isEmpty == true, "\(file) finds nothing without red")
}

let redArea1 = fixtures.appendingPathComponent("objects/red_area.mlmodel")
let redArea2 = fixtures.appendingPathComponent("objects/red_area.mlpackage.tar")
var loads = 0
func loadRed() throws -> ObjectAnalyser.Loaded {
  loads += 1
  return try ObjectAnalyser.Loaded { try models.model(at: redArea1, units: $0) }
}
let ready = ReadyObjects()
try ready.prepare(redArea1, loadRed)
try ready.prepare(redArea1, loadRed)
check(loads == 1, "a model held already is not loaded again", "\(loads)")
check(try ready.take(redArea2) == nil, "a camera with another model gets none")
let taken = try ready.take(redArea1)
check(
  try taken != nil && ready.take(redArea1) == nil, "one camera takes the model, the next gets none")
if let taken = taken {
  let found = objects(
    try ObjectAnalyser(taken).analyse(.frame(redArea(640, 360, area))))
  check(lies(found, at: area), "a model loaded ahead finds the red")
}
try ready.prepare(redArea1, loadRed)
ready.drop()
check(try ready.take(redArea1) == nil, "a dropped model is gone")

/// Runs on a thread of its own; `wait` answers whether it ended within `seconds`.
final class Aside<Answer> {
  private let group = DispatchGroup()
  private(set) var answer: Result<Answer, Error>?

  init(_ work: @escaping () throws -> Answer) {
    DispatchQueue.global().async(group: group) { self.answer = Result { try work() } }
  }

  func wait(_ seconds: Double = 20) -> Bool { group.wait(timeout: .now() + seconds) == .success }
}

let begun = DispatchSemaphore(value: 0)
let released = DispatchSemaphore(value: 0)
let slow = Aside {
  try ready.prepare(redArea1) {
    begun.signal()
    released.wait()
    return try loadRed()
  }
}
begun.wait()
let dropping = Aside { ready.drop() }
check(dropping.wait(), "dropping does not wait for a model that loads")
let elsewhere = Aside { try ready.take(redArea2) }
check(elsewhere.wait(), "a camera with another model does not wait for it either")
let closed = Aside { try ready.take(redArea1, isWanted: { false }) }
check(!closed.wait(0.2), "a camera with that model waits")
released.signal()
check(slow.wait() && closed.wait(), "it goes on once the model has loaded")
var isRefused = false
if case .failure(let error)? = closed.answer { isRefused = error is ReadyObjects.NotWanted }
check(isRefused, "a camera that closed meanwhile is told so")
check(try ready.take(redArea1) != nil, "and leaves the model to the next one")

let redThings = settings("objects", ["asset": "red_area.mlmodel"])
try detection.prepare(redThings)
let lent = objects(try detection.finding(of: redThings, in: .frame(redArea(640, 360, area))))
check(lies(lent, at: area), "a stored picture is read with the model that was prepared")
check(try detection.ready.take(redArea1) != nil, "and the camera still gets it")
let unprepared = objects(try detection.finding(of: redThings, in: .frame(redArea(640, 360, area))))
check(lies(unprepared, at: area), "without a prepared one it loads its own")
check(try detection.ready.take(redArea1) == nil, "which nobody holds afterwards")
for wrong in ["../red_or_blue.mlmodel", "red_area.tflite", "../other_7386.jpg"] {
  check(
    (try? detection.analyser(for: settings("objects", ["asset": wrong]))) == nil,
    "\(wrong) is no detection model")
}

let rows: [[Float]] = [
  [0, 0, 10, 10, 0.2, 1], [50, 50, 60, 60, 0.9, 2], [20, 20, 30, 30, 0.04, 3],
  [40, 40, 40, 50, 0.8, 4],
]
let square = Letterbox(width: 100, height: 100, inputWidth: 100, inputHeight: 100)
let decoded2 = decodeDetections(count: rows.count, letterbox: square) { rows[$0][$1] }
check(
  decoded2.map { $0.index } == [2, 1],
  "rows under the floor and empty boxes are left out, the surest first", "\(decoded2)")
let classes: [Float] = [.nan, .infinity, 1e20, 2]
check(
  decodeDetections(count: classes.count, letterbox: square) { row, column in
    column == 5 ? classes[row] : [0, 0, 10, 10, 0.9][column]
  }.map { $0.index } == [2],
  "a row whose class is no number is left out")
let wideInput = Letterbox(width: 1920, height: 1080, inputWidth: 640, inputHeight: 640)
check(
  wideInput.content == CGRect(x: 0, y: 140, width: 640, height: 360)
    && wideInput.box(160, 230, 320, 500) == CGRect(x: 0.25, y: 0.25, width: 0.25, height: 0.75),
  "a wide picture has grey above and below")
let tallInput = Letterbox(width: 1080, height: 1920, inputWidth: 640, inputHeight: 640)
check(
  tallInput.content == CGRect(x: 140, y: 0, width: 360, height: 640)
    && tallInput.box(140, 320, 320, 480) == CGRect(x: 0, y: 0.5, width: 0.5, height: 0.25),
  "a tall picture has grey at its sides")
func boxed(_ height: Double, _ score: Float) -> Found {
  Found(box: CGRect(x: 0, y: 0, width: 0.5, height: height), score: score, index: 0)
}
check(
  withoutOverlaps([boxed(0.3, 0.7), boxed(0.45, 0.8), boxed(0.5, 0.9)])
    == [boxed(0.5, 0.9), boxed(0.3, 0.7)],
  "only a box that covers a better one by more than 0.7 goes")

struct Broken: Error {}
var broken2: Set<String> = []
let fallback = try Fallback(["a", "b", "c"]) { unit -> String in
  if unit == "a" { throw Broken() }
  return unit
}
func runs() -> String? {
  try? fallback.run { model in
    if broken2.contains(model) { throw Broken() }
    return model
  }
}
let first = runs()
broken2 = ["b"]
let second = runs()
broken2 = ["b", "c"]
check(
  first == "b" && second == "c" && runs() == nil,
  "the first unit that runs is taken, and left once")
let alone = try Fallback(["a"]) { $0 }
let failed: String? = try? alone.run { _ in throw Broken() }
check(
  failed == nil && (try? alone.run { $0 }) == "a", "a failed run on the last unit keeps the model")

// MARK: - An archive

func archive(_ name: String, type: Character = "0") -> Data {
  var header = [UInt8](repeating: 0, count: 512)
  func put(_ text: String, _ at: Int) {
    for (i, byte) in text.utf8.enumerated() { header[at + i] = byte }
  }
  put(name, 0)
  put("00000000001", 124)
  put(String(type), 156)
  put("ustar", 257)
  var content = [UInt8](repeating: 0, count: 512)
  content[0] = 65
  return Data(header + content + [UInt8](repeating: 0, count: 1024))
}

let into = cache.appendingPathExtension("tar").appendingPathComponent("inside")
try Tar.unpack(archive("folder/./file"), into: into)
check(
  (try? Data(contentsOf: into.appendingPathComponent("folder/file"))) == Data([65]),
  "a file of an archive is unpacked")
for name in ["../outside", "folder/../../outside", "/outside"] {
  check((try? Tar.unpack(archive(name), into: into)) == nil, "\(name) is refused")
}
check((try? Tar.unpack(archive("link", type: "2"), into: into)) == nil, "a link is refused")
check((try? Tar.unpack(Data([UInt8](repeating: 1, count: 1024)), into: into)) == nil, "so is no archive")
try FileManager.default.removeItem(at: cache.appendingPathExtension("tar"))

// MARK: - A detector of a session

let issues = DispatchSemaphore(value: 0)
var issue: String?
let broken = RunningDetector(
  settings("model", ["asset": "none.mlmodel"]), factory: factory,
  onFinding: { _, _, _ in },
  onIssue: {
    issue = $1
    issues.signal()
  })
_ = issues.wait(timeout: .now() + 10)
check(issue == "modelFailed", "a model that does not load says so", "\(broken.settings.key)")

let findings = DispatchSemaphore(value: 0)
let sampler = RunningDetector(
  settings("frames", ["maxSide": 100, "quality": 50]), factory: factory,
  onFinding: { _, finding, _ in
    if case .frame(let picture) = finding, picture.width == 100, picture.height == 50 {
      findings.signal()
    }
  },
  onIssue: { _, _ in })
let wide = frame(redAndBlue(width: 400, height: 200), width: 400, height: 200)
var isSampled = false
for time in 0..<100 where !isSampled {
  sampler.offer(wide, at: Double(time))
  isSampled = findings.wait(timeout: .now() + 0.1) == .success
}
check(isSampled, "a frame comes out as a small JPEG")

// MARK: - The one raw frame of a detector that follows

let small = frame(redAndBlue(width: 40, height: 20), width: 40, height: 20)
let raw = RawFrame()
let hasClaimed = raw.claim()
check(hasClaimed && !raw.claim(), "only one can have the raw frame")
let rawCopy = try raw.copy(small)
check(
  rawCopy !== small && CVPixelBufferGetWidth(rawCopy) == 40
    && CVPixelBufferGetHeight(rawCopy) == 20,
  "it is a copy, so the camera has its own back")
raw.hold(for: 7, frame: 3)
check(
  !raw.claim() && raw.take(for: 7, frame: 2) == nil && raw.take(for: 6, frame: 3) == nil,
  "it waits for the answer to its own frame")
check(
  raw.take(for: 7, frame: 3) === rawCopy && !raw.claim(),
  "which gets it, and has it until its release")
raw.release()
let isFreeAgain = raw.claim()
check(isFreeAgain, "then it is free for the next frame")
raw.hold(for: 7, frame: 4)
raw.clear()
check(raw.take(for: 7, frame: 4) == nil && raw.claim(), "a reset waits for no answer")
raw.hold(for: 7, frame: 5)
Thread.sleep(forTimeInterval: 0.5)
let isStillHeld = !raw.claim()
Thread.sleep(forTimeInterval: 1)
check(
  isStillHeld && raw.take(for: 7, frame: 5) == nil && raw.claim(),
  "without an answer it is free after a second")

// MARK: - A detector that follows, and the pictures kept of it

func answered<Value>(_ ask: (@escaping (Result<Value, Error>) -> Void) -> Void) throws -> Value {
  let done = DispatchSemaphore(value: 0)
  var answer: Result<Value, Error>?
  ask {
    answer = $0
    done.signal()
  }
  done.wait()
  return try answer!.get()
}

func keep(
  _ frame: Int?, as number: Int?, cuts: [KeepOrder.Cut] = [], drop: [Int] = []
) throws -> Bool {
  try answered {
    Pictures.shared.keep(
      KeepOrder(follow: 1, frame: frame, number: number, cuts: cuts, drop: drop), $0)
  }
}

let linked = DispatchSemaphore(value: 0)
var followed: Followed?
let follower = RunningDetector(
  settings("objects", ["asset": "red_area.mlmodel", "follow": 1]), factory: detection,
  onFinding: { _, finding, _ in
    followed = objects(finding)?.followed
    linked.signal()
  },
  onIssue: { _, reason in check(reason == nil, "the detector that follows runs") })

var offered = 0

/// Offers a frame until one is analysed, for at most `tries` tenths of a second.
func follow(_ buffer: CVPixelBuffer, tries: Int) -> Followed? {
  for _ in 0..<tries {
    offered += 1
    follower.offer(buffer, at: Double(offered))
    if linked.wait(timeout: .now() + 0.1) == .success { return followed }
  }
  return nil
}

let wideRed = redArea(640, 360, CGRect(x: 0, y: 0, width: 0.5, height: 1))
let seen = follow(wideRed, tries: 200)
check(
  seen?.fullWidth == 640 && seen?.fullHeight == 360 && seen?.boxSharpness.count == 1,
  "a followed frame says its size and how sharp each box is")
check(follow(wideRed, tries: 3) == nil, "frames are dropped until Dart has answered")
let isKept = try keep(seen?.frame.frame, as: 1)
check(isKept, "the frame is kept as a picture")
let isLate = try !keep(seen?.frame.frame, as: 2)
check(isLate, "and only once")
check(follow(wideRed, tries: 20) != nil, "then the next frame is analysed")

/// `area` of a kept picture, 40 by 20 pixels large under 10 dark ones.
func render(_ number: Int, _ area: PictureArea) throws -> CGImage? {
  let order = RenderOrder(
    picture: number, area: area, drawing: Drawing(width: 40, height: 20, pad: 10), quality: 90)
  let jpeg = try answered { Pictures.shared.render(order, $0) }
  return try jpeg.map { try CGImage.stored($0) }
}

let whole = try render(1, .whole)
check(
  whole.map { $0.width == 40 && $0.height == 30 && isRed($0, 0.2, 0.7) && !isRed($0, 0.8, 0.7) }
    == true, "a kept picture is drawn")
let rightPart = PictureArea(left: 0.25, top: 0, right: 0.75, bottom: 0.5)
let isCut = try keep(
  nil, as: nil, cuts: [.init(from: 1, number: 3, area: rightPart, maxSide: 100)], drop: [1])
let gone = try render(1, .whole)
let cutOut = try render(3, PictureArea(left: 0.25, top: 0, right: 0.5, bottom: 0.5))
let besideIt = try render(3, PictureArea(left: 0.55, top: 0, right: 0.75, bottom: 0.5))
check(
  isCut && gone == nil && cutOut.map { isRed($0, 0.5, 0.7) } == true
    && besideIt.map { isRed($0, 0.5, 0.7) } == false,
  "a cut stays when its picture goes, and keeps its place")

let againKept = try keep(follow(wideRed, tries: 20)?.frame.frame, as: 4)
let leftPart = PictureArea(left: 0, top: 0, right: 0.5, bottom: 1)
let isCutTwice = try keep(
  follow(wideRed, tries: 20)?.frame.frame, as: 5,
  cuts: [
    .init(from: 4, number: 6, area: rightPart, maxSide: 100),
    .init(from: 9, number: 8, area: rightPart, maxSide: 100),
    .init(from: 4, number: 7, area: leftPart, maxSide: 100),
  ], drop: [4])
let ofBoth = try [4, 5, 6, 7, 8].map {
  try render($0, PictureArea(left: 0.3, top: 0.1, right: 0.45, bottom: 0.4))
}
check(
  againKept && isCutTwice && ofBoth[0] == nil && ofBoth[4] == nil
    && ofBoth[1...3].allSatisfy { $0.map { isRed($0, 0.5, 0.7) } == true },
  "one order keeps a frame and cuts several parts of another")

// MARK: - Text

check(
  TextReading.matching(
    ["tr-CY", "en", "zh-Hans-CN", "zh-TW", "xx"], among: ["en-US", "zh-Hans", "zh-Hant", "tr-TR"])
    == ["tr-TR", "en-US", "zh-Hans"],
  "a language is read as the nearest that is supported")

/// Black letters of 60 points in the upper half of a white page.
func page(_ text: String) -> CGImage {
  let context = CGContext(
    data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
  context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
  context.scaleBy(x: 5, y: 5)
  context.textPosition = CGPoint(x: 12, y: 55)
  CTLineDraw(
    CTLineCreateWithAttributedString(NSAttributedString(string: text) as CFAttributedString),
    context)
  return context.makeImage()!
}

for squeeze in [1, 0.8] {
  let lines = try TextReading.lines(
    in: page("MAGIC 2026"), words: [], languages: ["en"], squeeze: squeeze)
  check(
    lines.count == 1 && lines[0].text == "MAGIC 2026" && lines[0].bounds.maxY < 0.5
      && abs(lines[0].bounds.minX - 0.08) < 0.03,
    "a line is read, squeezed to \(squeeze)", "\(lines)")
}
let nothing: [TextLine]? = try answered {
  Pictures.shared.readText(picture: 1, area: .whole, words: [], languages: [], $0)
}
check(nothing == nil, "a picture that is not held has no text")
let empty = try answered {
  Pictures.shared.readText(picture: 3, area: .whole, words: [], languages: [], $0)
}
check(empty?.isEmpty == true, "a picture without text has no lines", "\(String(describing: empty))")

// Drawn large, so that the last one is far from done when the answer to `keep` comes.
let large = RenderOrder(
  picture: 3, area: .whole, drawing: Drawing(width: 2000, height: 2000), quality: 90)
let drawnLock = NSLock()
var drawn = 0
let allDrawn = DispatchGroup()
for _ in 0..<10 {
  allDrawn.enter()
  Pictures.shared.render(large) { _ in
    drawnLock.lock()
    drawn += 1
    drawnLock.unlock()
    allDrawn.leave()
  }
}
_ = try keep(
  nil, as: nil, cuts: [.init(from: 3, number: 4, area: rightPart, maxSide: 100)], drop: [3])
drawnLock.lock()
let drawnBefore = drawn
drawnLock.unlock()
check(drawnBefore < 10, "a frame is answered for without waiting for pictures that are drawn")
allDrawn.wait()
let dropped = try render(3, .whole)
check(dropped == nil, "and what it dropped is gone after that")
let beforeReset = try render(4, rightPart)
Pictures.shared.clear()
let cleared = try render(4, rightPart)
check(beforeReset != nil && cleared == nil, "a reset drops the pictures")
try FileManager.default.removeItem(at: cache.appendingPathExtension("objects"))

// MARK: - Stills

func decoded(_ picture: JPEGPicture) -> CGImage {
  CGImageSourceCreateImageAtIndex(
    CGImageSourceCreateWithData(picture.data as CFData, nil)!, 0, nil)!
}

let photo = redAndBlue(width: 400, height: 200)
let plain = decoded(try JPEGPicture(photo, maxSide: nil, quality: 90))
check(
  plain.width == 400 && plain.height == 200 && isRed(plain, 0.25, 0.5) && !isRed(plain, 0.75, 0.5),
  "a photo keeps its size and its sides")
check(
  isRed(decoded(try JPEGPicture(photo, maxSide: nil, quality: 90, mirror: true)), 0.75, 0.5),
  "a mirrored one changes them")

let cropped = try JPEGPicture(
  photo.oriented(.right), crop: CGRect(x: 0, y: 0, width: 200, height: 100), maxSide: 100,
  quality: 90)
check(
  cropped.width == 100 && cropped.height == 50 && isRed(decoded(cropped), 0.5, 0.5),
  "the crop is counted from the top of the upright photo")

try FileManager.default.removeItem(at: cache)
endOfChecks()
