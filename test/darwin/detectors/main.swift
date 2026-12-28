// Tests the detectors and the JPEG on pictures, without a camera. ci.yml has the
// command; the argument is the directory of the fixtures.

import CoreImage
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
for wrong in ["../red_or_blue.mlmodel", "red_area.tflite", "../other_7386.jpg"] {
  check(
    (try? detection.analyser(for: settings("objects", ["asset": wrong]))) == nil,
    "\(wrong) is no detection model")
}
try FileManager.default.removeItem(at: cache.appendingPathExtension("objects"))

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
