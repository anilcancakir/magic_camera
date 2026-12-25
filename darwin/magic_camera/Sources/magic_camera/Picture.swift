import CoreImage
import Foundation
import ImageIO
import Vision

/// An upright picture to analyse: a frame of the camera or a stored photo.
enum Picture {
  case frame(CVPixelBuffer)
  case photo(CGImage)

  /// The photo in `data`, turned upright as its metadata says. Null when it is no
  /// picture. A larger one is made smaller, since Vision gains nothing from it.
  static func stored(_ data: Data) -> Picture? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 4096,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }

    return .photo(image)
  }

  /// A black one, to load what a detector loads at its first picture.
  static func blank() throws -> Picture {
    var buffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(nil, 320, 320, kCVPixelFormatType_32BGRA, nil, &buffer)
    guard let blank = buffer else {
      throw PictureError(message: "No memory for a picture (\(status)).")
    }

    CVPixelBufferLockBaseAddress(blank, [])
    if let pixels = CVPixelBufferGetBaseAddress(blank) {
      memset(pixels, 0, CVPixelBufferGetDataSize(blank))
    }
    CVPixelBufferUnlockBaseAddress(blank, [])
    return .frame(blank)
  }

  var image: CIImage {
    switch self {
    case .frame(let buffer): return CIImage(cvPixelBuffer: buffer)
    case .photo(let image): return CIImage(cgImage: image)
    }
  }

  func perform(_ request: VNRequest) throws {
    switch self {
    case .frame(let buffer): try VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
    case .photo(let image): try VNImageRequestHandler(cgImage: image).perform([request])
    }
  }
}

struct PictureError: Error {
  let message: String
}

struct JPEGPicture {
  let data: Data
  let width: Int
  let height: Int

  private static let context = CIContext(options: [.cacheIntermediates: false])

  /// `crop` is in pixels of `image`, origin top left. The metadata of the image, its
  /// place included, does not reach the JPEG.
  init(
    _ image: CIImage, crop: CGRect? = nil, maxSide: Int?, quality: Int, mirror: Bool = false
  ) throws {
    let extent = image.extent
    let kept = crop ?? CGRect(origin: .zero, size: extent.size)
    let size = Geometry.fitted(kept.size, maxSide: maxSide)

    // Core Image counts from the bottom left.
    var transform = CGAffineTransform(
      translationX: -(extent.minX + kept.minX), y: -(extent.maxY - kept.maxY)
    )
    .concatenating(
      CGAffineTransform(scaleX: size.width / kept.width, y: size.height / kept.height))
    if mirror {
      transform = transform.concatenating(
        CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0))
    }

    // Without the clamp a scaled edge is blended with nothing.
    let result = image.clampedToExtent()
      .transformed(by: transform, highQualityDownsample: size != kept.size)
      .cropped(to: CGRect(origin: .zero, size: size))
    let lossy = CIImageRepresentationOption(
      rawValue: kCGImageDestinationLossyCompressionQuality as String)

    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let data = Self.context.jpegRepresentation(
        of: result, colorSpace: space, options: [lossy: Double(quality) / 100])
    else { throw PictureError(message: "The picture could not be written as a JPEG.") }

    self.data = data
    width = Int(size.width)
    height = Int(size.height)
  }
}
