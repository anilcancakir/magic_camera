import 'package:flutter/widgets.dart';

import '../camera_device.dart';
import '../session/camera_session.dart';
import '../session/camera_state.dart';

/// What a slot or the `builder` of a `CameraPage` gets: how things stand, and
/// what the default buttons do.
///
/// An action is null while it cannot be taken, as for a disabled button. A
/// failure of one reaches the page's `onError`.
@immutable
class CameraPageScope {
  const CameraPageScope({
    required this.session,
    required this.state,
    required this.flash,
    required this.close,
    this.toggleTorch,
    this.cycleFlash,
    this.switchCamera,
    this.capture,
    this.toggleRecording,
  });

  final CameraSession session;
  final CameraState state;

  /// How the flash fires for the next photo of the page.
  final CameraFlash flash;

  final VoidCallback close;
  final VoidCallback? toggleTorch;

  /// Off, on, automatic, and off again.
  final VoidCallback? cycleFlash;

  final VoidCallback? switchCamera;

  /// The shutter, off while a video is recorded, since its photo would close
  /// the page.
  final VoidCallback? capture;

  /// Starts a recording, or ends the one that runs.
  final VoidCallback? toggleRecording;
}

/// One part of a `CameraPage` drawn by the app.
typedef CameraSlotBuilder = Widget Function(
  BuildContext context,
  CameraPageScope page,
);
