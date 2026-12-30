import Foundation

// What a SignalDetector reads, without the camera. Signals.kt has the same formulas, and both are
// tested on the pictures of test/fixtures/signals with the same numbers.

/// A grey picture, 0..255, row by row from its top left.
struct Grey {
  let width: Int
  let height: Int
  let pixels: [Int]

  subscript(x: Int, y: Int) -> Int { pixels[y * width + x] }

  /// Samples of one grey pixel along each axis: more would cost time and hardly change the mean.
  private static let mostSamples = 4

  /// A picture of `width` by `height` as a grey one whose long side is at most `side`.
  static func of(width: Int, height: Int, side: Int, luma: (Int, Int) -> Int) -> Grey {
    let long = max(width, height)
    let scale = long > side ? Double(side) / Double(long) : 1
    let outWidth = max(1, Int((Double(width) * scale).rounded()))
    let outHeight = max(1, Int((Double(height) * scale).rounded()))
    // The same columns in every row, so their places are found once.
    let taken = (0..<outWidth).map { x -> (first: Int, across: Int, columns: Int) in
      let left = x * width / outWidth
      let columns = max(1, (x + 1) * width / outWidth - left)
      return (left, min(columns, mostSamples), columns)
    }
    var places: [Int] = []
    places.reserveCapacity(outWidth * mostSamples)
    for one in taken {
      for j in 0..<mostSamples {
        places.append(one.first + (2 * min(j, one.across - 1) + 1) * one.columns / (2 * one.across))
      }
    }
    let pixels = taken.withUnsafeBufferPointer { taken in
      places.withUnsafeBufferPointer { places in
        [Int](unsafeUninitializedCapacity: outWidth * outHeight) { pixels, made in
          for y in 0..<outHeight {
            let top = y * height / outHeight
            let rows = max(1, (y + 1) * height / outHeight - top)
            let down = min(rows, mostSamples)
            for x in 0..<outWidth {
              let across = taken[x].across
              var sum = 0
              for i in 0..<down {
                let row = top + (2 * i + 1) * rows / (2 * down)
                for j in 0..<across { sum &+= luma(places[x * mostSamples + j], row) }
              }
              pixels[y * outWidth + x] = (sum + across * down / 2) / (across * down)
            }
          }
          made = outWidth * outHeight
        }
      }
    }
    return Grey(width: outWidth, height: outHeight, pixels: pixels)
  }

  /// The mean, 0 to 1.
  var brightness: Double { Double(pixels.reduce(0, +)) / (255 * Double(pixels.count)) }

  private static let blurReach = 4

  /// From 0 to 1: the share of the differences between neighbours that a blur of 9 pixels takes
  /// away (Crete and others, 2007), along the axis where it takes away less. 0 for one flat colour.
  var sharpness: Double {
    min(
      Self.lostByBlur(length: width, lines: height) { line, at in self[at, line] },
      Self.lostByBlur(length: height, lines: width) { line, at in self[line, at] })
  }

  /// Over every line of `length` pixels, the edges repeated beyond them.
  private static func lostByBlur(length: Int, lines: Int, pixel: (Int, Int) -> Int) -> Double {
    var differences = 0
    var lost = 0
    for line in 0..<lines {
      var before = 0
      for i in -blurReach...blurReach { before += pixel(line, min(max(i, 0), length - 1)) }
      for at in 1..<max(length, 1) {
        let sum =
          before + pixel(line, min(at + blurReach, length - 1))
          - pixel(line, max(at - blurReach - 1, 0))
        // Both in ninths, so that no platform rounds.
        let own = 9 * abs(pixel(line, at) - pixel(line, at - 1))
        differences += own
        lost += max(0, own - abs(sum - before))
        before = sum
      }
    }
    return differences == 0 ? 0 : Double(lost) / Double(differences)
  }

  fileprivate var halved: Grey {
    let halfWidth = width / 2
    let halfHeight = height / 2
    var half = [Int](repeating: 0, count: halfWidth * halfHeight)
    for y in 0..<halfHeight {
      for x in 0..<halfWidth {
        let sum =
          self[2 * x, 2 * y] + self[2 * x + 1, 2 * y] + self[2 * x, 2 * y + 1]
          + self[2 * x + 1, 2 * y + 1]
        half[y * halfWidth + x] = (sum + 2) / 4
      }
    }
    return Grey(width: halfWidth, height: halfHeight, pixels: half)
  }

  /// This picture and its halves, until the long side is small enough to search in.
  var pyramid: [Grey] {
    var levels = [self]
    while max(levels[levels.count - 1].width, levels[levels.count - 1].height) > Motion.coarseSide {
      levels.append(levels[levels.count - 1].halved)
    }
    return levels
  }
}

/// Over this short side of the picture, a box is made smaller before its detail is read.
private let detailShortSide = 1440

/// The side of the tiles whose detail is weighed.
private let detailTile = 32

/// The detail of each of `boxes` (left, top, width and height of each, from 0 to 1) in a picture of
/// `width` by `height`, from the pixels of the box alone, every one it touches: 0 for one flat
/// colour, without an upper limit. It is the 90th percentile of the variance of the Laplacian in
/// tiles of 32 pixels, as OpenCV reads it, after an area mean has made a box of a picture with a
/// short side over 1440 pixels smaller by that share.
func boxSharpness(
  _ boxes: [Float], width: Int, height: Int, luma: (Int, Int) -> Int
) -> [Float] {
  func span(_ start: Float, _ length: Float, of pixels: Int) -> (first: Int, count: Int) {
    let from = Double(start) * Double(pixels)
    let to = from + Double(length) * Double(pixels)
    let first = min(max(Int((from + 1e-6).rounded(.down)), 0), pixels - 1)
    return (first, min(max(Int((to - 1e-6).rounded(.up)), first + 1), pixels) - first)
  }

  let short = min(width, height)
  let factor = short > detailShortSide ? Double(detailShortSide) / Double(short) : 1
  return stride(from: 0, to: boxes.count, by: 4).map { at in
    let across = span(boxes[at], boxes[at + 2], of: width)
    let down = span(boxes[at + 1], boxes[at + 3], of: height)
    let columns = shares(of: across.count, by: factor)
    let rows = shares(of: down.count, by: factor)
    let grey = shrunk(columns, rows, left: across.first, top: down.first, luma: luma)
    return Float(detail(grey, width: columns.made, height: rows.made))
  }
}

/// The part of the picture that `luma` gives from `left` and `top`, made smaller by the shares of
/// its sides.
private func shrunk(
  _ columns: (made: Int, parts: [(from: Int, into: Int, weight: Float)]),
  _ rows: (made: Int, parts: [(from: Int, into: Int, weight: Float)]),
  left: Int, top: Int, luma: (Int, Int) -> Int
) -> [Float] {
  let line = UnsafeMutableBufferPointer<Float>.allocate(capacity: columns.made)
  defer { line.deallocate() }
  var lineOf = -1
  return [Float](unsafeUninitializedCapacity: columns.made * rows.made) { sums, made in
    sums.initialize(repeating: 0)
    for row in rows.parts {
      // A row that goes into two smaller ones is read and summed across only once.
      if row.from != lineOf {
        lineOf = row.from
        line.initialize(repeating: 0)
        for column in columns.parts {
          line[column.into] += column.weight * Float(luma(left + column.from, top + row.from))
        }
      }
      let start = row.into * columns.made
      for x in 0..<columns.made { sums[start + x] += row.weight * line[x] }
    }
    made = columns.made * rows.made
  }
}

/// Which pixels of a side of `length` go into each pixel of a side made smaller by `factor`, and by
/// what share: OpenCV's area mean. A `factor` of 1 copies.
private func shares(of length: Int, by factor: Double) -> (
  made: Int, parts: [(from: Int, into: Int, weight: Float)]
) {
  let scale = 1 / factor
  let made = max(1, Int((Double(length) * factor).rounded(.toNearestOrEven)))
  var parts: [(from: Int, into: Int, weight: Float)] = []
  parts.reserveCapacity(length + 2 * made)
  for into in 0..<made {
    let from = Double(into) * scale
    let to = from + scale
    let cell = min(scale, Double(length) - from)
    let last = min(Int(to.rounded(.down)), length - 1)
    let first = min(Int(from.rounded(.up)), last)
    if Double(first) - from > 1e-3 {
      parts.append((first - 1, into, Float((Double(first) - from) / cell)))
    }
    for whole in first..<last { parts.append((whole, into, Float(1 / cell))) }
    if to - Double(last) > 1e-3 {
      parts.append((last, into, Float(min(to - Double(last), 1, cell) / cell)))
    }
  }
  return (made, parts)
}

/// The 90th percentile, between the two nearest, of the variance of the Laplacian in each tile of
/// `sums`, rounded to whole values as OpenCV's picture of bytes holds them. A rest of 16 pixels or
/// less at the right or bottom is left out.
private func detail(_ sums: [Float], width: Int, height: Int) -> Double {
  // With a border of one pixel: beyond an edge lies the pixel one inside it, as OpenCV reflects.
  let stride = width + 2
  var grey = [Int32](repeating: 0, count: stride * (height + 2))
  for y in 0..<height {
    let row = (y + 1) * stride
    for x in 0..<width { grey[row + 1 + x] = Int32(sums[y * width + x].rounded(.toNearestOrEven)) }
    grey[row] = grey[row + min(2, width)]
    grey[row + width + 1] = grey[row + max(width - 1, 1)]
  }
  for x in 0..<stride {
    grey[x] = grey[min(2, height) * stride + x]
    grey[(height + 1) * stride + x] = grey[max(height - 1, 1) * stride + x]
  }

  var spreads: [Double] = []
  grey.withUnsafeBufferPointer { grey in
    for top in Swift.stride(from: 0, to: max(height - detailTile / 2, 1), by: detailTile) {
      for left in Swift.stride(from: 0, to: max(width - detailTile / 2, 1), by: detailTile) {
        let right = min(left + detailTile, width)
        let bottom = min(top + detailTile, height)
        // A tile of the largest edges squared still fits 32 bits.
        var sum: Int32 = 0
        var squares: Int32 = 0
        for y in top..<bottom {
          let row = (y + 1) * stride + 1
          for at in row + left..<row + right {
            let edge =
              grey[at &- stride] &+ grey[at &+ stride] &+ grey[at &- 1] &+ grey[at &+ 1]
              &- 4 &* grey[at]
            sum &+= edge
            squares &+= edge &* edge
          }
        }
        let count = Double((right - left) * (bottom - top))
        let mean = Double(sum) / count
        spreads.append(Double(squares) / count - mean * mean)
      }
    }
  }
  spreads.sort()
  let rank = 0.9 * Double(spreads.count - 1)
  let below = Int(rank)
  let above = min(below + 1, spreads.count - 1)
  return spreads[below] + (rank - Double(below)) * (spreads[above] - spreads[below])
}

/// As `CameraMotion` of Dart.
struct Motion: Equatable {
  var sideways = 0.0
  var up = 0.0
  var scale = 1.0
  var confidence = 0.0

  static let none = Motion()

  fileprivate static let coarseSide = 80
  private static let block = 8
  private static let search = 8

  /// A block whose pixels differ from their mean by less, on average, has nothing to follow.
  private static let leastTexture = 3

  /// A match whose pixels differ by more, on average, is none.
  private static let mostDifference = 24
  private static let leastInliers = 6

  private struct Moved {
    /// From the middle of the picture.
    let x: Double
    let y: Double
    let dx: Double
    let dy: Double
  }

  /// How the content moved from the picture of `before` to that of `now`: blocks of a grid are
  /// followed from the coarsest level down, and one shift and one scale are fitted to them.
  static func between(_ before: [Grey], _ now: [Grey]) -> Motion {
    let full = now[0]
    guard before[0].width == full.width, before[0].height == full.height,
      full.width >= 4 * block, full.height >= 4 * block
    else { return .none }

    let columns = full.width >= full.height ? 8 : 6
    let rows = 14 - columns
    var moved: [Moved] = []
    for row in 0..<rows {
      for column in 0..<columns {
        let share = (
          x: (Double(column) + 0.5) / Double(columns), y: (Double(row) + 0.5) / Double(rows))
        if let one = follow(before, now, share.x, share.y) { moved.append(one) }
      }
    }
    return fit(moved, width: full.width, height: full.height, blocks: columns * rows)
  }

  /// The top or left edge of the block around `share` of a side of `length`.
  private static func edge(_ share: Double, _ length: Int) -> Int {
    min(max(Int((share * Double(length)).rounded()) - block / 2, 0), length - block)
  }

  /// `Int.max` where the block would leave the picture.
  private static func difference(
    _ before: Grey, _ now: Grey, _ x: Int, _ y: Int, _ dx: Int, _ dy: Int
  ) -> Int {
    if x + dx < 0 || y + dy < 0 || x + dx > now.width - block || y + dy > now.height - block {
      return Int.max
    }
    var sum = 0
    for row in 0..<block {
      for column in 0..<block {
        sum += abs(before[x + column, y + row] - now[x + dx + column, y + dy + row])
      }
    }
    return sum
  }

  private static func isFlat(_ grey: Grey, _ x: Int, _ y: Int) -> Bool {
    var sum = 0
    for row in 0..<block { for column in 0..<block { sum += grey[x + column, y + row] } }
    let mean = sum / (block * block)
    var spread = 0
    for row in 0..<block {
      for column in 0..<block { spread += abs(grey[x + column, y + row] - mean) }
    }
    return spread < leastTexture * block * block
  }

  private static func follow(
    _ before: [Grey], _ now: [Grey], _ shareX: Double, _ shareY: Double
  ) -> Moved? {
    var dx = 0
    var dy = 0
    var best = Int.max
    var x = 0
    var y = 0
    for level in stride(from: before.count - 1, through: 0, by: -1) {
      let old = before[level]
      x = edge(shareX, old.width)
      y = edge(shareY, old.height)
      let isCoarsest = level == before.count - 1
      if isCoarsest && isFlat(old, x, y) { return nil }

      let reach = isCoarsest ? search : 1
      let aroundX = dx * 2
      let aroundY = dy * 2
      best = Int.max
      for tryY in (aroundY - reach)...(aroundY + reach) {
        for tryX in (aroundX - reach)...(aroundX + reach) {
          let found = difference(old, now[level], x, y, tryX, tryY)
          // Of two that fit as well, the smaller move.
          let isNearer = tryX * tryX + tryY * tryY < dx * dx + dy * dy
          if found < best || (found == best && found != Int.max && isNearer) {
            best = found
            dx = tryX
            dy = tryY
          }
        }
      }
      if best == Int.max { return nil }
    }
    if best > mostDifference * block * block { return nil }

    let old = before[0]
    let new = now[0]
    let partX = between(
      difference(old, new, x, y, dx - 1, dy), best, difference(old, new, x, y, dx + 1, dy))
    let partY = between(
      difference(old, new, x, y, dx, dy - 1), best, difference(old, new, x, y, dx, dy + 1))
    return Moved(
      x: Double(x + block / 2) - Double(old.width) / 2,
      y: Double(y + block / 2) - Double(old.height) / 2,
      dx: Double(dx) + partX, dy: Double(dy) + partY)
  }

  /// Where between its neighbours the best match lies, from the parabola through the three.
  private static func between(_ less: Int, _ best: Int, _ more: Int) -> Double {
    if less == Int.max || more == Int.max { return 0 }
    let bend = Double(less) - 2 * Double(best) + Double(more)
    return bend <= 0 ? 0 : min(max(Double(less - more) / (2 * bend), -0.5), 0.5)
  }

  private static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

  private static func fit(_ moved: [Moved], width: Int, height: Int, blocks: Int) -> Motion {
    guard moved.count >= leastInliers else { return .none }

    let pixel = max(1, Double(max(width, height)) / 160)
    var shiftX = median(moved.map { $0.dx })
    var shiftY = median(moved.map { $0.dy })
    var growth = 0.0
    func agree(_ limit: Double) -> [Moved] {
      moved.filter {
        hypot($0.dx - shiftX - growth * $0.x, $0.dy - shiftY - growth * $0.y) <= limit * pixel
      }
    }
    // The limit narrows, so that what moves by itself drops out step by step.
    for limit in [8.0, 4.0, 2.0, 1.0] {
      let inliers = agree(limit)
      guard inliers.count >= leastInliers else { return .none }

      let count = Double(inliers.count)
      let meanX = inliers.reduce(0) { $0 + $1.x } / count
      let meanY = inliers.reduce(0) { $0 + $1.y } / count
      let meanDx = inliers.reduce(0) { $0 + $1.dx } / count
      let meanDy = inliers.reduce(0) { $0 + $1.dy } / count
      let spread = inliers.reduce(0.0) {
        $0 + ($1.x - meanX) * ($1.x - meanX) + ($1.y - meanY) * ($1.y - meanY)
      }
      let joint = inliers.reduce(0.0) {
        $0 + ($1.x - meanX) * ($1.dx - meanDx) + ($1.y - meanY) * ($1.dy - meanDy)
      }
      growth = spread > 0 ? joint / spread : 0
      shiftX = meanDx - growth * meanX
      shiftY = meanDy - growth * meanY
    }
    let inliers = agree(1)
    guard inliers.count >= leastInliers else { return .none }

    return Motion(
      sideways: shiftX / Double(width), up: -shiftY / Double(height), scale: 1 + growth,
      confidence: Double(inliers.count) / Double(blocks))
  }
}

/// The earth's pull in the axes of the upright picture (right, down, into it). `x`, `y` and `z`
/// point down in the device's own axes (right, up, out of the screen). `quarterTurns` is what the
/// picture's top is turned from the device's: 1 where the device's right edge is up.
func pictureGravity(x: Double, y: Double, z: Double, quarterTurns: Int, isFront: Bool)
  -> [Double]?
{
  let length = (x * x + y * y + z * z).squareRoot()
  if length == 0 { return nil }

  let ups: [(Double, Double)] = [(0, 1), (1, 0), (0, -1), (-1, 0)]
  let (upX, upY) = ups[((quarterTurns % 4) + 4) % 4]
  // A front camera looks the other way, so its right is the device's left.
  let side: Double = isFront ? -1 : 1
  let right = side * (x * upY - y * upX)
  let down = -(x * upX + y * upY)
  let ahead = -side * z
  return [right / length, down / length, ahead / length]
}

/// The angle across a picture of `width` by `height`, in degrees. `angle` is the lens's across
/// the long side of the camera's picture at zoom 1.
func angleAcross(_ angle: Double, zoom: Double, width: Double, height: Double) -> Double {
  let long = tan(angle * .pi / 360) / zoom
  let across = width >= height ? long : long * width / height
  return 360 * atan(across) / .pi
}
