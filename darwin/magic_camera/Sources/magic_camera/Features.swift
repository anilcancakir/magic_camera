import Foundation

// Corners and what they look like, without the camera. Features.kt has the same constants, the
// same sampling pattern and the same arithmetic, and both are tested on the pictures of
// test/fixtures/links with the same numbers.

/// The corners of one picture, the strongest first. Places are parts of the picture.
struct Features {
  var x: [Float] = []
  var y: [Float] = []

  /// Two vectors, 256 bits, a corner: each lies on 16 bytes, as the distance loop reads them.
  var words: [SIMD2<UInt64>] = []

  var count: Int { x.count }
}

/// The same numbers on both platforms from the same seed.
struct SeededRandom {
  private var state: UInt64

  init(seed: UInt64) {
    state = seed
  }

  /// From 0 to below `bound`.
  mutating func next(_ bound: Int) -> Int {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Int((state >> 33) % UInt64(bound))
  }
}

/// All bits of every lane of `mask` that holds. The standard library's own choosing between two
/// vectors runs lane by lane.
@inline(__always)
private func lanes(_ mask: SIMDMask<SIMD16<Int8>>) -> SIMD16<UInt8> {
  unsafeBitCast(mask, to: SIMD16<UInt8>.self)
}

@inline(__always)
private func isEmpty(_ vector: SIMD16<UInt8>) -> Bool {
  let halves = unsafeBitCast(vector, to: SIMD2<UInt64>.self)
  return halves[0] | halves[1] == 0
}

/// The long side of the grey copy that features are read from.
let featureSide = 640

enum FeatureReader {
  private static let most = 600
  private static let fastThreshold = 8
  private static let levels = 8
  private static let levelScale = 1.2

  /// No corner nearer the edge: the turned pattern and its blur reach that far.
  private static let border = 19

  private static let orientationReach = 15
  private static let turns = 30
  private static let blurReach = 2
  private static let patternSeed: UInt64 = 0x6d61_6769_63

  /// 256 pairs of places around a corner, as x1, y1, x2, y2, denser near the middle.
  static let pattern: [Int] = {
    var random = SeededRandom(seed: patternSeed)
    func place() -> Int { random.next(9) + random.next(9) + random.next(9) - 12 }
    var numbers: [Int] = []
    while numbers.count < 1024 {
      let pair = [place(), place(), place(), place()]
      if pair[0] != pair[2] || pair[1] != pair[3] { numbers += pair }
    }
    return numbers
  }()

  /// The pattern turned in steps of 12 degrees.
  private static let turned: [[Int]] = (0..<turns).map { turn in
    let angle = Double(turn) * 2 * Double.pi / Double(turns)
    let cosine = cos(angle)
    let sine = sin(angle)
    var numbers = [Int](repeating: 0, count: pattern.count)
    for i in stride(from: 0, to: pattern.count, by: 2) {
      let x = Double(pattern[i])
      let y = Double(pattern[i + 1])
      numbers[i] = Int((x * cosine - y * sine + 0.5).rounded(.down))
      numbers[i + 1] = Int((x * sine + y * cosine + 0.5).rounded(.down))
    }
    return numbers
  }

  /// The half width of the orientation circle in each of its rows.
  private static let circle: [Int] = (0...orientationReach).map {
    Int(Double(orientationReach * orientationReach - $0 * $0).squareRoot())
  }

  private static let ringX = [0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1]
  private static let ringY = [-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3]

  private struct Corner {
    let response: Double
    let level: Int
    let x: Int
    let y: Int
    let words: (UInt64, UInt64, UInt64, UInt64)
  }

  static func read(_ grey: Grey) -> Features {
    var corners: [Corner] = []
    var pixels = grey.pixels.map { Int32($0) }
    var width = grey.width
    var height = grey.height

    // Each level gets its share of the corners by its width.
    let shrink = 1 / levelScale
    var share = Double(most) * (1 - shrink) / (1 - pow(shrink, Double(levels)))
    for level in 0..<levels {
      if level > 0 {
        let scale = pow(levelScale, Double(level))
        let nextWidth = Int((Double(grey.width) / scale + 0.5).rounded(.down))
        let nextHeight = Int((Double(grey.height) / scale + 0.5).rounded(.down))
        pixels = resized(pixels, width, height, nextWidth, nextHeight)
        width = nextWidth
        height = nextHeight
      }
      if width <= 2 * border || height <= 2 * border { break }

      corners += read(
        pixels, width: width, height: height, level: level, quota: Int((share + 0.5).rounded(.down)))
      share *= shrink
    }

    corners.sort {
      if $0.response != $1.response { return $0.response > $1.response }
      if $0.level != $1.level { return $0.level < $1.level }
      return $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x
    }

    var found = Features()
    for corner in corners.prefix(most) {
      let scale = pow(levelScale, Double(corner.level))
      let levelWidth = (Double(grey.width) / scale + 0.5).rounded(.down)
      let levelHeight = (Double(grey.height) / scale + 0.5).rounded(.down)
      found.x.append(Float((Double(corner.x) + 0.5) / levelWidth))
      found.y.append(Float((Double(corner.y) + 0.5) / levelHeight))
      found.words.append(SIMD2(corner.words.0, corner.words.1))
      found.words.append(SIMD2(corner.words.2, corner.words.3))
    }
    return found
  }

  /// Bilinear, in steps of 1/2048, so that no platform rounds otherwise.
  private static func resized(
    _ pixels: [Int32], _ width: Int, _ height: Int, _ outWidth: Int, _ outHeight: Int
  ) -> [Int32] {
    let columns: [(Int, Int, Int32)] = (0..<outWidth).map {
      let at = max(0, (2 * $0 + 1) * width * 1024 / outWidth - 1024)
      let first = min(at >> 11, width - 1)
      return (first, min(first + 1, width - 1), Int32(at & 2047))
    }
    let count = outWidth * outHeight
    return pixels.withUnsafeBufferPointer { image in
      columns.withUnsafeBufferPointer { columns in
        [Int32](unsafeUninitializedCapacity: count) { out, made in
          for y in 0..<outHeight {
            let at = max(0, (2 * y + 1) * height * 1024 / outHeight - 1024)
            let first = min(at >> 11, height - 1)
            let top = first * width
            let bottom = min(first + 1, height - 1) * width
            let down = Int32(at & 2047)
            for x in 0..<outWidth {
              let (left, right, across) = columns[x]
              let upper = image[top + left] &* (2048 &- across) &+ image[top + right] &* across
              let lower = image[bottom + left] &* (2048 &- across) &+ image[bottom + right] &* across
              // Swift binds a shift tighter than a product.
              let value = (upper >> 4) &* (2048 &- down) &+ (lower >> 4) &* down &+ (1 << 17)
              out[y * outWidth + x] = value >> 18
            }
          }
          made = count
        }
      }
    }
  }

  private static func read(
    _ pixels: [Int32], width: Int, height: Int, level: Int, quota: Int
  ) -> [Corner] {
    pixels.withUnsafeBufferPointer { image in
      let scores = fast(image, width: width, height: height)

      // 1. Only a corner stronger than those around it counts.
      var strong: [(score: Int32, x: Int, y: Int)] = []
      scores.withUnsafeBufferPointer { score in
        for y in border..<height - border {
          for x in border..<width - border {
            let at = y * width + x
            let own = score[at]
            if own == 0 { continue }
            if own <= score[at - width - 1] || own <= score[at - width]
              || own <= score[at - width + 1] || own <= score[at - 1]
              || own < score[at + 1] || own < score[at + width - 1]
              || own < score[at + width] || own < score[at + width + 1]
            {
              continue
            }
            strong.append((own, x, y))
          }
        }
      }

      // 2. The level's share, the ones most like a corner and not an edge. The costly measure is
      // taken of twice the share only, the clearest ones.
      strong.sort {
        if $0.score != $1.score { return $0.score > $1.score }
        return $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x
      }
      var found = strong.prefix(2 * quota).map {
        (response: harris(image, width: width, x: $0.x, y: $0.y), x: $0.x, y: $0.y)
      }
      found.sort {
        if $0.response != $1.response { return $0.response > $1.response }
        return $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x
      }
      let kept = found.prefix(quota)

      // 3. What each looks like, turned as the light around it lies.
      let smooth = blurred(image, width: width, height: height)
      return smooth.withUnsafeBufferPointer { light in
        kept.map { corner in
          let pattern = turned[turn(image, width: width, x: corner.x, y: corner.y)]
          let words = pattern.withUnsafeBufferPointer { places -> (UInt64, UInt64, UInt64, UInt64) in
            func word(_ start: Int) -> UInt64 {
              var bits: UInt64 = 0
              for bit in 0..<64 {
                let at = start + 4 * bit
                let first = (corner.y + places[at + 1]) * width + corner.x + places[at]
                let second = (corner.y + places[at + 3]) * width + corner.x + places[at + 2]
                if light[first] < light[second] { bits |= 1 << UInt64(bit) }
              }
              return bits
            }
            return (word(0), word(256), word(512), word(768))
          }
          return Corner(
            response: corner.response, level: level, x: corner.x, y: corner.y, words: words)
        }
      }
    }
  }

  /// FAST 9 of 16: the sum of what the ring differs beyond the threshold, 0 for no corner.
  /// Sixteen pixels are looked at at once, and the sum is taken of the corners only.
  private static func fast(_ image: UnsafeBufferPointer<Int32>, width: Int, height: Int) -> [Int32] {
    let offsets = (0..<16).map { ringY[$0] * width + ringX[$0] }
    let threshold = Int32(fastThreshold)
    let bytes = image.map { UInt8(truncatingIfNeeded: $0) }
    var scores = [Int32](repeating: 0, count: width * height)
    let first = border - 1
    let end = width - border + 1
    offsets.withUnsafeBufferPointer { ring in
      bytes.withUnsafeBytes { raw in
        scores.withUnsafeMutableBufferPointer { scores in
          let base = raw.baseAddress!
          @inline(__always)
          func load(_ at: Int) -> SIMD16<UInt8> {
            base.loadUnaligned(fromByteOffset: at, as: SIMD16<UInt8>.self)
          }

          for y in border - 1..<height - border + 1 {
            var x = first
            while x < end {
              // The last block of a row ends on its end, over pixels that were looked at.
              let left = min(x, end - 16)
              x = left + 16
              let at = y * width + left
              let centre = load(at)
              let step = SIMD16<UInt8>(repeating: UInt8(fastThreshold))
              let most = SIMD16<UInt8>(repeating: UInt8(255 - fastThreshold))
              // Held inside 0...255, where nothing is brighter or darker than the edge.
              let high = step &+ ((centre & lanes(centre .< most)) | (most & lanes(centre .>= most)))
              let low = ((centre & lanes(centre .> step)) | (step & lanes(centre .<= step))) &- step

              // Nine in a row hold one of any two opposite ring points.
              let north = load(at + ring[0])
              let south = load(at + ring[8])
              let east = load(at + ring[4])
              let west = load(at + ring[12])
              let bright =
                (lanes(north .> high) | lanes(south .> high))
                & (lanes(east .> high) | lanes(west .> high))
              let dim =
                (lanes(north .< low) | lanes(south .< low))
                & (lanes(east .< low) | lanes(west .< low))
              if isEmpty(bright | dim) { continue }

              // The length of the run of brighter and of darker points, and its longest.
              var light = SIMD16<UInt8>()
              var dark = SIMD16<UInt8>()
              var found = SIMD16<UInt8>()
              let one = SIMD16<UInt8>(repeating: 1)
              let eight = SIMD16<UInt8>(repeating: 8)
              for i in 0..<24 {
                let value = load(at + ring[i & 15])
                light = (light &+ one) & lanes(value .> high)
                dark = (dark &+ one) & lanes(value .< low)
                found |= lanes(light .> eight) | lanes(dark .> eight)
              }
              if isEmpty(found) { continue }

              for lane in 0..<16 where found[lane] != 0 {
                let spot = at + lane
                let above = image[spot] + threshold
                let below = image[spot] - threshold
                var sum: Int32 = 0
                for i in 0..<16 {
                  let value = image[spot + ring[i]]
                  if value > above {
                    sum += value - above
                  } else if value < below {
                    sum += below - value
                  }
                }
                scores[spot] = sum
              }
            }
          }
        }
      }
    }
    return scores
  }

  /// Harris' measure over 7 by 7 pixels.
  private static func harris(
    _ image: UnsafeBufferPointer<Int32>, width: Int, x: Int, y: Int
  ) -> Double {
    var across = 0
    var down = 0
    var both = 0
    for row in y - 3...y + 3 {
      for column in x - 3...x + 3 {
        let at = row * width + column
        let dx =
          Int(image[at - width + 1] - image[at - width - 1])
          + 2 * Int(image[at + 1] - image[at - 1])
          + Int(image[at + width + 1] - image[at + width - 1])
        let dy =
          Int(image[at + width - 1] - image[at - width - 1])
          + 2 * Int(image[at + width] - image[at - width])
          + Int(image[at + width + 1] - image[at - width + 1])
        across += dx * dx
        down += dy * dy
        both += dx * dy
      }
    }
    let trace = Double(across) + Double(down)
    return Double(across) * Double(down) - Double(both) * Double(both) - 0.04 * trace * trace
  }

  /// The turn step towards the brighter half of the circle around the corner.
  private static func turn(
    _ image: UnsafeBufferPointer<Int32>, width: Int, x: Int, y: Int
  ) -> Int {
    var right = 0
    var below = 0
    for row in -orientationReach...orientationReach {
      let half = circle[abs(row)]
      let at = (y + row) * width + x
      for column in -half...half {
        let value = Int(image[at + column])
        right += column * value
        below += row * value
      }
    }
    let angle = atan2(Double(below), Double(right))
    let step = Int((angle / (2 * Double.pi / Double(turns)) + 0.5).rounded(.down))
    return (step + turns) % turns
  }

  /// The sum of the 5 by 5 pixels around each one.
  private static func blurred(
    _ image: UnsafeBufferPointer<Int32>, width: Int, height: Int
  ) -> [Int32] {
    let count = width * height
    let rows = [Int32](unsafeUninitializedCapacity: count) { row, made in
      row.initialize(repeating: 0)
      for y in 0..<height {
        for x in blurReach..<width - blurReach {
          let at = y * width + x
          row[at] = image[at - 2] &+ image[at - 1] &+ image[at] &+ image[at + 1] &+ image[at + 2]
        }
      }
      made = count
    }
    return rows.withUnsafeBufferPointer { row in
      [Int32](unsafeUninitializedCapacity: count) { sum, made in
        sum.initialize(repeating: 0)
        for y in blurReach..<height - blurReach {
          for x in 0..<width {
            let at = y * width + x
            sum[at] =
              row[at - 2 * width] &+ row[at - width] &+ row[at] &+ row[at + width]
              &+ row[at + 2 * width]
          }
        }
        made = count
      }
    }
  }
}
