import 'dart:async';
import 'dart:js_interop';
import 'dart:ui';

import 'package:magic/magic.dart' show MagicFile;
import 'package:web/web.dart' as web;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../camera_picture.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../session/camera_phase.dart';
import 'browser.dart';
import 'browser_words.dart';
import 'jpeg.dart';
import 'running_detector.dart';
import 'web_controls.dart';
import 'web_devices.dart';
import 'web_recording.dart';

/// One opening of the camera, from [open] until [close] or an interruption.
///
/// After its end every track is stopped, every worker is gone, every call that
/// waited has failed, and what the browser answers late is given back.
class WebSession {
  /// [onInterrupted] is told when it ended and nobody asked for that, before
  /// the report, with the id of the camera.
  WebSession(
    this._request, {
    required this._report,
    required this._onInterrupted,
  }) {
    _end.future.ignore();
  }

  /// How long a camera may be silent before it counts as taken away. A browser
  /// also mutes a track for a moment, as when the phone turns.
  static const Duration _silence = Duration(seconds: 3);

  /// The same for the first picture, as on Apple.
  static const Duration _patience = Duration(seconds: 10);

  final OpenRequest _request;
  final void Function(NativeEvent event) _report;
  final void Function(CameraInterruption reason, String cameraId)
  _onInterrupted;

  /// Fails every call that waits when the session ends.
  final Completer<Never> _end = Completer<Never>();

  /// Plays the camera for the detectors and the photos. The preview has an
  /// element of its own: one that leaves the page stops playing.
  final web.HTMLVideoElement _video = web.HTMLVideoElement();

  /// Everything the browser handed out for this session.
  final Set<web.MediaStreamTrack> _tracks = <web.MediaStreamTrack>{};
  late final web.MediaStreamTrack _camera;
  late final WebControls _controls;
  web.MediaStreamTrack? _microphone;

  final Map<String, RunningDetector> _detectors = <String, RunningDetector>{};
  Size _size = Size.zero;
  Timer? _muted;
  web.WakeLockSentinel? _screen;
  bool _isAskingForScreen = false;
  final List<StreamSubscription<web.Event>> _screenChances =
      <StreamSubscription<web.Event>>[];
  bool _isLive = false;
  bool _isInterrupted = false;
  bool _isCapturing = false;

  _Recording? _recording;

  int get id => _request.id;

  bool get isLive => _isLive;

  bool get _hasEnded => _end.isCompleted;

  /// Waits for [work] and no longer than the session lasts.
  Future<T> _untilEnd<T>(Future<T> work) =>
      Future.any<T>(<Future<T>>[work, _end.future]);

  // ---------------------------------------------------------------------------
  // Opening and closing
  // ---------------------------------------------------------------------------

  Future<CameraPicture> open() async {
    try {
      return await _untilEnd(_open());
    } on Object {
      _release();
      rethrow;
    }
  }

  Future<CameraPicture> _open() async {
    // 1. Before the camera: Safari says yes only for a few seconds after a tap,
    // and the person may take longer to allow the camera.
    if (_request.keepScreenOn) _keepScreenOn();

    // 2. Two questions, so that a refusal says which of them it is about.
    _camera = await _takeCamera();
    _watch(_camera);
    if (_request.audio) _microphone = await _takeMicrophone();

    // 3. The camera is open once it shows something.
    _video
      ..muted = true
      ..playsInline = true
      ..srcObject = web.MediaStream(<web.MediaStreamTrack>[_camera].toJS)
      ..onresize = ((web.Event _) => _resized()).toJS;
    try {
      await settled(_video.play()).timeout(_patience);
    } on TimeoutException {
      throw const CameraException(
        CameraFailure.failed,
        'The camera sent no picture.',
      );
    } on BrowserError catch (error) {
      throw CameraException(CameraFailure.failed, '$error');
    }
    if (_hasEnded) throw _interrupted;

    // 4. From here on it is live.
    _isLive = true;
    _size = _videoSize;
    _controls = WebControls(_camera);
    setDetectors(_request.detectors);

    return CameraPicture(
      size: _size,
      cameraId: _idOf(_camera),
      lens: lensOf(_facingModeOf(_camera), _camera.label),
      abilities: _controls.abilities,
    );
  }

  /// Keeps the screen on until the end, where the browser can.
  void _keepScreenOn() {
    if (!has(web.window.navigator, 'wakeLock')) return;

    unawaited(_holdScreen());
    // A page that was hidden has lost it, and a browser that said no without a
    // tap says yes after one.
    for (final String chance in <String>['visibilitychange', 'pointerup']) {
      _screenChances.add(
        web.EventStreamProvider<web.Event>(chance)
            .forTarget(web.document, useCapture: true)
            .listen((_) => unawaited(_holdScreen())),
      );
    }
  }

  Future<void> _holdScreen() async {
    final bool isHeld = !(_screen?.released ?? true);
    if (isHeld || _isAskingForScreen || web.document.hidden) return;

    _isAskingForScreen = true;
    try {
      final web.WakeLockSentinel screen = await settled(
        web.window.navigator.wakeLock.request('screen'),
      );
      _hasEnded ? screen.release() : _screen = screen;
    } on BrowserError {
      // Refused, as on a low battery: the screen dims as always until the next
      // chance.
    } finally {
      _isAskingForScreen = false;
    }
  }

  static String _idOf(web.MediaStreamTrack camera) {
    final web.MediaTrackSettings settings = camera.getSettings();

    return has(settings, 'deviceId') ? settings.deviceId : '';
  }

  static String? _facingModeOf(web.MediaStreamTrack camera) {
    final web.MediaTrackSettings settings = camera.getSettings();

    return has(settings, 'facingMode') ? settings.facingMode : null;
  }

  Future<web.MediaStreamTrack> _takeCamera() async {
    // Empty before the permission, when no camera has a name.
    final String asked = _request.cameraId ?? '';
    if (asked.isNotEmpty) return _takeCameraWith(asked);

    // 1. The browser of a phone knows its main camera on each side.
    final web.MediaStreamTrack camera = await _takeCameraWith(null);
    if (_facingModeOf(camera)?.isNotEmpty ?? false) return camera;

    // 2. One on a computer does not know where a camera looks and opened any.
    // Now that it is allowed, the cameras have names.
    final List<CameraDevice> cameras;
    try {
      cameras = await _untilEnd(webCameras());
    } on BrowserError catch (error) {
      throw error.asCameraException;
    }
    final String? better = betterCamera(
      cameras,
      lens: _request.lens,
      openId: _idOf(camera),
    );
    if (better == null) return camera;

    _giveBack(camera);

    return _takeCameraWith(better);
  }

  Future<web.MediaStreamTrack> _takeCameraWith(String? id) => _take(
    web.MediaStreamConstraints(video: _constraints(id)),
    onError: (BrowserError error) => error.asCameraException,
  );

  JSAny _constraints(String? cameraId) {
    final (int width, int height) = switch (_request.resolution) {
      CameraResolution.medium => (1280, 720),
      CameraResolution.high => (1920, 1080),
      CameraResolution.max => (3840, 2160),
    };

    return <String, Object>{
      'width': <String, Object>{'ideal': width},
      'height': <String, Object>{'ideal': height},
      if (cameraId != null)
        'deviceId': <String, Object>{'exact': cameraId}
      else if (_request.lens != CameraLens.external)
        'facingMode': <String, Object>{
          'ideal': _request.lens == CameraLens.front ? 'user' : 'environment',
        },
    }.jsify()!;
  }

  /// The one track the browser hands out for [constraints]. Nothing can take
  /// the question back, so an answer that comes after the end is stopped here.
  Future<web.MediaStreamTrack> _take(
    web.MediaStreamConstraints constraints, {
    required CameraException Function(BrowserError error) onError,
  }) async {
    final web.MediaStream stream;
    try {
      stream = await settled(mediaDevices!.getUserMedia(constraints));
    } on BrowserError catch (error) {
      throw onError(error);
    }

    final List<web.MediaStreamTrack> tracks = stream.getTracks().toDart;
    for (final web.MediaStreamTrack track in tracks) {
      Running.add(track);
      _tracks.add(track);
    }
    if (_hasEnded) {
      tracks.forEach(_giveBack);
      throw _interrupted;
    }

    return tracks.first;
  }

  Future<web.MediaStreamTrack> _takeMicrophone() => _take(
    web.MediaStreamConstraints(audio: true.toJS),
    onError: (BrowserError error) =>
        CameraException(switch (error.asCameraException.failure) {
          CameraFailure.denied => CameraFailure.microphoneDenied,
          CameraFailure.noCamera => CameraFailure.unsupported,
          final CameraFailure other => other,
        }, 'The microphone: $error'),
  );

  void _giveBack(web.MediaStreamTrack track) {
    _tracks.remove(track);
    Running.end(track);
  }

  static const CameraException _interrupted = CameraException(
    CameraFailure.interrupted,
  );

  /// Ends it by the app's own wish. A recording that runs is thrown away.
  void close() {
    _recording?.video?.discard();
    _release();
  }

  void _release([CameraException reason = _interrupted]) {
    if (_hasEnded) return;

    _isLive = false;
    _muted?.cancel();
    _recording?.limit?.cancel();
    setDetectors(const <DetectorRequest>[]);
    _tracks.toList().forEach(_giveBack);
    for (final StreamSubscription<web.Event> chance in _screenChances) {
      unawaited(chance.cancel());
    }
    _screen?.release();
    _video.srcObject = null;
    _end.completeError(reason);
  }

  // ---------------------------------------------------------------------------
  // What the browser does by itself
  // ---------------------------------------------------------------------------

  void _watch(web.MediaStreamTrack camera) {
    camera
      // Unplugged, or the permission was taken back.
      ..onended = ((web.Event _) => _interrupt(
        CameraInterruption.disconnected,
      )).toJS
      ..onmute = ((web.Event _) {
        _muted?.cancel();
        _muted = Timer(_silence, () {
          if (camera.muted) _interrupt(_reasonForSilence);
        });
      }).toJS
      ..onunmute = ((web.Event _) => _muted?.cancel()).toJS;
    _video.onerror = ((JSAny? _) => _interrupt(CameraInterruption.failed)).toJS;
  }

  static CameraInterruption get _reasonForSilence => web.document.hidden
      ? CameraInterruption.background
      : CameraInterruption.inUse;

  Future<void> _interrupt(CameraInterruption reason) async {
    if (_hasEnded || _isInterrupted) return;

    if (!_isLive) {
      return _release(
        CameraException(
          reason == CameraInterruption.inUse
              ? CameraFailure.inUse
              : CameraFailure.interrupted,
          reason.name,
        ),
      );
    }

    // The file first: a recorder whose track is stopped may lose its end.
    _isInterrupted = true;
    setDetectors(const <DetectorRequest>[]);
    await _endRecording(isInterrupted: true);
    // An app that is stopping the recording hears of the file first, and then
    // that the camera is gone.
    await Future<void>.delayed(Duration.zero);
    if (_hasEnded) return;

    _release();
    _onInterrupted(reason, _idOf(_camera));
    _report(NativeInterrupted(id, reason));
  }

  void _resized() {
    final Size size = _videoSize;
    if (!_isLive || size.isEmpty || size == _size) return;

    _size = size;
    _report(NativePicture(id, size: size, quarterTurns: 0, mirrored: false));
  }

  // ---------------------------------------------------------------------------
  // The picture
  // ---------------------------------------------------------------------------

  Size get _videoSize =>
      Size(_video.videoWidth.toDouble(), _video.videoHeight.toDouble());

  /// Null while the video has nothing to show.
  WebPicture? get _picture {
    final Size size = _videoSize;
    final bool hasFrame =
        _video.readyState >= web.HTMLMediaElement.HAVE_CURRENT_DATA;

    return hasFrame && !size.isEmpty ? WebPicture(_video, size) : null;
  }

  /// Shows the camera in [view], which fills its box.
  void show(web.HTMLVideoElement view) {
    view
      ..muted = true
      ..autoplay = true
      ..playsInline = true
      // Safari on an iPhone reads the attributes only.
      ..setAttribute('muted', '')
      ..setAttribute('playsinline', '')
      ..disablePictureInPicture = true
      ..srcObject = web.MediaStream(<web.MediaStreamTrack>[_camera].toJS);
    view.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'fill'
      ..pointerEvents = 'none';
  }

  Future<void> set({
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) => _untilEnd(
    _controls.set(
      torch: torch,
      zoom: zoom,
      exposure: exposure,
      focus: focus,
      focusLocked: focusLocked,
    ),
  );

  Future<MagicFile> capture(CaptureRequest request) =>
      _untilEnd(_capture(request));

  Future<MagicFile> _capture(CaptureRequest request) async {
    if (_isCapturing) {
      throw const CameraException(
        CameraFailure.busy,
        'A photo is being taken.',
      );
    }
    if (request.flash == CameraFlash.on) {
      throw const CameraException(
        CameraFailure.unsupported,
        'A browser has no flash for a photo.',
      );
    }
    final WebPicture? picture = _picture;
    if (picture == null) {
      throw const CameraException(
        CameraFailure.failed,
        'The camera shows nothing at the moment.',
      );
    }

    _isCapturing = true;
    try {
      final (web.Blob blob, _) = await jpegOf(
        picture,
        crop: request.crop,
        maxSide: request.maxSide,
        quality: request.quality,
        mirror: request.mirror,
      );

      return fileOf(blob, kind: 'photo', type: 'image/jpeg');
    } on BrowserError catch (error) {
      throw CameraException(CameraFailure.failed, '$error');
    } finally {
      _isCapturing = false;
    }
  }

  void setDetectors(List<DetectorRequest> requests) {
    final Set<String> wanted = <String>{
      for (final DetectorRequest request in requests) request.key,
    };
    _detectors.removeWhere((String key, RunningDetector detector) {
      final bool isGone = !wanted.contains(key);
      if (isGone) detector.stop();

      return isGone;
    });
    if (_isInterrupted) return;

    for (final DetectorRequest request in requests) {
      _detectors[request.key] ??= RunningDetector(
        id,
        request,
        picture: () => _picture,
        report: _report,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Recording
  // ---------------------------------------------------------------------------

  Future<void> startRecording({required bool audio, Duration? maxDuration}) =>
      _untilEnd(_startRecording(audio: audio, maxDuration: maxDuration));

  Future<void> _startRecording({
    required bool audio,
    Duration? maxDuration,
  }) async {
    if (_recording != null) {
      throw const CameraException(
        CameraFailure.busy,
        'A recording runs already.',
      );
    }
    final String? type = WebRecording.typeFor(withSound: audio);
    if (type == null) {
      throw const CameraException(
        CameraFailure.unsupported,
        'This browser records no video.',
      );
    }

    final _Recording recording = _recording = _Recording();
    try {
      web.MediaStreamTrack? microphone;
      if (audio) {
        microphone =
            _microphone ?? (recording.borrowed = await _takeMicrophone());
      }

      final WebRecording video = WebRecording(
        <web.MediaStreamTrack>[_camera, ?microphone],
        type: type,
        // Sharp enough for a hand-held camera, where browsers save too much.
        bitsPerSecond: (_size.width * _size.height * 3).round(),
        onEnded: () => _endRecording(isInterrupted: true),
      );
      recording.video = video;
      await video.start();
      recording.hasStarted = true;
    } on Object catch (error) {
      _forget(recording);
      if (error is CameraException) rethrow;
      throw CameraException(CameraFailure.failed, '$error');
    }

    if (maxDuration != null && !_hasEnded) {
      recording.limit = Timer(
        maxDuration,
        () => _endRecording(isInterrupted: false),
      );
    }
  }

  Future<MagicFile> stopRecording() async {
    final _Recording? recording = _recording;
    if (recording == null) {
      throw CameraException(
        _isLive ? CameraFailure.failed : CameraFailure.interrupted,
        'No recording runs.',
      );
    }

    recording.isAsked = true;
    final MagicFile? file = await _finish(recording);
    if (file == null) {
      throw const CameraException(
        CameraFailure.failed,
        'Nothing playable was recorded.',
      );
    }

    return file;
  }

  /// Ends a recording that nobody stopped, and hands it out as a report. One
  /// that somebody is stopping is only waited for.
  Future<void> _endRecording({required bool isInterrupted}) async {
    final _Recording? recording = _recording;
    if (recording == null) return;
    // Whoever started it hears that it failed, and of no recording.
    if (!recording.hasStarted) return recording.video?.discard();

    final MagicFile? file = await _finish(recording);
    if (_hasEnded || recording.isAsked || recording.isReported) return;

    recording.isReported = true;
    _report(NativeRecorded(id, file: file, isInterrupted: isInterrupted));
  }

  Future<MagicFile?> _finish(_Recording recording) async {
    recording.limit?.cancel();
    final MagicFile? file = await recording.video!.finish();
    _forget(recording);

    return file;
  }

  void _forget(_Recording recording) {
    if (identical(_recording, recording)) _recording = null;
    final web.MediaStreamTrack? borrowed = recording.borrowed;
    recording.borrowed = null;
    if (borrowed != null) _giveBack(borrowed);
  }
}

class _Recording {
  /// Null while the microphone is being asked for.
  WebRecording? video;

  /// A microphone for this recording alone.
  web.MediaStreamTrack? borrowed;

  Timer? limit;

  bool hasStarted = false;

  /// Whether the app asked for the file, so that no report has to bring it.
  bool isAsked = false;

  bool isReported = false;
}
