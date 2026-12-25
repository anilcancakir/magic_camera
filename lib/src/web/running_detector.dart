import 'dart:async';
import 'dart:js_interop';
import 'dart:ui';

import 'package:web/web.dart' as web;

import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import 'browser.dart';
import 'detector_loop.dart';
import 'frame_reader.dart';
import 'jpeg.dart';

/// One detector on a live picture, from the moment it is made until [stop].
class RunningDetector {
  /// The current picture is null while there is none.
  RunningDetector(
    this._session,
    this._request, {
    required this._picture,
    required this._report,
  }) {
    unawaited(_start());
  }

  final int _session;
  final DetectorRequest _request;
  final WebPicture? Function() _picture;
  final void Function(NativeEvent event) _report;

  late final FrameReader? _reader = FrameReader.of(_request);
  late final DetectorLoop _loop = DetectorLoop(
    // A camera has no more than 60 pictures a second.
    every: _request.every < _shortest ? _shortest : _request.every,
    look: _look,
    onBroken: (Object error) => _giveUp(
      ReaderFailure(
        _reader?.issueWhenBroken ?? DetectorIssue.unsupportedPlatform,
        '$error',
      ),
    ),
  );
  static const Duration _shortest = Duration(milliseconds: 16);

  bool _isStopped = false;

  Future<void> _start() async {
    try {
      await _reader?.open();
    } on ReaderFailure catch (failure) {
      return _giveUp(failure);
    }

    if (!_isStopped) _loop.start();
  }

  Future<void> _look() async {
    final WebPicture? picture = _picture();
    if (picture == null) return;

    final FrameReader? reader = _reader;
    final NativeEvent found = reader == null
        ? await _sample(picture)
        : NativeResult(_session, await reader.read(picture));
    if (!_isStopped) _report(found);
  }

  Future<NativeFrame> _sample(WebPicture picture) async {
    final (web.Blob blob, Size size) = await jpegOf(
      picture,
      maxSide: _request.maxSide,
      quality: _request.quality!,
    );

    return NativeFrame(
      _session,
      detector: _request.key,
      bytes: await bytesOf(blob),
      size: size,
    );
  }

  void _giveUp(ReaderFailure failure) {
    if (_isStopped) return;

    stop();
    web.console.warn('magic_camera: $failure'.toJS);
    _report(NativeDetectorIssue(_session, _request.key, failure.issue));
  }

  /// Nothing is reported after this, whatever is still on its way.
  void stop() {
    _isStopped = true;
    _loop.stop();
    _reader?.close();
  }
}
