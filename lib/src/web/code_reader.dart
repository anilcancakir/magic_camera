import 'dart:js_interop';
import 'dart:ui';

import 'package:web/web.dart' as web;

import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import 'browser.dart';
import 'browser_words.dart';
import 'frame_reader.dart';
import 'worker_client.dart';

/// Reads codes with the browser's own detector where it knows every format that
/// was asked for, and else with zxing, which is fetched only then.
class CodeReader implements FrameReader {
  CodeReader(this._request);

  /// A canvas on an iPhone holds no more than a square of this side.
  static const int _maxSide = 4096;

  final DetectorRequest _request;
  late final Set<CodeFormat> _formats = _request.formats!;

  BarcodeDetector? _browser;
  WorkerClient? _zxing;
  bool _isClosed = false;

  @override
  DetectorIssue issueWhenBroken = DetectorIssue.unsupportedPlatform;

  @override
  Future<void> open() async {
    _browser = await _browserDetector();
    if (_browser == null) await _openZxing();
  }

  Future<BarcodeDetector?> _browserDetector() async {
    if (!has(web.window, 'BarcodeDetector')) return null;

    final Set<String> known;
    try {
      known = <String>{
        for (final JSString name in (await settled(
          BarcodeDetector.getSupportedFormats(),
        )).toDart)
          name.toDart,
      };
    } on BrowserError {
      // It is there in name only.
      return null;
    }

    final Set<String> asked = _formats.map(browserFormats.nameOf).toSet();
    if (!known.containsAll(asked)) return null;

    return BarcodeDetector(
      BarcodeDetectorOptions(
        formats: <JSString>[
          for (final CodeFormat format in searchedFor(_formats))
            browserFormats.nameOf(format).toJS,
        ].toJS,
      ),
    );
  }

  Future<void> _openZxing() async {
    if (_isClosed) return;

    try {
      final WorkerClient zxing = _zxing = WorkerClient(
        assetUrl('codes_worker.js'),
        isModule: false,
      );
      await zxing.ask(
        WorkerCall(
          open: _ZxingFiles(
            reader: assetUrl('zxing/zxing_reader.js'),
            wasm: assetUrl('zxing/zxing_reader.wasm'),
          ),
        ),
      );
    } on WorkerFailure catch (failure) {
      // For the frames that still come, when the browser's own one broke.
      issueWhenBroken = DetectorIssue.missingLibrary;
      throw ReaderFailure(issueWhenBroken, failure.message);
    }
  }

  @override
  Future<NativeReading> read(WebPicture picture) async {
    final BarcodeDetector? browser = _browser;
    if (browser != null) {
      try {
        final List<CameraCode> codes = await _readWithBrowser(browser, picture);
        // Chrome on a Mac finds a PDF417 and does not say what is in it.
        if (codes.every((CameraCode code) => code.value.isNotEmpty)) {
          return NativeReading(_request.key, codes: codes);
        }
      } on BrowserError {
        // On some systems the detector is there and the service behind it is
        // not, which only shows now.
      }
      _browser = null;
      await _openZxing();
    }

    return NativeReading(_request.key, codes: await _readWithZxing(picture));
  }

  static Future<List<CameraCode>> _readWithBrowser(
    BarcodeDetector browser,
    WebPicture picture,
  ) async {
    final Size size = picture.size;

    return <CameraCode>[
      for (final DetectedBarcode code in (await settled(
        browser.detect(picture.source),
      )).toDart)
        ?_code(browserFormats[code.format], code.rawValue, <Offset>[
          for (final web.DOMPointInit corner in code.cornerPoints.toDart)
            Offset(corner.x / size.width, corner.y / size.height),
        ]),
    ];
  }

  Future<List<CameraCode>> _readWithZxing(WebPicture picture) async {
    final web.ImageBitmap frame = await picture.copy(maxSide: _maxSide);
    final WorkerAnswer answer = await _zxing!.ask(
      WorkerCall(
        frame: frame,
        formats: <JSString>[
          for (final CodeFormat format in searchedFor(_formats))
            zxingFormats.nameOf(format).toJS,
        ].toJS,
      ),
      within: const Duration(seconds: 10),
    );

    return <CameraCode>[
      for (final FoundCode code in answer.codes.toDart)
        ?_code(
          zxingFormats[code.format],
          code.value,
          _pairs(code.corners.toDart),
        ),
    ];
  }

  static List<Offset> _pairs(List<JSNumber> numbers) => <Offset>[
    for (int i = 0; i + 1 < numbers.length; i += 2)
      Offset(numbers[i].toDartDouble, numbers[i + 1].toDartDouble),
  ];

  /// Null for a format that has no name here.
  static CameraCode? _code(
    CodeFormat? format,
    String value,
    List<Offset> corners,
  ) => format == null
      ? null
      : CameraCode(
          value: value,
          format: format,
          bounds: boundsOf(corners),
          corners: corners,
        );

  @override
  void close() {
    _isClosed = true;
    _zxing?.close();
  }
}

extension type _ZxingFiles._(JSObject _) implements JSObject {
  external factory _ZxingFiles({String reader, String wasm});
}

/// https://wicg.github.io/shape-detection-api/, which `package:web` leaves out.
@JS()
extension type BarcodeDetector._(JSObject _) implements JSObject {
  external factory BarcodeDetector(BarcodeDetectorOptions options);

  external static JSPromise<JSArray<JSString>> getSupportedFormats();

  external JSPromise<JSArray<DetectedBarcode>> detect(JSObject image);
}

extension type BarcodeDetectorOptions._(JSObject _) implements JSObject {
  external factory BarcodeDetectorOptions({JSArray<JSString> formats});
}

extension type DetectedBarcode._(JSObject _) implements JSObject {
  external String get format;
  external String get rawValue;

  /// In pixels of the picture.
  external JSArray<web.DOMPointInit> get cornerPoints;
}
