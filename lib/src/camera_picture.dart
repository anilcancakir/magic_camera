import 'package:flutter/widgets.dart';

import 'camera_device.dart';

/// What the open camera can do. Everything is off while none is open.
@immutable
class CameraAbilities {
  const CameraAbilities({
    this.torch = false,
    this.flash = false,
    this.focusPoint = false,
    this.focusLock = false,
    this.video = false,
    this.cameraSwitch = false,
    this.minZoom = 1,
    this.maxZoom = 1,
    this.minExposure = 0,
    this.maxExposure = 0,
  });

  final bool torch;
  final bool flash;
  final bool focusPoint;
  final bool focusLock;
  final bool video;

  /// Whether the device has a second camera to change to. Known shortly after
  /// the picture is live, false until then.
  final bool cameraSwitch;

  final double minZoom;
  final double maxZoom;

  /// The exposure correction in EV. Both ends are 0 where it cannot be set.
  final double minExposure;
  final double maxExposure;

  bool get zoom => maxZoom > minZoom;

  bool get exposure => maxExposure > minExposure;

  CameraAbilities withCameraSwitch() => CameraAbilities(
    torch: torch,
    flash: flash,
    focusPoint: focusPoint,
    focusLock: focusLock,
    video: video,
    cameraSwitch: true,
    minZoom: minZoom,
    maxZoom: maxZoom,
    minExposure: minExposure,
    maxExposure: maxExposure,
  );
}

/// The live picture of an open camera.
@immutable
class CameraPicture {
  const CameraPicture({
    required this.size,
    required this.cameraId,
    required this.lens,
    this.textureId,
    this.quarterTurns = 0,
    this.mirrored = false,
    this.abilities = const CameraAbilities(),
  });

  /// The upright picture, in pixels.
  final Size size;

  final String cameraId;
  final CameraLens lens;

  /// Null where the platform shows the picture without a texture.
  final int? textureId;

  /// The clockwise turns that make the texture upright. The platform's preview
  /// widget applies them itself.
  final int quarterTurns;

  /// Whether the texture itself arrives mirrored, so that a view that wants it
  /// mirrored has nothing left to flip.
  final bool mirrored;

  final CameraAbilities abilities;

  CameraPicture copyWith({
    Size? size,
    int? quarterTurns,
    bool? mirrored,
    CameraAbilities? abilities,
  }) => CameraPicture(
    size: size ?? this.size,
    cameraId: cameraId,
    lens: lens,
    textureId: textureId,
    quarterTurns: quarterTurns ?? this.quarterTurns,
    mirrored: mirrored ?? this.mirrored,
    abilities: abilities ?? this.abilities,
  );
}
