import 'dart:async';

/// Turns "seen in this frame or not" into "there or gone".
///
/// Both turns need the time to pass and a further frame that agrees, so one
/// odd frame turns nothing, however slow the frames come. The time is a
/// [Timer], which a test moves with `pump`.
class Presence {
  Presence({required this.appearAfter, required this.leaveAfter});

  final Duration appearAfter;
  final Duration leaveAfter;

  bool _isPresent = false;
  Timer? _turning;

  bool get isPresent => _isPresent;

  /// Whether this frame changed [isPresent].
  bool report({required bool isSeen}) {
    if (isSeen == _isPresent) {
      cancel();
      return false;
    }

    final Duration after = isSeen ? appearAfter : leaveAfter;
    if (after > Duration.zero) {
      final Timer turning = _turning ??= Timer(after, () {});
      if (turning.isActive) return false;
    }

    cancel();
    _isPresent = isSeen;

    return true;
  }

  /// Forgets a turn that has begun. Needed before this is dropped.
  void cancel() {
    _turning?.cancel();
    _turning = null;
  }
}
