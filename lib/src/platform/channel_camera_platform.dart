import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile, MagicPlatform;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../camera_picture.dart';
import '../detectors/camera_result.dart';
import '../session/camera_phase.dart';
import '../tracking/steady.dart';
import 'camera_platform.dart';
import 'native_event.dart';

/// The Swift and Kotlin halves, through the `magic_camera` channel.
class ChannelCameraPlatform implements CameraPlatform {
  static const MethodChannel _native = MethodChannel('magic_camera');

  // Synchronous, so that a report is not overtaken by an answer that the native
  // half sent after it.
  late final StreamController<NativeEvent> _events =
      StreamController<NativeEvent>.broadcast(
        sync: true,
        onListen: () => _native.setMethodCallHandler(_heard),
        onCancel: () => _native.setMethodCallHandler(null),
      );

  @override
  bool get isSupported =>
      // First: flutter-tvos reports an Apple TV as iOS.
      !MagicPlatform.isTvOS &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  @override
  Stream<NativeEvent> get events => _events.stream;

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _native.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw CameraException(
        CameraFailure.values.asNameMap()[error.code] ?? CameraFailure.failed,
        error.message,
      );
    } on MissingPluginException catch (error) {
      throw CameraException(CameraFailure.unsupported, error.message);
    }
  }

  @override
  Future<void> reset() => _call<void>('reset');

  @override
  Future<List<CameraDevice>> cameras() async {
    final List<Object?> cameras = (await _call<List<Object?>>('cameras'))!;

    return <CameraDevice>[
      for (final Map<Object?, Object?> camera in cameras.cast())
        CameraDevice(
          id: camera['id']! as String,
          name: camera['name']! as String,
          lens: CameraLens.values.byName(camera['lens']! as String),
        ),
    ];
  }

  @override
  Future<CameraHost> host() async {
    final Map<Object?, Object?> host = (await _call<Map<Object?, Object?>>(
      'device',
    ))!;

    return CameraHost(
      model: host['model']! as String,
      system: host['system']! as String,
      battery: (host['battery'] as num?)?.toDouble(),
    );
  }

  @override
  Future<CameraPermission> permission(
    CameraPermissionKind kind, {
    required bool ask,
  }) async {
    final String? answer = await _call<String>('permission', <String, Object?>{
      'kind': kind.name,
      'ask': ask,
    });

    return CameraPermission.values.byName(answer!);
  }

  @override
  Future<CameraPicture> open(OpenRequest request) async {
    final Map<Object?, Object?> picture = (await _call<Map<Object?, Object?>>(
      'open',
      <String, Object?>{
        'id': request.id,
        'cameraId': request.cameraId,
        'lens': request.lens.name,
        'resolution': request.resolution.name,
        'detectors': _detectorMaps(request.detectors),
        'video': request.video,
        'audio': request.audio,
        'analysis': request.analysis.name,
        'prepareText': request.prepareText,
        'keepScreenOn': request.keepScreenOn,
      },
    ))!;
    final Map<Object?, Object?> abilities =
        picture['abilities']! as Map<Object?, Object?>;

    return CameraPicture(
      textureId: picture['textureId']! as int,
      size: _size(picture),
      quarterTurns: picture['quarterTurns']! as int,
      mirrored: picture['mirrored']! as bool,
      cameraId: picture['cameraId']! as String,
      lens: CameraLens.values.byName(picture['lens']! as String),
      analysisSize: _analysisSize(picture),
      abilities: CameraAbilities(
        torch: abilities['torch']! as bool,
        flash: abilities['flash']! as bool,
        focusPoint: abilities['focusPoint']! as bool,
        focusLock: abilities['focusLock']! as bool,
        video: abilities['video']! as bool,
        minZoom: _double(abilities['minZoom']),
        maxZoom: _double(abilities['maxZoom']),
        minExposure: _double(abilities['minExposure']),
        maxExposure: _double(abilities['maxExposure']),
      ),
    );
  }

  @override
  Future<void> close(int id) =>
      _call<void>('close', <String, Object?>{'id': id});

  @override
  Future<void> setDetectors(int id, List<DetectorRequest> detectors) =>
      _call<void>('setDetectors', <String, Object?>{
        'id': id,
        'detectors': _detectorMaps(detectors),
      });

  @override
  Future<void> pin(int id, int follow, List<int> frames) => _call<void>(
    'pin',
    <String, Object?>{'id': id, 'follow': follow, 'frames': frames},
  );

  @override
  Future<bool> keep(KeepRequest request) async =>
      (await _call<bool>('keep', <String, Object?>{
        'follow': request.follow,
        'frame': request.frame,
        'as': request.keep,
        'crops': <Object?>[
          for (final PictureCut cut in request.crops)
            <String, Object?>{
              'from': cut.from,
              'as': cut.as,
              'area': _rectMap(cut.area),
              'maxSide': cut.maxSide,
            },
        ],
        'drop': request.drop,
      })) ??
      false;

  @override
  Future<Uint8List?> render(RenderRequest request) =>
      _call<Uint8List>('render', <String, Object?>{
        'picture': request.picture,
        'area': _rectMap(request.area),
        'width': request.width,
        'height': request.height,
        'pad': request.pad,
        'quality': request.quality,
        'line': request.line,
        'outlines': Int32List.fromList(<int>[
          for (final (:left, :top, :right, :bottom)
              in request.outlines) ...<int>[left, top, right, bottom],
        ]),
        'plates': Int32List.fromList(<int>[
          for (final (:x, :y, :dot, :number) in request.plates) ...<int>[
            x,
            y,
            dot,
            number,
          ],
        ]),
      });

  @override
  Future<List<CameraTextLine>?> readText(TextRequest request) async {
    final List<Object?>? lines = await _call<List<Object?>>(
      'readText',
      <String, Object?>{
        'picture': request.picture,
        'area': _rectMap(request.area),
        'words': request.words,
        'languages': request.languages,
      },
    );
    if (lines == null) return null;

    return <CameraTextLine>[
      for (final Map<Object?, Object?> line in _maps(lines))
        CameraTextLine(
          line['text']! as String,
          bounds: _rect(line),
          confidence: _double(line['confidence']),
        ),
    ];
  }

  static Map<String, Object?> _rectMap(Rect rect) => <String, Object?>{
    'left': rect.left,
    'top': rect.top,
    'width': rect.width,
    'height': rect.height,
  };

  @override
  Future<void> set(
    int id, {
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) => _call<void>('set', <String, Object?>{
    'id': id,
    'torch': ?torch,
    'zoom': ?zoom,
    'exposure': ?exposure,
    if (focus != null) 'focus': <String, Object?>{'x': focus.dx, 'y': focus.dy},
    'focusLocked': ?focusLocked,
  });

  @override
  Future<MagicFile> capture(int id, CaptureRequest request) async {
    final Rect? crop = request.crop;
    final Map<Object?, Object?>? photo = await _call<Map<Object?, Object?>>(
      'capture',
      <String, Object?>{
        'id': id,
        'crop': crop == null
            ? null
            : <String, Object?>{
                'left': crop.left,
                'top': crop.top,
                'width': crop.width,
                'height': crop.height,
              },
        'maxSide': request.maxSide,
        'quality': request.quality,
        'flash': request.flash.name,
        'mirror': request.mirror,
      },
    );

    return _file(photo!['path']! as String, 'image/jpeg');
  }

  @override
  Future<void> startRecording(
    int id, {
    required bool audio,
    Duration? maxDuration,
  }) => _call<void>('startRecording', <String, Object?>{
    'id': id,
    'audio': audio,
    'maxDuration': maxDuration?.inMilliseconds,
  });

  @override
  Future<MagicFile> stopRecording(int id) async {
    final Map<Object?, Object?>? video = await _call<Map<Object?, Object?>>(
      'stopRecording',
      <String, Object?>{'id': id},
    );

    return _file(video!['path']! as String, 'video/mp4');
  }

  @override
  Future<void> prepare(List<DetectorRequest> detectors) => _call<void>(
    'prepare',
    <String, Object?>{'detectors': _detectorMaps(detectors)},
  );

  @override
  Future<List<NativeReading>> read(
    MagicFile file,
    List<DetectorRequest> detectors,
  ) async {
    final String? path = file.path;
    final Uint8List? bytes = path == null ? await file.readAsBytes() : null;
    if (path == null && bytes == null) {
      throw const CameraException(CameraFailure.failed, 'The file is empty.');
    }

    final List<Object?>? readings = await _call<List<Object?>>(
      'read',
      <String, Object?>{
        'path': path,
        'bytes': bytes,
        'detectors': _detectorMaps(detectors),
      },
    );

    return <NativeReading>[
      for (final Map<Object?, Object?> reading in readings!.cast())
        _reading(reading),
    ];
  }

  @override
  Widget buildPreview(int id, CameraPicture picture) => RotatedBox(
    quarterTurns: picture.quarterTurns,
    child: Texture(textureId: picture.textureId!),
  );

  // ---------------------------------------------------------------------------
  // What the native half reports
  // ---------------------------------------------------------------------------

  Future<void> _heard(MethodCall call) async {
    final Map<Object?, Object?> report =
        call.arguments as Map<Object?, Object?>;
    final int id = report['id']! as int;

    _events.add(switch (call.method) {
      'picture' => NativePicture(
        id,
        size: _size(report),
        quarterTurns: report['quarterTurns']! as int,
        mirrored: report['mirrored']! as bool,
        analysisSize: _analysisSize(report),
      ),
      'result' => NativeResult(id, _reading(report)),
      'frame' => NativeFrame(
        id,
        detector: report['detector']! as String,
        bytes: report['bytes']! as Uint8List,
        size: _size(report),
      ),
      'detector' => NativeDetectorIssue(
        id,
        report['detector']! as String,
        _issue(report),
      ),
      'interrupted' => NativeInterrupted(
        id,
        CameraInterruption.values.byName(report['reason']! as String),
      ),
      'resumable' => NativeResumable(id),
      'heat' => NativeHeat(
        id,
        CameraHeat.values.byName(report['heat']! as String),
        headroom: (report['headroom'] as num?)?.toDouble(),
      ),
      'recorded' => NativeRecorded(
        id,
        file: switch (report['path'] as String?) {
          null => null,
          final String path => _file(path, 'video/mp4'),
        },
        isInterrupted: report['reason'] == 'interrupted',
      ),
      _ => throw MissingPluginException(call.method),
    });
  }

  static NativeReading _reading(Map<Object?, Object?> report) => NativeReading(
    report['detector']! as String,
    codes: <CameraCode>[
      for (final Map<Object?, Object?> code in _maps(report['codes']))
        CameraCode(
          value: code['value']! as String,
          format: CodeFormat.values.byName(code['format']! as String),
          bounds: _rect(code['bounds']! as Map<Object?, Object?>),
          corners: _corners(code['corners']! as List<Object?>),
        ),
    ],
    labels: <CameraLabel>[
      for (final Map<Object?, Object?> label in _maps(report['labels']))
        CameraLabel(
          label['label'] as String? ?? '',
          _double(label['confidence']),
          index: label['index'] as int?,
        ),
    ],
    objects: _objects(report),
    took: switch (report['took'] as num?) {
      null => null,
      final num ms => _milliseconds(ms),
    },
    unit: switch (report['unit'] as String?) {
      null => null,
      final String unit => ProcessingUnit.values.byName(unit),
    },
    signals: report.containsKey('sharpness') ? _signals(report) : null,
    points: report.containsKey('numbers') ? _points(report) : null,
    issue: _issue(report),
    at: switch (report['at'] as num?) {
      null => null,
      final num ms => _milliseconds(ms),
    },
    link: report.containsKey('links') ? _link(report) : null,
  );

  static NativeLink _link(Map<Object?, Object?> report) => NativeLink(
    frame: report['frame']! as int,
    isKey: report['key']! as bool,
    dropped: report['dropped'] as int?,
    size: _size(report),
    fullSize: switch (report['fullWidth'] as num?) {
      null => null,
      final num width => Size(width.toDouble(), _double(report['fullHeight'])),
    },
    sharpness: report['boxSharpness'] as Float32List?,
    area: switch (report['area']) {
      final Map<Object?, Object?> area => _rect(area),
      _ => const Rect.fromLTWH(0, 0, 1, 1),
    },
    took: _milliseconds(report['linked']! as num),
    links: <int, Float32List>{
      for (final Map<Object?, Object?> link in _maps(report['links']))
        link['frame']! as int: link['points']! as Float32List,
    },
  );

  static Size? _analysisSize(Map<Object?, Object?> report) =>
      switch (report['analysisWidth'] as num?) {
        null => null,
        final num width => Size(
          width.toDouble(),
          _double(report['analysisHeight']),
        ),
      };

  static Duration _milliseconds(num ms) =>
      Duration(microseconds: (ms * 1000).round());

  /// The boxes travel as one list of numbers: left, top, width and height of
  /// each object.
  static List<CameraObject> _objects(Map<Object?, Object?> report) {
    final Float32List? boxes = report['boxes'] as Float32List?;
    if (boxes == null) return const <CameraObject>[];

    final Float32List scores = report['scores']! as Float32List;
    final Int32List indices = report['indices']! as Int32List;

    return <CameraObject>[
      for (int i = 0; i < scores.length; i++)
        CameraObject(
          label: '',
          index: indices[i],
          confidence: scores[i],
          bounds: Rect.fromLTWH(
            boxes[i * 4],
            boxes[i * 4 + 1],
            boxes[i * 4 + 2],
            boxes[i * 4 + 3],
          ),
        ),
    ];
  }

  static CameraSignals _signals(Map<Object?, Object?> report) {
    final List<Object?>? gravity = report['gravity'] as List<Object?>?;

    return CameraSignals(
      sharpness: _double(report['sharpness']),
      brightness: _double(report['brightness']),
      motion: CameraMotion(
        sideways: _double(report['sideways']),
        up: _double(report['up']),
        scale: _double(report['scale']),
        confidence: _double(report['confidence']),
      ),
      gravity: gravity == null
          ? null
          : CameraGravity(
              _double(gravity[0]),
              _double(gravity[1]),
              _double(gravity[2]),
            ),
      lensAngle: (report['lensAngle'] as num?)?.toDouble(),
      frames: report['frames']! as int,
    );
  }

  static PictureReport _points(Map<Object?, Object?> report) => PictureReport(
    at: _milliseconds(report['at']! as num),
    numbers: report['numbers']! as Int32List,
    points: report['points']! as Float32List,
    turns: report['turns']! as Float64List,
    focal: switch (report['focal'] as List<Object?>?) {
      null => null,
      final List<Object?> focal => (x: _double(focal[0]), y: _double(focal[1])),
    },
  );

  static DetectorIssue? _issue(Map<Object?, Object?> report) =>
      switch (report['reason'] as String?) {
        null => null,
        final String reason => DetectorIssue.values.byName(reason),
      };

  static Iterable<Map<Object?, Object?>> _maps(Object? list) =>
      (list as List<Object?>? ?? const <Object?>[]).cast();

  static List<Offset> _corners(List<Object?> numbers) => <Offset>[
    for (int i = 0; i + 1 < numbers.length; i += 2)
      Offset(_double(numbers[i]), _double(numbers[i + 1])),
  ];

  static Rect _rect(Map<Object?, Object?> rect) => Rect.fromLTWH(
    _double(rect['left']),
    _double(rect['top']),
    _double(rect['width']),
    _double(rect['height']),
  );

  static Size _size(Map<Object?, Object?> picture) =>
      Size(_double(picture['width']), _double(picture['height']));

  /// A whole number arrives as an `int` from Swift's `NSNumber`.
  static double _double(Object? number) => (number! as num).toDouble();

  static List<Map<String, Object?>> _detectorMaps(
    List<DetectorRequest> detectors,
  ) => <Map<String, Object?>>[
    for (final DetectorRequest detector in detectors)
      <String, Object?>{
        'key': detector.key,
        'kind': detector.kind.name,
        'every': detector.every.inMilliseconds,
        'formats': detector.formats
            ?.map((CodeFormat format) => format.name)
            .toList(),
        'asset': detector.asset,
        'maxSide': detector.maxSide,
        'quality': detector.quality,
        'follow': detector.follow,
      },
  ];

  static MagicFile _file(String path, String mimeType) => MagicFile(
    path: path,
    name: Uri.file(path).pathSegments.last,
    size: File(path).existsSync() ? File(path).lengthSync() : null,
    mimeType: mimeType,
    bytesReader: File(path).readAsBytes,
  );
}
