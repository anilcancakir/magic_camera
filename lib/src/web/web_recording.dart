import 'dart:async';
import 'dart:js_interop';

import 'package:magic/magic.dart' show MagicFile;
import 'package:web/web.dart' as web;

import '../camera_failure.dart';
import 'browser.dart';
import 'jpeg.dart';

/// One video that is being recorded.
class WebRecording {
  /// - [type] is one of [typeFor].
  /// - [onEnded] is told when the browser ended it, and nobody asked for that.
  WebRecording(
    List<web.MediaStreamTrack> tracks, {
    required String type,
    required int bitsPerSecond,
    required void Function() onEnded,
  }) : _recorder = web.MediaRecorder(
         web.MediaStream(tracks.toJS),
         web.MediaRecorderOptions(
           mimeType: type,
           videoBitsPerSecond: bitsPerSecond,
         ),
       ) {
    _recorder
      ..onstart = ((web.Event _) {
        if (!_started.isCompleted) _started.complete();
      }).toJS
      ..ondataavailable = ((web.BlobEvent event) {
        if (event.data.size > 0) _parts.add(event.data);
      }).toJS
      ..onstop = ((web.Event _) {
        _stopped.complete();
        if (_file == null) onEnded();
      }).toJS;
  }

  /// What the browser records, the most widely played first. The plain
  /// `video/mp4` is H.264 in Safari and VP9 in Chrome.
  static String? typeFor({required bool withSound}) => <String>[
    if (withSound) ...<String>[
      'video/mp4;codecs=avc1.42E028,mp4a.40.2',
      'video/mp4;codecs=avc1.42E028,opus',
    ] else
      'video/mp4;codecs=avc1.42E028',
    'video/mp4',
    'video/webm',
  ].where(_isRecorded).firstOrNull;

  static bool _isRecorded(String type) =>
      has(web.window, 'MediaRecorder') &&
      web.MediaRecorder.isTypeSupported(type);

  /// How long a recorder may take to say that it started or stopped.
  static const Duration _patience = Duration(seconds: 5);

  final web.MediaRecorder _recorder;
  final List<web.Blob> _parts = <web.Blob>[];
  final Completer<void> _started = Completer<void>();
  final Completer<void> _stopped = Completer<void>();
  Future<MagicFile?>? _file;

  Future<void> start() async {
    // A part every second, so that no long video waits in the encoder.
    _recorder.start(1000);
    try {
      await Future.any(<Future<void>>[_started.future, _stopped.future])
          .timeout(_patience);
    } on TimeoutException {
      discard();
    }
    if (!_started.isCompleted) {
      throw const CameraException(
        CameraFailure.failed,
        'The recorder does not start.',
      );
    }
  }

  /// Ends it. Null when nothing playable was left. A second call answers with
  /// the same file.
  Future<MagicFile?> finish() => _file ??= _finish();

  Future<MagicFile?> _finish() async {
    _stop();
    try {
      await _stopped.future.timeout(_patience);
    } on TimeoutException {
      // Without its end the file may not play.
      return null;
    }
    if (_parts.isEmpty) return null;

    final String type = _recorder.mimeType.split(';').first;

    return fileOf(
      web.Blob(_parts.toJS, web.BlobPropertyBag(type: type)),
      kind: 'video',
      type: type,
    );
  }

  /// Ends it without a file.
  void discard() {
    _file = Future<MagicFile?>.value();
    _stop();
  }

  void _stop() {
    if (_recorder.state != 'inactive') _recorder.stop();
  }
}
