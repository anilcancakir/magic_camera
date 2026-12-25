import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser.dart';

/// A worker of this package, asked one thing at a time or several.
///
/// It runs until [close], which nothing else does for it.
class WorkerClient {
  /// Throws a [WorkerFailure] where the browser refuses the script at once.
  WorkerClient(String script, {required bool isModule}) {
    try {
      _worker = web.Worker(
        script.toJS,
        web.WorkerOptions(type: isModule ? 'module' : 'classic'),
      );
    } on Object catch (error) {
      throw WorkerFailure('$error');
    }

    Running.add(_worker);
    _worker
      ..onmessage = ((web.MessageEvent event) => _hear(
        event.data as WorkerAnswer,
      )).toJS
      // The script is not there or not allowed, or it ended.
      ..onerror = ((web.Event _) => _end(
        const WorkerFailure('The worker does not run.'),
      )).toJS;
  }

  late final web.Worker _worker;
  final Map<int, Completer<WorkerAnswer>> _waiting =
      <int, Completer<WorkerAnswer>>{};
  int _lastCall = 0;
  WorkerFailure? _ended;

  /// Gives [WorkerCall.frame] away, also when this fails. Throws a
  /// [WorkerFailure] when the worker does, when it does not answer [within] the
  /// time, and when it is closed meanwhile.
  Future<WorkerAnswer> ask(WorkerCall call, {Duration? within}) async {
    final WorkerFailure? ended = _ended;
    if (ended != null) {
      call.frame?.close();
      throw ended;
    }

    final int number = call.call = ++_lastCall;
    final Completer<WorkerAnswer> answer = _waiting[number] =
        Completer<WorkerAnswer>();
    final web.ImageBitmap? frame = call.frame;
    _worker.postMessage(call, <JSObject>[?frame].toJS);

    try {
      return await (within == null
          ? answer.future
          : answer.future.timeout(within));
    } on TimeoutException {
      throw const WorkerFailure('The worker does not answer.');
    } finally {
      _waiting.remove(number);
    }
  }

  void _hear(WorkerAnswer answer) {
    final Completer<WorkerAnswer>? waiting = _waiting[answer.call];
    final String? error = answer.error;
    error == null
        ? waiting?.complete(answer)
        : waiting?.completeError(WorkerFailure(error, answer.missing));
  }

  void _end(WorkerFailure failure) {
    if (_ended != null) return;

    _ended = failure;
    Running.end(_worker);
    for (final Completer<WorkerAnswer> waiting in _waiting.values) {
      waiting.completeError(failure);
    }
  }

  void close() => _end(const WorkerFailure('The worker is closed.'));
}

class WorkerFailure implements Exception {
  const WorkerFailure(this.message, [this.missing]);

  final String message;

  /// Which file is not there, `engine` or `model`, where the worker knows.
  final String? missing;

  @override
  String toString() => message;
}

/// What a worker is asked. The comments at the top of `assets/web/*.js` say
/// what each of them takes and answers.
extension type WorkerCall._(JSObject _) implements JSObject {
  external factory WorkerCall({
    JSObject? open,
    web.ImageBitmap? frame,
    JSArray<JSString>? formats,
  });

  external int call;
  external web.ImageBitmap? get frame;
}

extension type WorkerAnswer._(JSObject _) implements JSObject {
  external int get call;
  external String? get error;
  external String? get missing;
  external JSArray<FoundCode> get codes;
  external JSArray<FoundLabel> get labels;
}

extension type FoundCode._(JSObject _) implements JSObject {
  external String get format;
  external String get value;

  /// x and y in turn, from 0 to 1.
  external JSArray<JSNumber> get corners;
}

extension type FoundLabel._(JSObject _) implements JSObject {
  external int get index;
  external String get name;
  external double get confidence;
}
