import Foundation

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
    a.words.withUnsafeBufferPointer { own in
      b.words.withUnsafeBufferPointer { other in
        for i in 0..<from {
          let first = own[4 * i]
          let second = own[4 * i + 1]
          let third = own[4 * i + 2]
          let fourth = own[4 * i + 3]
          var best = 257
          var next = 257
          var at = 0
          for j in 0..<to {
            var distance =
              (first ^ other[4 * j]).nonzeroBitCount + (second ^ other[4 * j + 1]).nonzeroBitCount
            // Half the bits already say that it is not among the two nearest.
            if distance >= next { continue }
            distance +=
              (third ^ other[4 * j + 2]).nonzeroBitCount
              + (fourth ^ other[4 * j + 3]).nonzeroBitCount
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
      guard
        let agreeing = Homography.agreeing(
          points, among: left, reach: reach / unit, tries: mostTries, random: &random),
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
  /// The points that agree with the best surface found by RANSAC, null without one.
  static func agreeing(
    _ points: [Point], among: [Int], reach: Double, tries: Int, random: inout SeededRandom
  ) -> [Int]? {
    if among.count < 4 { return nil }

    var best: [Int] = []
    var needed = tries
    var attempt = 0
    while attempt < needed {
      attempt += 1
      var sample: [Int] = []
      while sample.count < 4 {
        let one = among[random.next(among.count)]
        if !sample.contains(one) { sample.append(one) }
      }
      guard let surface = solve(points, sample) else { continue }

      let fitting = within(surface, points, among, reach)
      if fitting.count <= best.count { continue }

      best = fitting
      // Enough tries to have drawn four good points with 99.5 %.
      let share = Double(best.count) / Double(among.count)
      if share >= 1 { break }
      let all = log(1 - share * share * share * share)
      if all < 0 { needed = min(tries, Int((log(0.005) / all).rounded(.up))) }
    }

    // Once more from everything that agreed.
    guard best.count >= 4, let surface = solve(points, best) else { return nil }
    let refitted = within(surface, points, among, reach)
    return refitted.count >= best.count ? refitted : best
  }

  private static func within(
    _ h: [Double], _ points: [Point], _ among: [Int], _ reach: Double
  ) -> [Int] {
    among.filter { i in
      let p = points[i]
      let w = h[6] * p.x + h[7] * p.y + 1
      if w <= 1e-6 { return false }
      let du = (h[0] * p.x + h[1] * p.y + h[2]) / w - p.u
      let dv = (h[3] * p.x + h[4] * p.y + h[5]) / w - p.v
      return du * du + dv * dv <= reach * reach
    }
  }

  /// Least squares over the normal equations of the taken points, exact for four.
  private static func solve(_ points: [Point], _ taken: [Int]) -> [Double]? {
    var system = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
    func add(_ row: [Double], _ value: Double) {
      for i in 0..<8 where row[i] != 0 {
        for j in 0..<8 { system[i][j] += row[i] * row[j] }
        system[i][8] += row[i] * value
      }
    }
    for i in taken {
      let p = points[i]
      add([p.x, p.y, 1, 0, 0, 0, -p.u * p.x, -p.u * p.y], p.u)
      add([0, 0, 0, p.x, p.y, 1, -p.v * p.x, -p.v * p.y], p.v)
    }

    for column in 0..<8 {
      var pivot = column
      for row in column + 1..<8 where abs(system[row][column]) > abs(system[pivot][column]) {
        pivot = row
      }
      // Points on a line hold no surface.
      if abs(system[pivot][column]) < 1e-9 { return nil }
      system.swapAt(column, pivot)
      for row in 0..<8 where row != column {
        let factor = system[row][column] / system[column][column]
        for j in column..<9 { system[row][j] -= factor * system[column][j] }
      }
    }
    return (0..<8).map { system[$0][8] / system[$0][$0] }
  }
}
