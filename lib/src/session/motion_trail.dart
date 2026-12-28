import 'dart:ui';

import '../detectors/camera_result.dart';

/// How a place of an earlier frame lies now: `now = before * scale + shift`.
typedef PictureMove = ({double scale, Offset shift});

const PictureMove stillPicture = (scale: 1.0, shift: Offset.zero);

/// The motion of the last seconds, frame by frame, so that what was found in
/// one frame can be placed in a later one.
class MotionTrail {
  static const Duration _kept = Duration(seconds: 3);

  final List<({Duration from, Duration to, CameraMotion motion})> _steps =
      <({Duration from, Duration to, CameraMotion motion})>[];
  Duration? _latest;
  CameraSignals? _signals;

  /// The signals read last, and when their frame was taken.
  CameraSignals? get signals => _signals;
  Duration? get latest => _latest;

  /// The time the motion of [signals] is measured over, null for the first.
  Duration? get step =>
      _steps.isEmpty ? null : _steps.last.to - _steps.last.from;

  /// The signals of the frame taken at [at].
  void add(CameraSignals signals, Duration at) {
    final Duration? before = _latest;
    if (before != null && at > before) {
      _steps.add((from: before, to: at, motion: signals.motion));
      _steps.removeWhere((step) => at - step.to > _kept);
    }
    _latest = at;
    _signals = signals;
  }

  void clear() {
    _steps.clear();
    _latest = null;
    _signals = null;
  }

  /// How the picture moved from [at] to the frame read last, and [ahead] of
  /// it, up to one step, at the speed of the last one.
  PictureMove since(Duration at, {Duration ahead = Duration.zero}) {
    double scale = 1;
    Offset shift = Offset.zero;
    void apply(CameraMotion motion, double share) {
      if (motion.confidence == 0) return;

      final double grown = 1 + (motion.scale - 1) * share;
      scale *= grown;
      shift =
          shift * grown +
          Offset(0.5, 0.5) * (1 - grown) +
          Offset(motion.sideways, -motion.up) * share;
    }

    for (final step in _steps) {
      if (step.to <= at) continue;

      final double length = (step.to - step.from).inMicroseconds.toDouble();
      apply(
        step.motion,
        step.from >= at ? 1 : (step.to - at).inMicroseconds / length,
      );
    }
    if (_steps.isNotEmpty && ahead > Duration.zero) {
      final Duration length = _steps.last.to - _steps.last.from;
      apply(
        _steps.last.motion,
        (ahead.inMicroseconds / length.inMicroseconds).clamp(0.0, 1.0),
      );
    }

    return (scale: scale, shift: shift);
  }
}
