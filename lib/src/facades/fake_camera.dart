import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../camera_picture.dart';
import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import '../session/camera_phase.dart';
import '../tracking/steady.dart';

/// The camera of a test, from `Camera.fake()`.
///
/// Each `see` is one analysed frame, and the rules of time run as on a device:
/// food is present after two frames with `appearAfter` between them. In a
/// widget test `pump` moves that time.
class FakeCamera {
  FakeCamera({
    bool supported = true,
    CameraPermission permission = CameraPermission.granted,
    CameraPermission microphone = CameraPermission.granted,
    Duration openingTime = Duration.zero,
  }) : _platform = _FakePlatform(
         isSupported: supported,
         camera: permission,
         microphone: microphone,
         openingTime: openingTime,
       );

  final _FakePlatform _platform;

  @internal
  CameraPlatform get platform => _platform;

  // ---------------------------------------------------------------------------
  // What the device is
  // ---------------------------------------------------------------------------

  /// What the person answered, as after a visit to the settings.
  set permission(CameraPermission permission) => _platform.camera = permission;

  /// A back and a front camera at first.
  set cameras(List<CameraDevice> cameras) => _platform.devices = cameras;

  /// Everything at first.
  set abilities(CameraAbilities abilities) => _platform.abilities = abilities;

  /// The upright picture in pixels, 1080 by 1920 at first.
  set pictureSize(Size size) => _platform.pictureSize = size;

  /// Makes every opening fail from now on, null for none.
  set openFailure(CameraFailure? failure) => _platform.openFailure = failure;

  /// What a capture answers from now on.
  set photo(MagicFile photo) => _platform.photo = photo;

  /// Makes every capture fail from now on, null for none.
  set captureFailure(CameraFailure? failure) =>
      _platform.captureFailure = failure;

  /// What a recording answers from now on, null for one that is not playable.
  set video(MagicFile? video) => _platform.video = video;

  /// What `CameraSession.cutOut` answers for the track [id], and a region that
  /// shows it first. A tiny JPEG where none was given.
  void setTrackPicture(int id, Uint8List bytes) =>
      _platform.trackPictures[id] = bytes;

  /// What `CameraSession.readText` reads on the track [id], nothing at first.
  void setText(int id, List<CameraTextLine> lines) =>
      _platform.trackText[id] = lines;

  /// How long every picture and every reading takes from now on.
  set viewDelay(Duration delay) => _platform.viewDelay = delay;

  /// Makes every picture and reading of a track fail from now on, null for
  /// none.
  set viewFailure(CameraFailure? failure) => _platform.viewFailure = failure;

  /// How many whole frames are held for the pictures of tracks, at most 12.
  int get framesKept =>
      _platform.kept.values.where((isFrame) => isFrame).length;

  /// The asset keys of the models `Camera.prepare` was asked for, in order.
  List<String> get prepared => List<String>.unmodifiable(_platform.prepared);

  /// What `Camera.read` finds in every photo. [issue] keeps every detector from
  /// looking.
  void setStored({
    List<CameraCode> codes = const <CameraCode>[],
    Map<String, double> labels = const <String, double>{},
    List<CameraObject> objects = const <CameraObject>[],
    DetectorIssue? issue,
  }) {
    _platform
      ..storedCodes = codes
      ..storedLabels = labels
      ..storedObjects = objects
      ..storedIssue = issue;
  }

  // ---------------------------------------------------------------------------
  // What the camera sees
  // ---------------------------------------------------------------------------

  /// One frame with a single code in the middle of the picture, or at [bounds]
  /// of it.
  void seeCode(
    String value, {
    CodeFormat format = CodeFormat.qr,
    Rect bounds = const Rect.fromLTWH(0.25, 0.25, 0.5, 0.5),
  }) => seeCodes(<CameraCode>[
    CameraCode(value: value, format: format, bounds: bounds),
  ]);

  void seeCodes(List<CameraCode> codes) =>
      _platform.see(DetectorKind.codes, codes: codes);

  /// One frame for the `LabelDetector`s, with confidences by the platform's
  /// own label.
  void seeLabels(Map<String, double> labels) =>
      _platform.see(DetectorKind.labels, labels: _labels(labels));

  /// One frame that `LabelDetector.food()` takes for food on every platform.
  void seeFood() =>
      seeLabels(<String, double>{if (kIsWeb) 'pizza': 1 else 'food': 1});

  /// One frame for the `ModelDetector`s.
  void seeClasses(Map<String, double> classes) =>
      _platform.see(DetectorKind.model, labels: _labels(classes));

  /// One frame for the `ObjectDetector`s, whose model ran for [took] on
  /// [unit]. An object with an empty label is named by the detector. [age] is
  /// how long before the last [seeSignals] or [seePoints] the frame was taken.
  void seeObjects(
    List<CameraObject> objects, {
    Duration took = const Duration(milliseconds: 20),
    ProcessingUnit unit = ProcessingUnit.neural,
    Duration age = Duration.zero,
  }) => _platform.see(
    DetectorKind.objects,
    objects: objects,
    took: took,
    unit: unit,
    age: age,
  );

  /// One frame for the `SignalDetector`s. Each is taken 100 ms after the one
  /// before, which is the clock of the other frames.
  void seeSignals(CameraSignals signals) {
    _platform.clock += const Duration(milliseconds: 100);
    _platform.see(DetectorKind.signals, signals: signals);
  }

  /// One frame for the `FlowDetector`s, taken [after] the one before: where
  /// each point is in the upright picture, from 0 to 1, by its number. A point
  /// that is followed keeps its number, and one that is left out is lost.
  void seePoints(
    Map<int, Offset> points, {
    Duration after = const Duration(milliseconds: 33),
  }) {
    _platform.clock += after;
    _platform.see(DetectorKind.flow, points: points);
  }

  /// One frame for the `ObjectDetector`s that follow, with the tracks in view:
  /// their boxes by id. A confirmed id that was here before and is not now is
  /// out of view, and comes back when it is named again. The ids in
  /// [unconfirmed] are not confirmed yet. [age] is as in [seeObjects].
  void seeTracks(
    Map<int, Rect> boxes, {
    String label = '',
    Set<int> unconfirmed = const <int>{},
    Duration age = Duration.zero,
  }) => _platform.seeTracks(boxes, label, unconfirmed, age);

  /// The `ObjectDetector`s that follow find that [gone] is [kept], which takes
  /// its place where only [gone] was in view.
  void joinTracks(int kept, int gone) => _platform.joinTracks(kept, gone);

  /// A surface that was followed is in the picture, with its corners at
  /// [points].
  void seeSurface(int surface, List<Offset> points, {double confidence = 1}) =>
      _platform.seeSurface(surface, points, confidence);

  /// A surface that was seen is not found any more.
  void loseSurface(int surface) => _platform.seeSurface(surface, null, 0);

  /// One frame with nothing in it, for every detector but the signals and the
  /// points.
  void seeNothing() {
    seeCodes(const <CameraCode>[]);
    seeLabels(const <String, double>{});
    seeClasses(const <String, double>{});
    seeObjects(const <CameraObject>[]);
  }

  /// One frame for the `FrameSampler`s.
  void sendFrame(Uint8List bytes, {Size size = const Size(720, 1280)}) =>
      _platform.sendFrame(bytes, size);

  // ---------------------------------------------------------------------------
  // What happens to the camera
  // ---------------------------------------------------------------------------

  /// Takes the camera away, as a call or a pulled plug does.
  void interrupt(CameraInterruption reason) => _platform.interrupt(reason);

  /// Tells that the cause of the last [interrupt] is gone.
  void endInterruption() => _platform.endInterruption();

  /// Stops the detectors of [kind] for [issue], or lets them run for null.
  void setIssue(DetectorKind kind, DetectorIssue? issue) =>
      _platform.setIssue(kind, issue);

  /// The device says how warm it is.
  void setHeat(CameraHeat heat) => _platform.setHeat(heat);

  /// Turns the picture, as a turned device does.
  void turn(Size size) => _platform.turn(size);

  // ---------------------------------------------------------------------------
  // What the app did
  // ---------------------------------------------------------------------------

  bool get isOpen => _platform.request != null;

  bool get isRecording => _platform.isRecording;

  /// The camera that is open, or was last.
  CameraLens? get lens => _platform.lens;

  /// How often the camera was opened.
  int get timesOpened => _platform.timesOpened;

  /// Every photo that was asked for.
  List<CaptureRequest> get captures =>
      List<CaptureRequest>.unmodifiable(_platform.captures);

  void assertOpen() => _check(isOpen, 'The camera is closed.');

  void assertClosed() => _check(!isOpen, 'The camera is open.');

  void assertCaptured([int times = 1]) => _check(
    captures.length == times,
    'Expected $times photos and ${captures.length} were taken.',
  );

  void assertNothingCaptured() => assertCaptured(0);

  static void _check(bool holds, String message) {
    if (!holds) throw AssertionError(message);
  }

  static List<CameraLabel> _labels(Map<String, double> labels) => <CameraLabel>[
    for (final MapEntry<String, double> label in labels.entries)
      CameraLabel(label.key, label.value),
  ];
}

class _FakePlatform implements CameraPlatform {
  _FakePlatform({
    required this.isSupported,
    required this.camera,
    required this.microphone,
    required this.openingTime,
  });

  @override
  final bool isSupported;

  CameraPermission camera;
  final CameraPermission microphone;
  final Duration openingTime;

  List<CameraDevice> devices = const <CameraDevice>[
    CameraDevice(id: 'back', name: 'Back', lens: CameraLens.back),
    CameraDevice(id: 'front', name: 'Front', lens: CameraLens.front),
  ];
  CameraAbilities abilities = const CameraAbilities(
    torch: true,
    flash: true,
    focusPoint: true,
    focusLock: true,
    video: true,
    maxZoom: 8,
    minExposure: -2,
    maxExposure: 2,
  );
  Size pictureSize = const Size(1080, 1920);
  CameraFailure? openFailure;
  CameraFailure? captureFailure;
  MagicFile photo = MagicFile(
    name: 'photo.jpg',
    mimeType: 'image/jpeg',
    bytes: Uint8List.fromList(const <int>[0xFF, 0xD8, 0xFF, 0xD9]),
  );
  MagicFile? video = MagicFile(
    name: 'video.mp4',
    mimeType: 'video/mp4',
    bytes: Uint8List(0),
  );
  List<CameraCode> storedCodes = const <CameraCode>[];
  Map<String, double> storedLabels = const <String, double>{};
  List<CameraObject> storedObjects = const <CameraObject>[];
  DetectorIssue? storedIssue;

  /// What the camera is open for, null while it is closed.
  OpenRequest? request;

  List<DetectorRequest> _detectors = const <DetectorRequest>[];

  /// The camera's clock, which [FakeCamera.seeSignals] and
  /// [FakeCamera.seePoints] move.
  Duration clock = Duration.zero;

  final Map<int, Uint8List> trackPictures = <int, Uint8List>{};
  final Map<int, List<CameraTextLine>> trackText =
      <int, List<CameraTextLine>>{};
  Duration viewDelay = Duration.zero;
  CameraFailure? viewFailure;

  /// The kept pictures by number, and whether each is a whole frame.
  final Map<int, bool> kept = <int, bool>{};

  final Map<int, CameraTrack> _tracks = <int, CameraTrack>{};
  Set<int> _follows = const <int>{};

  /// Another frame memory, as with another camera, knows no track.
  void _take(List<DetectorRequest> detectors) {
    _detectors = detectors;
    final Set<int> follows = <int>{
      for (final DetectorRequest detector in detectors) ?detector.follow,
    };
    // None is asked for while a detector is muted, which forgets nothing.
    if (follows.isEmpty) return;

    if (follows.intersection(_follows).isEmpty) {
      _tracks.clear();
      _follows = follows;
    } else {
      _follows = _follows.union(follows);
    }
  }

  /// What waits for [openingTime], null once it was closed.
  int? _opening;
  int? _interrupted;
  Timer? _longest;

  bool isRecording = false;
  CameraLens? lens;
  int timesOpened = 0;
  final List<CaptureRequest> captures = <CaptureRequest>[];
  final List<String> prepared = <String>[];

  final StreamController<NativeEvent> _events =
      StreamController<NativeEvent>.broadcast(sync: true);

  @override
  Stream<NativeEvent> get events => _events.stream;

  int get _id {
    final OpenRequest? request = this.request;
    if (request == null) throw StateError('No session has the camera open.');

    return request.id;
  }

  // ---------------------------------------------------------------------------
  // What the test reports
  // ---------------------------------------------------------------------------

  void see(
    DetectorKind kind, {
    List<CameraCode> codes = const <CameraCode>[],
    List<CameraLabel> labels = const <CameraLabel>[],
    List<CameraObject> objects = const <CameraObject>[],
    Duration? took,
    ProcessingUnit? unit,
    CameraSignals? signals,
    Map<int, Offset>? points,
    Duration age = Duration.zero,
  }) {
    for (final String key in _keysOf(kind)) {
      _events.add(
        NativeResult(
          _id,
          NativeReading(
            key,
            codes: codes,
            labels: labels,
            objects: objects,
            took: took,
            unit: unit,
            signals: signals,
            points: points == null
                ? null
                : PictureReport(
                    at: clock,
                    numbers: points.keys.toList(),
                    points: <double>[
                      for (final Offset point in points.values) ...<double>[
                        point.dx,
                        point.dy,
                      ],
                    ],
                    turns: const <double>[],
                    focal: null,
                  ),
            at: clock - age,
          ),
        ),
      );
    }
  }

  void seeTracks(
    Map<int, Rect> boxes,
    String label,
    Set<int> unconfirmed,
    Duration age,
  ) {
    for (final CameraTrack track in _tracks.values.toList()) {
      if (boxes.containsKey(track.id)) continue;
      if (!track.isConfirmed) {
        _tracks.remove(track.id);
        continue;
      }
      _tracks[track.id] = CameraTrack(
        id: track.id,
        object: track.object,
        bounds: track.bounds,
        isInView: false,
        sightings: track.sightings,
        isFound: false,
      );
    }
    for (final MapEntry<int, Rect> box in boxes.entries) {
      _tracks[box.key] = CameraTrack(
        id: box.key,
        object: CameraObject(
          label: label,
          index: 0,
          confidence: 1,
          bounds: box.value,
        ),
        bounds: box.value,
        isConfirmed: !unconfirmed.contains(box.key),
        sightings: (_tracks[box.key]?.sightings ?? 0) + 1,
      );
    }
    _playTracks(age);
  }

  void joinTracks(int kept, int gone) {
    final CameraTrack? left = _tracks.remove(gone);
    final CameraTrack? stays = _tracks[kept];
    if (left == null || stays == null) {
      throw StateError('There are no tracks $kept and $gone.');
    }
    if (left.isInView && !stays.isInView) {
      _tracks[kept] = CameraTrack(
        id: kept,
        object: left.object,
        bounds: left.bounds,
        sightings: stays.sightings + left.sightings,
      );
    }
    _playTracks(Duration.zero, joins: <(int, int)>[(kept, gone)]);
  }

  void _playTracks(
    Duration age, {
    List<(int, int)> joins = const <(int, int)>[],
  }) {
    final List<CameraTrack> tracks = _tracks.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    for (final DetectorRequest detector in _detectors.toList()) {
      if (detector.follow == null) continue;

      _events.add(
        NativeResult(
          _id,
          NativeReading(
            detector.key,
            objects: <CameraObject>[
              for (final CameraTrack track in tracks)
                if (track.isInView) track.object,
            ],
            took: const Duration(milliseconds: 20),
            unit: ProcessingUnit.neural,
            at: clock - age,
            scripted: ScriptedTracks(tracks, joins: joins),
          ),
        ),
      );
    }
  }

  void seeSurface(int surface, List<Offset>? points, double confidence) =>
      _events.add(
        NativeSurface(
          _id,
          surface: surface,
          points: points,
          confidence: confidence,
        ),
      );

  void setHeat(CameraHeat heat) => _events.add(NativeHeat(_id, heat));

  void sendFrame(Uint8List bytes, Size size) {
    for (final String key in _keysOf(DetectorKind.frames)) {
      _events.add(NativeFrame(_id, detector: key, bytes: bytes, size: size));
    }
  }

  void setIssue(DetectorKind kind, DetectorIssue? issue) {
    for (final String key in _keysOf(kind)) {
      _events.add(NativeDetectorIssue(_id, key, issue));
    }
  }

  /// A copy, since the app may change its detectors from an event.
  List<String> _keysOf(DetectorKind kind) {
    _id;

    return <String>[
      for (final DetectorRequest detector in _detectors)
        if (detector.kind == kind) detector.key,
    ];
  }

  void turn(Size size) {
    pictureSize = size;
    _events.add(
      NativePicture(_id, size: size, quarterTurns: 0, mirrored: false),
    );
  }

  void interrupt(CameraInterruption reason) {
    final int id = _interrupted = _id;
    if (isRecording) _endRecording(isInterrupted: true);
    request = null;
    _events.add(NativeInterrupted(id, reason));
  }

  void endInterruption() {
    final int? id = _interrupted;
    if (id == null) throw StateError('The camera was not interrupted.');

    _interrupted = null;
    _events.add(NativeResumable(id));
  }

  void _endRecording({required bool isInterrupted}) {
    _forgetRecording();
    _events.add(NativeRecorded(_id, file: video, isInterrupted: isInterrupted));
  }

  void _forgetRecording() {
    isRecording = false;
    _longest?.cancel();
    _longest = null;
  }

  // ---------------------------------------------------------------------------
  // What the session asks
  // ---------------------------------------------------------------------------

  @override
  Future<void> reset() async {}

  @override
  Future<List<CameraDevice>> cameras() async => devices;

  @override
  Future<CameraHost> host() async =>
      const CameraHost(model: 'Fake', system: 'Test', battery: 1);

  @override
  Future<CameraPermission> permission(
    CameraPermissionKind kind, {
    required bool ask,
  }) async => switch (kind) {
    CameraPermissionKind.camera => camera,
    CameraPermissionKind.microphone => microphone,
  };

  @override
  Future<CameraPicture> open(OpenRequest request) async {
    if (openingTime > Duration.zero) {
      _opening = request.id;
      await Future<void>.delayed(openingTime);
      if (_opening != request.id) {
        throw const CameraException(CameraFailure.interrupted);
      }
    }
    if (camera == CameraPermission.denied) {
      throw const CameraException(CameraFailure.denied);
    }
    final CameraFailure? failure = openFailure;
    if (failure != null) throw CameraException(failure);

    this.request = request;
    _take(request.detectors);
    lens = devices
        .where((CameraDevice device) => device.id == request.cameraId)
        .map((CameraDevice device) => device.lens)
        .firstOrNull;
    lens ??= request.lens;
    timesOpened++;

    return CameraPicture(
      size: pictureSize,
      cameraId: request.cameraId ?? lens!.name,
      lens: lens!,
      abilities: abilities,
    );
  }

  @override
  Future<void> close(int id) async {
    if (_opening == id) _opening = null;
    if (request?.id != id) return;

    _forgetRecording();
    request = null;
  }

  @override
  Future<void> setDetectors(int id, List<DetectorRequest> detectors) async =>
      _take(detectors);

  @override
  Future<void> pin(int id, int follow, List<int> frames) async {}

  @override
  Future<bool> keep(KeepRequest request) async {
    for (final PictureCut cut in request.crops) {
      kept[cut.as] = false;
    }
    request.drop.forEach(kept.remove);
    if (request.keep case final int picture) kept[picture] = true;

    return true;
  }

  @override
  Future<Uint8List?> render(RenderRequest request) async {
    await _view();
    if (!kept.containsKey(request.picture)) return null;

    return trackPictures[request.track] ??
        Uint8List.fromList(const <int>[0xFF, 0xD8, 0xFF, 0xD9]);
  }

  @override
  Future<List<CameraTextLine>?> readText(TextRequest request) async {
    await _view();
    if (!kept.containsKey(request.picture)) return null;

    return trackText[request.track] ?? const <CameraTextLine>[];
  }

  /// Takes the time of a picture, and fails as the test says.
  Future<void> _view() async {
    if (viewDelay > Duration.zero) await Future<void>.delayed(viewDelay);
    final CameraFailure? failure = viewFailure;
    if (failure != null) throw CameraException(failure);
  }

  @override
  Future<void> set(
    int id, {
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) async {
    final bool isUnsupported =
        (torch != null && !abilities.torch) ||
        (zoom != null && !abilities.zoom) ||
        (exposure != null && !abilities.exposure) ||
        (focus != null && !abilities.focusPoint) ||
        (focusLocked != null && !abilities.focusLock);
    if (isUnsupported) throw const CameraException(CameraFailure.unsupported);
  }

  @override
  Future<MagicFile> capture(int id, CaptureRequest request) async {
    captures.add(request);
    final CameraFailure? failure = captureFailure;
    if (failure != null) throw CameraException(failure);

    return photo;
  }

  @override
  Future<void> startRecording(
    int id, {
    required bool audio,
    Duration? maxDuration,
  }) async {
    if (audio && microphone != CameraPermission.granted) {
      throw const CameraException(CameraFailure.microphoneDenied);
    }

    isRecording = true;
    if (maxDuration != null) {
      _longest = Timer(maxDuration, () => _endRecording(isInterrupted: false));
    }
  }

  @override
  Future<MagicFile> stopRecording(int id) async {
    _forgetRecording();
    final MagicFile? video = this.video;
    if (video == null) throw const CameraException(CameraFailure.failed);

    return video;
  }

  @override
  Future<void> prepare(List<DetectorRequest> detectors) async {
    prepared.addAll(<String>[
      for (final DetectorRequest detector in detectors) ?detector.asset,
    ]);
  }

  @override
  Future<List<NativeReading>> read(
    MagicFile file,
    List<DetectorRequest> detectors,
  ) async => <NativeReading>[
    for (final DetectorRequest detector in detectors)
      storedIssue != null
          ? NativeReading(detector.key, issue: storedIssue)
          : detector.kind == DetectorKind.codes
          ? NativeReading(detector.key, codes: storedCodes)
          : detector.kind == DetectorKind.objects
          ? NativeReading(
              detector.key,
              objects: storedObjects,
              took: const Duration(milliseconds: 20),
              unit: ProcessingUnit.neural,
            )
          : NativeReading(
              detector.key,
              labels: FakeCamera._labels(storedLabels),
            ),
  ];

  @override
  Widget buildPreview(int id, CameraPicture picture) =>
      const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand());
}
