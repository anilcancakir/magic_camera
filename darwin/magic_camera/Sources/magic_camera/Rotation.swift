import AVFoundation

#if os(iOS)
  import UIKit
  typealias PlatformView = UIView
#else
  import AppKit
  typealias PlatformView = NSView
#endif

/// The clockwise turn, in degrees, that makes a camera's picture upright in the window
/// that shows it. Main thread only.
final class Rotation {
  /// Called when `angle` changed.
  var onChange: ((Int) -> Void)?

  private(set) var angle = 0

  private weak var view: PlatformView?
  private let isFront: Bool
  private var coordinator: AnyObject?
  private var observation: NSKeyValueObservation?

  init(of device: AVCaptureDevice, in view: PlatformView?) {
    self.view = view
    isFront = device.position == .front

    if #available(iOS 17.0, macOS 14.0, *), let layer = view?.layer {
      let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
      self.coordinator = coordinator
      observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview) {
        [weak self] _, _ in
        DispatchQueue.main.async { self?.refresh() }
      }
    }
    angle = current()
  }

  /// What the top of the window is turned from the top of the device: 1 where the device's right
  /// edge is up. 0 on a Mac.
  var quarterTurns: Int {
    #if os(iOS)
      switch orientation {
      case .landscapeRight: return 1
      case .portraitUpsideDown: return 2
      case .landscapeLeft: return 3
      default: return 0
      }
    #else
      return 0
    #endif
  }

  #if os(iOS)
    private var orientation: UIInterfaceOrientation? {
      let scene =
        view?.window?.windowScene
        ?? UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
      return scene?.interfaceOrientation
    }
  #endif

  /// Called for every frame too: before iOS 17 nothing says that a window has turned.
  func refresh() {
    let current = self.current()
    guard current != angle else { return }

    angle = current
    onChange?(current)
  }

  private func current() -> Int {
    if #available(iOS 17.0, macOS 14.0, *),
      let coordinator = coordinator as? AVCaptureDevice.RotationCoordinator
    {
      return Int(coordinator.videoRotationAngleForHorizonLevelPreview)
    }

    #if os(iOS)
      switch orientation {
      case .landscapeRight: return Self.angle(of: .landscapeRight, isFront: isFront)
      case .landscapeLeft: return Self.angle(of: .landscapeLeft, isFront: isFront)
      case .portraitUpsideDown: return Self.angle(of: .portraitUpsideDown, isFront: isFront)
      default: return Self.angle(of: .portrait, isFront: isFront)
      }
    #else
      return 0
    #endif
  }

  #if os(iOS)
    /// The sensor of the front camera lies the other way round in the device.
    static func angle(of orientation: AVCaptureVideoOrientation, isFront: Bool) -> Int {
      switch orientation {
      case .landscapeRight: return isFront ? 180 : 0
      case .landscapeLeft: return isFront ? 0 : 180
      case .portraitUpsideDown: return 270
      default: return 90
      }
    }
  #endif
}

extension AVCaptureConnection {
  /// Delivers the picture turned clockwise by `angle` degrees and never mirrored.
  func turn(to angle: Int, isFront: Bool) {
    if isVideoMirroringSupported {
      automaticallyAdjustsVideoMirroring = false
      isVideoMirrored = false
    }

    if #available(iOS 17.0, macOS 14.0, *) {
      if isVideoRotationAngleSupported(CGFloat(angle)) { videoRotationAngle = CGFloat(angle) }
      return
    }
    #if os(iOS)
      let orientations: [AVCaptureVideoOrientation] = [
        .portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight,
      ]
      if isVideoOrientationSupported,
        let orientation = orientations.first(where: {
          Rotation.angle(of: $0, isFront: isFront) == angle
        })
      {
        videoOrientation = orientation
      }
    #endif
  }

  /// The turn that the frames of this connection have now.
  func turn(isFront: Bool) -> Int {
    if #available(iOS 17.0, macOS 14.0, *) { return Int(videoRotationAngle) }

    #if os(iOS)
      return Rotation.angle(of: videoOrientation, isFront: isFront)
    #else
      return 0
    #endif
  }
}
