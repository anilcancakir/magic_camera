import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../detectors/presence.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import 'camera_event.dart';
import 'camera_state.dart';

/// The rules of one detector in one session: thresholds, windows, and when
/// something entered or left.
class DetectorRunner {
  DetectorRunner(this.detector, this.key) {
    restart();
  }

  final CameraDetector detector;

  /// Its name on the platform, unique in the session.
  final String key;

  bool isMuted = false;
  DetectorIssue? issue;

  final Map<CameraCode, (CameraCode, Presence)> _codes =
      <CameraCode, (CameraCode, Presence)>{};
  Presence? _labelPresence;
  CameraLabel? _label;

  /// Null while there is nothing for the platform to do.
  DetectorRequest? get request => isMuted ? null : detector.request(key);

  DetectorStatus get status => DetectorStatus(
    issue: issue,
    isMuted: isMuted,
    codes: <CameraCode>[for (final (CameraCode code, _) in _codes.values) code],
    label: (_labelPresence?.isPresent ?? false) ? _label : null,
  );

  /// Applies the rules to one analysed frame, and answers what happened.
  List<CameraEvent> hear(
    NativeReading reading, {
    required bool Function(CodeDetector detector, CameraCode code) isInWindow,
  }) => switch (detector) {
    final CodeDetector detector => _hearCodes(detector, <CameraCode>{
      for (final CameraCode code in detector.codesIn(reading))
        if (isInWindow(detector, code)) code,
    }),
    final ClassifierDetector detector => _hearLabel(
      detector,
      detector.labelIn(reading),
    ),
    FrameSampler() => const <CameraEvent>[],
  };

  List<CameraEvent> _hearCodes(CodeDetector detector, Set<CameraCode> seen) {
    final List<CameraEvent> events = <CameraEvent>[];

    for (final CameraCode code in seen) {
      final Presence presence =
          _codes[code]?.$2 ??
          Presence(appearAfter: Duration.zero, leaveAfter: detector.leaveAfter);
      if (presence.report(isSeen: true)) {
        events.add(CodeEntered(detector, code));
      }

      // Removed first: a map keeps the key it has, with the old place in it.
      _codes.remove(code);
      _codes[code] = (code, presence);
    }

    _codes.removeWhere((CameraCode code, (CameraCode, Presence) entry) {
      final bool hasLeft =
          !seen.contains(code) && entry.$2.report(isSeen: false);
      if (hasLeft) events.add(CodeLeft(detector, code));

      return hasLeft;
    });

    return events;
  }

  List<CameraEvent> _hearLabel(ClassifierDetector detector, CameraLabel? seen) {
    final Presence presence = _labelPresence ??= Presence(
      appearAfter: detector.appearAfter,
      leaveAfter: detector.leaveAfter,
    );
    final CameraLabel? last = _label;
    _label = seen ?? last;
    if (!presence.report(isSeen: seen != null)) return const <CameraEvent>[];

    return <CameraEvent>[
      seen == null ? LabelLeft(detector, last!) : LabelAppeared(detector, seen),
    ];
  }

  /// Forgets what is there, without a word: nothing was seen leaving.
  void clear() {
    for (final (_, Presence presence) in _codes.values) {
      presence.cancel();
    }
    _codes.clear();
    _labelPresence?.cancel();
    _labelPresence = null;
    _label = null;
  }

  /// Ready to begin anew on the platform, which names its own issues again.
  void restart() {
    clear();
    issue = detector.request(key) == null
        ? DetectorIssue.unsupportedPlatform
        : null;
  }
}
