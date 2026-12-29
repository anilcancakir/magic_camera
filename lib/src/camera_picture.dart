import 'package:flutter/widgets.dart';

import 'camera_device.dart';

/// The size of the frames that are analysed, and that the pictures of tracks
/// are cut from, by their shorter side. The camera gives the next smaller one
/// where it can not give this beside the preview.
enum CameraAnalysis {
  /// What [CameraResolution] alone asks for.
  standard,

  /// About 1080 pixels.
  fullHd,

  /// About 2160 pixels.
  ultraHd,
}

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

  /// Under 1 where an ultra-wide lens shows more than the main one, as 0.5 on
  /// many phones.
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
    this.analysisSize,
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

  /// The upright frames that are analysed, in pixels, which the camera may give
  /// smaller than [CameraAnalysis] asked for. Null where the platform does not
  /// say, as in a browser.
  final Size? analysisSize;

  CameraPicture copyWith({
    Size? size,
    int? quarterTurns,
    bool? mirrored,
    CameraAbilities? abilities,
    Size? analysisSize,
  }) => CameraPicture(
    size: size ?? this.size,
    cameraId: cameraId,
    lens: lens,
    textureId: textureId,
    quarterTurns: quarterTurns ?? this.quarterTurns,
    mirrored: mirrored ?? this.mirrored,
    abilities: abilities ?? this.abilities,
    analysisSize: analysisSize ?? this.analysisSize,
  );
}
