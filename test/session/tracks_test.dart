import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';
import 'package:magic_camera/src/platform/channel_camera_platform.dart';
import 'package:magic_camera/src/session/camera_hub.dart';

import '../support/fake_camera_channel.dart';

const ObjectDetector _things = ObjectDetector(
  apple: 'things.mlpackage.tar',
  android: 'things.tflite',
  labels: <String>['cup'],
  follow: true,
);
const SignalDetector _signals = SignalDetector();

const Rect _left = Rect.fromLTWH(0.1, 0.4, 0.2, 0.2);
const Rect _right = Rect.fromLTWH(0.6, 0.4, 0.2, 0.2);
const SurfaceMark square = SurfaceMark(<Offset>[
  Offset(0.15, 0.15),
  Offset(0.75, 0.15),
  Offset(0.75, 0.75),
  Offset(0.15, 0.75),
]);

/// The links of one frame to the ones before it, as the native half sends them:
/// a grid of spots that moved [by] of the picture since each.
Map<String, Object?> _linked(
  int frame, {
  required List<Rect> boxes,
  Map<int, Offset> by = const <int, Offset>{},
  double score = 0.9,
  List<int>? classes,
}) => <String, Object?>{
  'boxes': Float32List.fromList(<double>[
    for (final Rect box in boxes) ...<double>[
      box.left,
      box.top,
      box.width,
      box.height,
    ],
  ]),
  'scores': Float32List.fromList(<double>[for (final _ in boxes) score]),
  'indices': classes == null
      ? Int32List(boxes.length)
      : Int32List.fromList(classes),
  'took': 20,
  'unit': 'neural',
  'at': frame * 500,
  'frame': frame,
  'key': frame % 3 == 1,
  'width': 360,
  'height': 640,
  'linked': 12,
  'links': <Object?>[
    for (final MapEntry<int, Offset> one in by.entries)
      <String, Object?>{
        'frame': one.key,
        'points': Float32List.fromList(<double>[
          for (int x = 0; x < 10; x++)
            for (int y = 0; y < 10; y++) ...<double>[
              x / 10,
              y / 10,
              x / 10 + one.value.dx,
              y / 10 + one.value.dy,
            ],
        ]),
      },
  ],
};

void main() {
  final List<CameraEvent> events = <CameraEvent>[];

  Future<CameraSession> open(CameraSession session) async {
    session.events.listen(events.add);
    await session.start();

    return session;
  }

  group('through the channel', () {
    late FakeCameraChannel native;

    setUp(() {
      native = FakeCameraChannel(
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger,
      );
      CameraHub.fake = CameraHub(ChannelCameraPlatform());
      events.clear();
    });
    tearDown(() => CameraHub.fake = null);

    Future<void> see(WidgetTester tester, Map<String, Object?> frame) async {
      await native.report('result', <String, Object?>{
        'id': native.lastId,
        'detector': native.keyOf('objects'),
        ...frame,
      });
      await tester.pump();
    }

    int memory() =>
        (native.lastOf('open')['detectors']! as List<Object?>)
                .cast<Map<Object?, Object?>>()
                .first['follow']!
            as int;

    testWidgets('asks for links, confirms a thing and keeps its id', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      expect(memory(), greaterThan(0));

      await see(tester, _linked(1, boxes: <Rect>[_left]));
      for (int frame = 2; frame <= 4; frame++) {
        await see(
          tester,
          _linked(
            frame,
            boxes: <Rect>[_left.translate(0.05 * (frame - 1), 0)],
            by: <int, Offset>{frame - 1: const Offset(0.05, 0)},
          ),
        );
      }

      final CameraTrack track = session.state.value.of(_things).tracks.single;
      expect(track.id, 1);
      expect(track.isConfirmed, isTrue);
      expect(track.object.label, 'cup');
      expect(track.bounds.left, closeTo(0.25, 1e-6));
      expect(track.sightings, 4);
      expect(track.bestScore, closeTo(0.9, 1e-6));
      expect(track.isFound, isTrue);
      expect(events.whereType<TrackConfirmed>().single.track.id, 1);
      expect(
        events.whereType<ObjectsSeen>().last.linked,
        const Duration(milliseconds: 12),
      );

      // Out of the picture, then back through the key frame.
      for (int frame = 5; frame <= 8; frame++) {
        await see(tester, _linked(frame, boxes: const <Rect>[]));
      }
      expect(events.whereType<TrackLeft>().single.track.id, 1);
      await see(
        tester,
        _linked(9, boxes: <Rect>[_left], by: <int, Offset>{1: Offset.zero}),
      );
      expect(session.state.value.of(_things).tracks.single.id, 1);
      expect(session.state.value.of(_things).tracks.single.isInView, isTrue);

      await session.dispose();
    });

    testWidgets('follows only what the rules leave, objects says all', (
      WidgetTester tester,
    ) async {
      const ObjectDetector ruled = ObjectDetector(
        apple: 'things.mlpackage.tar',
        android: 'things.tflite',
        labels: <String>['thing', 'surface'],
        follow: true,
        rules: ObjectRules(never: <int>{1}),
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[ruled]),
      );
      await tester.pump();

      await see(
        tester,
        _linked(1, boxes: <Rect>[_left, _right], classes: <int>[0, 1]),
      );

      final DetectorStatus status = session.state.value.of(ruled);
      expect(status.tracks.single.object.label, 'thing');
      expect(status.objects.map((CameraObject o) => o.label), <String>[
        'thing',
        'surface',
      ]);

      await session.dispose();
    });

    testWidgets('says that a place is only a guess', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      await see(tester, _linked(1, boxes: <Rect>[_left], score: 0.4));
      await see(
        tester,
        _linked(
          2,
          boxes: const <Rect>[],
          by: <int, Offset>{1: const Offset(0.1, 0)},
        ),
      );

      final CameraTrack track = session.state.value.of(_things).tracks.single;
      expect(track.isInView, isTrue);
      expect(track.isFound, isFalse);
      expect(track.bounds.left, closeTo(0.2, 0.005));
      expect(track.sightings, 1);
      expect(track.bestScore, closeTo(0.4, 1e-6));

      await session.dispose();
    });

    testWidgets('another camera starts anew, a resume does not', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();

      final int first = memory();
      await see(tester, _linked(1, boxes: <Rect>[_left]));
      await session.stop();
      expect(session.state.value.of(_things).tracks, isEmpty);
      await session.start();
      await tester.pump();
      expect(memory(), first);

      await session.switchTo(lens: CameraLens.front);
      await tester.pump();
      expect(memory(), isNot(first));
      await see(tester, _linked(2, boxes: <Rect>[_left]));
      expect(session.state.value.of(_things).tracks.single.id, 2);

      await session.dispose();
    });

    testWidgets('a muted detector loses its surfaces and takes no new mark', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      await see(tester, _linked(1, boxes: const <Rect>[]));
      final int id = session.follow(square);
      await see(
        tester,
        _linked(2, boxes: const <Rect>[], by: <int, Offset>{1: Offset.zero}),
      );

      await session.mute(_things);
      await tester.pump();

      expect(events.whereType<SurfaceLost>().single.id, id);
      // The picture moved on since the last frame that was analysed.
      expect(() => session.follow(square), throwsStateError);
      await session.mute(_things, muted: false);
      await tester.pump();
      expect(() => session.follow(square), throwsStateError);

      await session.dispose();
    });

    testWidgets('reads motion from one of two signal detectors', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(
          detect: <CameraDetector>[
            _things,
            _signals,
            SignalDetector(every: const Duration(milliseconds: 250)),
          ],
        ),
      );
      await tester.pump();
      final List<String> keys = <String>[
        for (final Map<Object?, Object?> detector
            in (native.lastOf('open')['detectors']! as List<Object?>)
                .cast<Map<Object?, Object?>>())
          if (detector['kind'] == 'signals') detector['key']! as String,
      ];
      // The second one measures over its own, longer time.
      for (final (String key, int at, double sideways)
          in <(String, int, double)>[
            (keys.first, 500, 0),
            (keys.last, 550, 0.06),
          ]) {
        await native.report('result', <String, Object?>{
          'id': native.lastId,
          'detector': key,
          'sharpness': 0.9,
          'brightness': 0.5,
          'sideways': sideways,
          'up': 0,
          'scale': 1,
          'confidence': 1,
          'frames': 1,
          'at': at,
        });
      }

      await see(tester, _linked(1, boxes: <Rect>[_left]));
      expect(session.state.value.of(_things).tracks, hasLength(1));

      await session.dispose();
    });

    testWidgets('judges a fast swing by the time between two signals', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things, _signals]),
      );
      await tester.pump();
      // 0.1 of the picture in 300 ms is a calm pan.
      for (final int at in <int>[200, 500]) {
        await native.report('result', <String, Object?>{
          'id': native.lastId,
          'detector': native.keyOf('signals'),
          'sharpness': 0.9,
          'brightness': 0.5,
          'sideways': 0.1,
          'up': 0,
          'scale': 1,
          'confidence': 1,
          'frames': 1,
          'at': at,
        });
      }

      await see(tester, _linked(1, boxes: <Rect>[_left]));
      expect(session.state.value.of(_things).tracks, hasLength(1));

      await session.dispose();
    });

    testWidgets('begins no id on a blurred frame', (WidgetTester tester) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things, _signals]),
      );
      await tester.pump();
      await native.report('result', <String, Object?>{
        'id': native.lastId,
        'detector': native.keyOf('signals'),
        'sharpness': 0.1,
        'brightness': 0.5,
        'sideways': 0,
        'up': 0,
        'scale': 1,
        'confidence': 1,
        'frames': 1,
        'at': 500,
      });

      await see(tester, _linked(1, boxes: <Rect>[_left]));
      expect(session.state.value.of(_things).tracks, isEmpty);

      await session.dispose();
    });

    testWidgets('follows a marked surface, and says when it is lost', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      const SurfaceMark mark = SurfaceMark(<Offset>[
        Offset(0.15, 0.15),
        Offset(0.75, 0.15),
        Offset(0.75, 0.75),
        Offset(0.15, 0.75),
      ]);
      expect(() => session.follow(mark), throwsStateError);

      await see(tester, _linked(1, boxes: const <Rect>[]));
      final int id = session.follow(mark);
      await tester.pump();
      expect(native.lastOf('pin')['frames'], <int>[1]);

      await see(
        tester,
        _linked(
          2,
          boxes: const <Rect>[],
          by: <int, Offset>{1: const Offset(0.1, 0)},
        ),
      );
      final SurfaceSeen seen = events.whereType<SurfaceSeen>().single;
      expect(seen.id, id);
      expect(seen.points.first.dx, closeTo(0.25, 0.005));
      expect(seen.points.first.dy, closeTo(0.15, 0.005));
      expect(seen.confidence, closeTo(1, 1e-9));

      await see(tester, _linked(3, boxes: const <Rect>[]));
      await see(tester, _linked(4, boxes: const <Rect>[]));
      expect(events.whereType<SurfaceLost>().single.id, id);

      // Back through the frame it was marked in.
      await see(
        tester,
        _linked(5, boxes: const <Rect>[], by: <int, Offset>{1: Offset.zero}),
      );
      expect(events.whereType<SurfaceSeen>().last.id, id);

      await session.dispose();
    });
  });

  group('on the fake', () {
    late FakeCamera camera;

    setUp(() {
      camera = Camera.fake();
      events.clear();
    });
    tearDown(Camera.unfake);

    testWidgets('plays tracks that leave, come back and are joined', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();

      camera.seeTracks(<int, Rect>{1: _left}, label: 'cup');
      camera.seeTracks(const <int, Rect>{});
      camera.seeTracks(<int, Rect>{2: _right});
      camera.joinTracks(1, 2);
      await session.joinTracks();
      await tester.pump();

      expect(
        <String>[
          for (final CameraEvent event in events)
            if (event is TrackConfirmed)
              'confirmed ${event.track.id}'
            else if (event is TrackLeft)
              'left ${event.track.id}'
            else if (event is TracksJoined)
              'joined ${event.gone} into ${event.kept}',
        ],
        <String>['confirmed 1', 'left 1', 'confirmed 2', 'joined 2 into 1'],
      );
      final CameraTrack track = session.state.value.of(_things).tracks.single;
      expect(track.id, 1);
      expect(track.bounds, _right);
      expect(track.isInView, isTrue);

      await session.dispose();
    });

    testWidgets('forgets the tracks with another camera', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      camera.seeTracks(<int, Rect>{1: _left});

      await session.switchTo(lens: CameraLens.front);
      await tester.pump();
      camera.seeTracks(const <int, Rect>{});
      await tester.pump();

      expect(session.state.value.of(_things).tracks, isEmpty);
      expect(events.whereType<TrackConfirmed>(), hasLength(1));

      await session.dispose();
    });

    testWidgets('keeps the tracks over a mute', (WidgetTester tester) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      camera.seeTracks(<int, Rect>{1: _left});

      await session.mute(_things);
      await session.mute(_things, muted: false);
      camera.seeTracks(const <int, Rect>{});
      await tester.pump();

      expect(session.state.value.of(_things).tracks.single.id, 1);
      expect(events.whereType<TrackConfirmed>(), hasLength(1));

      await session.dispose();
    });

    testWidgets('loses a played surface when the detector is muted', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      camera.seeTracks(const <int, Rect>{});
      final int id = session.follow(square);
      camera.loseSurface(id);
      camera.seeSurface(id, square.points);
      await tester.pump();
      events.clear();

      await session.mute(_things);
      await tester.pump();

      expect(events.whereType<SurfaceLost>().single.id, id);

      await session.dispose();
    });

    testWidgets('plays a surface', (WidgetTester tester) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[_things]),
      );
      await tester.pump();
      camera.seeTracks(const <int, Rect>{});
      final int id = session.follow(
        const SurfaceMark(<Offset>[
          Offset(0.2, 0.2),
          Offset(0.8, 0.2),
          Offset(0.5, 0.8),
        ]),
      );

      camera.seeSurface(id, const <Offset>[Offset.zero], confidence: 0.5);
      camera.loseSurface(id);
      await tester.pump();

      expect(events.whereType<SurfaceSeen>().single.confidence, 0.5);
      expect(events.whereType<SurfaceLost>().single.id, id);

      await session.dispose();
    });
  });
}
