// Tests Geometry.swift and FrameGate.swift. ci.yml has the command.

import CoreGraphics
import Foundation

func near(_ a: CGRect, _ b: CGRect) -> Bool {
  abs(a.minX - b.minX) < 0.001 && abs(a.minY - b.minY) < 0.001
    && abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001
}

func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 0.001 }

// MARK: - Coordinates

check(
  near(
    Geometry.flipped(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)),
    CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.4)),
  "a rectangle of Vision is counted from the top")

let topLeft = CGPoint(x: 0.1, y: 0.2)
check(near(Geometry.sensorPoint(topLeft, angle: 0), topLeft), "an unturned sensor is the picture")
check(
  near(Geometry.sensorPoint(topLeft, angle: 90), CGPoint(x: 0.2, y: 0.9)),
  "a point of a portrait picture is found on the sensor")
check(
  near(Geometry.sensorPoint(topLeft, angle: 180), CGPoint(x: 0.9, y: 0.8)),
  "a point of an upside down sensor")
check(
  near(Geometry.sensorPoint(topLeft, angle: 270), CGPoint(x: 0.8, y: 0.1)),
  "a point of a portrait picture held upside down")
check(
  [0, 90, 360, -90, -180].map(Geometry.quarterTurns) == [0, 1, 0, 3, 2],
  "a negative angle turns the other way")

// MARK: - Crop

let portrait = CGSize(width: 1080, height: 1920)
check(
  Geometry.photoRect(
    photo: CGSize(width: 2268, height: 4032), picture: portrait, crop: nil)
    == CGRect(x: 0, y: 0, width: 2268, height: 4032),
  "without a crop the whole photo is kept")
check(
  Geometry.photoRect(
    photo: CGSize(width: 2160, height: 3840), picture: portrait,
    crop: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25))
    == CGRect(x: 540, y: 1920, width: 1080, height: 960),
  "a crop is taken in the pixels of the photo")
check(
  Geometry.photoRect(photo: CGSize(width: 3000, height: 4000), picture: portrait, crop: nil)
    == CGRect(x: 375, y: 0, width: 2250, height: 4000),
  "what the picture did not show is not in the photo")
check(
  Geometry.photoRect(
    photo: portrait, picture: portrait, crop: CGRect(x: 0.5, y: -0.5, width: 1, height: 1))
    == CGRect(x: 540, y: 0, width: 540, height: 960),
  "a crop that leaves the picture is cut off")

// MARK: - Size

check(
  Geometry.fitted(CGSize(width: 3000, height: 4000), maxSide: 1000)
    == CGSize(width: 750, height: 1000),
  "a large photo is made smaller")
check(
  Geometry.fitted(CGSize(width: 300, height: 400), maxSide: 1000)
    == CGSize(width: 300, height: 400),
  "a small photo is not made larger")

// MARK: - The gate

let gate = FrameGate(every: 0.1)
check(!gate.enter(at: 0), "no frame goes in before the detector is ready")
gate.leave()
check(gate.enter(at: 1), "the first frame goes in")
check(!gate.enter(at: 2), "a second one does not while the first is in")
gate.leave()
check(!gate.enter(at: 1.05), "nor one before the interval is over")
check(gate.enter(at: 1.1), "the next one after the interval does")

// Three detectors that need the same thing, of which each frame has one.
var waiting = ["a", "b", "c"]
let served = (0..<6).map { _ -> String in
  var taken: String?
  waiting.takeTurns { one in
    guard taken == nil else { return false }
    taken = one
    return true
  }
  return taken!
}
check(served == ["a", "b", "c", "a", "b", "c"], "each has its turn", "\(served)")
waiting.takeTurns { _ in false }
check(waiting == ["a", "b", "c"], "who got nothing keeps its place", "\(waiting)")

endOfChecks()
