import 'package:flutter/foundation.dart';

/// Where a session is. Only [CameraLive] has a picture.
@immutable
sealed class CameraPhase {
  const CameraPhase();
}

/// Not started, or stopped by the app.
class CameraIdle extends CameraPhase {
  const CameraIdle();
}

/// Asking for the permission, or waiting for the first frame.
class CameraOpening extends CameraPhase {
  const CameraOpening();
}

/// The picture runs.
class CameraLive extends CameraPhase {
  const CameraLive();
}

/// The camera was taken away. `start()` tries again.
class CameraInterrupted extends CameraPhase {
  const CameraInterrupted(this.reason);

  final CameraInterruption reason;

  @override
  bool operator ==(Object other) =>
      other is CameraInterrupted && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;

  @override
  String toString() => 'CameraInterrupted(${reason.name})';
}

/// The camera was refused. The person has to change it in the settings, unless
/// Android asks once more at the next `start()`. A session that follows the
/// lifecycle opens by itself when they come back with the camera allowed.
class CameraDenied extends CameraPhase {
  const CameraDenied();
}

/// There is no camera to open here.
class CameraUnavailable extends CameraPhase {
  const CameraUnavailable(this.reason, [this.message]);

  final CameraUnavailability reason;

  /// The platform's own words, for a log and not for the person.
  final String? message;

  @override
  bool operator ==(Object other) =>
      other is CameraUnavailable &&
      other.reason == reason &&
      other.message == message;

  @override
  int get hashCode => Object.hash(reason, message);

  @override
  String toString() => 'CameraUnavailable(${reason.name}, $message)';
}

/// What took the camera away.
enum CameraInterruption {
  /// Another session of this app opened the camera.
  replaced,

  /// Another app, or a call, holds the camera.
  inUse,

  /// The app left the screen.
  background,

  /// The app shares the screen where the device allows no camera then.
  multitasking,

  /// The camera was unplugged.
  disconnected,

  failed,
}

/// Why there is no camera to open.
enum CameraUnavailability {
  unsupportedPlatform,

  /// The device has no camera, or not the one asked for.
  noCamera,

  /// The session wants sound and the microphone was refused.
  microphoneDenied,

  failed,
}
