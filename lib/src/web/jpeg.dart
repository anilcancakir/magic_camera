import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui';

import 'package:magic/magic.dart' show MagicFile;
import 'package:web/web.dart' as web;

import 'browser.dart';
import 'browser_words.dart';

/// [crop] of [picture] as a JPEG, and its size in pixels. The [quality] is from
/// 1 to 100.
Future<(web.Blob, Size)> jpegOf(
  WebPicture picture, {
  required int quality,
  Rect? crop,
  int? maxSide,
  bool mirror = false,
}) async {
  final Rect from = cropOf(picture.size, crop);
  final Size to = fittedTo(from.size, maxSide);
  final web.HTMLCanvasElement canvas = web.HTMLCanvasElement()
    ..width = to.width.toInt()
    ..height = to.height.toInt();
  final web.CanvasRenderingContext2D context = canvas.context2D;

  if (mirror) {
    context
      ..translate(to.width, 0)
      ..scale(-1, 1);
  }
  context
    ..imageSmoothingQuality = 'high'
    ..drawImage(
      picture.source,
      from.left,
      from.top,
      from.width,
      from.height,
      0,
      0,
      to.width,
      to.height,
    );

  final Completer<web.Blob?> written = Completer<web.Blob?>();
  canvas.toBlob(
    ((web.Blob? blob) => written.complete(blob)).toJS,
    'image/jpeg',
    (quality / 100).toJS,
  );
  final web.Blob? blob = await written.future;

  // Safari keeps the pixels of a canvas for a while after it is gone.
  canvas.width = 0;
  if (blob == null) {
    throw BrowserError('EncodingError', 'No JPEG of $to was written.');
  }

  return (blob, to);
}

Future<Uint8List> bytesOf(web.Blob blob) async =>
    (await settled(blob.arrayBuffer())).toDart.asUint8List();

/// The browser keeps the content of [blob] until somebody reads it.
MagicFile fileOf(web.Blob blob, {required String kind, required String type}) {
  final String extension = type == 'image/jpeg' ? 'jpg' : type.split('/').last;

  return MagicFile(
    name: '$kind-${DateTime.now().millisecondsSinceEpoch}.$extension',
    size: blob.size,
    mimeType: type,
    bytesReader: () => bytesOf(blob),
  );
}
