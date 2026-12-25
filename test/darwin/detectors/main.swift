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

// MARK: - A detector of a session

let issues = DispatchSemaphore(value: 0)
var issue: String?
let broken = RunningDetector(
  settings("model", ["asset": "none.mlmodel"]), factory: factory,
  onFinding: { _, _ in },
  onIssue: {
    issue = $1
    issues.signal()
  })
_ = issues.wait(timeout: .now() + 10)
check(issue == "modelFailed", "a model that does not load says so", "\(broken.settings.key)")

let findings = DispatchSemaphore(value: 0)
let sampler = RunningDetector(
  settings("frames", ["maxSide": 100, "quality": 50]), factory: factory,
  onFinding: { _, finding in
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
