import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

import 'ui_harness.dart';

const ObjectDetector _things = ObjectDetector(
  apple: 'things.mlpackage.tar',
  android: 'things.tflite',
  labels: <String>['cup'],
  follow: true,
);
const SignalDetector _signals = SignalDetector();
const FlowDetector _flow = FlowDetector();

const Duration _step = Duration(milliseconds: 33);
const Rect _cup = Rect.fromLTWH(0.3, 0.4, 0.2, 0.1);
const Rect _plate = Rect.fromLTWH(0.6, 0.6, 0.2, 0.1);

/// The points of a scene that slid by [by], those on [thing] by [alone] beside
/// it, or gone when that is null. Numbers from [from] on.
Map<int, Offset> _points(
  Offset by, {
  Rect? thing,
  Offset? alone = Offset.zero,
  int from = 0,
}) {
  final Map<int, Offset> points = <int, Offset>{};
  for (int i = 0; i < 1600; i++) {
    final Offset spot = Offset(i % 40 * 0.05 - 0.5, i ~/ 40 * 0.05 - 0.5);
    // With the spots on its edges.
    final bool isOnThing = thing?.inflate(0.01).contains(spot) ?? false;
    if (isOnThing && alone == null) continue;

    final Offset place = spot + by + (isOnThing ? alone! : Offset.zero);
    if (const Rect.fromLTWH(0, 0, 1, 1).contains(place)) {
      points[from + i] = place;
    }
  }

  return points;
}

void main() {
  late FakeCamera camera;
  late CameraSession session;
  int builds = 0;

  setUp(() {
    camera = Camera.fake();
    session = CameraSession(detect: <CameraDetector>[_things, _signals]);
    builds = 0;
  });
  tearDown(Camera.unfake);

  Future<void> show(
    WidgetTester tester, {
    bool isOwnBuilder = true,
    bool Function(CameraTrack track)? shows,
  }) async {
    useScreen(tester, const Size(400, 800));
    await session.start();
    await tester.pumpWidget(
      app(
        CameraView(
          session: session,
          builder: (BuildContext context, CameraState state) => CameraTracks(
            session: session,
            detector: _things,
            shows: shows,
            builder: isOwnBuilder
                ? (BuildContext context, CameraTrack track) {
                    builds++;

                    return SizedBox.expand(
                      key: ValueKey<String>('t${track.id}'),
                    );
                  }
                : null,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// The event reaches the widget, then the frame it asked for is drawn.
  Future<void> draw(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  /// A 1080 by 1920 picture covers the view 450 by 800, 25 cut off each side.
  double inView(double x) => x * 450 - 25;

  const CameraSignals panning = CameraSignals(
    motion: CameraMotion(sideways: 0.03, confidence: 1),
  );

  testWidgets('a frame stays with its thing during a pan', (
    WidgetTester tester,
  ) async {
    await show(tester);
    double at(int step) => 0.2 + 0.03 * step;

    camera.seeSignals(const CameraSignals());
    camera.seeTracks(<int, Rect>{1: Rect.fromLTWH(at(0), 0.4, 0.2, 0.1)});
    await tester.pump();

    for (int step = 1; step <= 12; step++) {
      camera.seeSignals(panning);
      // Every other step a detection arrives, of the frame one step old.
      if (step.isEven) {
        camera.seeTracks(<int, Rect>{
          1: Rect.fromLTWH(at(step - 1), 0.4, 0.2, 0.1),
        }, age: const Duration(milliseconds: 100));
      }
      await tester.pump();
      Rect frame = tester.getRect(find.byKey(const ValueKey<String>('t1')));
      expect(frame.left, closeTo(inView(at(step)), 400 * 0.05));
      expect(frame.width, closeTo(0.2 * 450, 1));

      // Between two signals it keeps moving, without a build.
      final int before = builds;
      await tester.pump(const Duration(milliseconds: 50));
      frame = tester.getRect(find.byKey(const ValueKey<String>('t1')));
      expect(frame.left, closeTo(inView(at(step) + 0.015), 400 * 0.05));
      expect(builds, before);
    }

    await tester.pumpAndSettle();
    await session.dispose();
  });

  testWidgets('builds no track that is out of view', (
    WidgetTester tester,
  ) async {
    await show(tester);
    camera.seeTracks(<int, Rect>{
      for (int i = 0; i < 40; i++)
        i + 1: Rect.fromLTWH(i % 8 * 0.1, i ~/ 8 * 0.1, 0.08, 0.08),
    });
    await draw(tester);
    expect(find.byType(SizedBox), findsAtLeast(40));

    camera.seeTracks(<int, Rect>{7: const Rect.fromLTWH(0.4, 0.4, 0.2, 0.2)});
    await draw(tester);
    expect(find.byKey(const ValueKey<String>('t7')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('t8')), findsNothing);

    await session.dispose();
  });

  testWidgets('frames a confirmed track by itself', (
    WidgetTester tester,
  ) async {
    await show(tester, isOwnBuilder: false);
    camera.seeTracks(
      <int, Rect>{
        1: const Rect.fromLTWH(0.2, 0.2, 0.2, 0.2),
        2: const Rect.fromLTWH(0.6, 0.6, 0.2, 0.2),
      },
      unconfirmed: <int>{2},
    );
    await draw(tester);

    expect(
      tester.getRect(find.byType(DecoratedBox)),
      Rect.fromLTWH(inView(0.2), 160, 90, 160),
    );

    await session.dispose();
  });

  testWidgets('the app says which tracks get a frame', (
    WidgetTester tester,
  ) async {
    await show(
      tester,
      isOwnBuilder: false,
      shows: (CameraTrack track) => track.isConfirmed || track.sightings >= 2,
    );
    final Map<int, Rect> boxes = <int, Rect>{1: _cup, 2: _plate};

    camera.seeTracks(boxes, unconfirmed: <int>{1, 2});
    await draw(tester);
    expect(find.byType(DecoratedBox), findsNothing);

    camera.seeTracks(boxes, unconfirmed: <int>{1, 2});
    await draw(tester);
    expect(find.byType(DecoratedBox), findsNWidgets(2));

    await session.dispose();
  });

  group('with points', () {
    setUp(() {
      session = CameraSession(
        detect: <CameraDetector>[_things, _signals, _flow],
      );
    });

    Finder frameOf(int id) => find.byKey(ValueKey<String>('t$id'));

    /// The frame of [id] on the screen is that of [box] of the picture.
    void expectAt(WidgetTester tester, int id, Rect box, {double off = 1}) {
      final Rect frame = tester.getRect(frameOf(id));
      expect(frame.left, closeTo(inView(box.left), off));
      expect(frame.top, closeTo(box.top * 800, off));
      expect(frame.width, closeTo(box.width * 450, off));
      expect(frame.height, closeTo(box.height * 800, off));
    }

    /// The opacities that are painted, without those of whole frames.
    List<int> fading(WidgetTester tester) => <int>[
      for (final OpacityLayer layer in tester.layers.whereType<OpacityLayer>())
        layer.alpha!,
    ];

    /// One picture, and its frame on the screen at once.
    Future<void> see(WidgetTester tester, Map<int, Offset> points) async {
      await tester.pump(_step);
      camera.seePoints(points);
      await draw(tester);
    }

    /// Frames on [boxes], in full.
    Future<void> settle(WidgetTester tester, Map<int, Rect> boxes) async {
      await see(tester, _points(Offset.zero));
      camera.seeTracks(boxes);
      for (int i = 0; i < 6; i++) {
        await see(tester, _points(Offset.zero));
      }
      expect(fading(tester), isEmpty);
    }

    testWidgets('a frame stays on its thing between two looks', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup, 2: _plate});
      final int before = builds;

      for (int i = 1; i <= 15; i++) {
        final Offset by = Offset(-0.01 * i, 0.004 * i);
        final Offset alone = Offset(0, 0.005 * i);
        await see(tester, _points(by, thing: _cup, alone: alone));
        // A tenth of its own way is held back until the next look.
        expectAt(
          tester,
          1,
          _cup.shift(by + alone),
          off: 1 + 0.1 * alone.dy * 800,
        );
        expectAt(tester, 2, _plate.shift(by));

        // Signals that say otherwise have no say.
        if (i < 10) camera.seeSignals(panning);
      }
      // Between two pictures it goes on.
      await tester.pump(const Duration(milliseconds: 16));
      expectAt(
        tester,
        2,
        _plate.shift(const Offset(-0.01, 0.004) * (15 + 16 / 33)),
      );
      expect(builds, before);

      await session.dispose();
    });

    testWidgets('an answer that is late lies right in the newest picture', (
      WidgetTester tester,
    ) async {
      await show(tester);
      Offset by(int i) => Offset(0.0004 * i * i, 0);
      for (int i = 0; i <= 20; i++) {
        await see(tester, _points(by(i)));
      }

      camera.seeTracks(<int, Rect>{1: _cup.shift(by(8))}, age: _step * 12);
      await draw(tester);
      await see(tester, _points(by(21)));
      expectAt(tester, 1, _cup.shift(by(21)));

      await session.dispose();
    });

    testWidgets('a frame whose points die fades and leaves', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup, 2: _plate});

      await see(tester, _points(Offset.zero, thing: _cup, alone: null));
      final int before = builds;
      await see(tester, _points(Offset.zero, thing: _cup, alone: null));
      expect(fading(tester).single, inExclusiveRange(0, 255));
      expect(builds, before);
      for (int i = 0; i < 3; i++) {
        await see(tester, _points(Offset.zero, thing: _cup, alone: null));
      }
      expect(frameOf(1), findsNothing);
      expect(frameOf(2), findsOneWidget);
      expect(fading(tester), isEmpty);

      // It is back with its points, without a look.
      await see(tester, _points(Offset.zero));
      await see(tester, _points(Offset.zero));
      expectAt(tester, 1, _cup);

      await session.dispose();
    });

    testWidgets('a track that is let go fades out, and a new one in', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup});

      camera.seeTracks(<int, Rect>{2: _plate});
      await draw(tester);
      await see(tester, _points(Offset.zero));
      expect(frameOf(1), findsOneWidget);
      expect(frameOf(2), findsOneWidget);
      expect(fading(tester), hasLength(2));
      for (int i = 0; i < 4; i++) {
        await see(tester, _points(Offset.zero));
      }
      expect(frameOf(1), findsNothing);
      expect(fading(tester), isEmpty);

      // Muted, the detector lets go of all.
      await session.mute(_things);
      for (int i = 0; i < 5; i++) {
        await see(tester, _points(Offset.zero));
      }
      expect(frameOf(2), findsNothing);

      await session.dispose();
    });

    testWidgets('without reports the motion of the signals moves it', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup});
      const Offset by = Offset(0.1, 0);
      for (int i = 1; i <= 10; i++) {
        await see(tester, _points(by * (i / 10)));
      }
      expectAt(tester, 1, _cup.shift(by));

      // A short gap holds it, a longer one hands it back.
      await tester.pump(const Duration(milliseconds: 100));
      final Rect held = tester.getRect(frameOf(1));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getRect(frameOf(1)), held);
      await tester.pumpAndSettle();
      camera.seeSignals(const CameraSignals());
      camera.seeTracks(<int, Rect>{1: _cup});
      await draw(tester);
      expectAt(tester, 1, _cup);
      camera.seeSignals(panning);
      await draw(tester);
      expectAt(tester, 1, _cup.translate(0.03, 0));
      await tester.pumpAndSettle();
      final Rect old = tester.getRect(frameOf(1));

      // The next report takes it over where it is, without a blink.
      camera.seePoints(_points(Offset.zero, from: 5000));
      await draw(tester);
      expect(tester.getRect(frameOf(1)).left, closeTo(old.left, 1));
      expect(fading(tester), isEmpty);
      await see(tester, _points(Offset.zero, from: 5000));
      expect(tester.getRect(frameOf(1)).left, closeTo(old.left, 1));
      expect(fading(tester), isEmpty);

      // Muted, it hands back at once.
      await session.mute(_flow);
      await draw(tester);
      expectAt(tester, 1, _cup.translate(0.03, 0));
      await tester.pumpAndSettle();

      await session.dispose();
    });

    for (final Duration jump in const <Duration>[
      Duration(minutes: -1),
      Duration(seconds: -1),
      Duration(minutes: 1),
    ]) {
      testWidgets('a clock that jumps by $jump leaves it on its thing', (
        WidgetTester tester,
      ) async {
        await show(tester);
        await settle(tester, <int, Rect>{1: _cup});

        await tester.pump(_step);
        camera.seePoints(_points(Offset.zero), after: jump);
        await draw(tester);
        expectAt(tester, 1, _cup);
        expect(fading(tester), isEmpty);

        // The next look and the points after it count on the new clock.
        camera.seeTracks(<int, Rect>{1: _cup});
        const Offset by = Offset(0.1, 0);
        for (int i = 1; i <= 10; i++) {
          await see(tester, _points(by * (i / 10)));
        }
        expectAt(tester, 1, _cup.shift(by));

        await session.dispose();
      });
    }

    testWidgets('a camera that opens again shows no old frame', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup});

      await session.stop();
      await draw(tester);
      expect(frameOf(1), findsNothing);
      await session.start();
      await draw(tester);
      expect(frameOf(1), findsNothing);
      for (int i = 0; i < 3; i++) {
        await see(tester, _points(Offset.zero, from: 5000));
        expect(frameOf(1), findsNothing);
      }
      camera.seeTracks(<int, Rect>{1: _plate});
      await draw(tester);
      await see(tester, _points(Offset.zero, from: 5000));
      expectAt(tester, 1, _plate);

      await session.dispose();
    });

    testWidgets('a picture that turns shows no old frame', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup});

      camera.turn(const Size(1920, 1080));
      await draw(tester);
      expect(frameOf(1), findsNothing);
      // What was on its way: a look and a report from before the turn.
      camera.seeTracks(<int, Rect>{1: _cup}, age: _step);
      await draw(tester);
      expect(frameOf(1), findsNothing);
      await see(tester, _points(Offset.zero));
      camera.seeTracks(<int, Rect>{1: _cup});
      await draw(tester);
      expect(frameOf(1), findsNothing);

      for (int i = 0; i < 3; i++) {
        await see(tester, _points(Offset.zero, from: 5000));
        camera.seeTracks(<int, Rect>{1: _cup}, age: _step * (i + 1));
        await draw(tester);
        expect(frameOf(1), findsNothing);
      }
      camera.seeTracks(<int, Rect>{1: _plate});
      await draw(tester);
      await see(tester, _points(Offset.zero, from: 5000));
      // 1920 by 1080 covers the view 1422 by 800.
      expect(
        tester.getRect(frameOf(1)).center.dx,
        closeTo(200 + 0.2 * 800 * 16 / 9, 1),
      );

      await session.dispose();
    });

    testWidgets('a turn without points after it does not hide for long', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{1: _cup});

      camera.turn(const Size(1920, 1080));
      await tester.pumpAndSettle();
      camera.seeTracks(<int, Rect>{1: _plate});
      await draw(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(frameOf(1), findsOneWidget);

      await session.dispose();
    });

    testWidgets('says how long a frame with 20 tracks takes', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await settle(tester, <int, Rect>{
        for (int i = 0; i < 20; i++)
          i + 1: Rect.fromLTWH(i % 5 * 0.2, i ~/ 5 * 0.2 + 0.1, 0.12, 0.1),
      });
      final List<int> took = <int>[];
      for (int i = 0; i < 100; i++) {
        await tester.pump(_step);
        camera.seePoints(<int, Offset>{
          for (final MapEntry<int, Offset> one in _points(
            Offset(0.05 * sin(i / 10), 0),
          ).entries.take(300))
            one.key: one.value,
        });
        final Stopwatch watch = Stopwatch()..start();
        await tester.pump();
        took.add(watch.elapsedMicroseconds);
      }
      took.sort();
      debugPrint('20 tracks, 300 points: median ${took[50]} us a frame');

      await session.dispose();
    });
  });
}
