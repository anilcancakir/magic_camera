import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import 'browser.dart';
import 'frame_reader.dart';
import 'worker_client.dart';

/// Classifies with MediaPipe, whose files `dart run magic:dowel
/// camera:web-vision` writes into the app: with EfficientNet-Lite0, or with a
/// model of the app.
class VisionReader implements FrameReader {
  VisionReader(this._request);

  /// Where the command writes, seen from the start of the app.
  static const String _folder = 'magic_camera';

  /// What is less likely stays out. Lower than on a phone, because this model
  /// spreads food over many classes that only count together.
  static const double _floor = 0.005;

  /// The engine makes every picture small itself, but the way there is long
  /// for a large one.
  static const int _maxSide = 640;

  final DetectorRequest _request;
  WorkerClient? _worker;

  @override
  DetectorIssue get issueWhenBroken => DetectorIssue.modelFailed;

  @override
  Future<void> open() async {
    try {
      final WorkerClient worker = _worker = WorkerClient(
        assetUrl('vision_worker.js'),
        isModule: true,
      );
      await worker.ask(
        WorkerCall(
          open: _VisionFiles(
            engine: appUrl('$_folder/vision_bundle.js'),
            loader: appUrl('$_folder/vision_wasm_module_internal.js'),
            wasm: appUrl('$_folder/vision_wasm_module_internal.wasm'),
            model: appUrl(
              _request.asset ?? '$_folder/efficientnet_lite0.tflite',
            ),
            floor: _floor,
          ),
        ),
      );
    } on WorkerFailure catch (failure) {
      final bool isInstalled = switch (failure.missing) {
        'engine' => false,
        'model' => _request.asset != null,
        _ => true,
      };
      throw ReaderFailure(
        isInstalled ? DetectorIssue.modelFailed : DetectorIssue.missingLibrary,
        isInstalled
            ? failure.message
            : 'Run `dart run magic:dowel camera:web-vision`. '
                  '${failure.message}',
      );
    }
  }

  @override
  Future<NativeReading> read(WebPicture picture) async {
    final web.ImageBitmap frame = await picture.copy(maxSide: _maxSide);
    final WorkerAnswer answer = await _worker!.ask(
      WorkerCall(frame: frame),
      within: const Duration(seconds: 10),
    );

    return NativeReading(
      _request.key,
      labels: <CameraLabel>[
        for (final FoundLabel label in answer.labels.toDart)
          CameraLabel(label.name, label.confidence, index: label.index),
      ],
    );
  }

  @override
  void close() => _worker?.close();
}

extension type _VisionFiles._(JSObject _) implements JSObject {
  external factory _VisionFiles({
    String engine,
    String loader,
    String wasm,
    String model,
    double floor,
  });
}
