import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

// The model files are not part of the example: see its README.
const String _appleModel = 'assets/objects.mlpackage.tar';
const String _androidModel = 'assets/objects.tflite';

const ObjectDetector _objects = ObjectDetector(
  apple: _appleModel,
  android: _androidModel,
  labels: <String>['object'],
  every: Duration(milliseconds: 200),
);
const SignalDetector _signals = SignalDetector(
  side: 640,
  every: Duration(milliseconds: 100),
);

const Duration _take = Duration(minutes: 3);

/// Draws what the object detector finds, moved along with the picture, and
/// measures a phone over three minutes.
class ObjectsScreen extends StatefulWidget {
  const ObjectsScreen({super.key});

  @override
  State<ObjectsScreen> createState() => _ObjectsScreenState();
}

class _ObjectsScreenState extends State<ObjectsScreen> {
  final CameraSession _session = CameraSession(
    detect: <CameraDetector>[_objects, _signals],
  );
  final _Boxes _boxes = _Boxes();
  late final StreamSubscription<CameraEvent> _events;

  String? get _model => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => _appleModel,
    TargetPlatform.android => _androidModel,
    _ => null,
  };

  /// Null until the assets were read.
  bool? _hasModel;
  _Measurement? _measurement;
  bool _isStarting = false;
  String _result = '';
  int _frames = 0;

  @override
  void initState() {
    super.initState();
    _events = _session.events.listen(_hear);
    unawaited(_open());
  }

  Future<void> _open() async {
    final AssetManifest assets = await AssetManifest.loadFromAssetBundle(
      rootBundle,
    );
    if (!mounted) return;

    setState(() => _hasModel = assets.listAssets().contains(_model));
    if (_hasModel!) await _session.start();
  }

  @override
  void dispose() {
    _measurement?.cancel();
    unawaited(_events.cancel());
    unawaited(_session.dispose());
    _boxes.dispose();
    super.dispose();
  }

  void _hear(CameraEvent event) {
    switch (event) {
      case ObjectsSeen():
        _boxes.show(<Rect>[
          for (final CameraObject object in event.objects) object.bounds,
        ]);
        _measurement?.ran(event);
      case SignalsRead(:final CameraSignals signals):
        _frames = signals.frames;
        _boxes.move(signals.motion);
        _measurement?.saw(signals.frames);
      case HeatChanged(:final CameraHeat heat):
        _measurement?.heated(heat);
      case DetectorIssueChanged(:final DetectorIssue? issue):
        setState(() => _result = 'Detector: ${issue?.name ?? 'running again'}');
      default:
    }
  }

  Future<void> _measure() async {
    // The button still answers while the device is being asked.
    if (_isStarting) return;
    _isStarting = true;
    final CameraHost host = await Camera.host();
    _isStarting = false;
    if (!mounted) return;

    setState(() {
      _result = 'Measuring for ${_take.inMinutes} minutes.';
      _measurement = _Measurement(
        host: host,
        model: _model!,
        heat: _session.state.value.heat,
        frames: _frames,
        frameBudget: Duration(
          microseconds: (1e6 / View.of(context).display.refreshRate).round(),
        ),
        onDone: _done,
      );
    });
  }

  Future<void> _done(Map<String, Object?> numbers) async {
    final double? before = _measurement!.host.battery;
    final double? after = (await Camera.host()).battery;
    final String line = jsonEncode(<String, Object?>{
      ...numbers,
      'batteryChange': before == null || after == null ? null : after - before,
    });
    debugPrint('MAGIC_CAMERA_MEASURE $line');
    if (!mounted) return;

    setState(() {
      _measurement = null;
      _result = line;
    });
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFF000000),
    child: SafeArea(
      child: Column(
        children: <Widget>[
          Expanded(
            child: CameraView(
              session: _session,
              builder: (BuildContext context, CameraState state) => CustomPaint(
                painter: _BoxPainter(_session, _boxes),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          Container(
            color: const Color(0xFFFFFFFF),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(_status),
                const SizedBox(height: 8),
                Row(
                  spacing: 8,
                  children: <Widget>[
                    _Button(
                      label: 'Back',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    if (_hasModel ?? false)
                      _Button(
                        label: 'Measure 3 minutes',
                        onTap: _measurement == null ? _measure : null,
                      ),
                  ],
                ),
                if (_result.isNotEmpty) Text(_result),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  String get _status => switch (_hasModel) {
    null => 'Looking for the model.',
    false when _model == null => 'Objects need Android, iOS or macOS.',
    false => 'No model: put it at $_model, see the README of the example.',
    true => 'Model: $_model',
  };
}

/// The boxes to draw, in the measure of the picture.
class _Boxes extends ChangeNotifier {
  List<Rect> list = const <Rect>[];

  void show(List<Rect> boxes) {
    list = boxes;
    notifyListeners();
  }

  void move(CameraMotion motion) {
    if (motion.confidence == 0) return;

    show(<Rect>[for (final Rect box in list) motion.move(box)]);
  }
}

class _BoxPainter extends CustomPainter {
  _BoxPainter(this.session, this.boxes) : super(repaint: boxes);

  final CameraSession session;
  final _Boxes boxes;

  @override
  void paint(Canvas canvas, Size size) {
    final CameraViewport? viewport = session.viewport;
    if (viewport == null) return;

    final Paint line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF22C55E);
    for (final Rect box in boxes.list) {
      canvas.drawRect(viewport.toView(box), line);
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) => old.session != session;
}

/// One take of [_take].
class _Measurement {
  _Measurement({
    required this.host,
    required this.model,
    required this.frameBudget,
    required this.onDone,
    required CameraHeat heat,
    required int frames,
  }) : _firstFrames = frames,
       _lastFrames = frames {
    heated(heat);
    SchedulerBinding.instance.addTimingsCallback(_timed);
    _end = Timer(_take, _finish);
  }

  final CameraHost host;
  final String model;
  final Duration frameBudget;
  final void Function(Map<String, Object?> numbers) onDone;

  final Stopwatch _clock = Stopwatch()..start();
  late final Timer _end;

  final List<double> _took = <double>[];
  final List<Duration> _runs = <Duration>[];
  final int _firstFrames;
  int _lastFrames;
  String? _unit;
  int _shown = 0;
  int _late = 0;
  CameraHeat _highest = CameraHeat.normal;

  /// The second at which each step of heat was first told.
  final Map<String, int> _steps = <String, int>{};

  void ran(ObjectsSeen seen) {
    _took.add(seen.took.inMicroseconds / 1000);
    _runs.add(_clock.elapsed);
    _unit = seen.unit.name;
  }

  void saw(int frames) => _lastFrames = frames;

  void heated(CameraHeat heat) {
    if (heat.index > _highest.index) _highest = heat;
    _steps.putIfAbsent(heat.name, () => _clock.elapsed.inSeconds);
  }

  void _timed(List<FrameTiming> timings) {
    for (final FrameTiming timing in timings) {
      _shown++;
      if (timing.buildDuration > frameBudget ||
          timing.rasterDuration > frameBudget) {
        _late++;
      }
    }
  }

  void cancel() {
    _end.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_timed);
  }

  void _finish() {
    cancel();
    final double seconds = _clock.elapsedMilliseconds / 1000;
    final Duration lastMinute = _clock.elapsed - const Duration(minutes: 1);
    _took.sort();

    onDone(<String, Object?>{
      'model': host.model,
      'system': host.system,
      'file': model.split('/').last,
      'unit': _unit,
      'tookP50': _percentile(0.5),
      'tookP95': _percentile(0.95),
      'detectionsPerSecond': _runs.length / seconds,
      'detectionsPerSecondLastMinute':
          _runs.where((Duration at) => at >= lastMinute).length / 60,
      'previewFps': (_lastFrames - _firstFrames) / seconds,
      'lateFrames': _shown == 0 ? null : _late / _shown,
      'highestHeat': _highest.name,
      'heatSteps': _steps,
    });
  }

  double? _percentile(double share) => _took.isEmpty
      ? null
      : _took[min(_took.length - 1, (share * _took.length).floor())];
}

class _Button extends StatelessWidget {
  const _Button({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: onTap == null ? const Color(0xFF9CA3AF) : const Color(0xFF4F46E5),
      child: Text(label, style: const TextStyle(color: Color(0xFFFFFFFF))),
    ),
  );
}
