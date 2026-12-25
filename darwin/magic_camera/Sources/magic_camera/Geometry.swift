import CoreGraphics

/// The maths between the upright picture (0 to 1, origin top left), its pixels,
/// Vision (origin bottom left) and the sensor.
enum Geometry {
  /// Vision's normalised rectangle as one of the upright picture, and back.
  static func flipped(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
  }

  static func flipped(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: 1 - point.y) }

  /// Where a point of the upright picture is on the sensor, whose picture is turned
  /// clockwise by `angle` degrees to become upright.
  static func sensorPoint(_ point: CGPoint, angle: Int) -> CGPoint {
    switch quarterTurns(angle) {
    case 1: return CGPoint(x: point.y, y: 1 - point.x)
    case 2: return CGPoint(x: 1 - point.x, y: 1 - point.y)
    case 3: return CGPoint(x: 1 - point.y, y: point.x)
    default: return point
    }
  }

  /// Clockwise quarter turns, 0 to 3, also for a negative angle.
  static func quarterTurns(_ angle: Int) -> Int { ((angle / 90) % 4 + 4) % 4 }

  /// The pixels of a photo that `crop` of the shown picture covers, origin top left.
  ///
  /// A photo can have another shape than the video of the same camera, and shows more
  /// at two of its sides then: what the picture did not show is left out.
  static func photoRect(photo: CGSize, picture: CGSize, crop: CGRect?) -> CGRect {
    let scale = min(photo.width / picture.width, photo.height / picture.height)
    let isSameShape =
      abs(photo.width * picture.height / (photo.height * picture.width) - 1) < 0.01
    let shown =
      isSameShape ? photo : CGSize(width: picture.width * scale, height: picture.height * scale)
    let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
    let wanted = (crop ?? unit).intersection(unit)
    let covered = wanted.isEmpty ? unit : wanted

    let left = ((photo.width - shown.width) / 2 + covered.minX * shown.width).rounded()
    let top = ((photo.height - shown.height) / 2 + covered.minY * shown.height).rounded()
    return CGRect(
      x: min(left, photo.width - 1),
      y: min(top, photo.height - 1),
      width: max(1, min((covered.width * shown.width).rounded(), photo.width - left)),
      height: max(1, min((covered.height * shown.height).rounded(), photo.height - top)))
  }

  /// `size` made smaller, never larger, until its long side is `maxSide`.
  static func fitted(_ size: CGSize, maxSide: Int?) -> CGSize {
    let longest = max(size.width, size.height)
    guard let maxSide = maxSide, longest > CGFloat(maxSide) else { return size }

    let scale = CGFloat(maxSide) / longest
    return CGSize(
      width: max(1, (size.width * scale).rounded()),
      height: max(1, (size.height * scale).rounded()))
  }
}
