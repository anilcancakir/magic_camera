import Foundation

/// Lets one frame at a time through to a detector, and not more often than its
/// interval. It starts occupied: the detector leaves once when it is ready.
///
/// Frames come on one queue and are done on another.
final class FrameGate {
  private var interval: TimeInterval
  private let lock = NSLock()
  private var isOccupied = true
  private var lastEntry: TimeInterval?

  init(every: TimeInterval) {
    interval = every
  }

  /// The least time between two frames, which may change while they come.
  var every: TimeInterval {
    get {
      lock.lock()
      defer { lock.unlock() }
      return interval
    }
    set {
      lock.lock()
      interval = newValue
      lock.unlock()
    }
  }

  /// Whether the frame of `time` may go in. One that may not is dropped.
  func enter(at time: TimeInterval) -> Bool {
    lock.lock()
    defer { lock.unlock() }

    guard !isOccupied else { return false }
    if let lastEntry = lastEntry, time - lastEntry < interval { return false }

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
