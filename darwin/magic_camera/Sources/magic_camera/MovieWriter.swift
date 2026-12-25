import AVFoundation
import CoreImage

/// Writes frames, and sound when it is given settings for it, into an MP4 with H.264.
///
/// Everything is called on one queue. The first frame decides the size and the turn
/// of the movie; what comes before it is not written.
final class MovieWriter {
  struct Movie {
    let url: URL
    let width: Int
    let height: Int

    /// Milliseconds.
    let duration: Int
  }

  /// Sound that every microphone can give.
  static let plainSound: [String: Any] = [
    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
  ]

  let url: URL

  private let writer: AVAssetWriter
  private let soundSettings: [String: Any]?
  private let limit: CMTime?

  private var frames: AVAssetWriterInputPixelBufferAdaptor?
  private var sound: AVAssetWriterInput?
  private var size = CGSize.zero
  private var angle = 0
  private var start = CMTime.invalid
  private var last = CMTime.invalid
  private var frameDuration = CMTime(value: 1, timescale: 30)
  private lazy var context = CIContext(options: [.cacheIntermediates: false])

  /// Whether the longest duration was reached. Nothing is written after that.
  private(set) var isFull = false

  /// Whether the system stopped the writing, as it does to an app in the background.
  var isBroken: Bool { writer.status == .failed }

  /// `limit` is in milliseconds.
  init(url: URL, soundSettings: [String: Any]? = nil, limit: Int? = nil) throws {
    self.url = url
    self.soundSettings = soundSettings
    self.limit = limit.map { CMTime(value: CMTimeValue($0), timescale: 1000) }
    writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

    // What was written stays playable when the end of the file never gets written.
    writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
  }

  /// Writes the frame, or drops it when the encoder is behind. `angle` is the clockwise
  /// turn that made this frame upright: a later one is turned back to the first, since a
  /// movie cannot change its shape. Throws when the movie cannot begin.
  @discardableResult
  func append(_ frame: CVPixelBuffer, at time: CMTime, angle: Int = 0) throws -> Bool {
    if frames == nil { try begin(with: frame, at: time, angle: angle) }
    guard let frames = frames, writer.status == .writing, !isFull else { return false }

    if let limit = limit, time - start >= limit {
      isFull = true
      return false
    }
    guard !last.isValid || time > last, frames.assetWriterInput.isReadyForMoreMediaData else {
      return false
    }

    let turns = Geometry.quarterTurns(self.angle - angle)
    let isAsStarted =
      turns == 0 && CVPixelBufferGetWidth(frame) & ~1 == Int(size.width)
      && CVPixelBufferGetHeight(frame) & ~1 == Int(size.height)
    guard let written = isAsStarted ? frame : turned(frame, by: turns, for: frames),
      frames.append(written, withPresentationTime: time)
    else { return false }

    if last.isValid { frameDuration = time - last }
    last = time
    return true
  }

  func append(sound sample: CMSampleBuffer) {
    guard let sound = sound, writer.status == .writing, !isFull,
      CMSampleBufferGetPresentationTimeStamp(sample) >= start, sound.isReadyForMoreMediaData
    else { return }

    sound.append(sample)
  }

  /// Ends the file. Answers null, and leaves no file, when nothing in it can be played.
  /// The answer comes on any queue.
  func finish(_ completion: @escaping (Movie?) -> Void) {
    guard writer.status == .writing, last.isValid else {
      completion(salvage())
      return
    }

    var end = last + frameDuration
    if let limit = limit { end = min(end, start + limit) }
    frames?.assetWriterInput.markAsFinished()
    sound?.markAsFinished()
    writer.endSession(atSourceTime: end)
    writer.finishWriting {
      completion(
        self.writer.status == .completed ? self.movie(lasting: end - self.start) : self.salvage())
    }
  }

  /// Ends the writing and leaves no file.
  func cancel() {
    if writer.status == .writing { writer.cancelWriting() }
    Self.delete(url)
  }

  static func delete(_ url: URL) {
    // A file that is not there is what was wanted.
    try? FileManager.default.removeItem(at: url)
  }

  private func begin(with frame: CVPixelBuffer, at time: CMTime, angle: Int) throws {
    // H.264 has no odd sides.
    size = CGSize(
      width: CVPixelBufferGetWidth(frame) & ~1, height: CVPixelBufferGetHeight(frame) & ~1)
    self.angle = angle

    let picture = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Int(size.width),
        AVVideoHeightKey: Int(size.height),
      ])
    picture.expectsMediaDataInRealTime = true
    frames = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: picture,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: CVPixelBufferGetPixelFormatType(frame),
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height),
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
      ])
    writer.add(picture)

    if let settings = soundSettings {
      guard writer.canApply(outputSettings: settings, forMediaType: .audio) else {
        throw PictureError(message: "The sound of this microphone cannot be written.")
      }
      let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
      input.expectsMediaDataInRealTime = true
      writer.add(input)
      sound = input
    }

    guard writer.startWriting() else {
      throw writer.error ?? PictureError(message: "The movie could not begin.")
    }
    writer.startSession(atSourceTime: time)
    start = time
  }

  private func turned(
    _ frame: CVPixelBuffer, by turns: Int, for adaptor: AVAssetWriterInputPixelBufferAdaptor
  ) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    guard let pool = adaptor.pixelBufferPool,
      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
      let target = buffer
    else { return nil }

    let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
    let image = CIImage(cvPixelBuffer: frame).oriented(orientations[turns])
    let scale = CGAffineTransform(
      scaleX: size.width / image.extent.width, y: size.height / image.extent.height)
    context.render(image.transformed(by: scale), to: target)
    return target
  }

  private func movie(lasting duration: CMTime) -> Movie {
    Movie(
      url: url, width: Int(size.width), height: Int(size.height),
      duration: Int((duration.seconds * 1000).rounded()))
  }

  /// What can still be played of a file that never got its end.
  private func salvage() -> Movie? {
    let asset = AVURLAsset(url: url)
    guard last.isValid, asset.isPlayable, !asset.tracks(withMediaType: .video).isEmpty,
      asset.duration > .zero
    else {
      cancel()
      return nil
    }

    return movie(lasting: asset.duration)
  }
}
