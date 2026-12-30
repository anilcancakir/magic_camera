import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';
import 'package:magic_camera/src/platform/channel_camera_platform.dart';
import 'package:magic_camera/src/session/camera_hub.dart';

import '../support/fake_camera_channel.dart';

const ObjectDetector _things = ObjectDetector(
  apple: 'things.mlpackage.tar',
  android: 'things.tflite',
  labels: <String>['cup', 'plate'],
);
const SignalDetector _signals = SignalDetector();
const FlowDetector _flow = FlowDetector();

CameraObject _object(
  int index,
  double confidence, {
  Rect bounds = const Rect.fromLTWH(0.4, 0.4, 0.2, 0.2),
}) => CameraObject(
  label: '',
  index: index,
  confidence: confidence,
  bounds: bounds,
);

void main() {
  group('on the fake', () {
    late FakeCamera camera;
    final List<CameraEvent> events = <CameraEvent>[];

    setUp(() {
      camera = Camera.fake();
      events.clear();
    });
    tearDown(Camera.unfake);

    Future<CameraSession> open(CameraSession session) async {
      session.events.listen(events.add);
      await session.start();

      return session;
    }

    testWidgets('every frame is an event, empty ones too', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      int told = 0;
      session.state.addListener(() => told++);

      camera.seeObjects(<CameraObject>[_object(1, 0.9)]);
      await tester.pump();
      expect(session.state.value.of(_things).objects.single.label, 'plate');
      expect(
        session.state.value.of(_things).took,
        const Duration(milliseconds: 20),
      );
      expect(session.state.value.of(_things).unit, ProcessingUnit.neural);
      expect(session.state.value.of(_things).isPresent, isFalse);
      camera.seeObjects(const <CameraObject>[]);
      camera.seeObjects(const <CameraObject>[]);
      await tester.pump();

      expect(
        events.whereType<ObjectsSeen>().map((e) => e.objects.length),
        <int>[1, 0, 0],
      );
      expect(session.state.value.of(_things).objects, isEmpty);
      expect(told, 0, reason: 'the state tells nobody about a frame');

      await session.dispose();
    });

    testWidgets('keeps the surest above the threshold', (
      WidgetTester tester,
    ) async {
      const ObjectDetector few = ObjectDetector(
        apple: 'a',
        android: 'a',
        labels: <String>['cup'],
        threshold: 0.5,
        most: 2,
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[few]),
      );

      camera.seeObjects(<CameraObject>[
        _object(0, 0.6),
        _object(0, 0.4),
        _object(3, 0.9),
        _object(0, 0.7),
      ]);

      final List<CameraObject> seen = session.state.value.of(few).objects;
      expect(seen.map((o) => o.confidence), <double>[0.9, 0.7]);
      expect(seen.map((o) => o.label), <String>['', 'cup']);

      await session.dispose();
    });

    testWidgets('a window drops what is centred outside it', (
      WidgetTester tester,
    ) async {
      const ObjectDetector windowed = ObjectDetector(
        apple: 'a',
        android: 'a',
        labels: <String>['cup'],
        readWindow: CameraWindow.fraction(width: 0.5, height: 0.5),
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[windowed]),
      );

      camera.seeObjects(<CameraObject>[
        _object(0, 0.9),
        _object(0, 0.9, bounds: const Rect.fromLTWH(0, 0, 0.1, 0.1)),
      ]);

      expect(session.state.value.of(windowed).objects, hasLength(1));

      await session.dispose();
    });

    testWidgets('signals arrive with every frame', (WidgetTester tester) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_signals]),
      );

      camera.seeSignals(const CameraSignals(sharpness: 0.7, brightness: 0.3));
      await tester.pump();

      expect(session.state.value.of(_signals).signals!.sharpness, 0.7);
      expect(events.whereType<SignalsRead>().single.signals.brightness, 0.3);

      await session.dispose();
    });

    testWidgets('points reach the drawing and nobody else', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_signals, _flow]),
      );
      await tester.pump();
      events.clear();
      int told = 0;
      session.state.addListener(() => told++);
      const Map<int, Offset> points = <int, Offset>{7: Offset(0.25, 0.5)};

      camera.seePoints(points);
      await tester.pump();
      expect(session.points.value!.numbers, <int>[7]);
      expect(session.points.value!.points, <double>[0.25, 0.5]);
      expect(session.points.value!.at, const Duration(milliseconds: 33));
      expect(events, isEmpty);
      expect(told, 0);

      // Whatever starts the points anew takes the last ones away.
      await session.mute(_flow);
      expect(session.points.value, isNull);
      await session.mute(_flow, muted: false);

      camera.seePoints(points);
      camera.turn(const Size(1920, 1080));
      expect(session.points.value, isNull);

      camera.seePoints(points);
      camera.setIssue(DetectorKind.flow, DetectorIssue.pausedWhileRecording);
      expect(session.points.value, isNull);
      camera.seePoints(points);
      expect(session.points.value, isNull, reason: 'it was on its way');
      camera.setIssue(DetectorKind.flow, null);

      camera.seePoints(points);
      await session.setDetectors(<CameraDetector>[_signals]);
      expect(session.points.value, isNull);
      await session.setDetectors(<CameraDetector>[_flow]);

      camera.seePoints(points);
      expect(session.points.value, isNotNull);
      await session.stop();
      expect(session.points.value, isNull);

      await session.dispose();
    });

    testWidgets('a muted detector forgets', (WidgetTester tester) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      camera.seeObjects(<CameraObject>[_object(0, 0.9)]);

      await session.mute(_things);

      expect(session.state.value.of(_things).objects, isEmpty);
      await session.dispose();
    });

    testWidgets('heat is told once per change', (WidgetTester tester) async {
      final CameraSession session = await open(CameraSession());

      camera.setHeat(CameraHeat.serious);
      camera.setHeat(CameraHeat.serious);
      await tester.pump();

      expect(session.state.value.heat, CameraHeat.serious);
      expect(events.whereType<HeatChanged>().single.heat, CameraHeat.serious);

      await session.dispose();
    });

    testWidgets('most counts only what is inside the window', (
      WidgetTester tester,
    ) async {
      const ObjectDetector one = ObjectDetector(
        apple: 'a',
        android: 'a',
        labels: <String>['cup'],
        most: 1,
        readWindow: CameraWindow.fraction(width: 0.5, height: 0.5),
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[one]),
      );

      camera.seeObjects(<CameraObject>[
        _object(0, 0.9, bounds: const Rect.fromLTWH(0, 0, 0.1, 0.1)),
        _object(0, 0.8),
      ]);
      await tester.pump();

      expect(session.state.value.of(one).objects.single.confidence, 0.8);
      await session.dispose();
    });

    testWidgets('prepares the models of objects and nothing else', (
      WidgetTester tester,
    ) async {
      await Camera.prepare(<CameraDetector>[_signals, _flow]);
      expect(camera.prepared, isEmpty);

      await Camera.prepare(<CameraDetector>[_things, _signals]);
      expect(camera.prepared, <String>['things.tflite']);
    });

    testWidgets('reads a stored photo, and refuses signals on one', (
      WidgetTester tester,
    ) async {
      camera.setStored(objects: <CameraObject>[_object(0, 0.9)]);
      final MagicFile photo = MagicFile(name: 'a.jpg', bytes: Uint8List(1));

      final CameraReading reading = await Camera.read(
        photo,
        detect: <CameraDetector>[_things],
      );

      expect(reading.of(_things).objects.single.label, 'cup');
      expect(reading.of(_things).took, isNotNull);
      await expectLater(
        Camera.read(photo, detect: <CameraDetector>[_signals]),
        throwsArgumentError,
      );
      await expectLater(
        Camera.read(photo, detect: <CameraDetector>[_flow]),
        throwsArgumentError,
      );
    });

    testWidgets('no points without a half for the platform', (
      WidgetTester tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final CameraSession session = CameraSession(
        detect: <CameraDetector>[_flow],
      );

      expect(
        session.state.value.of(_flow).issue,
        DetectorIssue.unsupportedPlatform,
      );
      debugDefaultTargetPlatformOverride = null;
      await session.dispose();
    });

    testWidgets('neither runs without a half for the platform', (
      WidgetTester tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final CameraSession session = CameraSession(
        detect: <CameraDetector>[_things, _signals],
      );

      expect(
        session.state.value.of(_things).issue,
        DetectorIssue.unsupportedPlatform,
      );
      expect(
        session.state.value.of(_signals).issue,
        DetectorIssue.unsupportedPlatform,
      );
      debugDefaultTargetPlatformOverride = null;
      await session.dispose();
    });

    test('an object detector needs class names', () {
      expect(
        () => CameraSession(
          detect: <CameraDetector>[
            const ObjectDetector(apple: 'a', labels: <String>[]),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('a box moves and grows with the picture', () {
      const CameraMotion motion = CameraMotion(
        sideways: 0.1,
        up: 0.1,
        scale: 2,
      );

      final Rect moved = motion.move(const Rect.fromLTWH(0.5, 0.5, 0.1, 0.1));

      expect(moved.left, closeTo(0.6, 1e-9));
      expect(moved.top, closeTo(0.4, 1e-9));
      expect(moved.width, closeTo(0.2, 1e-9));
    });
  });

  group('over the channel', () {
    late FakeCameraChannel native;

    setUp(() {
      native = FakeCameraChannel(
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger,
      );
      CameraHub.fake = CameraHub(ChannelCameraPlatform());
    });
    tearDown(() => CameraHub.fake = null);

    Map<Object?, Object?> sent(String kind) =>
        (native.lastOf(
                  native.methods.contains('setDetectors')
                      ? 'setDetectors'
                      : 'open',
                )['detectors']!
                as List<Object?>)
            .cast<Map<Object?, Object?>>()
            .singleWhere((map) => map['kind'] == kind);

    Future<void> heat(String level, {double? headroom}) =>
        native.report('heat', <String, Object?>{
          'id': native.lastId,
          'heat': level,
          'headroom': headroom,
        });

    Future<void> ran(int ms) => native.report('result', <String, Object?>{
      'id': native.lastId,
      'detector': native.keyOf('objects'),
      'boxes': Float32List.fromList(<double>[0.25, 0.5, 0.125, 0.25]),
      'scores': Float32List.fromList(<double>[0.75]),
      'indices': Int32List.fromList(<int>[1]),
      'took': ms.toDouble(),
      'unit': 'graphics',
    });

    Future<CameraSession> open({bool slowWhenHot = true}) async {
      final CameraSession session = CameraSession(
        detect: <CameraDetector>[_things, _signals],
        slowWhenHot: slowWhenHot,
      );
      await session.start();

      return session;
    }

    testWidgets('asks for both, and reads their answers', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();
      expect(sent('objects')['every'], 200);
      expect(sent('objects')['asset'], 'things.tflite');
      expect(sent('signals')['maxSide'], 160);

      await ran(12);
      await native.report('result', <String, Object?>{
        'id': native.lastId,
        'detector': native.keyOf('signals'),
        'sharpness': 0.5,
        'brightness': 1,
        'sideways': 0.1,
        'up': -0.1,
        'scale': 1.05,
        'confidence': 0.9,
        'gravity': <Object?>[0, 1, 0],
        'lensAngle': 60.5,
        'frames': 90,
      });

      final DetectorStatus status = session.state.value.of(_things);
      expect(status.objects.single.label, 'plate');
      expect(
        status.objects.single.bounds,
        const Rect.fromLTWH(0.25, 0.5, 0.125, 0.25),
      );
      expect(status.took, const Duration(milliseconds: 12));
      expect(status.unit, ProcessingUnit.graphics);
      final CameraSignals signals = session.state.value.of(_signals).signals!;
      expect(signals.brightness, 1);
      expect(signals.motion.up, -0.1);
      expect(signals.gravity!.y, 1);
      expect(signals.lensAngle, 60.5);
      expect(signals.frames, 90);

      await session.dispose();
    });

    testWidgets('reads the points and the turning of the phone', (
      WidgetTester tester,
    ) async {
      final CameraSession session = CameraSession(
        detect: <CameraDetector>[_flow],
      );
      await session.start();
      expect(sent('flow')['every'], 33);

      Future<void> report(List<Object?>? focal) =>
          native.report('result', <String, Object?>{
            'id': native.lastId,
            'detector': native.keyOf('flow'),
            'at': 86400000.25,
            'numbers': Int32List.fromList(<int>[3, 9]),
            'points': Float32List.fromList(<double>[0.25, 0.5, 0.75, 1]),
            // More digits than 32 bits hold.
            'turns': Float64List.fromList(<double>[86400000.125, 0.1, 0, -1]),
            'focal': focal,
          });

      await report(<Object?>[1.25, 1]);
      expect(
        session.points.value!.at,
        const Duration(milliseconds: 86400000, microseconds: 250),
      );
      expect(session.points.value!.numbers, <int>[3, 9]);
      expect(session.points.value!.points, <double>[0.25, 0.5, 0.75, 1]);
      expect(session.points.value!.turns, <double>[86400000.125, 0.1, 0, -1]);
      expect(session.points.value!.focal, (x: 1.25, y: 1.0));

      await report(null);
      expect(session.points.value!.focal, isNull);

      await session.dispose();
    });

    testWidgets('a hot phone runs the model less often, and cools slowly', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();

      await heat('serious');
      await tester.pump();
      expect(sent('objects')['every'], 500);
      expect(sent('signals')['every'], 100);

      await heat('critical');
      await tester.pump();
      expect(sent('objects')['every'], 1000);

      await heat('normal');
      await tester.pump(const Duration(seconds: 29));
      expect(sent('objects')['every'], 1000);
      await tester.pump(const Duration(seconds: 1));
      expect(sent('objects')['every'], 200);
      expect(native.methods.where((m) => m == 'open'), hasLength(1));

      await session.dispose();
    });

    testWidgets('heat that comes back keeps the pace down', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();

      await heat('serious');
      await heat('light');
      await tester.pump(const Duration(seconds: 20));
      await heat('serious');
      await tester.pump(const Duration(seconds: 20));

      expect(sent('objects')['every'], 500);
      await session.dispose();
    });

    testWidgets('a headroom of 1 counts as serious', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();

      await heat('light', headroom: 1.1);
      await tester.pump();

      expect(session.state.value.heat, CameraHeat.serious);
      expect(sent('objects')['every'], 500);
      await session.dispose();
    });

    testWidgets('the rule can be switched off', (WidgetTester tester) async {
      final CameraSession session = await open(slowWhenHot: false);

      await heat('critical');
      await tester.pump();

      expect(session.state.value.heat, CameraHeat.critical);
      expect(native.methods, isNot(contains('setDetectors')));
      await session.dispose();
    });

    testWidgets('without heat, a model that got slow runs half as often', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();
      Future<void> tenSeconds(int ms) async {
        for (int i = 0; i < 5; i++) {
          await ran(ms);
        }
        await tester.pump(const Duration(seconds: 10));
      }

      await tenSeconds(20);
      await tenSeconds(30);
      expect(native.methods, isNot(contains('setDetectors')));
      await tenSeconds(40);
      expect(sent('objects')['every'], 400);
      await tenSeconds(20);
      await tenSeconds(20);
      expect(sent('objects')['every'], 400);
      await tenSeconds(20);
      expect(sent('objects')['every'], 200);

      await session.dispose();
    });

    testWidgets('cooling down passes through the step it was last at', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();

      await heat('critical');
      await heat('serious');
      await tester.pump(const Duration(seconds: 29));
      await heat('normal');
      await tester.pump(const Duration(seconds: 1));
      expect(sent('objects')['every'], 500);
      await tester.pump(const Duration(seconds: 30));
      expect(sent('objects')['every'], 200);

      await session.dispose();
    });

    testWidgets('a time measured on one model says nothing about another', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();
      await ran(20);
      await tester.pump(const Duration(seconds: 10));

      const ObjectDetector slower = ObjectDetector(
        apple: 'slower.mlmodel',
        android: 'slower.tflite',
        labels: <String>['cup'],
      );
      await session.setDetectors(<CameraDetector>[slower, _signals]);
      await native.report('result', <String, Object?>{
        'id': native.lastId,
        'detector':
            (native.lastOf('setDetectors')['detectors']! as List<Object?>)
                .cast<Map<Object?, Object?>>()
                .first['key'],
        'boxes': Float32List(0),
        'scores': Float32List(0),
        'indices': Int32List(0),
        'took': 90.0,
        'unit': 'graphics',
      });
      await tester.pump(const Duration(seconds: 10));

      expect(sent('objects')['every'], 200);
      await session.dispose();
    });

    testWidgets('a pace a closing camera refuses is not an error', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();
      native.errors['setDetectors'] = 'interrupted';

      await heat('serious');
      await tester.pump();

      expect(tester.takeException(), isNull);
      await session.dispose();
    });

    testWidgets('a phone that tells its heat is not judged by times', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open();
      await heat('normal');

      await ran(10);
      await tester.pump(const Duration(seconds: 10));
      await ran(50);
      await tester.pump(const Duration(seconds: 10));

      expect(native.methods, isNot(contains('setDetectors')));
      await session.dispose();
    });

    testWidgets('asks which device it is', (WidgetTester tester) async {
      native.answers['device'] = <String, Object?>{
        'model': 'Pixel 8',
        'system': 'Android 15',
        'battery': 0.5,
      };

      final CameraHost host = await Camera.host();

      expect(host.model, 'Pixel 8');
      expect(host.system, 'Android 15');
      expect(host.battery, 0.5);
    });
  });
}
