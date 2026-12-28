import 'package:flutter/foundation.dart';

/// Which way a camera looks. A webcam or a camera on a cable is [external].
enum CameraLens { front, back, external }

/// How large the picture is that a session asks the device for. [max] is the
/// largest the device gives, which costs power and heat.
enum CameraResolution { medium, high, max }

/// What a person is asked for. The microphone is for videos with sound only.
enum CameraPermissionKind { camera, microphone }

/// [undetermined] means that the person was not asked yet.
enum CameraPermission { granted, denied, undetermined }

/// How the flash fires for one photo. The steady light is the torch.
enum CameraFlash { off, on, auto }

/// One camera of the device.
@immutable
class CameraDevice {
  const CameraDevice({
    required this.id,
    required this.name,
    required this.lens,
  });

  /// The system's own id, stable while the camera stays connected.
  final String id;

  final String name;
  final CameraLens lens;

  @override
  bool operator ==(Object other) =>
      other is CameraDevice &&
      other.id == id &&
      other.name == name &&
      other.lens == lens;

  @override
  int get hashCode => Object.hash(id, name, lens);

  @override
  String toString() => 'CameraDevice($id, $name, ${lens.name})';
}

/// The device the app runs on, from `Camera.host`.
@immutable
class CameraHost {
  const CameraHost({required this.model, required this.system, this.battery});

  /// As the maker names it, `iPhone16,2` or `Pixel 8`.
  final String model;

  /// The system and its version.
  final String system;

  /// From 0 to 1, null where there is no battery or it does not tell.
  final double? battery;
}
