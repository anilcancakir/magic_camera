#if os(iOS)
  import UIKit
#else
  import Foundation
#endif

/// Keeps the screen from dimming and locking between `keepOn` and `letGo`, both on the main
/// thread. An app that keeps its screen on itself goes on doing so after `letGo`.
final class ScreenHold {
  #if os(iOS)
    private var isHeld = false

    func keepOn() {
      guard !UIApplication.shared.isIdleTimerDisabled else { return }

      UIApplication.shared.isIdleTimerDisabled = true
      isHeld = true
    }

    func letGo() {
      guard isHeld else { return }

      UIApplication.shared.isIdleTimerDisabled = false
      isHeld = false
    }
  #else
    private var activity: NSObjectProtocol?

    func keepOn() {
      guard activity == nil else { return }

      activity = ProcessInfo.processInfo.beginActivity(
        options: .idleDisplaySleepDisabled, reason: "The camera is open.")
    }

    func letGo() {
      activity.map(ProcessInfo.processInfo.endActivity)
      activity = nil
    }
  #endif
}
