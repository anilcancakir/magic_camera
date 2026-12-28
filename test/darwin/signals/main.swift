// Tests the signals of a picture, on the same pictures and numbers as SignalsTest.kt. ci.yml has
// the command; the argument is the directory of the fixtures.

import Foundation

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("signals")

func picture(_ name: String) -> Grey {
  let bytes = [UInt8](try! Data(contentsOf: fixtures.appendingPathComponent("\(name).pgm")))
  let header = "P5\n160 120\n255\n".utf8.count
  return Grey(width: 160, height: 120, pixels: (0..<160 * 120).map { Int(bytes[header + $0]) })
}

func near(_ value: Double, _ expected: Double, _ tolerance: Double) -> Bool {
  abs(value - expected) <= tolerance
}

check(near(picture("sharp").brightness, 0.5021, 0.002), "brightness", "\(picture("sharp").brightness)")
check(near(picture("sharp").sharpness, 0.806, 0.005), "a sharp picture", "\(picture("sharp").sharpness)")
check(
  near(picture("blurred").sharpness, 0.302, 0.005), "a blurred picture",
  "\(picture("blurred").sharpness)")
check(near(picture("covered").brightness, 0.0157, 0.002), "a covered lens is dark")
check(
  Grey(width: 16, height: 16, pixels: [Int](repeating: 90, count: 256)).sharpness == 0,
  "a flat picture has no sharpness")

func motion(_ from: String, _ to: String) -> Motion {
  Motion.between(picture(from).pyramid, picture(to).pyramid)
}

let moved = motion("sharp", "moved")
check(
  near(moved.sideways, 0.05, 0.004) && near(moved.up, 4.0 / 120, 0.004)
    && near(moved.scale, 1, 0.005) && near(moved.confidence, 0.71, 0.05),
  "a moved picture", "\(moved)")
let grown = motion("sharp", "scaled")
check(
  near(grown.scale, 1.06, 0.01) && near(grown.sideways, 0, 0.004) && near(grown.up, 0, 0.005),
  "a grown picture", "\(grown)")
let shrunk = motion("sharp", "shrunk")
check(
  near(shrunk.scale, 0.95, 0.01) && near(shrunk.sideways, -6.0 / 160, 0.004)
    && near(shrunk.up, -3.0 / 120, 0.005),
  "a moved and shrunk picture", "\(shrunk)")
check(
  motion("covered", "covered") == .none && motion("sharp", "covered") == .none,
  "nothing to follow on a covered lens")

let halves = Grey.of(width: 640, height: 480, side: 160) { x, _ in x < 320 ? 0 : 200 }
check(
  halves.width == 160 && halves.height == 120 && halves[79, 0] == 0 && halves[80, 119] == 200,
  "a picture becomes grey at the wanted side")

// The sharp picture on the left, the blurred one on the right.
let sharp = picture("sharp")
let blurred = picture("blurred")
let boxes = boxSharpness(
  [0, 0, 0.5, 1, 0.5, 0, 0.5, 1, 0.9, 0.9, 0.3, 0.3], width: 320, height: 120
) { x, y in x < 160 ? sharp[x, y] : blurred[x - 160, y] }
check(
  boxes.count == 3 && near(Double(boxes[0]), sharp.sharpness, 1e-6)
    && near(Double(boxes[1]), blurred.sharpness, 1e-6),
  "each box is as sharp as it is alone", "\(boxes)")
let wide = boxSharpness([0, 0, 1, 1], width: 640, height: 480) { x, y in sharp[x / 4, y / 4] }
check(
  near(Double(wide[0]), sharp.sharpness, 1e-6), "a large one is read from a copy of 160 pixels",
  "\(wide)")

func gravity(_ x: Double, _ y: Double, _ z: Double, _ turns: Int, front: Bool = false) -> [Double] {
  pictureGravity(x: x, y: y, z: z, quarterTurns: turns, isFront: front) ?? []
}

check(
  gravity(0, -9.8, 0, 0) == [0, 1, 0] && gravity(-9.8, 0, 0, 1) == [0, 1, 0]
    && gravity(0, -9.8, 0, 0, front: true) == [0, 1, 0],
  "gravity points down the picture")
check(
  gravity(0, 0, -9.8, 0) == [0, 0, 1] && gravity(0, 0, -9.8, 0, front: true) == [0, 0, -1]
    && gravity(9.8, 0, 0, 0) == [1, 0, 0] && gravity(9.8, 0, 0, 0, front: true) == [-1, 0, 0],
  "gravity into the picture and to its sides")
check(
  near(angleAcross(60, zoom: 1, width: 1920, height: 1080), 60, 1e-9)
    && near(angleAcross(60, zoom: 1, width: 1440, height: 1920), 46.8264, 1e-3)
    && near(angleAcross(60, zoom: 2, width: 1920, height: 1080), 32.2042, 1e-3),
  "the lens angle across the picture")

endOfChecks()
