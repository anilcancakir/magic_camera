import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

import 'objects_screen.dart';

const Color _paper = Color(0xFFFFFFFF);
const Color _ink = Color(0xFF111827);
const Color _accent = Color(0xFF4F46E5);
const TextStyle _text = TextStyle(color: _ink, fontSize: 14);

const CameraWindow _codeWindow = CameraWindow.fraction(width: 0.8, height: 0.3);
const CameraWindow _photoWindow = CameraWindow.fraction(
  width: 0.8,
  height: 0.5,
);
const CodeDetector _codes = CodeDetector(readWindow: _codeWindow);
const LabelDetector _food = LabelDetector.food();

// The files are not part of the example: see its README.
const ModelDetector _model = ModelDetector(
  apple: 'assets/model.mlmodel',
  android: 'assets/model.tflite',
  web: 'assets/assets/model.tflite',
);

void main() => runApp(const ExampleApp());

/// One screen for each way to use the camera.
class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'magic_camera example',
      color: _accent,
      textStyle: _text,
      pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) {
        return PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (BuildContext context, _, _) => builder(context),
        );
      },
      home: const DemoList(),
    );
  }
}

class DemoList extends StatelessWidget {
  const DemoList({super.key});

  static const List<(String, Widget)> _demos = <(String, Widget)>[
    ('Photo in one call', PhotoDemo()),
    ('Framed photo', SessionDemo(isFramed: true)),
    ('Code scanner', SessionDemo(detect: <CameraDetector>[_codes])),
    ('Food hint', SessionDemo(detect: <CameraDetector>[_food])),
    ('Own model', SessionDemo(detect: <CameraDetector>[_model])),
    ('Objects', ObjectsScreen()),
    (
      'Automatic capture',
      SessionDemo(detect: <CameraDetector>[_codes], isAutomatic: true),
    ),
    ('Video', SessionDemo(isVideo: true)),
    ('Live frames', SessionDemo(detect: <CameraDetector>[FrameSampler()])),
  ];

  @override
  Widget build(BuildContext context) {
    return _Screen(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Text('Camera.isSupported: ${Camera.isSupported}'),
          const SizedBox(height: 16),
          for (final (String title, Widget demo) in _demos)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Button(
                label: title,
                onTap: () => Navigator.of(context).push<void>(
                  PageRouteBuilder<void>(
                    pageBuilder: (BuildContext context, _, _) => demo,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// `Camera.open` answers a photo, and `Camera.read` reads it again.
class PhotoDemo extends StatefulWidget {
  const PhotoDemo({super.key});

  @override
  State<PhotoDemo> createState() => _PhotoDemoState();
}

class _PhotoDemoState extends State<PhotoDemo> {
  final List<String> _log = <String>[];

  /// Reads the last photo, null before there is one.
  Future<CameraReading> Function()? _read;

  void _add(String line) {
    if (mounted) setState(() => _log.insert(0, line));
  }

  Future<void> _take() async {
    final photo = await Camera.open(
      context,
      page: CameraPage(
        onEvent: (CameraEvent event) {
          if (event is PhaseChanged) _add('Phase: ${_phase(event.phase)}');
        },
        onError: (CameraException error) => _add('Failed: $error'),
      ),
    );
    if (photo == null) return _add('Closed without a photo.');

    final bytes = await photo.readAsBytes();
    _add(
      'Photo ${photo.name}, ${photo.mimeType}, ${bytes?.length} bytes read.',
    );
    if (!mounted) return;

    setState(() {
      _read = () =>
          Camera.read(photo, detect: <CameraDetector>[_codes, _food, _model]);
    });
  }

  Future<void> _readPhoto() async {
    try {
      final CameraReading reading = await _read!();
      _add('Read, own model: ${_status(reading.of(_model))}');
      _add('Read, food: ${_status(reading.of(_food))}');
      _add('Read, codes: ${_status(reading.of(_codes))}');
    } on CameraException catch (error) {
      _add('Read failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Screen(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const _Back(),
          const SizedBox(height: 16),
          _Button(label: 'Open the camera', onTap: _take),
          if (_read != null) ...<Widget>[
            const SizedBox(height: 8),
            _Button(label: 'Read this photo', onTap: _readPhoto),
          ],
          const SizedBox(height: 16),
          for (final String line in _log) Text(line),
        ],
      ),
    );
  }
}

/// A `CameraSession` under this app's own widgets, with everything it says
/// written out.
class SessionDemo extends StatefulWidget {
  const SessionDemo({
    super.key,
    this.detect = const <CameraDetector>[],
    this.isVideo = false,
    this.isAutomatic = false,
    this.isFramed = false,
  });

  final List<CameraDetector> detect;
  final bool isVideo;

  /// Takes a photo once a code was held for a second.
  final bool isAutomatic;

  /// Keeps only what lies in the frame, as for a photo that goes to an AI.
  final bool isFramed;

  @override
  State<SessionDemo> createState() => _SessionDemoState();
}

class _SessionDemoState extends State<SessionDemo> {
  late final CameraSession _session = CameraSession(
    detect: widget.detect,
    video: widget.isVideo,
    autoCapture: widget.isAutomatic ? const AutoCapture(on: _codes) : null,
    cropWindow: widget.isFramed ? _photoWindow : null,
  );
  late final StreamSubscription<CameraEvent> _events;
  final List<String> _log = <String>[];
  String _frames = 'no frame yet';
  int _frameCount = 0;
  bool _hasSound = false;
  Uint8List? _framed;

  @override
  void initState() {
    super.initState();
    _events = _session.events.listen(_hear);
    unawaited(_session.start());
  }

  @override
  void dispose() {
    unawaited(_events.cancel());
    unawaited(_session.dispose());
    super.dispose();
  }

  void _add(String line) {
    if (mounted) setState(() => _log.insert(0, line));
  }

  void _hear(CameraEvent event) {
    if (event is FrameSampled) {
      setState(() {
        _frames =
            '${++_frameCount} frames, last ${event.bytes.length} bytes, '
            '${event.size.width.round()}x${event.size.height.round()}';
      });
      return;
    }
    _add(switch (event) {
      PhaseChanged(:final CameraPhase phase) => 'Phase: ${_phase(phase)}',
      CameraResumable() => 'The camera can be opened again.',
      CodeEntered(:final CameraCode code) =>
        'Entered: ${code.format.name} ${code.value}',
      CodeLeft(:final CameraCode code) => 'Left: ${code.value}',
      LabelAppeared(:final CameraLabel label) =>
        'Appeared: ${label.name} ${label.confidence.toStringAsFixed(2)}',
      LabelLeft(:final CameraLabel label) => 'Left: ${label.name}',
      DetectorIssueChanged(:final DetectorIssue? issue) =>
        'Detector: ${issue?.name ?? 'running again'}',
      AutoCaptured(:final file) =>
        'Automatic photo: ${file.name}, ${file.size} bytes',
      AutoCaptureFailed(:final CameraException error) =>
        'Automatic photo failed: $error',
      RecordingStarted() => 'Recording.',
      RecordingFinished(:final file) =>
        'Video: ${file.name}, ${file.size} bytes',
      RecordingInterrupted(:final file) =>
        'Recording interrupted: ${file?.name ?? 'no playable file'}',
      HeatChanged(:final CameraHeat heat) => 'Heat: ${heat.name}',
      TrackConfirmed(:final CameraTrack track) => 'Confirmed: ${track.id}',
      TrackLeft(:final CameraTrack track) => 'Out of view: ${track.id}',
      TracksJoined(:final int kept, :final int gone) => '$gone is $kept',
      SurfaceSeen(:final int id) => 'Surface $id seen.',
      SurfaceLost(:final int id) => 'Surface $id lost.',
      ObjectsSeen() || SignalsRead() || FrameSampled() => '',
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on CameraException catch (error) {
      _add('Failed: $error');
    }
  }

  Future<void> _capture() => _run(() async {
    final photo = await _session.capture(
      crop: widget.isFramed ? CameraCrop.window : CameraCrop.none,
    );
    _add('Photo: ${photo.name}, ${photo.size} bytes');
    if (!widget.isFramed) return;

    final bytes = await photo.readAsBytes();
    if (mounted) setState(() => _framed = bytes);
  });

  /// Whether a recording is about to start or to end.
  bool _isRecordingBusy = false;

  Future<void> _record() async {
    if (_isRecordingBusy) return;

    setState(() => _isRecordingBusy = true);
    await _run(_toggleRecording);
    if (mounted) setState(() => _isRecordingBusy = false);
  }

  Future<void> _toggleRecording() async {
    if (_session.state.value.recording != null) {
      await _session.stopRecording();
      return;
    }
    // Android records sound only once the microphone was allowed.
    if (_hasSound) {
      final CameraPermission microphone = await Camera.permission(
        kind: CameraPermissionKind.microphone,
        ask: true,
      );
      _add('Microphone: ${microphone.name}');
    }
    await _session.startRecording(
      audio: _hasSound,
      maxDuration: const Duration(seconds: 30),
    );
  }

  @override
  Widget build(BuildContext context) {
    final CameraDetector? detector = widget.detect.firstOrNull;

    return _Screen(
      child: Column(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: CameraView(
              session: _session,
              builder: (BuildContext context, CameraState state) =>
                  !widget.isFramed &&
                      (detector == null || detector is FrameSampler)
                  ? const SizedBox.shrink()
                  : CameraFrame(
                      session: _session,
                      window: identical(detector, _codes)
                          ? _codeWindow
                          : _photoWindow,
                      detector: detector,
                    ),
            ),
          ),
          Expanded(
            flex: 2,
            child: ValueListenableBuilder<CameraState>(
              valueListenable: _session.state,
              builder: (BuildContext context, CameraState state, Widget? _) =>
                  _panel(state),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(CameraState state) {
    final RecordingState? recording = state.recording;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            const _Back(),
            if (!state.isLive)
              _Button(label: 'Start', onTap: () => _run(_session.start)),
            if (state.isLive && !state.isCapturing)
              _Button(label: 'Take photo', onTap: _capture),
            if (state.isLive &&
                state.abilities.cameraSwitch &&
                recording == null &&
                !_isRecordingBusy)
              _Button(
                label: 'Switch camera',
                onTap: () => _run(_session.switchCamera),
              ),
            if (state.isLive && state.abilities.torch)
              _Button(
                label: state.controls.torch ? 'Torch off' : 'Torch on',
                onTap: () =>
                    _run(() => _session.setTorch(!state.controls.torch)),
              ),
            if (widget.isVideo && state.isLive) ...<Widget>[
              _Button(
                label: recording == null ? 'Record' : 'Stop',
                onTap: _record,
              ),
              if (recording == null)
                _Button(
                  label: _hasSound ? 'Sound on' : 'Sound off',
                  onTap: () => setState(() => _hasSound = !_hasSound),
                ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text('State: ${_phase(state.phase)}'),
        if (recording != null)
          Text('Recording: ${recording.elapsed.inSeconds} s'),
        for (final CameraDetector detector in widget.detect)
          Text(
            '${_name(detector)}: ${detector is FrameSampler && state.of(detector).issue == null ? _frames : _status(state.of(detector))}',
          ),
        if (_framed case final Uint8List photo) ...<Widget>[
          const SizedBox(height: 12),
          Image.memory(photo, height: 160),
        ],
        const SizedBox(height: 12),
        for (final String line in _log) Text(line),
      ],
    );
  }
}

String _phase(CameraPhase phase) => switch (phase) {
  CameraIdle() => 'idle',
  CameraOpening() => 'opening',
  CameraLive() => 'live',
  CameraInterrupted(:final CameraInterruption reason) =>
    'interrupted (${reason.name})',
  CameraDenied() => 'denied, allow the camera in the settings',
  CameraUnavailable(
    :final CameraUnavailability reason,
    :final String? message,
  ) =>
    'unavailable (${reason.name}) ${message ?? ''}',
};

String _name(CameraDetector detector) => switch (detector) {
  CodeDetector() => 'Codes',
  LabelDetector() => 'Food',
  ModelDetector() => 'Own model',
  FrameSampler() => 'Frames',
  ObjectDetector() => 'Objects',
  SignalDetector() => 'Signals',
  FlowDetector() => 'Points',
};

/// A detector that cannot run says why; that is not the same as seeing nothing.
String _status(DetectorStatus status) {
  final DetectorIssue? issue = status.issue;
  if (issue != null) return 'not running: ${issue.name}';

  final CameraLabel? label = status.label;
  if (label != null) {
    return '${label.name} ${label.confidence.toStringAsFixed(2)}';
  }
  if (status.codes.isEmpty) return 'nothing';

  return status.codes.map((CameraCode code) => code.value).join(', ');
}

class _Screen extends StatelessWidget {
  const _Screen({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: _paper,
    child: SafeArea(child: child),
  );
}

class _Back extends StatelessWidget {
  const _Back();

  @override
  Widget build(BuildContext context) =>
      _Button(label: 'Back', onTap: () => Navigator.of(context).pop());
}

class _Button extends StatelessWidget {
  const _Button({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        color: _accent,
        child: Text(label, style: const TextStyle(color: _paper)),
      ),
    );
  }
}
