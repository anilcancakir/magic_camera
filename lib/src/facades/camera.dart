import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../session/camera_hub.dart';
import '../session/camera_state.dart';
import '../ui/camera_page.dart';
import 'fake_camera.dart';

/// The cameras of the device. A picture that runs is a `CameraSession`.
///
/// ```dart
/// if (Camera.isSupported) {
///   final cameras = await Camera.cameras();
/// }
/// ```
abstract final class Camera {
  /// Whether this platform has a camera to offer: Android, iOS, macOS, and a
  /// browser on a page served over HTTPS or from `localhost`. False on tvOS and
  /// everywhere else. It asks nothing, so a device without a camera is found
  /// out by [cameras].
  static bool get isSupported => CameraHub.current.platform.isSupported;

  /// The cameras of the device. Asks for no permission. Throws a
  /// [CameraException] where [isSupported] is false.
  static Future<List<CameraDevice>> cameras() async =>
      (await _platform()).cameras();

  /// The device's model, system and battery. Asks for no permission. Throws a
  /// [CameraException] where [isSupported] is false, and in a browser.
  static Future<CameraHost> host() async => (await _platform()).host();

  /// How the permission stands. With [ask] the person is asked if they were
  /// not before; a session does that itself for the camera. Throws a
  /// [CameraException] where [isSupported] is false.
  static Future<CameraPermission> permission({
    CameraPermissionKind kind = CameraPermissionKind.camera,
    bool ask = false,
  }) async => (await _platform()).permission(kind, ask: ask);

  /// Loads the model of every [ObjectDetector] of [detect] ahead, so that the
  /// session opened next finds things at once: call it on the page before the
  /// camera. The first load after an install takes seconds.
  ///
  /// Completes once they are loaded. A session that opens meanwhile waits for
  /// the same load. Apple platforms hold only the last model of [detect],
  /// until a session takes it or the memory runs short; [read] uses it and
  /// leaves it there. One that cannot load is left for the session to report.
  /// Other detectors, and a browser, need no preparing. Throws a
  /// [CameraException] where [isSupported] is false.
  static Future<void> prepare(List<CameraDetector> detect) async {
    final CameraPlatform platform = await _platform();
    final List<DetectorRequest> requests = <DetectorRequest>[
      for (final (int index, CameraDetector detector) in detect.indexed)
        if (detector is ObjectDetector) ?detector.request('$index'),
    ];
    if (requests.isNotEmpty) await platform.prepare(requests);
  }

  /// Looks once for [detect] in a photo that exists already. Needs no camera
  /// and no permission, and disturbs no session.
  ///
  /// Thresholds count, and times and windows do not. Throws an [ArgumentError]
  /// for a [FrameSampler], a [SignalDetector] or a [FlowDetector], and a
  /// [CameraException] where [isSupported] is false or the file is no picture.
  static Future<CameraReading> read(
    MagicFile file, {
    required List<CameraDetector> detect,
  }) async {
    if (detect.any(
      (CameraDetector detector) =>
          detector is FrameSampler ||
          detector is SignalDetector ||
          detector is FlowDetector,
    )) {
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
          final ObjectDetector objects => DetectorStatus(
            issue: reading.issue,
            objects: objects.objectsIn(reading),
            took: reading.took,
            unit: reading.unit,
          ),
          FrameSampler() ||
          SignalDetector() ||
          FlowDetector() => const DetectorStatus(),
        },
    });
  }

  /// Pushes [page] on the nearest navigator and completes with the photo or the
  /// video, null when the person closed it.
  ///
  /// A [page] with its own `onCapture` or `onClose` answers there instead, and
  /// stays until the app pops it. A [page] without a session opens the camera
  /// itself and releases it when it goes.
  ///
  /// ```dart
  /// final MagicFile? photo = await Camera.open(context);
  /// ```
  static Future<MagicFile?> open(
    BuildContext context, {
    CameraPage page = const CameraPage(),
  }) => Navigator.of(context).push<MagicFile>(
    PageRouteBuilder<MagicFile>(
      fullscreenDialog: true,
      pageBuilder: (BuildContext context, _, _) => page,
      transitionsBuilder: (
        BuildContext context,
        Animation<double> fade,
        _,
        Widget child,
      ) => FadeTransition(opacity: fade, child: child),
    ),
  );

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
