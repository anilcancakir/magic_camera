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
  follow: true,
  every: Duration(milliseconds: 200),
);
const SignalDetector _signals = SignalDetector(
  side: 640,
  every: Duration(milliseconds: 100),
);

const FlowDetector _points = FlowDetector();

const Duration _take = Duration(minutes: 3);

/// Frames every thing the object detector finds under the id it keeps. A tap on
/// a frame shows the thing's cut-out and its text, a button makes one region of
/// everything in view, and a phone is measured over three minutes.
class ObjectsScreen extends StatefulWidget {
  const ObjectsScreen({super.key});

  @override
  State<ObjectsScreen> createState() => _ObjectsScreenState();
}

class _ObjectsScreenState extends State<ObjectsScreen> {
  final CameraSession _session = CameraSession(
    detect: <CameraDetector>[_objects, _signals, _points],
    // Cut-outs and text come from these frames.
    analysis: CameraAnalysis.fullHd,
    prepareText: true,
  );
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

  /// The pictures that were last asked for.
  List<Uint8List> _pictures = const <Uint8List>[];

  /// Milliseconds of every text call and every region so far.
  final List<double> _textTook = <double>[];
  final List<double> _regionTook = <double>[];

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
    super.dispose();
  }

  void _hear(CameraEvent event) {
    switch (event) {
      case ObjectsSeen():
        _measurement?.ran(event);
      case SignalsRead(:final CameraSignals signals):
        _frames = signals.frames;
        _measurement?.saw(signals.frames);
      case HeatChanged(:final CameraHeat heat):
        _measurement?.heated(heat);
      case DetectorIssueChanged(:final DetectorIssue? issue):
        setState(() => _result = 'Detector: ${issue?.name ?? 'running again'}');
      default:
    }
  }

  /// Every confirmed track, the ones out of view included.
  List<CameraTrack> get _confirmed => <CameraTrack>[
    for (final CameraTrack track in _session.state.value.of(_objects).tracks)
      if (track.isConfirmed) track,
  ];

  Future<void> _inspect(CameraTrack track) => _ask(() async {
    final Stopwatch clock = Stopwatch()..start();
    final CameraCutOut? cutOut = await _session.cutOut(track);
    final double cutOutTook = _milliseconds(clock);
    // Leaving the screen disposes the session, which then answers nothing.
    if (!mounted) return;

    final List<CameraTextLine> lines = await _read(track);
    if (!mounted) return;

    setState(() {
      _pictures = <Uint8List>[?cutOut?.bytes];
      _result = <String>[
        '${track.id}: cut-out ${cutOutTook.round()} ms, '
            'text ${_textTook.last.round()} ms',
        for (final CameraTextLine line in lines) '${line.count}x ${line.text}',
      ].join('\n');
    });
  });

  Future<List<CameraTextLine>> _read(CameraTrack track) async {
    final Stopwatch clock = Stopwatch()..start();
    final List<CameraTextLine> lines = await _session.readText(track);
    _textTook.add(_milliseconds(clock));

    return lines;
  }

  Future<void> _showRegions() => _ask(() async {
    final List<CameraRegion> regions = await _regions(<int>[
      for (final CameraTrack track in _confirmed)
        if (track.isInView) track.id,
    ]);
    if (!mounted) return;

    setState(() {
      _pictures = <Uint8List>[
        for (final CameraRegion region in regions) region.bytes,
      ];
      _result = regions.isEmpty
          ? 'Nothing in view to make a region of.'
          : 'Region ${_regionTook.last.round()} ms';
    });
  });

  Future<List<CameraRegion>> _regions(List<int> ids) async {
    final Stopwatch clock = Stopwatch()..start();
    final List<CameraRegion> regions = await _session.regions(ids);
    if (regions.isNotEmpty) _regionTook.add(_milliseconds(clock));

    return regions;
  }

  /// Runs [question], and shows why the camera could not answer it: an Android
  /// app without the text library, for one.
  Future<void> _ask(Future<void> Function() question) async {
    try {
      await question();
    } on CameraException catch (error) {
      if (mounted) setState(() => _result = '$error');
    }
  }

  static double _milliseconds(Stopwatch clock) =>
      clock.elapsedMicroseconds / 1000;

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
    if (!mounted) return;

    await _session.joinTracks();
    // The line wants a tenth text call: what taps did not bring is read now.
    final List<CameraTrack> tracks = _confirmed;
    await _ask(() async {
      for (
        int i = 0;
        mounted && tracks.isNotEmpty && _textTook.length < 10;
        i++
      ) {
        await _read(tracks[i % tracks.length]);
      }
      if (!mounted) return;

      await _regions(<int>[for (final CameraTrack track in tracks) track.id]);
    });
    if (!mounted) return;

    final String line = jsonEncode(<String, Object?>{
      ...numbers,
      // Since the screen opened, after the last joining.
      'confirmedIds': tracks.length,
      'textFirstMs': _textTook.firstOrNull,
      'textTenthMs': _textTook.elementAtOrNull(9),
      'regionMs': _regionTook.lastOrNull,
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
              builder: (BuildContext context, CameraState state) =>
                  CameraTracks(
                    session: _session,
                    detector: _objects,
                    builder: _frame,
                  ),
            ),
          ),
          if (_pictures.isNotEmpty)
            SizedBox(
              height: 160,
              child: Row(
                spacing: 8,
                children: <Widget>[
                  for (final Uint8List bytes in _pictures)
                    Expanded(child: Image.memory(bytes)),
                ],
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
                    if (_hasModel ?? false) ...<Widget>[
                      _Button(label: 'Region', onTap: _showRegions),
                      _Button(
                        label: 'Measure 3 minutes',
                        onTap: _measurement == null ? _measure : null,
                      ),
                    ],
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

  Widget _frame(BuildContext context, CameraTrack track) => track.isConfirmed
      ? GestureDetector(
          onTap: () => unawaited(_inspect(track)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF22C55E), width: 2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: ColoredBox(
                color: const Color(0xFF22C55E),
                child: Text(
                  ' ${track.id} ',
                  style: const TextStyle(
                    color: Color(0xFF000000),
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
        )
      : const SizedBox.shrink();

  String get _status => switch (_hasModel) {
    null => 'Looking for the model.',
    false when _model == null => 'Objects need Android, iOS or macOS.',
    false => 'No model: put it at $_model, see the README of the example.',
    true => 'Model: $_model',
  };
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
  final List<double> _linked = <double>[];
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
    if (seen.linked case final Duration linked) {
      _linked.add(linked.inMicroseconds / 1000);
    }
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
    _linked.sort();

    onDone(<String, Object?>{
      'model': host.model,
      'system': host.system,
      'file': model.split('/').last,
      'unit': _unit,
      'tookP50': _percentile(_took, 0.5),
      'tookP95': _percentile(_took, 0.95),
      'linkedP50': _percentile(_linked, 0.5),
      'linkedP95': _percentile(_linked, 0.95),
      'detectionsPerSecond': _runs.length / seconds,
      'detectionsPerSecondLastMinute':
          _runs.where((Duration at) => at >= lastMinute).length / 60,
      'previewFps': (_lastFrames - _firstFrames) / seconds,
      'lateFrames': _shown == 0 ? null : _late / _shown,
      'highestHeat': _highest.name,
      'heatSteps': _steps,
    });
  }

  static double? _percentile(List<double> sorted, double share) =>
      sorted.isEmpty
      ? null
      : sorted[min(sorted.length - 1, (share * sorted.length).floor())];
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
