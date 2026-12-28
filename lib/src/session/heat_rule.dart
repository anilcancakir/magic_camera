import 'dart:async';

import '../detectors/camera_result.dart';

/// How often an `ObjectDetector` may run on a warm device.
///
/// It slows at once and speeds up only after 30 seconds of less heat. Where no
/// heat is ever told, the time the model takes stands in for it: the median of
/// every 10 seconds against that of the first 10.
class HeatRule {
  HeatRule(this._onChange);

  /// Called when [intervalFor] answers something else than before.
  final void Function() _onChange;

  static const Duration _cooling = Duration(seconds: 30);
  static const Duration _window = Duration(seconds: 10);

  /// The windows that are fast enough in a row before the pace returns.
  static const int _calmWindows = 3;

  CameraHeat _told = CameraHeat.normal;
  CameraHeat _applied = CameraHeat.normal;

  /// The hottest told since [_cooled] started.
  CameraHeat _hottest = CameraHeat.normal;
  bool _hasHeat = false;
  Timer? _cooled;

  final List<Duration> _runs = <Duration>[];
  Timer? _judging;
  Duration? _first;
  bool _isSlow = false;
  int _calm = 0;

  Duration intervalFor(Duration every) {
    final Duration least = _leastAt(_applied);
    final Duration paced = _isSlow ? every * 2 : every;

    return paced < least ? least : paced;
  }

  static Duration _leastAt(CameraHeat heat) => switch (heat) {
    CameraHeat.serious => const Duration(milliseconds: 500),
    CameraHeat.critical => const Duration(seconds: 1),
    CameraHeat.normal || CameraHeat.light => Duration.zero,
  };

  void hear(CameraHeat heat) {
    // A device that tells its heat needs no guess from the model's times.
    if (!_hasHeat) {
      _hasHeat = true;
      final bool wasSlow = _isSlow;
      forgetRuns();
      if (wasSlow) _onChange();
    }
    _told = heat;

    if (heat.index >= _applied.index) {
      _cooled?.cancel();
      _cooled = null;
      _apply(heat);
    } else if (_cooled == null) {
      _cool();
    } else if (heat.index > _hottest.index) {
      _hottest = heat;
    }
  }

  /// Comes down to the hottest of the next 30 seconds, and goes on while less is told.
  void _cool() {
    _hottest = _told;
    _cooled = Timer(_cooling, () {
      _cooled = null;
      _apply(_hottest);
      if (_told.index < _applied.index) _cool();
    });
  }

  void _apply(CameraHeat heat) {
    final Duration before = _leastAt(_applied);
    _applied = heat;
    if (_leastAt(heat) != before) _onChange();
  }

  /// One run of a model.
  void ran(Duration took) {
    if (_hasHeat) return;

    _runs.add(took);
    _judging ??= Timer.periodic(_window, (_) => _judge());
  }

  void _judge() {
    if (_runs.isEmpty) return;

    _runs.sort();
    final Duration median = _runs[_runs.length ~/ 2];
    _runs.clear();

    final Duration? first = _first;
    if (first == null) {
      _first = median;
      return;
    }

    if (median > first && median >= first * 2) {
      _calm = 0;
      if (_isSlow) return;
      _isSlow = true;
      _onChange();
    } else if (_isSlow && ++_calm >= _calmWindows) {
      _isSlow = false;
      _onChange();
    }
  }

  /// The times measured so far stop counting, as when the models change.
  void forgetRuns() {
    _judging?.cancel();
    _judging = null;
    _runs.clear();
    _first = null;
    _isSlow = false;
    _calm = 0;
  }

  /// Forgets everything without a word, as for a new opening.
  void reset() {
    _cooled?.cancel();
    _cooled = null;
    _told = CameraHeat.normal;
    _applied = CameraHeat.normal;
    _hasHeat = false;
    forgetRuns();
  }
}
