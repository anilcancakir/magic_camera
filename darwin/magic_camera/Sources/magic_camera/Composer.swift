import Foundation

// How a part of a kept picture becomes a cut-out or a region, without a graphics library.
// tool/make_picture_fixtures.py is the reference, pixel for pixel; Composer.kt does the same.

/// A picture of 8 bit red, green, blue and alpha, row by row from its top left.
struct Pixels {
  let width: Int
  let height: Int
  var bytes: [UInt8]
}

/// A rectangle in whole pixels.
struct PixelRect: Equatable {
  let left: Int
  let top: Int
  let right: Int
  let bottom: Int

  var width: Int { right - left }
  var height: Int { bottom - top }
}

/// The number plate of one mark: its top left corner, the size of one dot of its digits and the
/// number.
struct Plate {
  let x: Int
  let y: Int
  let dot: Int
  let number: Int
}

/// A part of an upright, unmirrored picture, from 0 to 1.
struct PictureArea {
  let left: Double
  let top: Double
  let right: Double
  let bottom: Double

  static let whole = PictureArea(left: 0, top: 0, right: 1, bottom: 1)

  /// The same place as a part of `picture`, which is itself a part, cut at its edges.
  func within(_ picture: PictureArea) -> PictureArea {
    func share(_ value: Double, _ start: Double, _ end: Double) -> Double {
      min(max((value - start) / (end - start), 0), 1)
    }
    return PictureArea(
      left: share(left, picture.left, picture.right),
      top: share(top, picture.top, picture.bottom),
      right: share(right, picture.left, picture.right),
      bottom: share(bottom, picture.top, picture.bottom))
  }

  /// The whole pixels that show this in a buffer of `width` by `height`, which becomes upright by
  /// `turns` clockwise quarters and a flip when it is mirrored.
  func bufferRect(turns: Int, mirrored: Bool, width: Int, height: Int) -> PixelRect {
    var area =
      mirrored ? PictureArea(left: 1 - right, top: top, right: 1 - left, bottom: bottom) : self
    // Back into the buffer: turned on clockwise until it has come round.
    for _ in 0..<(4 - turns) % 4 {
      area = PictureArea(
        left: 1 - area.bottom, top: area.left, right: 1 - area.top, bottom: area.right)
    }
    func first(_ share: Double, _ length: Int) -> Int {
      min(max(Int((share * Double(length) + 1e-6).rounded(.down)), 0), length - 1)
    }
    func end(_ share: Double, _ length: Int, after first: Int) -> Int {
      min(max(Int((share * Double(length) - 1e-6).rounded(.up)), first + 1), length)
    }
    let x = first(area.left, width)
    let y = first(area.top, height)
    return PixelRect(
      left: x, top: y, right: end(area.right, width, after: x),
      bottom: end(area.bottom, height, after: y))
  }
}

/// What to make of a part: it is scaled to `width` by `height` and drawn `pad` pixels below the top
/// of the answer, then marked. The marks are in pixels of the answer.
struct Drawing {
  let width: Int
  let height: Int
  var pad = 0

  /// The thickness of an outline's dark edges; its light line is twice that.
  var line = 1
  var outlines: [PixelRect] = []
  var plates: [Plate] = []

  /// The size of a part whose long side is shrunk to at most `maxSide`, never enlarged.
  static func fitted(width: Int, height: Int, maxSide: Int) -> Drawing {
    let long = max(width, height)
    guard long > maxSide else { return Drawing(width: width, height: height) }

    let scale = Double(maxSide) / Double(long)
    return Drawing(
      width: max(1, Int((Double(width) * scale).rounded())),
      height: max(1, Int((Double(height) * scale).rounded())))
  }

  /// `part` of the buffer turned clockwise by `turns` quarters, flipped when it is mirrored, scaled
  /// and marked.
  func compose(_ part: Pixels, turns: Int, mirrored: Bool) -> Pixels {
    var picture = Pixels(
      width: width, height: height + pad,
      bytes: [UInt8](repeating: 0, count: width * (height + pad) * 4))
    draw(part, turns: turns, mirrored: mirrored, into: &picture)
    for y in 0..<pad {
      for x in 0..<width { picture.bytes[(y * width + x) * 4 + 3] = 255 }
    }

    for box in outlines {
      picture.ring(around: box, from: 0, to: line, Pixels.dark)
      picture.ring(around: box, from: line, to: 3 * line, Pixels.light)
      picture.ring(around: box, from: 3 * line, to: 4 * line, Pixels.dark)
    }
    for plate in plates { picture.draw(plate) }
    return picture
  }

  /// Each pixel is the rounded mean of the whole pixels of the part that it starts in. The part is
  /// read turned rather than turned first, which would need the memory of another one.
  private func draw(_ part: Pixels, turns: Int, mirrored: Bool, into picture: inout Pixels) {
    // 1. Where the upright part's top left lies in the bytes, and a step right and down in it.
    let right = 4
    let down = part.width * 4
    let lastX = (part.width - 1) * right
    let lastY = (part.height - 1) * down
    var (start, across, along) = [
      (0, right, down), (lastY, -down, right), (lastX + lastY, -right, -down),
      (lastX, down, -right),
    ][turns % 4]
    let isTurned = turns % 2 == 1
    let uprightWidth = isTurned ? part.height : part.width
    let uprightHeight = isTurned ? part.width : part.height
    if mirrored {
      start += (uprightWidth - 1) * across
      across = -across
    }

    // 2. The pixels of the part under each column and row.
    func spans(_ count: Int, of length: Int) -> [Range<Int>] {
      (0..<count).map { at in
        let first = at * length / count
        return first..<max(first + 1, (at + 1) * length / count)
      }
    }
    let columns = spans(width, of: uprightWidth)
    let rows = spans(height, of: uprightHeight)

    // 3. Their means.
    part.bytes.withUnsafeBufferPointer { from in
      picture.bytes.withUnsafeMutableBufferPointer { to in
        var place = pad * width * 4
        for row in rows {
          for column in columns {
            var red = 0
            var green = 0
            var blue = 0
            for v in row {
              var at = start + v * along + column.lowerBound * across
              for _ in column {
                red &+= Int(from[at])
                green &+= Int(from[at + 1])
                blue &+= Int(from[at + 2])
                at += across
              }
            }
            let count = row.count * column.count
            to[place] = UInt8((red + count / 2) / count)
            to[place + 1] = UInt8((green + count / 2) / count)
            to[place + 2] = UInt8((blue + count / 2) / count)
            to[place + 3] = 255
            place += 4
          }
        }
      }
    }
  }
}

extension Pixels {
  fileprivate static let dark: UInt8 = 0
  fileprivate static let light: UInt8 = 255

  /// 5 by 7 dots, a row per number, the highest bit at the left.
  private static let digits: [[Int]] = [
    [14, 17, 19, 21, 25, 17, 14],
    [4, 12, 4, 4, 4, 4, 14],
    [14, 17, 1, 2, 4, 8, 31],
    [31, 2, 4, 2, 1, 17, 14],
    [2, 6, 10, 18, 31, 2, 2],
    [31, 16, 30, 1, 1, 17, 14],
    [6, 8, 16, 30, 17, 17, 14],
    [31, 1, 2, 4, 8, 8, 8],
    [14, 17, 17, 14, 17, 17, 14],
    [14, 17, 17, 15, 1, 2, 12],
  ]

  private mutating func fill(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int, _ grey: UInt8) {
    let columns = (from: max(left, 0), to: min(right, width))
    guard columns.from < columns.to else { return }

    for y in stride(from: max(top, 0), to: min(bottom, height), by: 1) {
      for x in columns.from..<columns.to {
        let at = (y * width + x) * 4
        bytes[at] = grey
        bytes[at + 1] = grey
        bytes[at + 2] = grey
      }
    }
  }

  /// The pixels more than `inner` and at most `outer` outside of `box`.
  fileprivate mutating func ring(
    around box: PixelRect, from inner: Int, to outer: Int, _ grey: UInt8
  ) {
    let left = box.left - outer
    let right = box.right + outer
    fill(left, box.top - outer, right, box.top - inner, grey)
    fill(left, box.bottom + inner, right, box.bottom + outer, grey)
    fill(left, box.top - inner, box.left - inner, box.bottom + inner, grey)
    fill(box.right + inner, box.top - inner, right, box.bottom + inner, grey)
  }

  fileprivate mutating func draw(_ plate: Plate) {
    let (x, y, dot) = (plate.x, plate.y, plate.dot)
    let text = String(plate.number)
    let right = x + (6 * text.count + 1) * dot
    let bottom = y + 9 * dot
    let edge = max(1, dot / 2)
    fill(x, y, right, bottom, Self.dark)
    fill(x + edge, y + edge, right - edge, bottom - edge, Self.light)
    for (place, digit) in text.compactMap(\.wholeNumberValue).enumerated() {
      for (row, bits) in Self.digits[digit].enumerated() {
        for column in 0..<5 where bits & (16 >> column) != 0 {
          let left = x + (1 + 6 * place + column) * dot
          fill(left, y + (1 + row) * dot, left + dot, y + (2 + row) * dot, Self.dark)
        }
      }
    }
  }
}
