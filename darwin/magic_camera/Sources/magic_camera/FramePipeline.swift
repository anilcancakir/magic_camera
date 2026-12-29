import AVFoundation

/// Where every frame and every piece of sound arrives: it shows them, writes them and
/// offers them to the detectors, all on `queue`.
final class FramePipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  AVCaptureAudioDataOutputSampleBufferDelegate
{
  enum MovieEvent {
    case started
    case failed(CameraError)
    case full
    case broken
  }

  let queue = DispatchQueue(label: "magic_camera.frames", qos: .userInteractive)

  /// Set before the camera starts.
  var isFront = false

  /// Called for every frame, on `queue`. Set before the camera starts.
  var onFrame: ((CVPixelBuffer) -> Void)?

  private let countLock = NSLock()
  private var count = 0

  private var detectors: [RunningDetector] = []
  private var movie: MovieWriter?
  private var onMovie: ((MovieEvent) -> Void)?
  private var hasStarted = false
  private var hasEnded = false

  /// How many frames the camera delivered.
  var delivered: Int {
    countLock.lock()
    defer { countLock.unlock() }
    return count
  }

  func use(_ detectors: [RunningDetector], then: @escaping () -> Void) {
    queue.async {
      self.detectors = detectors
      then()
    }
  }

  /// Writes from the next frame on. `onEvent` is called on `queue`.
  func startWriting(_ movie: MovieWriter, onEvent: @escaping (MovieEvent) -> Void) {
    queue.async {
      self.movie = movie
      self.onMovie = onEvent
      self.hasStarted = false
      self.hasEnded = false
    }
  }

  /// Answers null when nothing playable was written.
  func finishWriting(_ completion: @escaping (MovieWriter.Movie?) -> Void) {
    queue.async {
      guard let movie = self.movie else {
        completion(nil)
        return
      }

      self.movie = nil
      self.onMovie = nil
      movie.finish(completion)
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let buffer = CMSampleBufferGetImageBuffer(sample) else {
      movie?.append(sound: sample)
      return
    }

    countLock.lock()
    count += 1
    countLock.unlock()

    let time = CMSampleBufferGetPresentationTimeStamp(sample)
    onFrame?(buffer)
    let angle = connection.turn(isFront: isFront)
    write(buffer, at: time, angle: angle)
    // Those that follow share the one raw frame.
    detectors.takeTurns { $0.offer(buffer, at: time.seconds, angle: angle) }
  }

  private func write(_ buffer: CVPixelBuffer, at time: CMTime, angle: Int) {
    guard let movie = movie, !hasEnded else { return }

    do {
      let isWritten = try movie.append(buffer, at: time, angle: angle)
      if isWritten && !hasStarted {
        hasStarted = true
        onMovie?(.started)
      }
    } catch {
      hasEnded = true
      onMovie?(.failed(.of(error)))
      return
    }

    if movie.isFull || movie.isBroken {
      hasEnded = true
      onMovie?(movie.isFull ? .full : .broken)
    }
  }
}
