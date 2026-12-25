import AVFoundation

#if os(iOS)
  import UIKit
#endif

/// Why a camera closed by itself.
enum Interruption: String {
  case inUse, background, multitasking, disconnected, failed
}

/// Notices of the system, heard on the main thread for as long as this lives.
class Notices {
  private var tokens: [NSObjectProtocol] = []

  func listen(
    _ name: Notification.Name, of object: Any? = nil, _ heard: @escaping (Notification) -> Void
  ) {
    tokens.append(
      NotificationCenter.default.addObserver(
        forName: name, object: object, queue: .main, using: heard))
  }

  deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
}

/// Tells when the system takes a running camera away.
final class InterruptionNotices: Notices {
  init(
    of session: AVCaptureSession, device: AVCaptureDevice,
    onInterruption: @escaping (Interruption) -> Void
  ) {
    super.init()

    listen(AVCaptureDevice.wasDisconnectedNotification) { notice in
      if (notice.object as? AVCaptureDevice)?.uniqueID == device.uniqueID {
        onInterruption(.disconnected)
      }
    }
    listen(AVCaptureSession.runtimeErrorNotification, of: session) { notice in
      onInterruption(Self.cause(of: notice.userInfo?[AVCaptureSessionErrorKey] as? AVError))
    }
    listen(AVCaptureSession.wasInterruptedNotification, of: session) { notice in
      onInterruption(Self.cause(of: notice))
    }
    #if os(iOS)
      // A movie has to end while the system still lets the app write.
      listen(UIApplication.didEnterBackgroundNotification) { _ in onInterruption(.background) }
    #endif
  }

  private static func cause(of error: AVError?) -> Interruption {
    switch error?.code {
    case .deviceWasDisconnected: return .disconnected
    case .deviceInUseByAnotherApplication, .deviceAlreadyUsedByAnotherSession: return .inUse
    default: return .failed
    }
  }

  private static func cause(of notice: Notification) -> Interruption {
    #if os(iOS)
      let reason = (notice.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
        .flatMap(AVCaptureSession.InterruptionReason.init)
      switch reason {
      case .videoDeviceNotAvailableInBackground: return .background
      case .audioDeviceInUseByAnotherClient, .videoDeviceInUseByAnotherClient: return .inUse
      case .videoDeviceNotAvailableWithMultipleForegroundApps: return .multitasking
      default: return .failed
      }
    #else
      return .inUse
    #endif
  }
}

/// Tells once that what took the camera away is over.
///
/// The capture session says that only while it waits to start again by itself, and a
/// closed camera does not wait. So this hears what comes with it: the app is active
/// again after the background, a call or a shared screen, or the camera is plugged in.
final class ResumeNotices: Notices {
  private var onResume: (() -> Void)?
  private var observation: NSKeyValueObservation?

  init(after interruption: Interruption, device: AVCaptureDevice, onResume: @escaping () -> Void) {
    self.onResume = onResume
    super.init()

    switch interruption {
    case .disconnected:
      listen(AVCaptureDevice.wasConnectedNotification) { [weak self] notice in
        if (notice.object as? AVCaptureDevice)?.uniqueID == device.uniqueID { self?.resume() }
      }
    case .background, .inUse, .multitasking:
      #if os(iOS)
        listen(UIApplication.didBecomeActiveNotification) { [weak self] _ in self?.resume() }
        listen(AVAudioSession.interruptionNotification) { [weak self] notice in
          let type = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
          if interruption == .inUse, type == AVAudioSession.InterruptionType.ended.rawValue {
            self?.resume()
          }
        }
      #else
        observation = device.observe(\.isInUseByAnotherApplication) { [weak self] device, _ in
          if !device.isInUseByAnotherApplication {
            DispatchQueue.main.async { self?.resume() }
          }
        }
      #endif
    case .failed: break
    }
  }

  private func resume() {
    onResume?()
    onResume = nil
  }
}
