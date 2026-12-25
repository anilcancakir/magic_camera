import CoreVideo

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// The newest frame, which Flutter fetches on a thread of its own.
final class PictureTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var newest: CVPixelBuffer?
  private var isAnnounced = false

  /// Keeps the frame. Answers whether Flutter has to be told: at most one notice waits
  /// for the main thread, however far it is behind.
  func show(_ buffer: CVPixelBuffer) -> Bool {
    lock.lock()
    defer { lock.unlock() }

    newest = buffer
    guard !isAnnounced else { return false }
    isAnnounced = true
    return true
  }

  /// The notice arrived: the next frame is worth another.
  func announced() {
    lock.lock()
    isAnnounced = false
    lock.unlock()
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }

    return newest.map(Unmanaged.passRetained)
  }
}
