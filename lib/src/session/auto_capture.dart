import '../camera_device.dart';
import '../detectors/camera_detector.dart';

/// Which part of the picture a photo keeps.
enum CameraCrop {
  /// The whole picture, also what the view cuts off.
  none,

  /// Exactly what the view shows.
  preview,

  /// The session's `cropWindow`.
  window,
}

/// Takes a photo by itself once [on] has seen something for [hold].
///
/// It fires once, and again only after the thing left. It never fires while a
/// video is recorded: the time then counts from the end of the recording. The
/// photo arrives as an `AutoCaptured` event.
class AutoCapture {
  const AutoCapture({
    required this.on,
    this.hold = const Duration(seconds: 1),
    this.crop = CameraCrop.none,
    this.maxSide,
    this.quality = 90,
    this.flash = CameraFlash.off,
    this.mirror = false,
  });

  /// One of the session's detectors, which may be any but a `FrameSampler`.
  final CameraDetector on;

  final Duration hold;

  /// As in `CameraSession.capture`, like the rest.
  final CameraCrop crop;

  final int? maxSide;
  final int quality;
  final CameraFlash flash;
  final bool mirror;
}
