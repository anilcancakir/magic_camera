import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../detectors/camera_detector.dart';
import '../session/auto_capture.dart';
import '../session/camera_event.dart';
import '../session/camera_session.dart';
import '../session/camera_state.dart';
import '../window/camera_window.dart';
import 'camera_page_layout.dart';
import 'camera_page_scope.dart';
import 'camera_page_style.dart';
import 'camera_texts.dart';

/// A full screen camera: a photo or a video, taken and answered.
///
/// With a [session] of the app the page shows and drives it, and neither starts
/// nor disposes it. Without one it makes a session from [detect] to
/// [followLifecycle], starts it and disposes it; those parameters say nothing
/// when a [session] is given.
///
/// A photo from the shutter or from `AutoCapture`, and a video that ends, by an
/// interruption too, go to [onCapture]. Without it the page pops its route with
/// the file, which is what `Camera.open` answers. What a detector finds never
/// closes the page.
///
/// Every part is a slot that an app's widget can take, see [CameraSlotBuilder],
/// or leave out with [removed]. A slot for a control the camera lacks is not
/// shown. [builder] replaces the whole layout, picture included.
///
/// ```dart
/// CameraPage(
///   video: true,
///   shutterBuilder: (context, page) =>
///       MyShutter(onPressed: page.capture),
///   titleBuilder: CameraPage.removed,
/// )
/// ```
class CameraPage extends StatefulWidget {
  const CameraPage({
    super.key,
    this.session,
    this.detect = const <CameraDetector>[],
    this.lens = CameraLens.back,
    this.cameraId,
    this.resolution = CameraResolution.high,
    this.video = false,
    this.audio = false,
    this.autoCapture,
    this.cropWindow,
    this.followLifecycle = true,
    this.keepScreenOn = true,
    this.crop,
    this.maxSide,
    this.quality = 90,
    this.flash = CameraFlash.off,
    this.maxDuration,
    this.fit = BoxFit.cover,
    this.mirrored,
    this.focusOnTap = true,
    this.zoomOnPinch = true,
    this.closeBuilder,
    this.torchBuilder,
    this.flashBuilder,
    this.switchBuilder,
    this.shutterBuilder,
    this.recordBuilder,
    this.titleBuilder,
    this.hintBuilder,
    this.frameBuilder,
    this.builder,
    this.style = const CameraPageStyle(),
    this.texts = const CameraTexts(),
    this.onCapture,
    this.onClose,
    this.onEvent,
    this.onError,
  });

  /// The builder of a slot that is left out.
  static Widget removed(BuildContext context, CameraPageScope page) =>
      const SizedBox.shrink();

  final CameraSession? session;

  /// As in [CameraSession], like the rest up to [keepScreenOn].
  final List<CameraDetector> detect;

  final CameraLens lens;
  final String? cameraId;
  final CameraResolution resolution;
  final bool video;
  final bool audio;
  final AutoCapture? autoCapture;
  final CameraWindow? cropWindow;
  final bool followLifecycle;
  final bool keepScreenOn;

  /// What the shutter keeps. Null is the session's `cropWindow` when it has
  /// one, else the whole picture.
  final CameraCrop? crop;

  /// As in `CameraSession.capture`, like [quality].
  final int? maxSide;

  final int quality;

  /// How the flash fires until the person changes it.
  final CameraFlash flash;

  /// The longest video, null for no limit.
  final Duration? maxDuration;

  /// As in `CameraView`, like [mirrored].
  final BoxFit fit;

  final bool? mirrored;
  final bool focusOnTap;
  final bool zoomOnPinch;

  final CameraSlotBuilder? closeBuilder;
  final CameraSlotBuilder? torchBuilder;
  final CameraSlotBuilder? flashBuilder;
  final CameraSlotBuilder? switchBuilder;
  final CameraSlotBuilder? shutterBuilder;
  final CameraSlotBuilder? recordBuilder;
  final CameraSlotBuilder? titleBuilder;
  final CameraSlotBuilder? hintBuilder;

  /// Fills the view. The default frame shows the window the photo is cropped to
  /// or codes are read in, and is there only when the session has a window or
  /// looks for something.
  final CameraSlotBuilder? frameBuilder;

  /// Replaces the layout. Put a `CameraView` of `page.session` in it for the
  /// picture and the windows.
  final CameraSlotBuilder? builder;

  final CameraPageStyle style;
  final CameraTexts texts;

  final ValueChanged<MagicFile>? onCapture;

  /// Null pops the route.
  final VoidCallback? onClose;

  /// Every event of the session, before the page acts on it.
  final ValueChanged<CameraEvent>? onEvent;

  /// Every failure of a button, a gesture, a start or an automatic photo. Null
  /// reports it to [FlutterError.reportError].
  final ValueChanged<CameraException>? onError;

  @override
  State<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraPage> {
  late CameraSession _session;
  late CameraFlash _flash = widget.flash;
  StreamSubscription<CameraEvent>? _events;

  /// Between the press on record and the answer to it.
  bool _isRecordingBusy = false;

  bool _wasPresent = false;

  /// What the live region says, where the platform takes no announcements.
  String? _announcement;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(CameraPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.session, widget.session)) return;

    _unbind(oldWidget);
    _bind();
  }

  @override
  void dispose() {
    _unbind(widget);
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // The session
  // ---------------------------------------------------------------------------

  void _bind() {
    final CameraSession session = _session =
        widget.session ??
        CameraSession(
          detect: widget.detect,
          lens: widget.lens,
          cameraId: widget.cameraId,
          resolution: widget.resolution,
          video: widget.video,
          audio: widget.audio,
          autoCapture: widget.autoCapture,
          cropWindow: widget.cropWindow,
          followLifecycle: widget.followLifecycle,
          keepScreenOn: widget.keepScreenOn,
        );
    _wasPresent = false;
    _events = session.events.listen(_hear);
    session.state.addListener(_watchPresence);
    if (widget.session != null) return;

    // Starting may interrupt a session that another widget shows, which must
    // not happen while the tree is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_session, session)) {
        unawaited(_run(session.start));
      }
    });
  }

  void _unbind(CameraPage page) {
    unawaited(_events?.cancel());
    _session.state.removeListener(_watchPresence);
    if (page.session == null) unawaited(_session.dispose());
  }

  void _hear(CameraEvent event) {
    widget.onEvent?.call(event);

    switch (event) {
      case AutoCaptured(:final MagicFile file):
        _deliver(file);
      case AutoCaptureFailed(:final CameraException error):
        _report(error, StackTrace.current);
      case RecordingStarted():
        _announce(widget.texts.recordingStarted);
      case RecordingFinished(:final MagicFile file):
        _announce(widget.texts.recordingStopped);
        _deliver(file);
      case RecordingInterrupted(:final MagicFile? file):
        _announce(widget.texts.recordingStopped);
        if (file != null) _deliver(file);
      case _:
        break;
    }
  }

  void _watchPresence() {
    final CameraState state = _session.state.value;
    final bool isPresent = _session.detectors.any(
      (CameraDetector detector) => state.of(detector).isPresent,
    );
    if (isPresent == _wasPresent) return;

    _wasPresent = isPresent;
    if (isPresent) return _announce(widget.texts.present);

    // A region says a text again only after it was away.
    if (_announcement != null) setState(() => _announcement = null);
  }

  // ---------------------------------------------------------------------------
  // What the person does
  // ---------------------------------------------------------------------------

  // Each asks again when pressed: the camera may have changed since the button
  // was built, and a session answers a call out of turn with a StateError.

  CameraState get _now => _session.state.value;

  bool get _canTorch => _now.isLive && _now.abilities.torch;

  bool get _canFlash => _now.isLive && _now.abilities.flash;

  bool get _isSteady =>
      _now.isLive && _now.recording == null && !_isRecordingBusy;

  bool get _canSwitch => _isSteady && _now.abilities.cameraSwitch;

  // A photo would close the page and lose a video that runs.
  bool get _canCapture => _isSteady && !_now.isCapturing;

  bool get _canRecord =>
      _now.isLive &&
      !_isRecordingBusy &&
      _session.video &&
      _now.abilities.video;

  void _close() {
    final VoidCallback? onClose = widget.onClose;
    onClose == null ? _leave() : onClose();
  }

  void _toggleTorch() {
    if (!_canTorch) return;

    final CameraSession session = _session;
    unawaited(
      _run(() => session.setTorch(!session.state.value.controls.torch)),
    );
  }

  void _cycleFlash() => setState(() {
    _flash = CameraFlash.values[(_flash.index + 1) % CameraFlash.values.length];
  });

  void _switchCamera() {
    if (!_canSwitch) return;

    unawaited(_run(_session.switchCamera));
  }

  void _capture() {
    if (!_canCapture) return;

    final CameraSession session = _session;
    final CameraCrop crop =
        widget.crop ??
        (session.cropWindow == null ? CameraCrop.none : CameraCrop.window);
    final CameraFlash flash = _canFlash ? _flash : CameraFlash.off;
    unawaited(
      _run(
        () async => _deliver(
          await session.capture(
            crop: crop,
            maxSide: widget.maxSide,
            quality: widget.quality,
            flash: flash,
          ),
        ),
      ),
    );
  }

  void _toggleRecording() {
    if (!_canRecord) return;

    final CameraSession session = _session;
    unawaited(
      _run(() async {
        setState(() => _isRecordingBusy = true);
        try {
          // The video arrives as an event, however the recording ends.
          session.state.value.recording == null
              ? await session.startRecording(maxDuration: widget.maxDuration)
              : await session.stopRecording();
        } finally {
          if (mounted) setState(() => _isRecordingBusy = false);
        }
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Answers
  // ---------------------------------------------------------------------------

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on CameraException catch (error, stack) {
      // Closing the page ends what still runs, which is no failure.
      if (!mounted && error.failure == CameraFailure.interrupted) return;

      _report(error, stack);
    }
  }

  void _report(CameraException error, StackTrace stack) {
    final ValueChanged<CameraException>? onError = widget.onError;
    if (onError != null) return onError(error);

    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'magic_camera',
        context: ErrorDescription('while using a CameraPage'),
      ),
    );
  }

  void _deliver(MagicFile file) {
    final ValueChanged<MagicFile>? onCapture = widget.onCapture;
    if (onCapture != null) return onCapture(file);
    if (mounted) _leave(file);
  }

  /// Ends the route of the page with [file], also when something lies over it.
  void _leave([MagicFile? file]) {
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;

    final NavigatorState navigator = route.navigator!;
    route.isCurrent
        ? unawaited(navigator.maybePop(file))
        : navigator.removeRoute(route, file);
  }

  void _announce(String? text) {
    if (text == null || !mounted) return;

    if (!MediaQuery.supportsAnnounceOf(context)) {
      return setState(() => _announcement = text);
    }
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        text,
        Directionality.of(context),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // The page
  // ---------------------------------------------------------------------------

  CameraPageScope _scope(CameraState state) => CameraPageScope(
    session: _session,
    state: state,
    flash: _flash,
    close: _close,
    toggleTorch: _canTorch ? _toggleTorch : null,
    cycleFlash: _canFlash ? _cycleFlash : null,
    switchCamera: _canSwitch ? _switchCamera : null,
    capture: _canCapture ? _capture : null,
    toggleRecording: _canRecord ? _toggleRecording : null,
  );

  @override
  Widget build(BuildContext context) {
    final CameraSlotBuilder? builder = widget.builder;

    return DefaultTextStyle(
      style: TextStyle(
        color: widget.style.foregroundColor,
        fontSize: 16,
        decoration: TextDecoration.none,
      ).merge(widget.style.textStyle),
      child: ColoredBox(
        color: widget.style.backgroundColor,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            ValueListenableBuilder<CameraState>(
              valueListenable: _session.state,
              builder: (BuildContext context, CameraState state, Widget? _) =>
                  builder?.call(context, _scope(state)) ??
                  CameraPageLayout(
                    page: widget,
                    scope: _scope(state),
                    run: _run,
                  ),
            ),
            Align(
              alignment: Alignment.topLeft,
              child: Semantics(
                liveRegion: true,
                label: _announcement,
                child: const SizedBox.square(dimension: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
