import CoreVideo
import Foundation

/// The one frame in the camera's own size that is held in the process, 33 MB of a 4K one: a detector
/// that follows analyses it, and Dart then says whether to keep it as a picture.
///
/// It is free, in use by whoever claimed or took it, or held for Dart, which has a second to ask for
/// it. Only a free one is written to.
final class RawFrame {
  static let shared = RawFrame()

  private enum State {
    case free
    case inUse
    case held(follow: Int, frame: Int)
  }

  /// Seconds that a frame waits for Dart, which can be gone.
  private static let longestWait = 1.0

  private let lock = NSLock()
  private var state = State.free

  /// Used again while the frames keep their size.
  private var buffer: CVPixelBuffer?

  /// Whether its memory goes as soon as it is free.
  private var isResting = false

  // MARK: - For the detector

  /// Reserves it for one frame. Who gets it calls `hold` or `release`.
  func claim() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard case .free = state else { return false }

    state = .inUse
    isResting = false
    return true
  }

  /// A copy of `frame`, so that the camera gets its own back at once. Only after a `claim`.
  func copy(_ frame: CVPixelBuffer) throws -> CVPixelBuffer {
    let copy = try room(for: frame)
    CVPixelBufferLockBaseAddress(frame, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
    CVPixelBufferLockBaseAddress(copy, [])
    defer { CVPixelBufferUnlockBaseAddress(copy, []) }
    guard let from = CVPixelBufferGetBaseAddress(frame), let to = CVPixelBufferGetBaseAddress(copy)
    else { throw PictureError(message: "The frame has no pixels.") }

    let fromRow = CVPixelBufferGetBytesPerRow(frame)
    let toRow = CVPixelBufferGetBytesPerRow(copy)
    for y in 0..<CVPixelBufferGetHeight(frame) {
      memcpy(to + y * toRow, from + y * fromRow, min(fromRow, toRow))
    }
    // Its colours are read as the camera means them.
    CVBufferPropagateAttachments(frame, copy)
    return copy
  }

  private func room(for frame: CVPixelBuffer) throws -> CVPixelBuffer {
    let width = CVPixelBufferGetWidth(frame)
    let height = CVPixelBufferGetHeight(frame)
    lock.lock()
    defer { lock.unlock() }
    if let buffer = buffer, CVPixelBufferGetWidth(buffer) == width,
      CVPixelBufferGetHeight(buffer) == height
    {
      return buffer
    }

    // The old one goes before the new one comes.
    buffer = nil
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
    CVPixelBufferCreate(
      nil, width, height, CVPixelBufferGetPixelFormatType(frame), attributes, &buffer)
    guard let made = buffer else { throw PictureError(message: "No memory for a frame.") }
    return made
  }

  /// Holds the claimed one as `frame` of the memory `follow`, until `take` or a second later.
  func hold(for follow: Int, frame: Int) {
    lock.lock()
    state = .held(follow: follow, frame: frame)
    lock.unlock()

    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.longestWait) {
      self.lock.lock()
      defer { self.lock.unlock() }
      if case .held(_, frame) = self.state { self.free() }
    }
  }

  // MARK: - For Dart's answer

  /// The frame held under these numbers, null when it is gone. Who gets it calls `release`.
  func take(for follow: Int, frame: Int) -> CVPixelBuffer? {
    lock.lock()
    defer { lock.unlock() }
    guard case .held(follow, frame) = state else { return nil }

    state = .inUse
    return buffer
  }

  func release() {
    lock.lock()
    defer { lock.unlock() }
    free()
  }

  /// Waits for Dart no longer. One that is in use is released by who uses it.
  func clear() {
    lock.lock()
    defer { lock.unlock() }
    if case .held = state { free() }
  }

  /// Gives its memory back once it is free, as no camera is open. The next claim ends that.
  func rest() {
    lock.lock()
    defer { lock.unlock() }
    isResting = true
    if case .free = state { free() }
  }

  /// Under the lock.
  private func free() {
    state = .free
    if isResting { buffer = nil }
  }
}
