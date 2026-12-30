import 'dart:ui';

import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../detectors/presence.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../window/camera_window.dart';
import 'camera_event.dart';
import 'camera_state.dart';
import 'object_follower.dart';

/// The rules of one detector in one session: thresholds, windows, and when
/// something entered or left.
class DetectorRunner {
  DetectorRunner(this.detector, this.key, {required int Function() nextId})
    : follower = switch (detector) {
        ObjectDetector(follow: true) => ObjectFollower(
          detector,
          nextId: nextId,
        ),
        _ => null,
      } {
    restart();
  }

  final CameraDetector detector;

  /// Its name on the platform, unique in the session.
  final String key;

  /// What an `ObjectDetector` that follows knows over time.
  final ObjectFollower? follower;

  /// When the camera took the frame that was heard last.
  Duration? seenAt;

  bool isMuted = false;
  DetectorIssue? issue;

  final Map<CameraCode, (CameraCode, Presence)> _codes =
      <CameraCode, (CameraCode, Presence)>{};
  Presence? _labelPresence;
  CameraLabel? _label;

  /// The last frame of an `ObjectDetector` or a `SignalDetector`.
  ObjectsSeen? _seen;
  CameraSignals? _signals;

  /// Null while there is nothing for the platform to do.
  DetectorRequest? get request {
    final DetectorRequest? request = isMuted ? null : detector.request(key);
    final ObjectFollower? follower = this.follower;

    return follower == null ? request : request?.following(follower.memory);
  }

  DetectorStatus get status => DetectorStatus(
    issue: issue,
    isMuted: isMuted,
    codes: <CameraCode>[for (final (CameraCode code, _) in _codes.values) code],
    label: (_labelPresence?.isPresent ?? false) ? _label : null,
    objects: _seen?.objects ?? const <CameraObject>[],
    took: _seen?.took,
    unit: _seen?.unit,
    signals: _signals,
    tracks: follower?.tracks ?? const <CameraTrack>[],
  );

  /// Applies the rules to one analysed frame, and answers what happened.
  /// [mayStart] is false for a frame that no new track may begin on.
  List<CameraEvent> hear(
    NativeReading reading, {
    required bool Function(CameraWindow? window, Rect bounds) isInWindow,
    bool mayStart = true,
  }) => switch (detector) {
    final CodeDetector detector => _hearCodes(detector, <CameraCode>{
      for (final CameraCode code in detector.codesIn(reading))
        if (isInWindow(detector.readWindow, code.bounds)) code,
    }),
    final ObjectDetector detector => _hearObjects(
      detector,
      reading,
      (Rect bounds) => isInWindow(detector.readWindow, bounds),
      mayStart,
    ),
    final SignalDetector detector => <CameraEvent>[
      SignalsRead(detector, _signals = reading.signals!),
    ],
    final ClassifierDetector detector => _hearLabel(
      detector,
      detector.labelIn(reading),
    ),
    FrameSampler() || FlowDetector() => const <CameraEvent>[],
  };

  List<CameraEvent> _hearObjects(
    ObjectDetector detector,
    NativeReading reading,
    bool Function(Rect bounds) isInside,
    bool mayStart,
  ) {
    final ObjectFollower? follower = this.follower;
    final ScriptedTracks? scripted = reading.scripted;
    // A frame of another kind of follower, or of none, moves no track.
    final List<CameraEvent> happened = follower == null
        ? const <CameraEvent>[]
        : scripted != null
        ? follower.play(scripted, at: reading.at ?? Duration.zero)
        : reading.link != null
        ? follower.hear(reading, mayStart: mayStart, isInside: isInside)
        : const <CameraEvent>[];
    seenAt = reading.at;

    return <CameraEvent>[
      _seen = ObjectsSeen(
        detector,
        detector.objectsIn(reading, isInside: isInside),
        took: reading.took ?? Duration.zero,
        unit: reading.unit ?? ProcessingUnit.processor,
        tracks: follower?.tracks ?? const <CameraTrack>[],
        linked: reading.link?.took,
      ),
      ...happened,
    ];
  }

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

  /// Forgets what is there, without a word: nothing was seen leaving. Answers
  /// the surfaces that were seen, which have to be reported as lost.
  List<int> clear() {
    for (final (_, Presence presence) in _codes.values) {
      presence.cancel();
    }
    _codes.clear();
    _labelPresence?.cancel();
    _labelPresence = null;
    _label = null;
    _seen = null;
    _signals = null;
    seenAt = null;

    return follower?.hide() ?? const <int>[];
  }

  /// Ready to begin anew on the platform, which names its own issues again.
  /// Answers as [clear] does.
  List<int> restart() {
    final List<int> lost = clear();
    issue = detector.request(key) == null
        ? DetectorIssue.unsupportedPlatform
        : null;

    return lost;
  }
}
