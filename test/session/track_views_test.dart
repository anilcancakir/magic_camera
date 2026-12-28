import 'dart:async';
import 'dart:typed_data';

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

const Rect _left = Rect.fromLTWH(0.1, 0.4, 0.2, 0.2);
const Rect _right = Rect.fromLTWH(0.6, 0.4, 0.2, 0.2);

CameraTextLine _line(String text, {double confidence = 0.5}) => CameraTextLine(
  text,
  bounds: const Rect.fromLTWH(0, 0, 1, 0.2),
  confidence: confidence,
);

void main() {
  Future<CameraSession> open(WidgetTester tester) async {
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[_things],
    );
    await session.start();
    await tester.pump();

    return session;
  }

  CameraTrack trackOf(CameraSession session, int id) => session.state.value
      .of(_things)
      .tracks
      .firstWhere((CameraTrack track) => track.id == id);

  group('on the fake', () {
    late FakeCamera camera;

    setUp(() => camera = Camera.fake());
    tearDown(Camera.unfake);

    testWidgets('cuts out one thing, as large as it is in the frame', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      final Uint8List given = Uint8List.fromList(<int>[1, 2, 3]);
      camera
        ..setTrackPicture(1, given)
        ..seeTracks(<int, Rect>{1: _left}, label: 'cup');
      await tester.pump();

      final CameraCutOut cutOut = (await session.cutOut(trackOf(session, 1)))!;

      expect(cutOut.bytes, given);
      // A fifth of 1080x1920 with 8 % on each side, not enlarged to 448 wide.
      expect(cutOut.size.height, closeTo(445, 2));
      expect(cutOut.size.width, closeTo(251, 2));

      await session.dispose();
    });

    testWidgets('shows things seen together on one region, others apart', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera.seeTracks(<int, Rect>{1: _left, 2: _right});
      camera.seeTracks(<int, Rect>{3: _left});
      await tester.pump();

      final List<CameraRegion> regions = await session.regions(<int>[
        1,
        2,
        3,
        99,
      ]);

      expect(regions, hasLength(2));
      expect(
        <Set<int>>[
          for (final CameraRegion region in regions)
            <int>{for (final CameraMark mark in region.marks) mark.id},
        ],
        unorderedEquals(<Set<int>>[
          <int>{1, 2},
          <int>{3},
        ]),
      );
      expect(
        <int>[
          for (final CameraRegion region in regions)
            for (final CameraMark mark in region.marks) mark.number,
        ],
        <int>[1, 2, 3],
      );
      for (final CameraRegion region in regions) {
        expect(region.size.longestSide, lessThanOrEqualTo(1024));
      }
      expect(await session.regions(<int>[99]), isEmpty);

      await session.dispose();
    });

    testWidgets('counts the lines that read alike on the views together', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera
        ..setText(1, <CameraTextLine>[
          _line('Café  Noir', confidence: 0.4),
          _line('cafe noir', confidence: 0.9),
          _line('250 g'),
        ])
        ..seeTracks(<int, Rect>{1: _left});
      await tester.pump();

      final List<CameraTextLine> lines = await session.readText(
        trackOf(session, 1),
      );

      expect(
        <(String, int)>[
          for (final CameraTextLine line in lines) (line.text, line.count),
        ],
        <(String, int)>[('cafe noir', 2), ('250 g', 1)],
      );

      await session.dispose();
    });

    testWidgets('joins a second reading to the first, one track at a time', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera
        ..setText(1, <CameraTextLine>[_line('one')])
        ..setText(2, <CameraTextLine>[_line('two')])
        ..viewDelay = const Duration(seconds: 1)
        ..seeTracks(<int, Rect>{1: _left, 2: _right});
      await tester.pump();

      final List<String> done = <String>[];
      final Future<List<CameraTextLine>> first = session.readText(
        trackOf(session, 1),
      );
      final Future<List<CameraTextLine>> again = session.readText(
        trackOf(session, 1),
      );
      unawaited(first.then((_) => done.add('first')));
      unawaited(
        session.readText(trackOf(session, 2)).then((_) => done.add('second')),
      );

      await tester.pump(const Duration(seconds: 1));
      expect(done, <String>['first']);
      await tester.pump(const Duration(seconds: 1));
      expect(done, <String>['first', 'second']);
      expect(await again, same(await first));

      await session.dispose();
    });

    testWidgets('fails a reading to who asked, and reads the next', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera
        ..setText(1, <CameraTextLine>[_line('one')])
        ..seeTracks(<int, Rect>{1: _left});
      await tester.pump();

      camera.viewFailure = CameraFailure.missingLibrary;
      await expectLater(
        session.readText(trackOf(session, 1)),
        throwsA(
          isA<CameraException>().having(
            (CameraException error) => error.failure,
            'failure',
            CameraFailure.missingLibrary,
          ),
        ),
      );
      camera.viewFailure = null;
      await tester.pump();

      expect(await session.readText(trackOf(session, 1)), hasLength(1));

      await session.dispose();
    });

    testWidgets('gives the views of a joined track to the one that stays', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera.seeTracks(<int, Rect>{1: _left});
      camera.seeTracks(const <int, Rect>{});
      camera.seeTracks(<int, Rect>{2: _right});
      await tester.pump();
      final CameraTrack gone = trackOf(session, 2);
      camera.joinTracks(1, 2);
      await tester.pump();

      expect(await session.cutOut(trackOf(session, 1)), isNotNull);
      // An id that was held from before the join still finds them.
      final List<CameraRegion> regions = await session.regions(<int>[gone.id]);
      expect(regions.single.marks.single.id, 1);

      await session.dispose();
    });

    testWidgets('keeps nothing of a released track', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera.seeTracks(<int, Rect>{1: _left});
      await tester.pump();
      final CameraTrack track = trackOf(session, 1);
      expect(camera.framesKept, 1);

      session.release(track);
      camera.seeTracks(<int, Rect>{1: _right});
      await tester.pump();

      expect(camera.framesKept, 0);
      expect(await session.cutOut(track), isNull);
      expect(await session.readText(track), isEmpty);

      await session.dispose();
    });

    testWidgets('never holds more than 12 frames for 100 tracks', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);

      for (int id = 1; id <= 100; id++) {
        camera.seeTracks(<int, Rect>{id: _left});
        await tester.pump();
        expect(camera.framesKept, lessThanOrEqualTo(12));
      }

      final List<CameraRegion> regions = await session.regions(<int>[
        for (int id = 1; id <= 100; id++) id,
      ]);
      expect(<int>{
        for (final CameraRegion region in regions)
          for (final CameraMark mark in region.marks) mark.id,
      }, hasLength(100));

      await session.dispose();
    });

    testWidgets('drops the pictures with another camera', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      camera.seeTracks(<int, Rect>{1: _left});
      await tester.pump();
      final CameraTrack track = trackOf(session, 1);

      await session.switchTo(lens: CameraLens.front);
      await tester.pump();

      expect(camera.framesKept, 0);
      expect(await session.cutOut(track), isNull);

      await session.dispose();
    });
  });

  group('through the channel', () {
    late FakeCameraChannel native;

    setUp(() {
      native = FakeCameraChannel(
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger,
      )..answers['keep'] = true;
      CameraHub.fake = CameraHub(ChannelCameraPlatform());
    });
    tearDown(() => CameraHub.fake = null);

    Future<void> see(WidgetTester tester, int frame, {Rect? area}) async {
      await native.report('result', <String, Object?>{
        'id': native.lastId,
        'detector': native.keyOf('objects'),
        'boxes': Float32List.fromList(<double>[0.1, 0.4, 0.2, 0.2]),
        'scores': Float32List.fromList(<double>[0.9]),
        'indices': Int32List(1),
        'took': 20,
        'unit': 'neural',
        'at': frame * 500,
        'frame': frame,
        'key': false,
        'width': 360,
        'height': 640,
        'fullWidth': 2160,
        'fullHeight': 3840,
        'boxSharpness': Float32List.fromList(<double>[0.8]),
        'linked': 12,
        if (area != null)
          'area': <String, Object?>{
            'left': area.left,
            'top': area.top,
            'width': area.width,
            'height': area.height,
          },
        'links': <Object?>[
          if (frame > 1)
            <String, Object?>{
              'frame': frame - 1,
              'points': Float32List.fromList(<double>[
                for (int x = 0; x < 10; x++)
                  for (int y = 0; y < 10; y++) ...<double>[
                    x / 10,
                    y / 10,
                    x / 10,
                    y / 10,
                  ],
              ]),
            },
        ],
      });
      await tester.pump();
    }

    List<Map<Object?, Object?>> keeps() => <Map<Object?, Object?>>[
      for (final call in native.calls)
        if (call.method == 'keep') call.arguments as Map<Object?, Object?>,
    ];

    testWidgets('answers every linked frame, keeping a best view', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);

      for (int frame = 1; frame <= 3; frame++) {
        await see(tester, frame);
      }

      expect(
        <Object?>[for (final keep in keeps()) keep['frame']],
        <int>[1, 2, 3],
      );
      // The first frame shows nothing confirmed, the next is the first view,
      // and the third is no better than it.
      expect(keeps().first['as'], isNull);
      expect(<Object?>[
        for (final keep in keeps())
          if (keep['as'] != null) keep['as'],
      ], hasLength(1));

      await session.dispose();
    });

    testWidgets('asks no more of a picture that is not there', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      for (int frame = 1; frame <= 3; frame++) {
        await see(tester, frame);
      }

      expect(await session.cutOut(trackOf(session, 1)), isNull);
      expect(await session.cutOut(trackOf(session, 1)), isNull);

      expect(native.methods.where((String m) => m == 'render'), hasLength(1));

      await session.dispose();
    });

    testWidgets('cuts within the part that the frame covers', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(tester);
      for (int frame = 1; frame <= 3; frame++) {
        await see(tester, frame, area: const Rect.fromLTWH(0.125, 0, 0.75, 1));
      }

      await session.cutOut(trackOf(session, 1));

      final Map<Object?, Object?> area =
          native.lastOf('render')['area']! as Map<Object?, Object?>;
      expect(area['left'], 0.125);

      await session.dispose();
    });

    testWidgets('forgets a picture whose frame was already gone', (
      WidgetTester tester,
    ) async {
      native.answers['keep'] = false;
      final CameraSession session = await open(tester);

      await see(tester, 1);
      await see(tester, 2);

      expect(await session.cutOut(trackOf(session, 1)), isNull);
      expect(native.methods, isNot(contains('render')));

      await session.dispose();
    });
  });
}
