import Foundation

/// Lets one frame at a time through to a detector, and not more often than its
/// interval. It starts occupied: the detector leaves once when it is ready.
///
/// Frames come on one queue and are done on another.
final class FrameGate {
  private let every: TimeInterval
  private let lock = NSLock()
  private var isOccupied = true
  private var lastEntry: TimeInterval?

  init(every: TimeInterval) {
    self.every = every
  }

  /// Whether the frame of `time` may go in. One that may not is dropped.
  func enter(at time: TimeInterval) -> Bool {
    lock.lock()
    defer { lock.unlock() }

    guard !isOccupied else { return false }
    if let lastEntry = lastEntry, time - lastEntry < every { return false }

    isOccupied = true
    lastEntry = time
    return true
  }

  func leave() {
    lock.lock()
    isOccupied = false
    lock.unlock()
  }
}
