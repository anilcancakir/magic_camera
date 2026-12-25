import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dowel/dowel.dart';

/// `camera:web-vision`: writes the vision engine and the default model into the
/// app's `web/magic_camera/`, for `LabelDetector` and `ModelDetector` in a
/// browser. An app that uses neither does not need it.
///
/// Every file is pinned to a hash. All of them are checked before the first one
/// is written, so a run that fails leaves the folder as it was.
///
/// ```bash
/// dart run magic:dowel camera:web-vision
/// ```
class WebVisionCommand extends DowelCommand {
  WebVisionCommand({this._files = pinned});

  /// MediaPipe Tasks Vision, whose hashes are those of the files in the
  /// package `@mediapipe/tasks-vision` on npm, and EfficientNet-Lite0.
  ///
  /// 0.10.35 is the last version that sends nothing: from 1.0.0 on the engine
  /// reports its usage to a server of Google.
  static const List<PinnedFile> pinned = <PinnedFile>[
    PinnedFile(
      'vision_bundle.js',
      url: '$_engine/vision_bundle.mjs',
      sha256:
          '55d7ab624fbb70dcc5adc4ae6d7ea9cfcb569139d3dbfbf2b1deafcb966bc0fe',
    ),
    PinnedFile(
      'vision_wasm_module_internal.js',
      url: '$_engine/wasm/vision_wasm_module_internal.js',
      sha256:
          '1f1d6215324a1fe62f6742d49a3db911170987ca18ad8c1b75f1a1c82acf2b44',
    ),
    PinnedFile(
      'vision_wasm_module_internal.wasm',
      url: '$_engine/wasm/vision_wasm_module_internal.wasm',
      sha256:
          '617b8e0248dbd27e9d7ece4218004eae4cefb499196d1bb4fa0e3fef21708756',
    ),
    PinnedFile(
      'efficientnet_lite0.tflite',
      url:
          'https://storage.googleapis.com/mediapipe-models/image_classifier/'
          'efficientnet_lite0/int8/1/efficientnet_lite0.tflite',
      sha256:
          'bc2ffe19c1118de0c0c2a9088992da5589722656e0fba81421385300a4a34b16',
    ),
  ];

  static const String _engine =
      'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.35';

  final List<PinnedFile> _files;

  @override
  String get signature => 'camera:web-vision';

  @override
  String get description =>
      'Write the vision engine and the default model into web/magic_camera/, '
      'for LabelDetector and ModelDetector in a browser';

  @override
  CommandBoot get boot => CommandBoot.none;

  /// The app to write into. Overridable so that a test can name its own.
  String getProjectRoot() => FileHelper.findProjectRoot();

  @override
  Future<int> handle(DowelContext ctx) async {
    final Directory web = Directory('${getProjectRoot()}/web');
    if (!web.existsSync()) {
      ctx.output.error(
        'This app has no web/ folder. Add one with '
        '`flutter create --platforms=web .` first.',
      );
      return 1;
    }

    // 1. What is there and right stays as it is.
    final Directory target = Directory('${web.path}/magic_camera');
    final List<PinnedFile> missing = <PinnedFile>[
      for (final PinnedFile file in _files)
        if (!file.isIn(target)) file,
    ];
    if (missing.isEmpty) {
      ctx.output.success('web/magic_camera/ is complete already.');
      return 0;
    }

    // 2. All of them have to be right before the first one is written.
    final Map<PinnedFile, Uint8List> contents = <PinnedFile, Uint8List>{};
    for (final PinnedFile file in missing) {
      ctx.output.info('Downloading ${file.name} ...');
      try {
        contents[file] = await file.download();
      } on Exception catch (error) {
        ctx.output.error('${file.name}: $error. Nothing was written.');
        return 1;
      }
    }

    // 3. Side by side first, so that a full disk breaks no file in use.
    try {
      _write(target, contents);
    } on FileSystemException catch (error) {
      ctx.output.error('web/magic_camera/ could not be written: $error');
      return 1;
    }

    ctx.output.success(
      'web/magic_camera/ is complete. Commit it, or run this command before '
      'each web build.',
    );
    return 0;
  }

  static void _write(Directory target, Map<PinnedFile, Uint8List> contents) {
    target.createSync(recursive: true);
    final Map<File, String> written = <File, String>{};
    try {
      contents.forEach((PinnedFile file, Uint8List bytes) {
        final String path = '${target.path}/${file.name}';
        final File part = File('$path.part');
        written[part] = path;
        part.writeAsBytesSync(bytes, flush: true);
      });
      written.forEach((File part, String path) => part.renameSync(path));
    } finally {
      for (final File part in written.keys) {
        if (part.existsSync()) part.deleteSync();
      }
    }
  }
}

/// A file of somebody else that may only be the one it was when it was chosen.
class PinnedFile {
  const PinnedFile(this.name, {required this.url, required this.sha256});

  /// What it is called in the app, whatever the server calls it.
  final String name;

  final String url;

  /// In lower case hexadecimal digits.
  final String sha256;

  bool _isRight(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString() == sha256;

  bool isIn(Directory directory) {
    final File file = File('${directory.path}/$name');

    return file.existsSync() && _isRight(file.readAsBytesSync());
  }

  /// Throws an [Exception] when the content is not the pinned one.
  Future<Uint8List> download() async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final HttpClientRequest request = await client.getUrl(Uri.parse(url));
      // A server that goes silent would keep the command waiting for ever.
      final HttpClientResponse response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('$url answered ${response.statusCode}');
      }

      final BytesBuilder bytes = BytesBuilder(copy: false);
      await response.timeout(const Duration(seconds: 30)).forEach(bytes.add);

      final Uint8List content = bytes.takeBytes();
      if (!_isRight(content)) {
        throw HttpException('$url does not have the pinned SHA-256');
      }

      return content;
    } finally {
      client.close(force: true);
    }
  }
}
