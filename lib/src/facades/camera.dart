import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../session/camera_hub.dart';
import '../session/camera_state.dart';
import 'fake_camera.dart';

/// The cameras of the device. A picture that runs is a `CameraSession`.
///
/// ```dart
/// if (Camera.isSupported) {
///   final cameras = await Camera.cameras();
/// }
/// ```
abstract final class Camera {
  /// Whether this platform has a camera to offer: Android, iOS and macOS. False
  /// on tvOS, on the web and everywhere else. It asks nothing, so a device
  /// without a camera is found out by [cameras].
  static bool get isSupported => CameraHub.current.platform.isSupported;

  /// The cameras of the device. Asks for no permission. Throws a
  /// [CameraException] where [isSupported] is false.
  static Future<List<CameraDevice>> cameras() async =>
      (await _platform()).cameras();

  /// How the permission stands. With [ask] the person is asked if they were
  /// not before; a session does that itself for the camera. Throws a
  /// [CameraException] where [isSupported] is false.
  static Future<CameraPermission> permission({
    CameraPermissionKind kind = CameraPermissionKind.camera,
    bool ask = false,
  }) async => (await _platform()).permission(kind, ask: ask);

  /// Looks once for [detect] in a photo that exists already. Needs no camera
  /// and no permission, and disturbs no session.
  ///
  /// Thresholds count, and times and windows do not. Throws an [ArgumentError]
  /// for a [FrameSampler], and a [CameraException] where [isSupported] is false
  /// or the file is no picture.
  static Future<CameraReading> read(
    MagicFile file, {
    required List<CameraDetector> detect,
  }) async {
    if (detect.any((CameraDetector detector) => detector is FrameSampler)) {
      throw ArgumentError.value(detect, 'detect', 'A photo has no frames');
    }

    final CameraPlatform platform = await _platform();
    final Map<String, CameraDetector> byKey = <String, CameraDetector>{
      for (final (int index, CameraDetector detector) in detect.indexed)
        '$index': detector,
    };
    final List<DetectorRequest> requests = <DetectorRequest>[
      for (final MapEntry<String, CameraDetector> entry in byKey.entries)
        ?entry.value.request(entry.key),
    ];
    final List<NativeReading> readings = requests.isEmpty
        ? const <NativeReading>[]
        : await platform.read(file, requests);

    return CameraReading._(<CameraDetector, DetectorStatus>{
      for (final MapEntry<String, CameraDetector> entry in byKey.entries)
        if (entry.value.request(entry.key) == null)
          entry.value: const DetectorStatus(
            issue: DetectorIssue.unsupportedPlatform,
          ),
      for (final NativeReading reading in readings)
        byKey[reading.detector]!: switch (byKey[reading.detector]!) {
          final CodeDetector codes => DetectorStatus(
            issue: reading.issue,
            codes: codes.codesIn(reading).toList(),
          ),
          final ClassifierDetector classifier => DetectorStatus(
            issue: reading.issue,
            label: classifier.labelIn(reading),
          ),
          FrameSampler() => const DetectorStatus(),
        },
    });
  }

  static Future<CameraPlatform> _platform() async {
    final CameraHub hub = CameraHub.current;
    if (!hub.platform.isSupported) {
      throw const CameraException(CameraFailure.unsupported);
    }
    await hub.ready;

    return hub.platform;
  }

  /// Replaces the camera in a test and returns the [FakeCamera] to drive and to
  /// assert on, until [unfake]. Sessions run the same rules on it as on a
  /// device. Call it before the session starts.
  ///
  /// [microphone] is what a recording with sound finds. [openingTime] is how
  /// long a session stays in its opening phase.
  ///
  /// ```dart
  /// final camera = Camera.fake();
  ///
  /// await tester.pumpWidget(const ScanPage());
  /// camera.seeCode('4006381333931', format: CodeFormat.ean13);
  /// await tester.pump();
  /// ```
  static FakeCamera fake({
    bool supported = true,
    CameraPermission permission = CameraPermission.granted,
    CameraPermission microphone = CameraPermission.granted,
    Duration openingTime = Duration.zero,
  }) {
    final FakeCamera camera = FakeCamera(
      supported: supported,
      permission: permission,
      microphone: microphone,
      openingTime: openingTime,
    );
    CameraHub.fake = CameraHub(camera.platform);

    return camera;
  }

  /// Puts the device back after [fake].
  static void unfake() => CameraHub.fake = null;
}

/// What [Camera.read] found.
class CameraReading {
  const CameraReading._(this._found);

  final Map<CameraDetector, DetectorStatus> _found;

  /// What [detector] found, or in `issue` why it could not look.
  DetectorStatus of(CameraDetector detector) =>
      _found[detector] ?? const DetectorStatus();
}
