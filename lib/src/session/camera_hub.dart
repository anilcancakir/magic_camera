import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_failure.dart';
import '../platform/camera_platform.dart';
import '../platform/default_camera_platform.dart';
import '../platform/native_event.dart';

/// Whether no camera should be open, since the app is not on screen. A system
/// question over the app makes it inactive and not away.
bool get isAppAway => switch (WidgetsBinding.instance.lifecycleState) {
  AppLifecycleState.hidden ||
  AppLifecycleState.paused ||
  AppLifecycleState.detached => true,
  AppLifecycleState.resumed || AppLifecycleState.inactive || null => false,
};

/// The one camera of a device, which all sessions share.
///
/// It names every opening, hands each report to the opening it is about, and
/// lets nothing open before the last one closed.
class CameraHub {
  CameraHub(this.platform);

  static final CameraHub _device = CameraHub(createCameraPlatform());

  /// Stands in for the device in a test, null for the device itself.
  static CameraHub? fake;

  static CameraHub get current => fake ?? _device;

  final CameraPlatform platform;

  /// Starts at the time, so that no id repeats one from before a hot restart.
  int _lastId = DateTime.now().microsecondsSinceEpoch;

  final Map<int, void Function(NativeEvent event)> _listeners =
      <int, void Function(NativeEvent event)>{};

  /// The first message to the platform, which closes a camera that a Dart side
  /// from before a hot restart left open. Everything else waits for it.
  late final Future<void> ready = _introduce();

  Object? _holder;
  void Function()? _onReplaced;

  /// The close asked for last, null once the next opening waited for it.
  Future<void>? _closing;

  Future<void> _introduce() {
    platform.events.listen(
      (NativeEvent event) => _listeners[event.id]?.call(event),
    );

    return platform.reset();
  }

  /// Gives the camera to [holder] and tells the one that had it.
  void take(Object holder, void Function() onReplaced) {
    final void Function()? previous = identical(_holder, holder)
        ? null
        : _onReplaced;
    _holder = holder;
    _onReplaced = onReplaced;
    previous?.call();
  }

  bool isHeldBy(Object holder) => identical(_holder, holder);

  void leave(Object holder) {
    if (!identical(_holder, holder)) return;

    _holder = null;
    _onReplaced = null;
  }

  /// A new opening, whose reports go to [onEvent] until [forget].
  CameraRun begin(void Function(CameraRun run, NativeEvent event) onEvent) {
    final CameraRun run = CameraRun(this, ++_lastId);
    _listeners[run.id] = (NativeEvent event) => onEvent(run, event);

    return run;
  }

  void forget(CameraRun run) => _listeners.remove(run.id);

  /// Runs [close], which the next opening waits for. Reports about [run] still
  /// arrive until it is done: the end of a recording is one.
  Future<void> closing(CameraRun run, Future<void> Function() close) =>
      _closing = close().whenComplete(() => forget(run));

  /// Waits for the camera that closes. An error of it is thrown here, to the
  /// first that wants to open the next.
  Future<void> lastClosed() async {
    final Future<void>? closing = _closing;
    if (closing == null) return;

    try {
      await closing;
    } finally {
      if (identical(_closing, closing)) _closing = null;
    }
  }
}

/// One opening of the camera.
class CameraRun {
  CameraRun(this.hub, this.id) {
    _ended.future.ignore();
  }

  final CameraHub hub;
  final int id;
  final Completer<Never> _ended = Completer<Never>();

  /// Whether the platform was asked to open, so that it has to close.
  bool reachedPlatform = false;

  /// Whether the detectors changed while the camera was still opening.
  bool hasStaleDetectors = false;

  RecordingRun? recording;

  CameraPlatform get platform => hub.platform;

  /// Waits for [work], and no longer than this opening lasts: a call that the
  /// platform leaves unanswered fails with [CameraFailure.interrupted] then.
  Future<T> untilEnd<T>(Future<T> work) =>
      Future.any<T>(<Future<T>>[work, _ended.future]);

  bool get hasEnded => _ended.isCompleted;

  void end() {
    if (hasEnded) return;

    _ended.completeError(const CameraException(CameraFailure.interrupted));
  }
}

/// One recording of a [CameraRun].
class RecordingRun {
  RecordingRun(this.maxDuration) {
    file.future.ignore();
  }

  final Duration? maxDuration;

  /// The finished video, or why there is none. It settles once, with whatever
  /// comes first: the answer to a stop, or the platform's own report.
  final Completer<MagicFile> file = Completer<MagicFile>();

  bool isWriting = false;

  /// Whether the platform was asked to finish it.
  bool isStopping = false;

  /// Whether the end was not the app's wish.
  bool isInterrupted = false;

  Duration elapsed = Duration.zero;
  Timer? ticker;
}
