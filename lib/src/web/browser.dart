import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui';
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

import '../camera_failure.dart';

/// What the browser threw, the same thing for JavaScript and for WebAssembly.
class BrowserError implements Exception {
  const BrowserError(this.name, this.message);

  factory BrowserError.of(JSAny? error) {
    if (error == null || !error.isA<JSObject>()) {
      return BrowserError('Error', '${error?.dartify()}');
    }

    final JSObject object = error as JSObject;

    return BrowserError(
      object.getProperty<JSAny?>('name'.toJS)?.dartify().toString() ?? 'Error',
      object.getProperty<JSAny?>('message'.toJS)?.dartify().toString() ?? '',
    );
  }

  /// As in `NotAllowedError`.
  final String name;

  final String message;

  /// What it means when it came from an attempt to open a camera.
  CameraException get asCameraException => CameraException(switch (name) {
    'NotAllowedError' || 'SecurityError' => CameraFailure.denied,
    'NotFoundError' || 'OverconstrainedError' => CameraFailure.noCamera,
    'NotReadableError' => CameraFailure.inUse,
    _ => CameraFailure.failed,
  }, toString());

  @override
  String toString() => '$name: $message';
}

/// Waits for [promise], and throws a [BrowserError] when it is rejected.
Future<T> settled<T extends JSAny?>(JSPromise<T> promise) {
  final Completer<T> answer = Completer<T>();
  promise.callMethod<JSAny?>(
    'then'.toJS,
    ((JSAny? value) => answer.complete(value as T)).toJS,
    ((JSAny? error) => answer.completeError(BrowserError.of(error))).toJS,
  );

  return answer.future;
}

/// Whether [object] has something under [name] in this browser.
bool has(JSObject object, String name) =>
    object.getProperty<JSAny?>(name.toJS) != null;

web.MediaDevices? get mediaDevices => has(web.window.navigator, 'mediaDevices')
    ? web.window.navigator.mediaDevices
    : null;

/// The whole URL of [path], which starts where the app does. A worker counts
/// from its own script otherwise.
String appUrl(String path) =>
    Uri.parse(web.document.baseURI).resolve(path).toString();

String assetUrl(String name) => appUrl(
  ui_web.assetManager.getAssetUrl('packages/magic_camera/assets/web/$name'),
);

/// Something the browser can read a picture from, and its size in pixels.
class WebPicture {
  const WebPicture(this.source, this.size);

  /// A video or an `ImageBitmap`.
  final JSObject source;

  final Size size;

  /// A copy for a worker, which the caller closes or gives away. Its longest
  /// side is [maxSide] at most.
  Future<web.ImageBitmap> copy({required int maxSide}) {
    final double longest = size.longestSide;
    if (longest <= maxSide) {
      return settled(web.window.createImageBitmap(source));
    }

    return settled(
      web.window.createImageBitmap(
        source,
        web.ImageBitmapOptions(
          resizeWidth: (size.width * maxSide / longest).round(),
          resizeHeight: (size.height * maxSide / longest).round(),
          resizeQuality: 'medium',
        ),
      ),
    );
  }
}

/// The camera tracks and workers that run, kept by the page itself: after a hot
/// restart the Dart side has forgotten them, and the camera's light is on.
abstract final class Running {
  static _Set get _things {
    const String name = 'magicCameraRunning';
    final _Set? before = globalContext.getProperty<_Set?>(name.toJS);
    if (before != null) return before;

    final _Set things = _Set();
    globalContext.setProperty(name.toJS, things);

    return things;
  }

  static void add(JSObject thing) => _things.add(thing);

  static void end(JSObject thing) {
    _things.delete(thing);
    thing.callMethod<JSAny?>(
      (has(thing, 'terminate') ? 'terminate' : 'stop').toJS,
    );
  }

  static void endAll() =>
      _things.forEach(((JSObject thing) => end(thing)).toJS);
}

@JS('Set')
extension type _Set._(JSObject _) implements JSObject {
  external _Set();
  external void add(JSObject thing);
  external void delete(JSObject thing);
  external void forEach(JSFunction callback);
}
