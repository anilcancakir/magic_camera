import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../camera_picture.dart';
import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../tracking/point_link.dart';
import '../tracking/steady.dart';
import '../tracking/surface.dart';
import '../window/camera_viewport.dart';
import '../window/camera_window.dart';
import 'auto_capture.dart';
import 'camera_event.dart';
import 'camera_hub.dart';
import 'camera_phase.dart';
import 'camera_state.dart';
import 'detector_runner.dart';
import 'heat_rule.dart';
import 'motion_trail.dart';
import 'object_follower.dart';
import 'track_views.dart';

typedef _SessionView = ({RenderBox box, BoxFit fit, bool mirrored});

/// One use of the camera: a picture that runs, and what is read from it, taken
/// from it and recorded of it.
///
/// Nothing opens before [start]. The device has one camera: a session that
/// starts puts the one before it in [CameraInterrupted] with
/// [CameraInterruption.replaced], and that one can [start] again.
///
/// ```dart
/// final codes = CodeDetector();
/// final session = CameraSession(detect: [codes]);
///
/// session.events.listen((event) {
///   if (event is CodeEntered) print(event.code.value);
/// });
/// await session.start();
/// ```
class CameraSession {
  /// - [cameraId] wins over [lens].
  /// - [video] announces that [startRecording] may follow; [audio] that its
  ///   recordings have sound unless they say otherwise.
  /// - [followLifecycle] closes the camera while the app is not on screen, and
  ///   opens it again after an interruption that is over.
  /// - [analysis] is the size of the frames that are analysed and that the
  ///   pictures of tracks are cut from. A larger one costs time and memory on
  ///   every frame.
  /// - [keepScreenOn] keeps the screen from dimming and locking while the
  ///   camera is live. A person who films or looks for a code does not touch
  ///   it.
  /// - [prepareText] has the text recogniser made ready when a session with an
  ///   `ObjectDetector(follow: true)` starts, so that the first [readText] does
  ///   not wait for it.
  /// - [slowWhenHot] runs every `ObjectDetector` less often on a warm device:
  ///   at most twice a second at [CameraHeat.serious] and once at
  ///   [CameraHeat.critical], until it was cooler for 30 seconds. Where the
  ///   device tells no heat, half as often once the model takes twice as long
  ///   as it did at first.
  CameraSession({
    List<CameraDetector> detect = const <CameraDetector>[],
    this._lens = CameraLens.back,
    this._cameraId,
    this.resolution = CameraResolution.high,
    this.video = false,
    this.audio = false,
    this._autoCapture,
    this.cropWindow,
    this.followLifecycle = true,
    this.slowWhenHot = true,
    this.analysis = CameraAnalysis.standard,
    this.prepareText = false,
    this.keepScreenOn = true,
  }) {
    _useDetectors(detect);
    _state = _StateNotifier(_snapshot());
  }

  final CameraResolution resolution;
  final bool video;
  final bool audio;
  final bool followLifecycle;
  final bool slowWhenHot;
  final CameraAnalysis analysis;
  final bool prepareText;
  final bool keepScreenOn;

  late final TrackViews _kept = TrackViews(
    () => (_hub ?? CameraHub.current).platform,
  );

  /// What [CameraCrop.window] keeps.
  CameraWindow? cropWindow;

  CameraLens _lens;
  String? _cameraId;

  late final _StateNotifier _state;
  late final HeatRule _heatRule = HeatRule(() {
    // A camera that just closed takes no new pace. Why it closed is reported,
    // and the next opening brings the detectors.
    unawaited(_changeDetectors().onError<CameraException>((_, _) {}));
  });
  CameraHeat _heat = CameraHeat.normal;
  final StreamController<CameraEvent> _events =
      StreamController<CameraEvent>.broadcast();

  List<DetectorRunner> _runners = <DetectorRunner>[];
  int _lastKey = 0;

  /// Of tracks and of followed surfaces: none is used twice.
  int _lastTrack = 0;
  int _lastSurface = 0;

  /// The joining of tracks that waits for its next portion.
  Timer? _joining;

  final MotionTrail _trail = MotionTrail();
  final ValueNotifier<PictureReport?> _points = ValueNotifier<PictureReport?>(
    null,
  );

  /// The device as of the last [start].
  CameraHub? _hub;

  /// The opening that is on its way or live. A report about any other changes
  /// nothing.
  CameraRun? _run;

  /// The opening the platform took away, which may tell that its cause is gone.
  CameraRun? _taken;

  Future<void> _opened = Future<void>.value();
  Future<void> _closed = Future<void>.value();

  AppLifecycleListener? _lifecycle;
  bool _wasAway = false;
  bool _isDisposed = false;

  CameraPhase _phase = const CameraIdle();
  CameraPicture? _picture;
  CameraControls _controls = const CameraControls();
  List<CameraDevice> _devices = const <CameraDevice>[];
  bool _isCapturing = false;

  AutoCapture? _autoCapture;
  Timer? _holding;
  bool _hasFired = false;

  /// The views that show the picture. The last one counts, and the one before
  /// it again once that is gone: a page over a screen may share its session.
  final List<_SessionView> _views = <_SessionView>[];

  /// How the session stands, now and with every change. A frame of an
  /// `ObjectDetector` or a `SignalDetector` changes the value without telling
  /// the listeners: its event says so.
  ValueListenable<CameraState> get state => _state;

  /// Everything that happens, repeats included. It ends with [dispose].
  Stream<CameraEvent> get events => _events.stream;

  List<CameraDetector> get detectors => <CameraDetector>[
    for (final DetectorRunner runner in _runners) runner.detector,
  ];

  // ---------------------------------------------------------------------------
  // Opening and closing
  // ---------------------------------------------------------------------------

  /// Opens the camera, and asks for the permission if the person was not asked
  /// yet.
  ///
  /// Completes once the picture is live, or once it is clear that it will not
  /// be: the phase then says why, and nothing is thrown for it. While the app is
  /// not on screen the session waits as interrupted, if it follows the
  /// lifecycle.
  Future<void> start() {
    _checkAlive();
    if (_run != null) return _opened;

    return _opened = _open();
  }

  /// Closes the camera, and completes once it is released.
  ///
  /// A photo that is being taken fails with [CameraFailure.interrupted]. A
  /// recording is finished and arrives as [RecordingInterrupted].
  Future<void> stop() {
    _checkAlive();
    _letGo();
    if (_phase is! CameraIdle) _become(const CameraIdle());

    return _closed;
  }

  /// Closes the camera for good, and completes once it is released. A recording
  /// that still runs is deleted.
  Future<void> dispose() {
    if (_isDisposed) return _closed;

    _isDisposed = true;
    _joining?.cancel();
    _kept.clear();
    _letGo(keepRecording: false);
    unawaited(_events.close());
    _state.dispose();
    _points.dispose();

    return _closed;
  }

  /// Changes to the other side of the device, or to the next camera where there
  /// is no other side. Opens nothing that was not open.
  ///
  /// Throws a [StateError] while a video is recorded, and a [CameraException]
  /// where there is no second camera ([CameraAbilities.cameraSwitch]).
  Future<void> switchCamera() async {
    final CameraPicture picture = _live.$2;
    final CameraLens other = picture.lens == CameraLens.front
        ? CameraLens.back
        : CameraLens.front;
    if (_devices.any((CameraDevice device) => device.lens == other)) {
      return switchTo(lens: other);
    }
    if (_devices.length < 2) {
      throw const CameraException(
        CameraFailure.unsupported,
        'There is no second camera.',
      );
    }

    final int here = _devices.indexWhere(
      (CameraDevice device) => device.id == picture.cameraId,
    );
    final CameraDevice next = _devices[(here + 1) % _devices.length];

    return switchTo(lens: next.lens, cameraId: next.id);
  }

  /// Uses another camera from now on, at once when one is open. [cameraId] wins
  /// over [lens]. Throws a [StateError] while a video is recorded.
  Future<void> switchTo({
    CameraLens lens = CameraLens.back,
    String? cameraId,
  }) async {
    _checkAlive();
    if (_run?.recording != null) {
      throw StateError('The camera cannot change during a recording.');
    }

    _lens = lens;
    _cameraId = cameraId;
    // What another camera sees has nothing to do with what this one saw.
    final List<int> forgotten = <int>[];
    for (final DetectorRunner runner in _runners) {
      final ObjectFollower? follower = runner.follower;
      if (follower == null) continue;

      _kept.forget(follower.memory);
      forgotten.addAll(follower.restart());
    }
    _refresh();
    for (final int id in forgotten) {
      _emit(SurfaceLost(id));
    }
    if (_run == null) return;

    _drop();
    await (_opened = _open());
  }

  Future<void> _open() async {
    final CameraHub hub = _hub = CameraHub.current;
    _forgetTaken();

    // 1. Nothing is asked of a platform without a camera.
    if (!hub.platform.isSupported) {
      return _become(
        const CameraUnavailable(CameraUnavailability.unsupportedPlatform),
      );
    }

    // 2. There is one camera, and none for an app that is not on screen.
    hub.take(this, _replaced);
    if (followLifecycle) {
      _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _followApp());
      if (isAppAway) {
        _wasAway = true;
        return _become(const CameraInterrupted(CameraInterruption.background));
      }
    }

    // 3. From here on the opening has a name, and may be dropped at any time.
    final CameraRun run = _run = hub.begin(_hear);
    for (final DetectorRunner runner in _runners) {
      runner.restart().map(SurfaceLost.new).forEach(_emit);
    }
    _become(const CameraOpening());

    try {
      final CameraPicture picture = await run.untilEnd(_openPlatform(run));
      if (!identical(_run, run)) return;

      _picture = picture;
      _become(const CameraLive());
      unawaited(_findDevices(run));
      if (run.hasStaleDetectors) await _sendDetectors(run);
    } on CameraException catch (error) {
      if (!identical(_run, run)) return;

      // The camera is live when only the change of its detectors failed.
      if (_picture != null) rethrow;

      _run = null;
      run.end();
      hub.forget(run);
      _become(_phaseAfter(error));
    }
  }

  Future<CameraPicture> _openPlatform(CameraRun run) async {
    await run.hub.ready;
    await run.hub.lastClosed();
    if (run.hasEnded) throw const CameraException(CameraFailure.interrupted);

    run
      ..reachedPlatform = true
      ..hasStaleDetectors = false;

    return run.platform.open(
      OpenRequest(
        id: run.id,
        cameraId: _cameraId,
        lens: _lens,
        resolution: resolution,
        detectors: _requests,
        video: video,
        audio: audio,
        analysis: analysis,
        prepareText:
            prepareText &&
            _runners.any((DetectorRunner runner) => runner.follower != null),
        keepScreenOn: keepScreenOn,
      ),
    );
  }

  static CameraPhase _phaseAfter(CameraException error) =>
      switch (error.failure) {
        CameraFailure.denied => const CameraDenied(),
        CameraFailure.inUse => const CameraInterrupted(
          CameraInterruption.inUse,
        ),
        CameraFailure.interrupted => const CameraInterrupted(
          CameraInterruption.failed,
        ),
        CameraFailure.noCamera => CameraUnavailable(
          CameraUnavailability.noCamera,
          error.message,
        ),
        CameraFailure.microphoneDenied => CameraUnavailable(
          CameraUnavailability.microphoneDenied,
          error.message,
        ),
        CameraFailure.unsupported => CameraUnavailable(
          CameraUnavailability.unsupportedPlatform,
          error.message,
        ),
        CameraFailure.busy ||
        CameraFailure.missingLibrary ||
        CameraFailure.failed => CameraUnavailable(
          CameraUnavailability.failed,
          error.message,
        ),
      };

  Future<void> _findDevices(CameraRun run) async {
    final List<CameraDevice> devices;
    try {
      devices = await run.platform.cameras();
    } on CameraException {
      // The picture runs without a list; only the switch stays off.
      return;
    }
    if (!identical(_run, run)) return;

    _devices = devices;
    final CameraPicture? picture = _picture;
    if (picture == null || devices.length < 2) return;

    _picture = picture.copyWith(
      abilities: picture.abilities.withCameraSwitch(),
    );
    _refresh();
  }

  void _followApp() {
    if (isAppAway) {
      _wasAway = true;
      if (_run == null) return;

      _drop();
      return _become(const CameraInterrupted(CameraInterruption.background));
    }

    if (!_wasAway) return;

    _wasAway = false;
    _phase is CameraDenied ? unawaited(_openIfAllowed()) : _reopen();
  }

  /// Opens again after the person allowed the camera in the settings. It only
  /// looks, since an opening would ask them on every return to the app.
  Future<void> _openIfAllowed() async {
    final CameraHub? hub = _hub;
    if (hub == null) return;

    final CameraPermission permission;
    try {
      permission = await hub.platform.permission(
        CameraPermissionKind.camera,
        ask: false,
      );
    } on CameraException {
      // The session says that it was refused until the app starts it again.
      return;
    }
    if (permission != CameraPermission.granted) return;
    if (_phase is! CameraDenied || isAppAway || !hub.isHeldBy(this)) return;

    _opened = _open();
  }

  /// Opens again after an interruption, unless another session has the camera.
  void _reopen() {
    final CameraPhase phase = _phase;
    if (phase is! CameraInterrupted) return;
    if (phase.reason == CameraInterruption.replaced) return;

    _opened = _open();
  }

  void _replaced() {
    _forgetTaken();
    if (_run == null && _phase is! CameraInterrupted) return;

    _drop();
    _become(const CameraInterrupted(CameraInterruption.replaced));
  }

  /// Everything that ends a use of the camera by the app's own wish.
  void _letGo({bool keepRecording = true}) {
    _lifecycle?.dispose();
    _lifecycle = null;
    _wasAway = false;
    _hub?.leave(this);
    _forgetTaken();
    _drop(keepRecording: keepRecording);
  }

  void _forgetTaken() {
    final CameraRun? taken = _taken;
    if (taken == null) return;

    _taken = null;
    taken.hub.forget(taken);
  }

  /// Leaves the current opening at once and lets the platform close it behind
  /// that. The next opening waits for it, and answers an error of it.
  void _drop({bool keepRecording = true}) {
    final CameraRun? run = _run;
    if (run == null) return;

    _forgetPicture(run);
    if (!run.reachedPlatform) return run.hub.forget(run);

    _closed = run.hub.closing(
      run,
      () => _close(run, keepRecording: keepRecording),
    )..ignore();
  }

  void _forgetPicture(CameraRun run) {
    _run = null;
    _picture = null;
    _controls = const CameraControls();
    _isCapturing = false;
    _heat = CameraHeat.normal;
    _heatRule.reset();
    _trail.clear();
    _restartPoints();
    for (final DetectorRunner runner in _runners) {
      runner.clear().map(SurfaceLost.new).forEach(_emit);
    }
    _watchHold();
    run.end();
  }

  Future<void> _close(CameraRun run, {required bool keepRecording}) async {
    final RecordingRun? recording = run.recording;
    if (recording != null && recording.isWriting) {
      if (keepRecording) {
        if (!recording.isStopping) recording.isInterrupted = true;
        await _finish(run, recording);
      } else {
        _settle(run, recording);
      }
    }

    await run.platform.close(run.id);
  }

  // ---------------------------------------------------------------------------
  // Detectors
  // ---------------------------------------------------------------------------

  /// Looks for [detectors] from now on, without a restart. One that is in the
  /// list before and after runs on undisturbed.
  Future<void> setDetectors(List<CameraDetector> detectors) async {
    _checkAlive();
    final Set<CameraDetector> models = _models;
    _useDetectors(detectors);
    // A time measured on other models says nothing about these.
    if (!setEquals(models, _models)) _heatRule.forgetRuns();
    _watchHold();
    _refresh();
    await _changeDetectors();
  }

  /// Stops [detector] while the picture runs on, or starts it again when
  /// [muted] is false. What it saw is forgotten without a "left" event, and
  /// enters anew.
  Future<void> mute(CameraDetector detector, {bool muted = true}) async {
    _checkAlive();
    final DetectorRunner runner = _runners.firstWhere(
      (DetectorRunner runner) => identical(runner.detector, detector),
      orElse: () => throw ArgumentError.value(
        detector,
        'detector',
        'The session does not have it',
      ),
    );
    if (runner.isMuted == muted) return;

    runner.isMuted = muted;
    if (detector is FlowDetector) _restartPoints();
    runner.restart().map(SurfaceLost.new).forEach(_emit);
    _watchHold();
    _refresh();
    await _changeDetectors();
  }

  Set<CameraDetector> get _models => <CameraDetector>{
    for (final DetectorRunner runner in _runners)
      if (runner.detector case final ObjectDetector detector) detector,
  };

  void _useDetectors(List<CameraDetector> detectors) {
    final Map<CameraDetector, DetectorRunner> before =
        Map<CameraDetector, DetectorRunner>.identity();
    for (final DetectorRunner runner in _runners) {
      before[runner.detector] = runner;
    }

    _runners = <DetectorRunner>[
      for (final CameraDetector detector
          in Set<CameraDetector>.identity()..addAll(detectors))
        before.remove(detector) ??
            DetectorRunner(
              detector,
              '${++_lastKey}',
              nextId: () => ++_lastTrack,
            ),
    ];
    for (final DetectorRunner removed in before.values) {
      if (removed.detector is FlowDetector) _restartPoints();
      removed.clear().map(SurfaceLost.new).forEach(_emit);
      if (removed.follower case final ObjectFollower follower) {
        follower.surfaces.clear();
        _kept.forget(follower.memory);
      }
    }
  }

  List<DetectorRequest> get _requests => <DetectorRequest>[
    for (final DetectorRunner runner in _runners)
      if (runner.request case final DetectorRequest request)
        runner.detector is ObjectDetector
            ? request.withEvery(_heatRule.intervalFor(request.every))
            : request,
  ];

  Future<void> _changeDetectors() async {
    final CameraRun? run = _run;
    if (run == null) return;

    if (_picture == null) {
      run.hasStaleDetectors = true;
    } else {
      await _sendDetectors(run);
    }
  }

  Future<void> _sendDetectors(CameraRun run) async {
    try {
      await run.platform.setDetectors(run.id, _requests);
    } on CameraException {
      // The next opening brings the detectors itself.
      if (identical(_run, run)) rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // What the platform reports
  // ---------------------------------------------------------------------------

  void _hear(CameraRun run, NativeEvent event) {
    switch (event) {
      // These two come after an opening is over.
      case NativeRecorded():
        final RecordingRun? recording = run.recording;
        if (recording == null) return;
        if (event.isInterrupted) recording.isInterrupted = true;
        _settle(run, recording, file: event.file);
      case NativeResumable():
        if (!identical(_taken, run)) return;
        _emit(const CameraResumable());
        if (followLifecycle && !isAppAway) _reopen();
      case _ when !identical(_run, run):
        return;
      case NativeInterrupted():
        _heardInterruption(run, event.reason);
      case NativeDetectorIssue():
        _heardIssue(event);
      case NativeHeat():
        _heardHeat(event);
      case _ when _picture == null:
        return;
      case NativePicture():
        final CameraPicture before = _picture!;
        _picture = before.copyWith(
          size: event.size,
          quarterTurns: event.quarterTurns,
          mirrored: event.mirrored,
          analysisSize: event.analysisSize,
        );
        _refresh();
        // After the state, where a listener sees that the picture turned.
        if (event.size != before.size ||
            event.quarterTurns != before.quarterTurns) {
          _restartPoints();
        }
      case NativeResult():
        _heardResult(event.reading);
      case NativeFrame():
        final CameraDetector? detector = _running(event.detector)?.detector;
        if (detector is! FrameSampler) return;
        _emit(FrameSampled(detector, event.bytes, event.size));
      case NativeSurface():
        final List<Offset>? points = event.points;
        for (final DetectorRunner runner in _runners) {
          runner.follower?.surfaces.say(event.surface, isSeen: points != null);
        }
        _emit(
          points == null
              ? SurfaceLost(event.surface)
              : SurfaceSeen(event.surface, points, event.confidence),
        );
    }
  }

  /// The camera is closed already, so there is nothing to close.
  void _heardInterruption(CameraRun run, CameraInterruption reason) {
    _taken = run;
    _forgetPicture(run);
    _phase = CameraInterrupted(reason);

    // The report of a recording that ran came before this one.
    final RecordingRun? recording = run.recording;
    if (recording != null && recording.isWriting) _settle(run, recording);

    _become(CameraInterrupted(reason));
  }

  void _heardIssue(NativeDetectorIssue event) {
    final DetectorRunner? runner = _running(event.detector);
    if (runner == null || runner.issue == event.issue) return;

    runner.issue = event.issue;
    if (event.issue != null) {
      if (runner.detector is FlowDetector) _restartPoints();
      runner.clear().map(SurfaceLost.new).forEach(_emit);
    }
    _watchHold();
    _refresh();
    _emit(DetectorIssueChanged(runner.detector, event.issue));
  }

  void _heardResult(NativeReading reading) {
    final DetectorRunner? runner = _running(reading.detector);
    if (runner == null) return;
    if (reading.points case final PictureReport points) {
      // Only the drawing hears of it, 30 times a second. One that was on its
      // way when the detector stopped is late.
      if (runner.issue == null && identical(runner, _first<FlowDetector>())) {
        _points.value = points;
      }
      return;
    }

    final bool wasPresent = runner.status.isPresent;
    final Set<int> pins = runner.follower?.surfaces.pins ?? const <int>{};
    final List<CameraEvent> events = runner.hear(
      reading,
      isInWindow: _isInWindow,
      mayStart: _isTrusted(reading.at),
    );
    // Each signal detector measures motion since its own last frame, so the
    // trail follows one of them.
    if (reading.signals case final CameraSignals signals
        when identical(runner, _first<SignalDetector>())) {
      if (reading.at case final Duration at) _trail.add(signals, at);
    }

    // Every frame says something, and only its event tells: a listener of the
    // state is not rebuilt for it.
    if (runner.detector case ObjectDetector() || SignalDetector()) {
      if (slowWhenHot && runner.detector is ObjectDetector) {
        _heatRule.ran(runner.status.took!);
      }
      _state.keep(_snapshot());
      // Before the events: who hears of a track may ask for its picture.
      if (runner.follower case final ObjectFollower follower) {
        _keepViews(follower, events);
      }
      events.forEach(_emit);
      if (runner.follower case final ObjectFollower follower) {
        if (!setEquals(pins, follower.surfaces.pins)) _pin(follower);
        _scheduleJoining();
      }
      return;
    }

    // Most frames show nothing and change nothing.
    if (!wasPresent && events.isEmpty) return;

    _watchHold();
    _refresh();
    events.forEach(_emit);
  }

  /// The one of several detectors of a kind whose reports are followed.
  DetectorRunner? _first<T extends CameraDetector>() => _runners
      .where((DetectorRunner runner) => runner.detector is T && !runner.isMuted)
      .firstOrNull;

  void _restartPoints() {
    if (!_isDisposed) _points.value = null;
  }

  /// Whether a new track may begin on the frame taken at [at]: not on a
  /// blurred one, nor in a swing too fast to read.
  bool _isTrusted(Duration? at) {
    final CameraSignals? signals = _trail.signals;
    final Duration? latest = _trail.latest;
    if (signals == null || latest == null || at == null) return true;
    if ((at - latest).abs() > const Duration(milliseconds: 500)) return true;

    final bool isBlurred =
        signals.brightness >= CameraSignals.darkLimit &&
        signals.sharpness < CameraSignals.blurLimit;

    // The limit is for signals 100 ms apart.
    final Duration? step = _trail.step;
    final double limit = step == null
        ? CameraSignals.fastLimit
        : CameraSignals.fastLimit * step.inMicroseconds / 100000;

    return !isBlurred &&
        signals.motion.sideways.abs() <= limit &&
        signals.motion.up.abs() <= limit;
  }

  // ---------------------------------------------------------------------------
  // Tracks and surfaces
  // ---------------------------------------------------------------------------

  /// Looks once more, with everything seen so far, for ids that are one thing,
  /// as when the filming ends. `TracksJoined` tells what it finds.
  ///
  /// The same work runs in portions between frames, so there is mostly little
  /// left.
  Future<void> joinTracks() async {
    _checkAlive();
    for (final DetectorRunner runner in _runners) {
      final ObjectFollower? follower = runner.follower;
      if (follower == null) continue;

      await _join(follower);
      follower.judgeAgain();
      await _join(follower);
    }
  }

  /// Does the joining that waits, and lets frames through between portions.
  Future<void> _join(ObjectFollower follower) async {
    while (follower.hasWork && !_isDisposed) {
      _tell(follower.join(_joinPortion));
      if (follower.hasWork) await Future<void>.delayed(Duration.zero);
    }
  }

  /// Far under a frame's time. A portion can wait for the next frame on a busy
  /// phone, so many small ones would take a minute for what is done in 10 ms.
  static const Duration _joinPortion = Duration(milliseconds: 4);

  void _scheduleJoining() {
    if (_joining != null ||
        !_runners.any((runner) => runner.follower?.hasWork ?? false)) {
      return;
    }

    _joining = Timer(Duration.zero, () {
      _joining = null;
      for (final DetectorRunner runner in _runners) {
        final ObjectFollower? follower = runner.follower;
        if (follower != null && follower.hasWork) {
          _tell(follower.join(_joinPortion));
        }
      }
      _scheduleJoining();
    });
  }

  /// Moves the pictures of joined tracks, and says which frames to keep of
  /// what the last one showed.
  void _keepViews(ObjectFollower follower, List<CameraEvent> events) {
    _joinViews(events);
    final ShownFrame? shown = follower.takeShown();
    if (shown == null) return;

    _kept.see(
      follow: follower.memory,
      frame: shown.frame,
      seen: shown.things,
      frameSize: shown.size,
      area: shown.area,
      at: shown.at,
    );
  }

  void _joinViews(List<CameraEvent> events) {
    for (final CameraEvent event in events) {
      if (event is TracksJoined) _kept.join(event.kept, event.gone);
    }
  }

  void _tell(List<CameraEvent> events) {
    if (events.isEmpty) return;

    _joinViews(events);
    _state.keep(_snapshot());
    events.forEach(_emit);
  }

  // ---------------------------------------------------------------------------
  // Pictures and text of tracks
  // ---------------------------------------------------------------------------

  /// The [track] cut from the best frame of it, with a margin of 8 %, no side
  /// longer than [edge] pixels and never enlarged. [quality] is the JPEG
  /// quality from 1 to 100. Null for a track that no frame is kept of.
  Future<CameraCutOut?> cutOut(
    CameraTrack track, {
    int edge = 448,
    int quality = 80,
  }) {
    _checkAlive();

    return _kept.cutOut(track.id, edge: edge, quality: quality);
  }

  /// The fewest pictures that show the tracks of [ids], each the smallest area
  /// of one kept frame around as many of them as possible, with [margin] of its
  /// size on each side, no side longer than [edge] pixels. With [outlines] each
  /// thing has an outline and a number plate; [CameraRegion.marks] says which
  /// number is which either way. An id that no frame is kept of is left out.
  Future<List<CameraRegion>> regions(
    List<int> ids, {
    int edge = 1024,
    double margin = .25,
    int quality = 55,
    bool outlines = true,
  }) {
    _checkAlive();

    return _kept.regions(
      ids,
      edge: edge,
      margin: margin,
      quality: quality,
      outlines: outlines,
    );
  }

  /// The lines on the best views of [track], those that read alike counted
  /// together. Nothing readable is an empty list, and so is a track that no
  /// frame is kept of. [words] are expected and [languages] (BCP 47) read for,
  /// by Vision only; none is the device's own.
  ///
  /// One track is read at a time, and a second call for a track that is read
  /// answers with the first. Throws a [CameraException] with
  /// [CameraFailure.missingLibrary] on an Android app without
  /// `magic_camera.text`.
  Future<List<CameraTextLine>> readText(
    CameraTrack track, {
    List<String> words = const <String>[],
    List<String> languages = const <String>[],
  }) {
    _checkAlive();

    return _kept.readText(track.id, words: words, languages: languages);
  }

  /// Keeps no more pictures of [track], and drops those held of it.
  void release(CameraTrack track) {
    _checkAlive();
    _kept.release(track.id);
  }

  /// Follows the flat surface marked in the current picture, and answers its
  /// id. Every analysed frame then brings `SurfaceSeen` while it is found, and
  /// `SurfaceLost` once when it is not.
  ///
  /// It needs an `ObjectDetector` with `follow: true`, whose frames carry it,
  /// and throws a [StateError] without one or before its first frame since it
  /// last started, and an [ArgumentError] for fewer than three points.
  int follow(SurfaceMark mark) {
    _checkAlive();
    if (mark.points.length < 3) {
      throw ArgumentError.value(mark.points.length, 'mark', 'Three points');
    }
    final DetectorRunner runner = _runners.firstWhere(
      (DetectorRunner runner) => runner.follower?.lastFrame != null,
      orElse: () => throw StateError(
        'A surface needs a frame of an ObjectDetector with follow: true.',
      ),
    );
    final ObjectFollower follower = runner.follower!;
    final ({int frame, FrameSize size}) frame = follower.lastFrame!;
    // The mark is on the picture as it is now, which moved since that frame.
    final PictureMove move = runner.seenAt == null
        ? stillPicture
        : _trail.since(runner.seenAt!);
    final int id = ++_lastSurface;
    follower.surfaces.add(id, frame.frame, frame.size, <Spot>[
      for (final Offset point in mark.points)
        (
          x: (point.dx - move.shift.dx) / move.scale,
          y: (point.dy - move.shift.dy) / move.scale,
        ),
    ]);
    _pin(follower);

    return id;
  }

  /// Stops following [surface], without a `SurfaceLost`.
  void unfollow(int surface) {
    _checkAlive();
    for (final DetectorRunner runner in _runners) {
      final ObjectFollower? follower = runner.follower;
      if (follower == null || follower.surfaces.isEmpty) continue;

      follower.surfaces.remove(surface);
      _pin(follower);
    }
  }

  void _pin(ObjectFollower follower) {
    final CameraRun? run = _run;
    if (run == null || _picture == null) return;

    // A camera that just closed keeps what it has; why it closed is reported.
    unawaited(
      run.platform
          .pin(run.id, follower.memory, follower.surfaces.pins.toList())
          .onError<CameraException>((_, _) {}),
    );
  }

  /// How the picture moved since the frame taken at [at], and [ahead] of the
  /// newest signals.
  @internal
  PictureMove motionSince(Duration at, {Duration ahead = Duration.zero}) =>
      _trail.since(at, ahead: ahead);

  /// The points of the newest picture, from the first `FlowDetector` that is
  /// not muted. Null before the first, and again whenever they start anew: the
  /// detector stopped, the camera closed or the picture turned.
  @internal
  ValueListenable<PictureReport?> get points => _points;

  /// When the frame was taken that [detector] found its tracks in, null before
  /// the first.
  @internal
  Duration? seenAt(CameraDetector detector) {
    for (final DetectorRunner runner in _runners) {
      if (identical(runner.detector, detector)) return runner.seenAt;
    }

    return null;
  }

  /// Null for a detector that was removed or muted while a report about it was
  /// on its way.
  DetectorRunner? _running(String key) {
    for (final DetectorRunner runner in _runners) {
      if (runner.key == key && !runner.isMuted) return runner;
    }

    return null;
  }

  bool _isInWindow(CameraWindow? window, Rect bounds) {
    if (window == null) return true;

    return _inPicture(window)?.contains(bounds.center) ?? false;
  }

  void _heardHeat(NativeHeat event) {
    // Android's status moves late; a headroom of 1 is its severe limit.
    final CameraHeat heat =
        (event.headroom ?? 0) >= 1 &&
            event.heat.index < CameraHeat.serious.index
        ? CameraHeat.serious
        : event.heat;
    if (slowWhenHot) _heatRule.hear(heat);
    if (heat == _heat) return;

    _heat = heat;
    _refresh();
    _emit(HeatChanged(heat));
  }

  // ---------------------------------------------------------------------------
  // Photos
  // ---------------------------------------------------------------------------

  /// Takes one photo, an upright JPEG in the app's cache directory, or in a
  /// browser one without a path, whose bytes are to be read. It is as
  /// the world is, not mirrored as the preview may be, unless [mirror] asks for
  /// that. It waits for no detector.
  ///
  /// - [maxSide] is the longest side in pixels, after the crop.
  /// - [quality] is the JPEG quality from 1 to 100.
  ///
  /// Throws a [StateError] without a live picture or while another photo is
  /// being taken, and a [CameraException] when the camera fails, when it closes
  /// meanwhile, or when [crop] has no place in the picture.
  Future<MagicFile> capture({
    CameraCrop crop = CameraCrop.none,
    int? maxSide,
    int quality = 90,
    CameraFlash flash = CameraFlash.off,
    bool mirror = false,
  }) async {
    final CameraRun run = _live.$1;
    if (_isCapturing) throw StateError('A photo is being taken already.');

    final CaptureRequest request = CaptureRequest(
      crop: _areaOf(crop),
      maxSide: maxSide,
      quality: quality,
      flash: flash,
      mirror: mirror,
    );
    _isCapturing = true;
    _refresh();

    try {
      return await run.untilEnd(run.platform.capture(run.id, request));
    } finally {
      if (identical(_run, run)) {
        _isCapturing = false;
        _refresh();
      }
    }
  }

  Rect? _areaOf(CameraCrop crop) {
    if (crop == CameraCrop.none) return null;

    final CameraWindow? window = cropWindow;
    final Rect? area = switch (crop) {
      CameraCrop.preview => viewport?.visible,
      _ => window == null ? null : _inPicture(window),
    };
    if (area == null || area.isEmpty) {
      throw CameraException(
        CameraFailure.failed,
        'The ${crop.name} to crop to has no place in the picture.',
      );
    }

    return area;
  }

  AutoCapture? get autoCapture => _autoCapture;

  /// Null turns it off. A new one counts from now.
  set autoCapture(AutoCapture? value) {
    _autoCapture = value;
    _holding?.cancel();
    _holding = null;
    _hasFired = false;
    _watchHold();
  }

  /// Brings the automatic photo in line with what is present now.
  void _watchHold() {
    final AutoCapture? auto = _autoCapture;
    final bool isPresent =
        auto != null &&
        _runners.any(
          (DetectorRunner runner) =>
              identical(runner.detector, auto.on) && runner.status.isPresent,
        );
    if (!isPresent) _hasFired = false;

    if (!isPresent || _hasFired || _run?.recording != null) {
      _holding?.cancel();
      _holding = null;
      return;
    }

    _holding ??= Timer(auto.hold, () => _fire(auto));
  }

  Future<void> _fire(AutoCapture auto) async {
    _holding = null;
    _hasFired = true;

    // The app is taking a photo of the same thing.
    if (_isCapturing) return;

    try {
      final MagicFile file = await capture(
        crop: auto.crop,
        maxSide: auto.maxSide,
        quality: auto.quality,
        flash: auto.flash,
        mirror: auto.mirror,
      );
      _emit(AutoCaptured(file));
    } on CameraException catch (error) {
      _emit(AutoCaptureFailed(error));
    }
  }

  // ---------------------------------------------------------------------------
  // Video
  // ---------------------------------------------------------------------------

  /// Records the whole picture, whatever the windows are. Completes once the
  /// camera writes.
  ///
  /// [maxDuration] ends it as [stopRecording] would. [audio] is the session's
  /// own unless given; where the microphone is refused nothing starts and
  /// [CameraFailure.microphoneDenied] is thrown.
  ///
  /// Throws a [StateError] without a live picture, during another recording,
  /// and in a session that was not made with `video: true`.
  Future<void> startRecording({Duration? maxDuration, bool? audio}) async {
    final CameraRun run = _live.$1;
    if (!video) throw StateError('CameraSession(video: true) records videos.');
    if (run.recording != null) throw StateError('A video is recorded already.');

    final RecordingRun recording = run.recording = RecordingRun(maxDuration);
    _watchHold();
    try {
      await run.untilEnd(
        run.platform.startRecording(
          run.id,
          audio: audio ?? this.audio,
          maxDuration: maxDuration,
        ),
      );
    } on CameraException {
      run.recording = null;
      _watchHold();
      rethrow;
    }

    recording
      ..isWriting = true
      ..ticker = Timer.periodic(const Duration(milliseconds: 200), (
        Timer timer,
      ) {
        recording.elapsed = const Duration(milliseconds: 200) * timer.tick;
        _refresh();
      });
    _refresh();
    _emit(const RecordingStarted());
  }

  /// Ends the recording. The file is an MP4 in the app's cache directory. In a
  /// browser it is what the browser records, MP4 or WebM, and has no path: read
  /// its bytes. It arrives as [RecordingFinished] too.
  ///
  /// Throws a [StateError] when nothing is recorded, and a [CameraException]
  /// when no playable file was left.
  Future<MagicFile> stopRecording() async {
    final CameraRun run = _live.$1;
    final RecordingRun? recording = run.recording;
    if (recording == null || !recording.isWriting) {
      throw StateError('No video is being recorded.');
    }

    unawaited(_finish(run, recording));

    return recording.file.future;
  }

  /// Asks the platform for the file, and completes once the recording is
  /// settled, one way or the other.
  Future<void> _finish(CameraRun run, RecordingRun recording) async {
    if (!recording.isStopping) {
      recording.isStopping = true;
      try {
        final MagicFile file = await run.platform.stopRecording(run.id);
        _settle(run, recording, file: file);
      } on CameraException catch (error) {
        _settle(run, recording, error: error);
      }
    }

    // Its error went to whoever asked for the file.
    await recording.file.future.then<void>((_) {}, onError: (Object _) {});
  }

  void _settle(
    CameraRun run,
    RecordingRun recording, {
    MagicFile? file,
    CameraException error = const CameraException(CameraFailure.interrupted),
  }) {
    if (recording.file.isCompleted) return;

    recording.ticker?.cancel();
    run.recording = null;
    file == null
        ? recording.file.completeError(error)
        : recording.file.complete(file);

    _watchHold();
    _refresh();
    _emit(
      file == null || recording.isInterrupted
          ? RecordingInterrupted(file)
          : RecordingFinished(file),
    );
  }

  // ---------------------------------------------------------------------------
  // Controls
  // ---------------------------------------------------------------------------

  /// Throws a [CameraException] with [CameraFailure.unsupported] where
  /// `state.value.abilities` has no torch. Every control needs a live picture,
  /// or it throws a [StateError].
  Future<void> setTorch(bool on) => _adjust(
    torch: on,
    then: (CameraControls now) => _with(now, torch: on),
  );

  /// 1 is the plain picture of the main lens. Cut to the range the camera has,
  /// which goes under 1 on a phone with an ultra-wide lens.
  Future<void> setZoom(double zoom) async {
    final CameraAbilities abilities = _live.$2.abilities;
    final double wanted = zoom.clamp(abilities.minZoom, abilities.maxZoom);

    await _adjust(
      zoom: wanted,
      then: (CameraControls now) => _with(now, zoom: wanted),
    );
  }

  /// In EV, 0 for the camera's own choice. Cut to the range the camera has.
  Future<void> setExposure(double exposure) async {
    final CameraAbilities abilities = _live.$2.abilities;
    final double wanted = exposure.clamp(
      abilities.minExposure,
      abilities.maxExposure,
    );

    await _adjust(
      exposure: wanted,
      then: (CameraControls now) => _with(now, exposure: wanted),
    );
  }

  /// Focuses on [point] of the view, in logical pixels from its top left. Needs
  /// a view that shows the session.
  Future<void> focusOn(Offset point) async {
    final CameraViewport? viewport = this.viewport;
    if (viewport == null) throw StateError('No view shows the session.');

    await _adjust(
      focus: viewport.pointToPicture(point),
      // Without it Apple and the browsers take the lock off.
      focusLocked: _controls.focusLocked ? true : null,
      then: (CameraControls now) => now,
    );
  }

  Future<void> lockFocus(bool locked) => _adjust(
    focusLocked: locked,
    then: (CameraControls now) => _with(now, focusLocked: locked),
  );

  static CameraControls _with(
    CameraControls now, {
    bool? torch,
    double? zoom,
    double? exposure,
    bool? focusLocked,
  }) => CameraControls(
    torch: torch ?? now.torch,
    zoom: zoom ?? now.zoom,
    exposure: exposure ?? now.exposure,
    focusLocked: focusLocked ?? now.focusLocked,
  );

  Future<void> _adjust({
    required CameraControls Function(CameraControls now) then,
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) async {
    final CameraRun run = _live.$1;
    await run.untilEnd(
      run.platform.set(
        run.id,
        torch: torch,
        zoom: zoom,
        exposure: exposure,
        focus: focus,
        focusLocked: focusLocked,
      ),
    );
    if (!identical(_run, run)) return;

    _controls = then(_controls);
    _refresh();
  }

  // ---------------------------------------------------------------------------
  // The view
  // ---------------------------------------------------------------------------

  /// How the picture lies in the view that shows it, null without a view or a
  /// picture.
  CameraViewport? get viewport {
    final _SessionView? view = _views.lastOrNull;
    final CameraPicture? picture = _picture;
    if (view == null || picture == null) return null;

    final RenderBox box = view.box;
    if (!box.attached || !box.hasSize || box.size.isEmpty) return null;

    return CameraViewport(
      view: box.size,
      picture: picture.size,
      fit: view.fit,
      mirrored: view.mirrored,
    );
  }

  /// [viewport] for a box of [view] that lies exactly over the last view, which
  /// may ask while it is laid out: no other box is measured.
  @internal
  CameraViewport? viewportOf(Size view) {
    final _SessionView? shown = _views.lastOrNull;
    final CameraPicture? picture = _picture;
    if (shown == null || picture == null || view.isEmpty) return null;

    return CameraViewport(
      view: view,
      picture: picture.size,
      fit: shown.fit,
      mirrored: shown.mirrored,
    );
  }

  /// Names [view] as the box the picture fills with [fit], [mirrored] as it is
  /// shown. Its size and place are read when needed, so only another fit or
  /// another mirroring has to be told again, which keeps its place among the
  /// views.
  @internal
  void attachView(
    RenderBox view, {
    required BoxFit fit,
    required bool mirrored,
  }) {
    final _SessionView now = (box: view, fit: fit, mirrored: mirrored);
    final int index = _indexOf(view);
    index < 0 ? _views.add(now) : _views[index] = now;
  }

  @internal
  void detachView(RenderBox view) {
    final int index = _indexOf(view);
    if (index >= 0) _views.removeAt(index);
  }

  int _indexOf(RenderBox box) =>
      _views.indexWhere((_SessionView view) => identical(view.box, box));

  /// The live picture, null while there is none. It fills its box, which the
  /// caller gives the proportions of `state.value.picture!.size`, and is
  /// mirrored only if that says so.
  @internal
  Widget? buildPreview() {
    final CameraRun? run = _run;
    final CameraPicture? picture = _picture;
    if (run == null || picture == null) return null;

    return run.platform.buildPreview(run.id, picture);
  }

  /// Where [window] lies in the view now, for a frame drawn around it. Null
  /// while it has no place.
  Rect? placeInView(CameraWindow window) {
    final RenderBox? view = _views.lastOrNull?.box;
    if (view == null || !view.attached || !view.hasSize) return null;

    return window.resolve(view.size, box: view);
  }

  Rect? _inPicture(CameraWindow window) {
    final CameraViewport viewport =
        this.viewport ??
        CameraViewport(view: _picture!.size, picture: _picture!.size);
    final Rect? area = window.resolve(
      viewport.view,
      box: this.viewport == null ? null : _views.last.box,
    );

    return area == null ? null : viewport.toPicture(area);
  }

  // ---------------------------------------------------------------------------
  // Telling the app
  // ---------------------------------------------------------------------------

  /// The opening and its picture. Every call that needs both asks here.
  (CameraRun, CameraPicture) get _live {
    _checkAlive();
    final CameraRun? run = _run;
    final CameraPicture? picture = _picture;
    if (run == null || picture == null) {
      throw StateError('The camera is not live.');
    }

    return (run, picture);
  }

  void _checkAlive() {
    if (_isDisposed) throw StateError('The camera session is disposed.');
  }

  void _become(CameraPhase phase) {
    if (_isDisposed) return;

    _phase = phase;
    _refresh();
    _emit(PhaseChanged(phase));
  }

  void _refresh() {
    if (!_isDisposed) _state.value = _snapshot();
  }

  void _emit(CameraEvent event) {
    if (!_isDisposed) _events.add(event);
  }

  CameraState _snapshot() {
    final RecordingRun? recording = _run?.recording;

    return CameraState(
      phase: _phase,
      picture: _picture,
      controls: _controls,
      recording: recording == null || !recording.isWriting
          ? null
          : RecordingState(
              elapsed: recording.elapsed,
              maxDuration: recording.maxDuration,
            ),
      isCapturing: _isCapturing,
      heat: _heat,
      detectors: <CameraDetector, DetectorStatus>{
        for (final DetectorRunner runner in _runners)
          runner.detector: runner.status,
      },
    );
  }
}

/// A `ValueNotifier` that can change its value without telling anyone.
class _StateNotifier extends ChangeNotifier
    implements ValueListenable<CameraState> {
  _StateNotifier(this._value);

  CameraState _value;

  @override
  CameraState get value => _value;

  set value(CameraState next) {
    _value = next;
    notifyListeners();
  }

  void keep(CameraState next) => _value = next;
}
