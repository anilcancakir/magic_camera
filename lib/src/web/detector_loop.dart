import 'dart:async';

/// Looks at one frame after the other, one at a time. What the camera shows
/// meanwhile is dropped and never queued.
class DetectorLoop {
  DetectorLoop({
    required this.every,
    required this.look,
    required this.onBroken,
  });

  /// So many frames in a row have to fail before the detector is given up. A
  /// single one fails now and then, as when the picture changes its size.
  static const int patience = 5;

  /// The shortest time between two looks.
  final Duration every;

  final Future<void> Function() look;

  /// Told once, with the last error, when the loop gave up.
  final void Function(Object error) onBroken;

  Timer? _wait;
  bool _isLooking = false;
  bool _isStopped = false;
  int _failures = 0;

  void start() => _look();

  void stop() {
    _isStopped = true;
    _wait?.cancel();
  }

  Future<void> _look() async {
    _isLooking = true;
    _wait = Timer(every, _next);

    try {
      await look();
      _failures = 0;
    } on Object catch (error) {
      // Whatever it is: a detector that does not run has to say so.
      if (!_isStopped && ++_failures == patience) {
        stop();
        onBroken(error);
      }
    } finally {
      _isLooking = false;
    }

    if (!_isStopped && !_wait!.isActive) _next();
  }

  void _next() {
    if (!_isStopped && !_isLooking) unawaited(_look());
  }
}
