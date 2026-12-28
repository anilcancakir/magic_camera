/// Why a camera did not do what it was asked.
enum CameraFailure {
  /// The person or the device's policy refused the camera.
  denied,

  /// The device has no camera, or not the one asked for.
  noCamera,

  /// Another app holds the camera.
  inUse,

  /// Sound was asked for without the permission. Nothing was started.
  microphoneDenied,

  /// This platform or this camera cannot do it.
  unsupported,

  /// The camera closed before it was done.
  interrupted,

  /// The camera is still doing the last thing it was asked.
  busy,

  /// The app was built without the library that this needs.
  missingLibrary,

  /// Anything else; [CameraException.message] has the platform's own words.
  failed,
}

/// Thrown by a call on a camera that could not be carried out.
class CameraException implements Exception {
  const CameraException(this.failure, [this.message]);

  final CameraFailure failure;

  /// The platform's own words, for a log and not for the person.
  final String? message;

  @override
  String toString() => message == null
      ? 'CameraException(${failure.name})'
      : 'CameraException(${failure.name}): $message';
}
