import Foundation

// Points that are followed from picture to picture and the turning of the device beside them, without
// the camera. All arithmetic on pixels is in whole numbers, and no loop needs a library.

/// The points of one picture, the oldest first.
struct FlowFound {
  let numbers: [Int32]

  /// x and y of each, parts of the picture.
  let points: [Float]
}

/// Hands out the numbers of points. One for the process, so that a detector that is replaced within
/// a session does not use a number again.
final class FlowNumbers {
  static let shared = FlowNumbers()

  private let lock = NSLock()
  private var next: Int32 = 0

  /// The first of `count` numbers in a row that no other point gets.
  func take(_ count: Int) -> Int32 {
    lock.lock()
    defer { lock.unlock() }

    let first = next
    next += Int32(count)
    return first
  }
}

/// The side of the patch around a point that is compared.
private let window = 15

/// The patch is read in rows of 16, which a processor adds at once. What the last column would add is
/// kept at 0.
private let lanes = 16

/// The parts that a place between two pixels is counted in, as bits.
private let weightBits: Int32 = 14

/// The bits kept of a grey between two pixels.
private let greyBits: Int32 = 5

/// One size of a picture, with its steps of grey across and down (3, 10, 3, that is 32 for a step of
/// one grey a pixel). The pixels go on beyond the edges as in a mirror, for patches that hang over,
/// and the steps there are 0, so that those pixels have no say.
private final class FlowLevel {
  static let pad = 20

  let width: Int
  let height: Int
  let stride: Int

  /// From here on x and y may be negative.
  let pixels: UnsafeMutablePointer<UInt8>
  let across: UnsafeMutablePointer<Int16>
  let down: UnsafeMutablePointer<Int16>

  private let origin: Int
  private let rows: UnsafeMutablePointer<Int16>

  init(width: Int, height: Int) {
    self.width = width
    self.height = height
    stride = width + 2 * Self.pad
    origin = Self.pad * stride + Self.pad
    let count = stride * (height + 2 * Self.pad)
    func zeros<Number: BinaryInteger>(_ count: Int) -> UnsafeMutablePointer<Number> {
      let made = UnsafeMutablePointer<Number>.allocate(capacity: count)
      made.initialize(repeating: 0, count: count)
      return made
    }
    pixels = zeros(count) + origin
    across = zeros(count) + origin
    down = zeros(count) + origin
    rows = zeros(2 * width + 3)
  }

  deinit {
    (pixels - origin).deallocate()
    (across - origin).deallocate()
    (down - origin).deallocate()
    rows.deallocate()
  }

  func fill(_ bytes: UnsafePointer<UInt8>, rowBytes: Int) {
    for y in 0..<height { (pixels + y * stride).update(from: bytes + y * rowBytes, count: width) }
    finish()
  }

  /// Every second pixel of `large`, blurred before with 1, 4, 6, 4, 1.
  func fill(halving large: FlowLevel) {
    let reach = 2 * width + 3
    for y in 0..<height {
      let middle = large.pixels + 2 * y * large.stride - 2
      let far = 2 * large.stride
      for x in 0..<reach {
        let sides = Int16(middle[x - far]) &+ Int16(middle[x + far])
        let near = Int16(middle[x - large.stride]) &+ Int16(middle[x + large.stride])
        rows[x] = sides &+ 4 &* near &+ 6 &* Int16(middle[x])
      }
      let out = pixels + y * stride
      for x in 0..<width {
        let at = rows + 2 * x
        let sides = Int32(at[0]) &+ Int32(at[4])
        let near = Int32(at[1]) &+ Int32(at[3])
        out[x] = UInt8(truncatingIfNeeded: (sides &+ 4 &* near &+ 6 &* Int32(at[2]) &+ 128) >> 8)
      }
    }
    finish()
  }

  private func finish() {
    // 1. The mirror beyond the edges.
    for y in 0..<height {
      let row = pixels + y * stride
      for x in 1...Self.pad {
        row[-x] = row[x]
        row[width - 1 + x] = row[width - 1 - x]
      }
    }
    for y in 1...Self.pad {
      let left = pixels - Self.pad
      (left - y * stride).update(from: left + y * stride, count: stride)
      (left + (height - 1 + y) * stride).update(
        from: left + (height - 1 - y) * stride, count: stride)
    }

    // 2. The steps, which need it.
    for y in 0..<height {
      let row = pixels + y * stride
      let above = row - stride
      let below = row + stride
      let outAcross = across + y * stride
      let outDown = down + y * stride
      for x in 0..<width {
        let topLeft = Int16(above[x - 1])
        let topRight = Int16(above[x + 1])
        let lowLeft = Int16(below[x - 1])
        let lowRight = Int16(below[x + 1])
        outAcross[x] =
          3 &* (topRight &- topLeft &+ lowRight &- lowLeft) &+ 10
          &* (Int16(row[x + 1]) &- Int16(row[x - 1]))
        outDown[x] =
          3 &* (lowLeft &- topLeft &+ lowRight &- topRight) &+ 10
          &* (Int16(below[x]) &- Int16(above[x]))
      }
    }
  }
}

/// A picture and its halves.
private final class FlowPyramid {
  /// Halvings below the full size: a step of 25 pixels is one of 3 in the last.
  private static let halvings = 3

  let levels: [FlowLevel]

  init(width: Int, height: Int) {
    var levels = [FlowLevel(width: width, height: height)]
    for _ in 0..<Self.halvings {
      let last = levels[levels.count - 1]
      // The mirror needs more pixels than it is wide.
      guard min(last.width, last.height) > 2 * FlowLevel.pad + 2 else { break }
      levels.append(FlowLevel(width: (last.width + 1) / 2, height: (last.height + 1) / 2))
    }
    self.levels = levels
  }

  func fill(_ bytes: UnsafePointer<UInt8>, rowBytes: Int) {
    levels[0].fill(bytes, rowBytes: rowBytes)
    for at in 1..<max(levels.count, 1) { levels[at].fill(halving: levels[at - 1]) }
  }
}

/// How the four pixels around a place share it.
private struct FlowWeights {
  let topLeft: Int32
  let topRight: Int32
  let lowLeft: Int32
  let lowRight: Int32

  /// `x` and `y` are the parts of a pixel, 0 to 1.
  init(_ x: Float, _ y: Float) {
    let one = Float(1 << weightBits)
    topLeft = Int32(((1 - x) * (1 - y) * one).rounded())
    topRight = Int32((x * (1 - y) * one).rounded())
    lowLeft = Int32(((1 - x) * y * one).rounded())
    lowRight = (1 << weightBits) - topLeft - topRight - lowLeft
  }

  /// The number between the pixel at `at` and its neighbours, with `shift` bits taken off.
  @inline(__always)
  func between<Number: FixedWidthInteger>(
    _ at: UnsafePointer<Number>, _ stride: Int, shift: Int32
  ) -> Int32 {
    let top =
      Int32(truncatingIfNeeded: at[0]) &* topLeft &+ Int32(truncatingIfNeeded: at[1]) &* topRight
    let low =
      Int32(truncatingIfNeeded: at[stride]) &* lowLeft
      &+ Int32(truncatingIfNeeded: at[stride + 1]) &* lowRight
    return (top &+ low &+ (1 << (shift &- 1))) &>> shift
  }
}

/// Finds the patch around a place of one picture in another (Lucas and Kanade, from the smallest size
/// up).
private final class FlowSearch {
  private static let mostSteps = 12

  /// Squared, in pixels: a smaller step ends the search.
  private static let leastStep: Float = 0.03 * 0.03

  /// A patch whose grey changes less than this along one of its axes can not be placed. In steps of
  /// `FlowLevel`, squared, over the patch.
  private static let leastChange: Double = 1e-4 * Double(1 << 20) * Double(window * window)

  private let patch = UnsafeMutablePointer<Int16>.allocate(capacity: lanes * window)
  private let across = UnsafeMutablePointer<Int16>.allocate(capacity: lanes * window)
  private let down = UnsafeMutablePointer<Int16>.allocate(capacity: lanes * window)

  struct Match {
    let place: SIMD2<Float>

    /// Mean difference of the patches, in greys.
    let difference: Float
  }

  deinit {
    patch.deallocate()
    across.deallocate()
    down.deallocate()
  }

  /// Where the patch around `place` of `old` is in `new`, looked for from `near` on. Null when it
  /// has nothing to hold on to or left the picture. Places are pixels of the full size, 0 the middle
  /// of the first.
  func find(
    _ place: SIMD2<Float>, of old: FlowPyramid, in new: FlowPyramid, near: SIMD2<Float>
  ) -> Match? {
    let half = SIMD2(repeating: Float(window / 2))
    let last = old.levels.count - 1
    var found = near / Float(1 << last)

    for at in stride(from: last, through: 0, by: -1) {
      if at < last { found *= 2 }
      let from = old.levels[at]
      let to = new.levels[at]

      // 1. The patch and how its grey changes, once for all steps.
      let (xx, xy, yy) = read(from, place / Float(1 << at) - half)
      let least = (xx + yy - ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot()) / 2
      guard least >= Self.leastChange else {
        if at == 0 { return nil }
        continue
      }
      let area = 1 / (xx * yy - xy * xy)

      // 2. Steps towards the place where both agree.
      var before: SIMD2<Float>?
      for _ in 0..<Self.mostSteps {
        guard let (byX, byY) = mismatch(to, found - half) else {
          if at == 0 { return nil }
          break
        }
        let step = SIMD2(
          Float((xy * byY - yy * byX) * area), Float((xy * byX - xx * byY) * area))
        found += step
        if squaredLength(step) <= Self.leastStep { break }
        // It goes to and fro between two places: the middle.
        if let before = before, abs(step.x + before.x) < 0.01, abs(step.y + before.y) < 0.01 {
          found -= step / 2
          break
        }
        before = step
      }
    }
    return difference(new.levels[0], found - half).map { Match(place: found, difference: $0) }
  }

  /// The pixel at the top left of a patch and the shares of its neighbours, null out of reach.
  private static func corner(
    _ level: FlowLevel, _ topLeft: SIMD2<Float>
  ) -> (offset: Int, weights: FlowWeights)? {
    let x = topLeft.x.rounded(.down)
    let y = topLeft.y.rounded(.down)
    let reach = Float(FlowLevel.pad - lanes - 1)
    // Written so that no number at all is out of reach too.
    guard x >= -Float(window), y >= -Float(window), x < Float(level.width) + reach,
      y < Float(level.height) + reach
    else { return nil }

    return (Int(y) * level.stride + Int(x), FlowWeights(topLeft.x - x, topLeft.y - y))
  }

  /// Reads the patch, and answers the sums of the squares and the products of its changes.
  private func read(_ level: FlowLevel, _ topLeft: SIMD2<Float>) -> (Double, Double, Double) {
    let (offset, weights) = Self.corner(level, topLeft)!
    let stride = level.stride
    var xx = 0
    var xy = 0
    var yy = 0
    for y in 0..<window {
      let greys = UnsafePointer(level.pixels) + offset + y * stride
      let fromAcross = UnsafePointer(level.across) + offset + y * stride
      let fromDown = UnsafePointer(level.down) + offset + y * stride
      let patch = self.patch + y * lanes
      let across = self.across + y * lanes
      let down = self.down + y * lanes
      for x in 0..<lanes {
        patch[x] = Int16(
          truncatingIfNeeded: weights.between(greys + x, stride, shift: weightBits - greyBits))
      }
      for x in 0..<lanes {
        across[x] = Int16(
          truncatingIfNeeded: weights.between(fromAcross + x, stride, shift: weightBits))
      }
      for x in 0..<lanes {
        down[x] = Int16(
          truncatingIfNeeded: weights.between(fromDown + x, stride, shift: weightBits))
      }
      across[lanes - 1] = 0
      down[lanes - 1] = 0

      // A row fits into 32 bits, the patch does not.
      var rowXX: Int32 = 0
      var rowXY: Int32 = 0
      var rowYY: Int32 = 0
      for x in 0..<lanes {
        let stepAcross = Int32(across[x])
        let stepDown = Int32(down[x])
        rowXX = rowXX &+ stepAcross &* stepAcross
        rowXY = rowXY &+ stepAcross &* stepDown
        rowYY = rowYY &+ stepDown &* stepDown
      }
      xx += Int(rowXX)
      xy += Int(rowXY)
      yy += Int(rowYY)
    }
    return (Double(xx), Double(xy), Double(yy))
  }

  /// What `level` differs from the patch, weighed with the patch's changes across and down.
  private func mismatch(_ level: FlowLevel, _ topLeft: SIMD2<Float>) -> (Double, Double)? {
    guard let (offset, weights) = Self.corner(level, topLeft) else { return nil }

    let stride = level.stride
    var byX = 0
    var byY = 0
    for y in 0..<window {
      let greys = UnsafePointer(level.pixels) + offset + y * stride
      let patch = self.patch + y * lanes
      let across = self.across + y * lanes
      let down = self.down + y * lanes
      var rowX: Int32 = 0
      var rowY: Int32 = 0
      for x in 0..<lanes {
        let off =
          weights.between(greys + x, stride, shift: weightBits - greyBits) &- Int32(patch[x])
        rowX = rowX &+ off &* Int32(across[x])
        rowY = rowY &+ off &* Int32(down[x])
      }
      byX += Int(rowX)
      byY += Int(rowY)
    }
    return (Double(byX), Double(byY))
  }

  private func difference(_ level: FlowLevel, _ topLeft: SIMD2<Float>) -> Float? {
    guard let (offset, weights) = Self.corner(level, topLeft) else { return nil }

    var sum: Int32 = 0
    for y in 0..<window {
      let greys = UnsafePointer(level.pixels) + offset + y * level.stride
      let patch = self.patch + y * lanes
      for x in 0..<window {
        let grey = weights.between(greys + x, level.stride, shift: weightBits - greyBits)
        sum = sum &+ abs(grey &- Int32(patch[x]))
      }
    }
    return Float(sum) / Float(window * window * (1 << greyBits))
  }
}

/// Finds the corners of one cell: where the grey changes along both axes.
private final class FlowCorners {
  /// The smaller of the two changes over 5 by 5 pixels, in steps of `FlowLevel`, squared: 5 greys
  /// over two pixels.
  private static let least: Float = 166_464

  /// Half of the square that a corner is judged by.
  private static let reach = 2

  /// No corner nearer the edge of the picture.
  static let border = 4

  /// A cell with a pixel around it, to tell the highest from its neighbours.
  private static let side = FlowTracker.cell + 2
  private static let wide = side + 2 * reach

  private let sums = UnsafeMutablePointer<Int32>.allocate(capacity: 3 * wide)
  private let strengths = UnsafeMutablePointer<Float>.allocate(capacity: side * side)

  deinit {
    sums.deallocate()
    strengths.deallocate()
  }

  /// The corners of the cell whose top left pixel is `left` and `top`, the strongest first.
  func find(_ level: FlowLevel, left: Int, top: Int) -> [SIMD2<Float>] {
    let firstX = max(left, Self.border)
    let firstY = max(top, Self.border)
    let width = min(left + FlowTracker.cell, level.width - Self.border) - firstX
    let height = min(top + FlowTracker.cell, level.height - Self.border) - firstY
    guard width > 0, height > 0 else { return [] }

    // 1. The strength of every pixel, from sums that move down with the rows.
    sums.initialize(repeating: 0, count: 3 * Self.wide)
    let columns = width + 2 + 2 * Self.reach
    let corner = (firstY - 1 - Self.reach) * level.stride + firstX - 1 - Self.reach
    for y in 0..<(2 * Self.reach) { add(level, corner + y * level.stride, columns, sign: 1) }
    for y in 0..<(height + 2) {
      add(level, corner + (y + 2 * Self.reach) * level.stride, columns, sign: 1)
      rate(strengths + y * Self.side, count: width + 2)
      add(level, corner + y * level.stride, columns, sign: -1)
    }

    // 2. Those that no neighbour is stronger than.
    var found: [(strength: Float, place: SIMD2<Float>)] = []
    for y in 1...height {
      let row = strengths + y * Self.side
      for x in 1...width where row[x] > Self.least {
        let here = row + x
        let up = here - Self.side
        let low = here + Self.side
        let around = max(max(here[-1], here[1]), max(up[0], low[0]))
        let slanted = max(max(up[-1], up[1]), max(low[-1], low[1]))
        guard here[0] >= max(around, slanted) else { continue }

        found.append((here[0], SIMD2(Float(firstX + x - 1), Float(firstY + y - 1))))
      }
    }
    found.sort { $0.strength > $1.strength }
    return found.map(\.place)
  }

  @inline(__always)
  private func add(_ level: FlowLevel, _ offset: Int, _ columns: Int, sign: Int32) {
    let across = level.across + offset
    let down = level.down + offset
    let xx = sums
    let xy = sums + Self.wide
    let yy = sums + 2 * Self.wide
    for x in 0..<columns {
      let stepAcross = Int32(across[x])
      let stepDown = Int32(down[x])
      xx[x] = xx[x] &+ sign &* stepAcross &* stepAcross
      xy[x] = xy[x] &+ sign &* stepAcross &* stepDown
      yy[x] = yy[x] &+ sign &* stepDown &* stepDown
    }
  }

  /// The smaller eigenvalue of the changes around each pixel of a row.
  private func rate(_ out: UnsafeMutablePointer<Float>, count: Int) {
    @inline(__always)
    func square(_ part: Int, _ x: Int) -> Float {
      let at = sums + part * Self.wide + x
      return Float(at[0] &+ at[1] &+ at[2] &+ at[3] &+ at[4])
    }
    for x in 0..<count {
      let xx = square(0, x) / 2
      let xy = square(1, x)
      let yy = square(2, x) / 2
      out[x] = xx + yy - ((xx - yy) * (xx - yy) + xy * xy).squareRoot()
    }
  }
}

private func squaredLength(_ way: SIMD2<Float>) -> Float { way.x * way.x + way.y * way.y }

/// Follows the corners of one picture into the next. Used by one thread at a time.
final class FlowTracker {
  /// The short side of the grey picture that it is made for.
  static let side = 360

  /// The side of a cell, in which at most `mostInCell` points live.
  static let cell = 30
  private static let mostInCell = 2

  /// Between a new corner and any other point: half of the patch.
  private static let leastDistance: Float = 8

  /// A point that comes back further away than this was not the same.
  private static let mostBack: Float = 0.7

  /// Mean difference of two patches, in greys, over which something else lies there now.
  private static let mostDifference: Float = 22

  private struct Point {
    let number: Int32
    let place: SIMD2<Float>
  }

  private let numbers = FlowNumbers.shared
  private let search = FlowSearch()
  private let corners = FlowCorners()

  /// The one of the last picture, and the one that is filled next.
  private var before: FlowPyramid?
  private var spare: FlowPyramid?

  /// Whether `before` holds a picture that the points belong to.
  private var goesOn = false

  /// By number.
  private var points: [Point] = []

  /// The next picture has nothing to do with the last one.
  func restart() {
    goesOn = false
    points = []
  }

  /// The points of the next picture, in grey, whose rows are `rowBytes` apart.
  func follow(
    _ bytes: UnsafePointer<UInt8>, rowBytes: Int, width: Int, height: Int
  ) -> FlowFound {
    // 1. Both pictures keep their sizes and steps: the one before was the new one a picture ago.
    if before?.levels[0].width != width || before?.levels[0].height != height {
      restart()
      before = FlowPyramid(width: width, height: height)
      spare = FlowPyramid(width: width, height: height)
    }
    let old = before!
    let new = spare!
    new.fill(bytes, rowBytes: rowBytes)

    // 2. Where the points went. The oldest stay where they crowd: they come first.
    if goesOn { points = points.compactMap { follow($0, from: old, to: new) } }
    let columns = (width + Self.cell - 1) / Self.cell
    let rows = (height + Self.cell - 1) / Self.cell
    var cells = [[SIMD2<Float>]](repeating: [], count: columns * rows)
    points = points.filter { point in
      let at = Int(point.place.y) / Self.cell * columns + Int(point.place.x) / Self.cell
      guard cells[at].count < Self.mostInCell else { return false }

      cells[at].append(point.place)
      return true
    }

    // 3. New ones where there is room.
    let fresh = fill(&cells, columns: columns, rows: rows, from: new.levels[0])
    let first = numbers.take(fresh.count)
    points += fresh.enumerated().map { Point(number: first + Int32($0), place: $1) }

    before = new
    spare = old
    goesOn = true
    return FlowFound(
      numbers: points.map(\.number),
      points: points.flatMap {
        // The middle of the first pixel is half a pixel into the picture.
        [($0.place.x + 0.5) / Float(width), ($0.place.y + 0.5) / Float(height)]
      })
  }

  private func follow(_ point: Point, from old: FlowPyramid, to new: FlowPyramid) -> Point? {
    let place = point.place
    guard let there = search.find(place, of: old, in: new, near: place),
      there.difference <= Self.mostDifference,
      there.place.x > 2, there.place.y > 2, there.place.x < Float(new.levels[0].width - 3),
      there.place.y < Float(new.levels[0].height - 3),
      let back = search.find(there.place, of: new, in: old, near: place),
      squaredLength(back.place - place) <= Self.mostBack * Self.mostBack
    else { return nil }

    return Point(number: point.number, place: there.place)
  }

  /// Fills the cells up with corners, and answers those.
  private func fill(
    _ cells: inout [[SIMD2<Float>]], columns: Int, rows: Int, from level: FlowLevel
  ) -> [SIMD2<Float>] {
    var fresh: [SIMD2<Float>] = []
    for row in 0..<rows {
      for column in 0..<columns where cells[row * columns + column].count < Self.mostInCell {
        for place in corners.find(level, left: column * Self.cell, top: row * Self.cell) {
          guard isFree(place, cells, column: column, row: row, columns: columns, rows: rows) else {
            continue
          }

          fresh.append(place)
          cells[row * columns + column].append(place)
          if cells[row * columns + column].count == Self.mostInCell { break }
        }
      }
    }
    return fresh
  }

  /// Whether no other point is near. A cell is wider than that, so its neighbours are all to ask.
  private func isFree(
    _ place: SIMD2<Float>, _ cells: [[SIMD2<Float>]], column: Int, row: Int, columns: Int,
    rows: Int
  ) -> Bool {
    for y in max(row - 1, 0)...min(row + 1, rows - 1) {
      for x in max(column - 1, 0)...min(column + 1, columns - 1) {
        for other in cells[y * columns + x]
        where squaredLength(other - place) < Self.leastDistance * Self.leastDistance {
          return false
        }
      }
    }
    return true
  }
}

// MARK: - The turning of the device

/// How fast the device turned at one moment, in rad/s about its own axes (right, up, out of the
/// screen).
struct Turning {
  /// Seconds on the sensor's clock.
  let at: TimeInterval
  let x: Double
  let y: Double
  let z: Double
}

/// The last turnings. The sensor writes from its own thread.
final class TurnLog {
  /// Ten seconds of them, for a reader that is late.
  static let most = 1000

  private let lock = NSLock()
  private var samples: [Turning] = []

  func add(_ turning: Turning) {
    lock.lock()
    defer { lock.unlock() }

    samples.append(turning)
    if samples.count > Self.most { samples.removeFirst() }
  }

  /// Those later than `time`, all without one.
  func after(_ time: TimeInterval?) -> [Turning] {
    lock.lock()
    defer { lock.unlock() }

    guard let time = time else { return samples }
    return Array(samples[(samples.firstIndex { $0.at > time } ?? samples.count)...])
  }

  func clear() {
    lock.lock()
    defer { lock.unlock() }

    samples = []
  }
}

/// The rate of a turning about the axes of the upright picture (right, down, into it), all as in
/// `pictureGravity`. Both systems of axes are right handed, so a turning goes over as a direction does.
func pictureTurning(x: Double, y: Double, z: Double, quarterTurns: Int, isFront: Bool) -> [Double] {
  let rate = (x * x + y * y + z * z).squareRoot()
  let axis = pictureGravity(x: x, y: y, z: z, quarterTurns: quarterTurns, isFront: isFront)
  return axis?.map { $0 * rate } ?? [0, 0, 0]
}

/// The focal length as a part of the picture's width and of its height. `angle` is the one across the
/// picture, in degrees.
func pictureFocal(angle: Double, width: Double, height: Double) -> [Double] {
  let across = 0.5 / tan(angle * .pi / 360)
  return [across, across * width / height]
}
