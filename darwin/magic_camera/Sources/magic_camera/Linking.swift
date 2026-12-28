import Foundation

#if arch(arm64) && canImport(_Builtin_intrinsics)
  // NEON is a module of its own inside Clang's.
  import _Builtin_intrinsics.arm.neon
#endif

/// The differing bits of one corner and the one at `other`, with the processor's vector count.
@inline(__always)
private func bitsBetween(
  _ first: SIMD16<UInt8>, _ second: SIMD16<UInt8>, _ other: UnsafePointer<SIMD16<UInt8>>
) -> Int {
  #if arch(arm64) && canImport(_Builtin_intrinsics)
    return Int(vaddlvq_u8(vcntq_u8(first ^ other[0]) &+ vcntq_u8(second ^ other[1])))
  #else
    let one = unsafeBitCast(first ^ other[0], to: SIMD2<UInt64>.self)
    let two = unsafeBitCast(second ^ other[1], to: SIMD2<UInt64>.self)
    return one[0].nonzeroBitCount + one[1].nonzeroBitCount + two[0].nonzeroBitCount
      + two[1].nonzeroBitCount
  #endif
}

// Which corners of one picture are which of another. Linking.kt does the same.

/// A corner of the first picture and one of the second that look alike.
struct Match {
  let from: Int
  let to: Int
}

enum Linking {
  /// The best has to differ from the corner by less than this share of what the second does.
  private static let ratio = 0.78

  private static let leastFeatures = 12
  private static let surfaces = 3
  private static let leastLeft = 10
  private static let leastAgreeing = 10
  private static let leastShare = 0.15

  /// In pixels of the grey copy.
  private static let reach = 5.0

  private static let mostTries = 1000
  static let mostPoints = 200

  /// For each of the first `queries` corners of `a`, its match among the first `trains` of `b`.
  static func matches(
    _ a: Features, _ b: Features, queries: Int = .max, trains: Int = .max
  ) -> [Match] {
    let from = min(a.count, queries)
    let to = min(b.count, trains)
    if from == 0 || to < 2 { return [] }

    var found: [Match] = []
    found.reserveCapacity(from)
    a.words.withUnsafeBytes { ownBytes in
      b.words.withUnsafeBytes { otherBytes in
        // A corner is two vectors, without a check of bounds or of uniqueness.
        let own = ownBytes.baseAddress!.assumingMemoryBound(to: SIMD16<UInt8>.self)
        let other = otherBytes.baseAddress!.assumingMemoryBound(to: SIMD16<UInt8>.self)
        for i in 0..<from {
          let first = own[2 * i]
          let second = own[2 * i + 1]
          var best = 257
          var next = 257
          var at = 0
          var train = other
          for j in 0..<to {
            let distance = bitsBetween(first, second, train)
            train += 2
            if distance < best {
              next = best
              best = distance
              at = j
            } else if distance < next {
              next = distance
            }
          }
          if Double(best) < ratio * Double(next) { found.append(Match(from: i, to: at)) }
        }
      }
    }
    return found
  }

  /// The matches that move as one of up to three flat surfaces does, as x, y in `a` and x, y in
  /// `b`, at most `most` of them. `width` and `height` are of the grey copies.
  static func link(
    _ a: Features, _ b: Features, width: Double, height: Double, most: Int = mostPoints
  ) -> [Float] {
    if min(a.count, b.count) < leastFeatures { return [] }

    let found = matches(a, b)
    var left = Array(found.indices)
    var isKept = [Bool](repeating: false, count: found.count)
    var random = SeededRandom(seed: 1)
    // One scale for both axes, so that a distance stays one.
    let unit = max(width, height) / 2
    let points = found.map { match in
      Point(
        x: (Double(a.x[match.from]) * width - width / 2) / unit,
        y: (Double(a.y[match.from]) * height - height / 2) / unit,
        u: (Double(b.x[match.to]) * width - width / 2) / unit,
        v: (Double(b.y[match.to]) * height - height / 2) / unit)
    }

    for _ in 0..<surfaces {
      if left.count < leastLeft { break }
      // A surface with fewer points than these is not taken, so it is not looked for long.
      let least = max(leastAgreeing, Int((leastShare * Double(left.count)).rounded(.up)))
      guard
        let agreeing = Homography.agreeing(
          points, among: left, reach: reach / unit, least: least, tries: mostTries,
          random: &random),
        agreeing.count >= leastAgreeing,
        Double(agreeing.count) >= leastShare * Double(left.count)
      else { break }

      for i in agreeing { isKept[i] = true }
      left = left.filter { !isKept[$0] }
    }

    let kept = found.indices.filter { isKept[$0] }
    let count = min(kept.count, most)
    var numbers: [Float] = []
    numbers.reserveCapacity(4 * count)
    // Spread over all of them, not the strongest only.
    for i in 0..<count {
      let match = found[kept[i * kept.count / count]]
      numbers += [a.x[match.from], a.y[match.from], b.x[match.to], b.y[match.to]]
    }
    return numbers
  }
}

/// One match, around the middle of the picture and in halves of its long side.
struct Point {
  let x: Double
  let y: Double
  let u: Double
  let v: Double
}

/// A flat surface seen from two places: u = (a x + b y + c) / (g x + h y + 1) and alike for v.
enum Homography {
  /// A surface that holds `least` points is drawn in far fewer tries than this, but four noisy
  /// ones do not always give it, so no search ends before.
  private static let fewestTries = 100

  /// The points that agree with the best surface found by RANSAC, null without one. It gives up
  /// once a surface with `least` points would have been drawn.
  static func agreeing(
    _ points: [Point], among: [Int], reach: Double, least: Int, tries: Int,
    random: inout SeededRandom
  ) -> [Int]? {
    if among.count < 4 { return nil }

    return withUnsafeTemporaryAllocation(of: Double.self, capacity: 72) { system in
      points.withUnsafeBufferPointer { points in
        among.withUnsafeBufferPointer { among in
          search(
            points, among, reach: reach, least: least, tries: tries, system: system,
            random: &random)
        }
      }
    }
  }

  /// Tries enough to have drawn four points of `share` of all with 99.5 %.
  private static func enough(_ share: Double, of tries: Int) -> Int {
    let all = log(1 - share * share * share * share)
    return all < 0 ? Int(min(Double(tries), (log(0.005) / all).rounded(.up))) : tries
  }

  private static func search(
    _ points: UnsafeBufferPointer<Point>, _ among: UnsafeBufferPointer<Int>, reach: Double,
    least: Int, tries: Int, system: UnsafeMutableBufferPointer<Double>,
    random: inout SeededRandom
  ) -> [Int]? {
    var best: [Int] = []
    let share = min(1, Double(least) / Double(among.count))
    let longest = share < 1 ? max(min(tries, fewestTries), enough(share, of: tries)) : tries
    var needed = longest
    var attempt = 0
    while attempt < needed {
      attempt += 1
      var sample = (-1, -1, -1, -1)
      var drawn = 0
      while drawn < 4 {
        let one = among[random.next(among.count)]
        if one == sample.0 || one == sample.1 || one == sample.2 || one == sample.3 { continue }
        switch drawn {
        case 0: sample.0 = one
        case 1: sample.1 = one
        case 2: sample.2 = one
        default: sample.3 = one
        }
        drawn += 1
      }
      let four = withUnsafeBytes(of: &sample) { bytes in
        solve(points, bytes.bindMemory(to: Int.self), system)
      }
      guard let surface = four, holds(surface, points, among, reach, moreThan: best.count)
      else { continue }

      best = within(surface, points, among, reach)
      let found = Double(best.count) / Double(among.count)
      if found >= 1 { break }
      needed = min(longest, enough(found, of: tries))
    }

    // Once more from everything that agreed.
    guard best.count >= 4,
      let surface = best.withUnsafeBufferPointer({ solve(points, $0, system) })
    else { return nil }
    let refitted = within(surface, points, among, reach)
    return refitted.count >= best.count ? refitted : best
  }

  @inline(__always)
  private static func fits(_ h: SIMD8<Double>, _ p: Point, _ reach: Double) -> Bool {
    let w = h[6] * p.x + h[7] * p.y + 1
    if w <= 1e-6 { return false }
    let du = (h[0] * p.x + h[1] * p.y + h[2]) / w - p.u
    let dv = (h[3] * p.x + h[4] * p.y + h[5]) / w - p.v
    return du * du + dv * dv <= reach * reach
  }

  /// Whether more than `count` points agree, which ends as soon as they can not.
  private static func holds(
    _ h: SIMD8<Double>, _ points: UnsafeBufferPointer<Point>, _ among: UnsafeBufferPointer<Int>,
    _ reach: Double, moreThan count: Int
  ) -> Bool {
    var misses = among.count - count
    for i in among where !fits(h, points[i], reach) {
      misses -= 1
      if misses <= 0 { return false }
    }
    return misses > 0
  }

  private static func within(
    _ h: SIMD8<Double>, _ points: UnsafeBufferPointer<Point>, _ among: UnsafeBufferPointer<Int>,
    _ reach: Double
  ) -> [Int] {
    among.filter { fits(h, points[$0], reach) }
  }

  /// Least squares over the normal equations of the taken points, exact for four. `system` holds
  /// 8 rows of 9.
  private static func solve(
    _ points: UnsafeBufferPointer<Point>, _ taken: UnsafeBufferPointer<Int>,
    _ system: UnsafeMutableBufferPointer<Double>
  ) -> SIMD8<Double>? {
    system.initialize(repeating: 0)
    func add(_ row: SIMD8<Double>, _ value: Double) {
      for i in 0..<8 where row[i] != 0 {
        for j in 0..<8 { system[9 * i + j] += row[i] * row[j] }
        system[9 * i + 8] += row[i] * value
      }
    }
    for i in taken {
      let p = points[i]
      add(SIMD8(p.x, p.y, 1, 0, 0, 0, -p.u * p.x, -p.u * p.y), p.u)
      add(SIMD8(0, 0, 0, p.x, p.y, 1, -p.v * p.x, -p.v * p.y), p.v)
    }

    for column in 0..<8 {
      var pivot = column
      for row in column + 1..<8 where abs(system[9 * row + column]) > abs(system[9 * pivot + column]) {
        pivot = row
      }
      // Points on a line hold no surface.
      if abs(system[9 * pivot + column]) < 1e-9 { return nil }
      if pivot != column {
        for j in 0..<9 { system.swapAt(9 * column + j, 9 * pivot + j) }
      }
      for row in 0..<8 where row != column {
        let factor = system[9 * row + column] / system[9 * column + column]
        for j in column..<9 { system[9 * row + j] -= factor * system[9 * column + j] }
      }
    }
    var surface = SIMD8<Double>()
    for i in 0..<8 { surface[i] = system[9 * i + 8] / system[9 * i + i] }
    return surface
  }
}
