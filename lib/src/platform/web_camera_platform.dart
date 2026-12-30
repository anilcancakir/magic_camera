import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:web/web.dart' as web;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../camera_picture.dart';
import '../detectors/camera_result.dart';
import '../session/camera_phase.dart';
import '../web/browser.dart';
import '../web/frame_reader.dart';
import '../web/web_devices.dart';
import '../web/web_session.dart';
import 'camera_platform.dart';
import 'native_event.dart';

/// The browser's camera, on every browser that has `getUserMedia`.
class WebCameraPlatform implements CameraPlatform {
  // Synchronous for the same reason as on the channel: no report is overtaken
  // by an answer that came after it.
  final StreamController<NativeEvent> _events =
      StreamController<NativeEvent>.broadcast(sync: true);

  WebSession? _session;

  /// Forgets to wait for the return of what the last interruption took away.
  void Function()? _stopWaiting;

  /// A page that is not served over HTTPS has none, `localhost` aside.
  @override
  bool get isSupported => mediaDevices != null;

  @override
  Stream<NativeEvent> get events => _events.stream;

  @override
  Future<void> reset() async {
    _leave();
    Running.endAll();
  }

  /// Closes what is open, and hears nothing more of what was.
  void _leave() {
    _stopWaiting?.call();
    _stopWaiting = null;
    _session?.close();
    _session = null;
  }

  @override
  Future<CameraHost> host() => Future<CameraHost>.error(
    const CameraException(CameraFailure.unsupported),
  );

  @override
  Future<List<CameraDevice>> cameras() async {
    try {
      return await webCameras();
    } on BrowserError catch (error) {
      throw error.asCameraException;
    }
  }

  @override
  Future<CameraPermission> permission(
    CameraPermissionKind kind, {
    required bool ask,
  }) async {
    // Another question would mute the camera that runs, on an iPhone.
    if (kind == CameraPermissionKind.camera && (_session?.isLive ?? false)) {
      return CameraPermission.granted;
    }

    final CameraPermission now = await webPermission(kind);
    if (!ask || now != CameraPermission.undetermined) return now;

    return askWebPermission(kind);
  }

  @override
  Future<CameraPicture> open(OpenRequest request) async {
    _leave();
    final WebSession session = _session = WebSession(
      request,
      report: _events.add,
      onInterrupted: (CameraInterruption reason, String cameraId) =>
          _interrupted(request.id, reason, cameraId),
    );

    try {
      return await session.open();
    } on Object {
      if (identical(_session, session)) _session = null;
      rethrow;
    }
  }

  void _interrupted(int id, CameraInterruption reason, String cameraId) {
    _session = null;
    _stopWaiting = switch (reason) {
      CameraInterruption.disconnected => _whenOnce(
        mediaDevices!,
        'devicechange',
        () async => (await webCameras()).any(
          (CameraDevice device) => device.id == cameraId,
        ),
        () => _events.add(NativeResumable(id)),
      ),
      CameraInterruption.background => _whenOnce(
        web.document,
        'visibilitychange',
        () async => !web.document.hidden,
        () => _events.add(NativeResumable(id)),
      ),
      // No browser tells when another program lets go of the camera.
      _ => null,
    };
  }

  /// Calls [then] at the first [event] after which [isSo], unless the returned
  /// function was called before.
  static void Function() _whenOnce(
    web.EventTarget target,
    String event,
    Future<bool> Function() isSo,
    void Function() then,
  ) {
    late final StreamSubscription<web.Event> events;
    bool isDone = false;
    events = web.EventStreamProvider<web.Event>(event)
        .forTarget(target)
        .listen((_) async {
          if (!await isSo() || isDone) return;

          isDone = true;
          unawaited(events.cancel());
          then();
        });

    return () {
      isDone = true;
      unawaited(events.cancel());
    };
  }

  @override
  Future<void> close(int id) async {
    if (_session?.id == id) _leave();
  }

  WebSession _open(int id) {
    final WebSession? session = _session;
    if (session == null || session.id != id || !session.isLive) {
      throw const CameraException(CameraFailure.interrupted);
    }

    return session;
  }

  @override
  Future<void> setDetectors(int id, List<DetectorRequest> detectors) async =>
      _open(id).setDetectors(detectors);

  /// No detector follows in a browser.
  @override
  Future<void> pin(int id, int follow, List<int> frames) async {}

  @override
  Future<bool> keep(KeepRequest request) async => false;

  @override
  Future<Uint8List?> render(RenderRequest request) async => null;

  @override
  Future<List<CameraTextLine>?> readText(TextRequest request) async => null;

  @override
  Future<void> set(
    int id, {
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) async => _open(id).set(
    torch: torch,
    zoom: zoom,
    exposure: exposure,
    focus: focus,
    focusLocked: focusLocked,
  );

  @override
  Future<MagicFile> capture(int id, CaptureRequest request) async =>
      _open(id).capture(request);

  @override
  Future<void> startRecording(
    int id, {
    required bool audio,
    Duration? maxDuration,
  }) async => _open(id).startRecording(audio: audio, maxDuration: maxDuration);

  @override
  Future<MagicFile> stopRecording(int id) async => _open(id).stopRecording();

  /// A browser runs no detector that loads for long.
  @override
  Future<void> prepare(List<DetectorRequest> detectors) async {}

  @override
  Future<List<NativeReading>> read(
    MagicFile file,
    List<DetectorRequest> detectors,
  ) async {
    final Uint8List? bytes = await file.readAsBytes();
    if (bytes == null) {
      throw const CameraException(CameraFailure.failed, 'The file is empty.');
    }

    final web.ImageBitmap picture;
    try {
      picture = await settled(
        web.window.createImageBitmap(
          web.Blob(<JSUint8Array>[bytes.toJS].toJS),
          web.ImageBitmapOptions(imageOrientation: 'from-image'),
        ),
      );
    } on BrowserError catch (error) {
      throw CameraException(CameraFailure.failed, '$error');
    }

    try {
      final WebPicture source = WebPicture(
        picture,
        Size(picture.width.toDouble(), picture.height.toDouble()),
      );

      return <NativeReading>[
        for (final DetectorRequest detector in detectors)
          await _readOnce(source, detector),
      ];
    } finally {
      picture.close();
    }
  }

  static Future<NativeReading> _readOnce(
    WebPicture picture,
    DetectorRequest request,
  ) async {
    final FrameReader reader = FrameReader.of(request)!;
    try {
      await reader.open();

      return await reader.read(picture);
    } on ReaderFailure catch (failure) {
      web.console.warn('magic_camera: $failure'.toJS);

      return NativeReading(request.key, issue: failure.issue);
    } on Exception catch (error) {
      web.console.warn('magic_camera: $error'.toJS);

      return NativeReading(request.key, issue: reader.issueWhenBroken);
    } finally {
      reader.close();
    }
  }

  @override
  Widget buildPreview(int id, CameraPicture picture) => Listener(
    // A platform view wins every tap over the detector around it. This one is
    // hit as a `Texture` is, and competes for nothing.
    behavior: HitTestBehavior.opaque,
    child: HtmlElementView.fromTagName(
      key: ValueKey<int>(id),
      tagName: 'video',
      hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      onElementCreated: (Object element) =>
          _session?.show(element as web.HTMLVideoElement),
    ),
  );
}
