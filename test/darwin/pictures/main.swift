// Tests how a part of a kept picture becomes a cut-out or a region, on the pictures of
// tool/make_picture_fixtures.py, which the Kotlin half shares. ci.yml has the command; the argument
// is the directory of the fixtures.

import Foundation

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("pictures")

/// A P6 file, whose header is three lines.
func picture(_ name: String) -> Pixels {
  let file = [UInt8](try! Data(contentsOf: fixtures.appendingPathComponent("\(name).ppm")))
  let ends = file.indices.filter { file[$0] == 10 }.prefix(3)
  let size = String(decoding: file[(ends[0] + 1)..<ends[1]], as: UTF8.self).split(separator: " ")
  let rgb = file[(ends[2] + 1)...]
  var bytes: [UInt8] = []
  for at in stride(from: rgb.startIndex, to: rgb.endIndex, by: 3) {
    bytes += [rgb[at], rgb[at + 1], rgb[at + 2], 255]
  }
  return Pixels(width: Int(size[0])!, height: Int(size[1])!, bytes: bytes)
}

func cut(_ whole: Pixels, _ rect: PixelRect) -> Pixels {
  var bytes: [UInt8] = []
  for y in rect.top..<rect.bottom {
    let start = (y * whole.width + rect.left) * 4
    bytes += whole.bytes[start..<(start + rect.width * 4)]
  }
  return Pixels(width: rect.width, height: rect.height, bytes: bytes)
}

/// How many bytes differ, and where the first does.
func difference(_ found: Pixels, _ expected: Pixels) -> String {
  guard found.width == expected.width, found.height == expected.height,
    found.bytes.count == expected.bytes.count
  else { return "\(found.width)x\(found.height), not \(expected.width)x\(expected.height)" }

  let wrong = found.bytes.indices.filter { found.bytes[$0] != expected.bytes[$0] }
  guard let first = wrong.first else { return "" }
  let pixel = first / 4
  return "\(wrong.count) bytes, first at \(pixel % found.width), \(pixel / found.width)"
}

/// As `CASES` of the reference.
let cases: [(name: String, area: PictureArea, turns: Int, mirrored: Bool, drawing: Drawing)] = [
  (
    "cut_out", PictureArea(left: 0.1, top: 0.2, right: 0.8, bottom: 0.9), 1, false,
    Drawing(width: 50, height: 93)
  ),
  (
    "cut_out_mirrored", PictureArea(left: 0, top: 0, right: 0.55, bottom: 0.5), 0, true,
    Drawing(width: 88, height: 60)
  ),
  (
    "region", .whole, 2, false,
    Drawing(
      width: 100, height: 75, pad: 18, line: 1,
      outlines: [
        PixelRect(left: 10, top: 30, right: 40, bottom: 60),
        PixelRect(left: 60, top: 22, right: 96, bottom: 50),
      ],
      plates: [
        Plate(x: 10, y: 64, dot: 2, number: 1), Plate(x: 0, y: 0, dot: 2, number: 12),
      ])
  ),
  (
    "region_turned", PictureArea(left: 0.25, top: 0.125, right: 0.875, bottom: 0.75), 3, true,
    Drawing(
      width: 60, height: 80, pad: 0, line: 2,
      outlines: [PixelRect(left: 12, top: 20, right: 40, bottom: 55)],
      plates: [Plate(x: 2, y: 66, dot: 1, number: 3045)])
  ),
]

let source = picture("source")
for one in cases {
  let rect = one.area.bufferRect(
    turns: one.turns, mirrored: one.mirrored, width: source.width, height: source.height)
  let made = one.drawing.compose(cut(source, rect), turns: one.turns, mirrored: one.mirrored)
  let wrong = difference(made, picture(one.name))
  check(wrong.isEmpty, "\(one.name) is the reference's, pixel for pixel", wrong)
}

// MARK: - Areas

func near(_ one: PictureArea, _ other: PictureArea) -> Bool {
  abs(one.left - other.left) < 1e-9 && abs(one.top - other.top) < 1e-9
    && abs(one.right - other.right) < 1e-9 && abs(one.bottom - other.bottom) < 1e-9
}

let crop = PictureArea(left: 0.5, top: 0.25, right: 0.75, bottom: 0.75)
let inside = PictureArea(left: 0.5, top: 0.375, right: 0.625, bottom: 0.5).within(crop)
check(
  near(inside, PictureArea(left: 0, top: 0.25, right: 0.5, bottom: 0.5)),
  "a part of the whole picture is found in a crop of it", "\(inside)")
let beyond = PictureArea(left: 0.4, top: 0.2, right: 0.9, bottom: 0.5).within(crop)
check(
  near(beyond, PictureArea(left: 0, top: 0, right: 1, bottom: 0.5)), "and cut at its edges",
  "\(beyond)")
check(
  PictureArea(left: 1, top: 1, right: 1, bottom: 1)
    .bufferRect(turns: 0, mirrored: false, width: 10, height: 10)
    == PixelRect(left: 9, top: 9, right: 10, bottom: 10),
  "an empty area still has a pixel")

// MARK: - Sizes

let shrunk = Drawing.fitted(width: 4000, height: 3000, maxSide: 2000)
check(shrunk.width == 2000 && shrunk.height == 1500, "a long side is shrunk to its limit")
let small = Drawing.fitted(width: 400, height: 300, maxSide: 2000)
check(small.width == 400 && small.height == 300, "a small one is not enlarged")

endOfChecks()
