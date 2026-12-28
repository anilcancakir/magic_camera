import CoreGraphics

// What the object analyser does with numbers, without Core ML. ObjectMath.kt has the same rules.

/// The grey around a picture that does not fill the model's input.
let letterboxGrey = 114

/// Rows under this are noise that would only fill the channel.
private let leastScore: Float = 0.05

/// A box that covers a better one by more than this is the same thing again.
private let mostOverlap = 0.7
private let mostClass: Float = 1e9

/// One thing the model found, its `box` from 0 to 1 in the picture it was asked about.
struct Found: Equatable {
  let box: CGRect
  let score: Float
  let index: Int
}

/// How a picture lies in a model's input: scaled whole, centred.
struct Letterbox {
  /// Where the picture is, in pixels of the input from its top left.
  let content: CGRect

  init(width: Int, height: Int, inputWidth: Int, inputHeight: Int) {
    let scale = min(Double(inputWidth) / Double(width), Double(inputHeight) / Double(height))
    let contentWidth = max(1, Int((Double(width) * scale).rounded()))
    let contentHeight = max(1, Int((Double(height) * scale).rounded()))
    content = CGRect(
      x: (inputWidth - contentWidth) / 2, y: (inputHeight - contentHeight) / 2,
      width: contentWidth, height: contentHeight)
  }

  /// A box in pixels of the input as a part of the picture, cut at its edges.
  func box(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) -> CGRect {
    func share(_ value: Float, _ start: CGFloat, _ length: CGFloat) -> CGFloat {
      min(max((CGFloat(value) - start) / length, 0), 1)
    }
    let left = share(x1, content.minX, content.width)
    let top = share(y1, content.minY, content.height)
    return CGRect(
      x: left, y: top, width: share(x2, content.minX, content.width) - left,
      height: share(y2, content.minY, content.height) - top)
  }
}

/// Whether an output of `shape` holds detections: `1, N, 6 or more`.
func isDetections(_ shape: [Int]) -> Bool { shape.count == 3 && shape[0] == 1 && shape[2] >= 6 }

/// The things in `count` rows of `x1, y1, x2, y2, score, class`, the surest first, none under
/// the floor and none that covers a better one.
func decodeDetections(count: Int, letterbox: Letterbox, value: (Int, Int) -> Float) -> [Found] {
  var found: [Found] = []
  for row in 0..<count {
    let score = value(row, 4)
    // Also drops a row of NaN.
    guard score >= leastScore else { continue }

    let box = letterbox.box(value(row, 0), value(row, 1), value(row, 2), value(row, 3))
    let index = value(row, 5)
    // A class that is no number, or past what an index holds, spoils its own row only.
    guard box.width > 0, box.height > 0, abs(index) < mostClass else { continue }

    found.append(Found(box: box, score: min(score, 1), index: Int(index.rounded())))
  }
  return withoutOverlaps(found)
}

func withoutOverlaps(_ found: [Found]) -> [Found] {
  var kept: [Found] = []
  for next in found.sorted(by: { $0.score > $1.score })
  where !kept.contains(where: { overlap($0.box, next.box) > mostOverlap }) {
    kept.append(next)
  }
  return kept
}

/// The area two boxes share, as a part of the area they cover together.
func overlap(_ one: CGRect, _ other: CGRect) -> Double {
  let common = one.intersection(other)
  if common.isNull || common.isEmpty { return 0 }

  let shared = Double(common.width * common.height)
  return shared
    / (Double(one.width * one.height) + Double(other.width * other.height) - shared)
}

/// A model on the first of `units` that runs it. `open` loads it there and tries it once, and
/// throws where it cannot. A model that starts to fail later moves to the next unit once. Used on
/// one thread.
final class Fallback<Unit, Model> {
  struct Failed: Error {}

  private let units: [Unit]
  private let open: (Unit) throws -> Model
  private var current: Model?
  private var index = 0
  private var hasMoved = false

  init(_ units: [Unit], open: @escaping (Unit) throws -> Model) throws {
    self.units = units
    self.open = open
    try self.open(from: 0)
  }

  var unit: Unit { units[index] }

  func run<Result>(_ use: (Model) throws -> Result) throws -> Result {
    guard let model = current else { throw Failed() }

    do {
      return try use(model)
    } catch {
      // The model at hand stays until another has opened, and where none does.
      if hasMoved || index + 1 >= units.count { throw error }
      hasMoved = true
      try open(from: index + 1)
      return try use(current!)
    }
  }

  private func open(from first: Int) throws {
    var failure: Error = Failed()
    for next in first..<units.count {
      do {
        current = try open(units[next])
        index = next
        return
      } catch {
        failure = error
      }
    }
    throw failure
  }
}
