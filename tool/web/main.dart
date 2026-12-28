// The app that `run.mjs` builds and drives: the public API of the package, as
// one function on the page. It calls nothing a real app could not call.

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

void main() {
  runApp(const _HarnessApp());
  globalContext.setProperty(
    'harness'.toJS,
    ((JSString command, JSString arguments) => _answer(
      command.toDart,
      jsonDecode(arguments.toDart) as Map<String, Object?>,
    ).toJS).toJS,
  );
}

final ValueNotifier<CameraSession?> _session = ValueNotifier<CameraSession?>(
  null,
);
final Map<String, CameraDetector> _detectors = <String, CameraDetector>{};
final List<Map<String, Object?>> _events = <Map<String, Object?>>[];
final List<MagicFile> _files = <MagicFile>[];
int _taps = 0;

/// The view has half the size of the camera's picture, from the top left.
class _HarnessApp extends StatelessWidget {
  const _HarnessApp();

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 640,
        height: 360,
        child: ValueListenableBuilder<CameraSession?>(
          valueListenable: _session,
          builder: (BuildContext context, CameraSession? session, Widget? _) =>
              session == null
              ? const SizedBox.expand()
              : GestureDetector(
                  onTap: () => _taps++,
                  child: CameraView(key: ObjectKey(session), session: session),
                ),
        ),
      ),
    ),
  );
}

Future<JSString> _answer(String command, Map<String, Object?> given) async {
  Object? answer;
  try {
    answer = await _run(command, given);
  } on CameraException catch (error) {
    answer = <String, Object?>{'failure': error.failure.name, 'text': '$error'};
  } on StateError catch (error) {
    answer = <String, Object?>{'stateError': error.message};
  }

  return jsonEncode(answer).toJS;
}

Future<Object?> _run(String command, Map<String, Object?> given) async {
  final CameraSession? session = _session.value;

  switch (command) {
    case 'info':
      return <String, Object?>{
        'wasm': const bool.fromEnvironment('dart.tool.dart2wasm'),
        'supported': Camera.isSupported,
      };
    case 'cameras':
      return <Object?>[
        for (final CameraDevice camera in await Camera.cameras())
          <String, Object?>{
            'id': camera.id,
            'name': camera.name,
            'lens': camera.lens.name,
          },
      ];
    case 'permission':
      return (await Camera.permission(
        kind: CameraPermissionKind.values.byName(given['kind']! as String),
        ask: given['ask'] == true,
      )).name;
    case 'make':
      _make(given);
    case 'start':
      await session!.start();
      return _state();
    case 'stop':
      await session!.stop();
    case 'dispose':
      await session!.dispose();
      _session.value = null;
    case 'state':
      return _state();
    case 'taps':
      return _taps;
    case 'events':
      return _events;
    case 'use':
      await session!.setDetectors(<CameraDetector>[
        for (final Object? name in given['detect']! as List<Object?>)
          _detectors[name]!,
      ]);
    case 'photo':
      final List<Object?>? crop = given['crop'] as List<Object?>?;
      if (crop != null) {
        final List<double> sides = <double>[
          for (final Object? side in crop) (side! as num).toDouble(),
        ];
        session!.cropWindow = CameraWindow.rect(
          Rect.fromLTWH(sides[0], sides[1], sides[2], sides[3]),
        );
      }
      return _file(
        await session!.capture(
          crop: crop == null ? CameraCrop.none : CameraCrop.window,
          maxSide: given['maxSide'] as int?,
          mirror: given['mirror'] == true,
          flash: CameraFlash.values.byName(given['flash'] as String? ?? 'off'),
        ),
      );
    case 'torch':
      await session!.setTorch(true);
    case 'record':
      final int? limit = given['limit'] as int?;
      await session!.startRecording(
        audio: given['audio'] == true,
        maxDuration: limit == null ? null : Duration(milliseconds: limit),
      );
    case 'finish':
      return _file(await session!.stopRecording());
    case 'file':
      return _file(_files[given['index']! as int]);
    case 'read':
      return _read(given);
    default:
      throw ArgumentError.value(command, 'command');
  }

  return null;
}

void _make(Map<String, Object?> given) {
  _events.clear();
  _files.clear();
  _makeDetectors(given['detect'] as Map<String, Object?>? ?? const {});

  final CameraSession session = CameraSession(
    detect: _detectors.values.toList(),
    video: given['video'] == true,
    audio: given['audio'] == true,
  );
  session.events.listen(_note);
  _session.value = session;
}

void _makeDetectors(Map<String, Object?> wanted) {
  _detectors.clear();
  wanted.forEach((String name, Object? setting) {
    _detectors[name] = switch (name) {
      'codes' => CodeDetector(
        formats: setting == null
            ? CodeFormat.values.toSet()
            : <CodeFormat>{
                for (final Object? format in setting as List<Object?>)
                  CodeFormat.values.byName(format! as String),
              },
      ),
      'food' => const LabelDetector.food(),
      'model' => ModelDetector(web: setting! as String, threshold: 0.1),
      'frames' => const FrameSampler(
        every: Duration(milliseconds: 200),
        maxSide: 320,
      ),
      _ => throw ArgumentError.value(name, 'detect'),
    };
  });
}

Future<Map<String, Object?>> _read(Map<String, Object?> given) async {
  _makeDetectors(given['detect']! as Map<String, Object?>);
  final CameraReading reading = await Camera.read(
    MagicFile(name: 'picture', bytes: base64Decode(given['bytes']! as String)),
    detect: _detectors.values.toList(),
  );

  return _detectors.map(
    (String name, CameraDetector detector) =>
        MapEntry<String, Object?>(name, _status(reading.of(detector))),
  );
}

Map<String, Object?> _state() {
  final CameraState state = _session.value!.state.value;
  final CameraAbilities abilities = state.abilities;

  return <String, Object?>{
    'phase': _phase(state.phase),
    'size': _size(state.picture?.size),
    'lens': state.picture?.lens.name,
    'cameraId': state.picture?.cameraId,
    'abilities': <String, Object?>{
      'torch': abilities.torch,
      'zoom': abilities.zoom,
      'exposure': abilities.exposure,
      'focus': abilities.focusPoint || abilities.focusLock,
      'video': abilities.video,
    },
    'recording': state.recording?.elapsed.inMilliseconds,
    'detectors': _detectors.map(
      (String name, CameraDetector detector) =>
          MapEntry<String, Object?>(name, _status(state.of(detector))),
    ),
  };
}

String _phase(CameraPhase phase) => switch (phase) {
  CameraIdle() => 'idle',
  CameraOpening() => 'opening',
  CameraLive() => 'live',
  CameraDenied() => 'denied',
  CameraInterrupted(:final CameraInterruption reason) =>
    'interrupted ${reason.name}',
  CameraUnavailable(:final CameraUnavailability reason) =>
    'unavailable ${reason.name}',
};

Map<String, Object?> _status(DetectorStatus status) => <String, Object?>{
  'issue': status.issue?.name,
  'codes': <Object?>[for (final CameraCode code in status.codes) _code(code)],
  'label': status.label?.name,
  'confidence': status.label?.confidence,
};

Map<String, Object?> _code(CameraCode code) => <String, Object?>{
  'value': code.value,
  'format': code.format.name,
  'bounds': <double>[
    code.bounds.left,
    code.bounds.top,
    code.bounds.right,
    code.bounds.bottom,
  ],
};

List<double>? _size(Size? size) =>
    size == null ? null : <double>[size.width, size.height];

void _note(CameraEvent event) {
  // Written out: a release build has no names for `runtimeType`.
  final (String type, Object? about) = switch (event) {
    PhaseChanged(:final CameraPhase phase) => ('phase', _phase(phase)),
    CameraResumable() => ('resumable', null),
    CodeEntered(:final CameraCode code) => ('entered', _code(code)),
    CodeLeft(:final CameraCode code) => ('left', _code(code)),
    LabelAppeared(:final CameraLabel label) => ('appeared', label.name),
    LabelLeft(:final CameraLabel label) => ('gone', label.name),
    FrameSampled(:final Uint8List bytes, :final Size size) => (
      'frame',
      <String, Object?>{'size': _size(size), 'bytes': base64Encode(bytes)},
    ),
    DetectorIssueChanged(:final DetectorIssue? issue) => ('issue', issue?.name),
    ObjectsSeen() => ('objects', null),
    // No detector follows in a browser.
    TrackConfirmed() ||
    TrackLeft() ||
    TracksJoined() ||
    SurfaceSeen() ||
    SurfaceLost() => ('tracking', null),
    SignalsRead() => ('signals', null),
    HeatChanged(:final CameraHeat heat) => ('heat', heat.name),
    AutoCaptured(:final MagicFile file) => ('photo', _keep(file)),
    AutoCaptureFailed() => ('photo failed', null),
    RecordingStarted() => ('recording', null),
    RecordingFinished(:final MagicFile file) => ('recorded', _keep(file)),
    RecordingInterrupted(:final MagicFile? file) => (
      'recording interrupted',
      file == null ? null : _keep(file),
    ),
  };
  _events.add(<String, Object?>{'type': type, 'about': about});
}

int _keep(MagicFile file) {
  _files.add(file);

  return _files.length - 1;
}

Future<Map<String, Object?>> _file(MagicFile file) async {
  final Uint8List bytes = (await file.readAsBytes())!;

  return <String, Object?>{
    'name': file.name,
    'type': file.mimeType,
    'size': file.size,
    'length': bytes.length,
    'path': file.path,
    'bytes': base64Encode(bytes),
  };
}
