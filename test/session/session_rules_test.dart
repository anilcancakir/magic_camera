import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

/// The rules of time and place, on the fake that apps test with.
void main() {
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

  const Duration step = Duration(milliseconds: 100);

  /// Repeats [frame] every 100 ms, [times] over.
  Future<void> film(
    WidgetTester tester,
    void Function() frame,
    int times,
  ) async {
    for (int i = 0; i < times; i++) {
      frame();
      await tester.pump(step);
    }
  }

  group('codes', () {
    testWidgets('enter once, survive an empty frame, and leave', (
      WidgetTester tester,
    ) async {
      const CodeDetector codes = CodeDetector();
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[codes]),
      );

      await film(tester, () => camera.seeCode('A'), 3);
      camera.seeNothing();
      await tester.pump(const Duration(seconds: 2));
      camera.seeCode('A');
      await tester.pump();
      expect(events.whereType<CodeEntered>(), hasLength(1));
      expect(events.whereType<CodeLeft>(), isEmpty);
      expect(session.state.value.of(codes).isPresent, isTrue);

      await film(tester, camera.seeNothing, 9);
      expect(events.whereType<CodeLeft>(), isEmpty);
      camera.seeNothing();
      await tester.pump();
      expect(events.whereType<CodeLeft>().single.code.value, 'A');
      expect(session.state.value.of(codes).isPresent, isFalse);

      camera.seeCode('A');
      await tester.pump();
      expect(events.whereType<CodeEntered>(), hasLength(2));

      await session.dispose();
    });

    testWidgets('UPC-A has one form on every platform', (
      WidgetTester tester,
    ) async {
      const CodeDetector both = CodeDetector();
      const CodeDetector ean = CodeDetector(
        formats: <CodeFormat>{CodeFormat.ean13},
      );
      const CodeDetector upc = CodeDetector(
        formats: <CodeFormat>{CodeFormat.upcA},
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[both, ean, upc]),
      );
      List<CameraCode> seenBy(CodeDetector detector) =>
          session.state.value.of(detector).codes;
      const CameraCode asUpc = CameraCode(
        value: '036000291452',
        format: CodeFormat.upcA,
      );
      const CameraCode asEan = CameraCode(
        value: '0036000291452',
        format: CodeFormat.ean13,
      );

      // The same code as Apple and as ML Kit name it.
      camera.seeCodes(<CameraCode>[asEan, asUpc]);
      expect(seenBy(both), <CameraCode>[asUpc]);
      expect(seenBy(ean), <CameraCode>[asEan]);
      expect(seenBy(upc), <CameraCode>[asUpc]);

      camera.seeCode('4006381333931', format: CodeFormat.ean13);
      expect(seenBy(both), hasLength(2));
      expect(seenBy(upc), hasLength(1));

      await session.dispose();
    });

    testWidgets('count only with their centre in the window', (
      WidgetTester tester,
    ) async {
      final GlobalKey view = GlobalKey();
      final GlobalKey hole = GlobalKey();
      final CodeDetector codes = CodeDetector(
        readWindow: CameraWindow.of(hole),
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[codes]),
      );

      // The hole covers the lower half of the view, through a scale.
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: <Widget>[
              Center(child: SizedBox(key: view, width: 270, height: 480)),
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 240),
                  child: Transform.scale(
                    scale: 2,
                    child: SizedBox(key: hole, width: 135, height: 120),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      const Rect above = Rect.fromLTWH(0.4, 0.2, 0.2, 0.2);
      const Rect below = Rect.fromLTWH(0.4, 0.7, 0.2, 0.2);

      camera.seeCode('unplaced', bounds: below);
      expect(session.state.value.of(codes).codes, isEmpty);

      session.attachView(
        view.currentContext!.findRenderObject()! as RenderBox,
        fit: BoxFit.cover,
        mirrored: false,
      );
      camera.seeCode('above', bounds: above);
      camera.seeCode('below', bounds: below);
      expect(session.state.value.of(codes).codes.single.value, 'below');

      await session.dispose();
    });

    testWidgets('of a muted detector are forgotten', (
      WidgetTester tester,
    ) async {
      const CodeDetector codes = CodeDetector();
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[codes]),
      );
      camera.seeCode('A');
      await session.mute(codes);
      expect(session.state.value.of(codes).isMuted, isTrue);
      expect(session.state.value.of(codes).codes, isEmpty);
      camera.seeCode('A');
      expect(session.state.value.of(codes).codes, isEmpty);

      await session.mute(codes, muted: false);
      camera.seeCode('A');
      await tester.pump();
      expect(events.whereType<CodeEntered>(), hasLength(2));
      expect(camera.timesOpened, 1);

      await session.dispose();
    });
  });

  group('food', () {
    const LabelDetector food = LabelDetector.food();

    for (final (TargetPlatform platform, double enough)
        in <(TargetPlatform, double)>[
          (TargetPlatform.iOS, 0.2),
          (TargetPlatform.android, 0.7),
        ]) {
      testWidgets('counts from $enough on ${platform.name}', (
        WidgetTester tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        final CameraSession session = await open(
          CameraSession(detect: <CameraDetector>[food]),
        );

        await film(
          tester,
          () => camera.seeLabels(<String, double>{'food': enough - 0.01}),
          6,
        );
        expect(session.state.value.of(food).isPresent, isFalse);

        await film(
          tester,
          () => camera.seeLabels(<String, double>{'food': enough}),
          6,
        );
        expect(session.state.value.of(food).label!.confidence, enough);

        await session.dispose();
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('adds up the food classes of the web from 0.1', (
      WidgetTester tester,
    ) async {
      // The rule for the browser, on the platform that the test runs as.
      final LabelDetector web = LabelDetector(
        android: const LabelDetector.food().web,
      );
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[web]),
      );

      await film(
        tester,
        () => camera.seeLabels(<String, double>{
          'pizza': 0.05,
          'burrito': 0.04,
          'plate': 0.9,
        }),
        6,
      );
      expect(session.state.value.of(web).isPresent, isFalse);

      await film(
        tester,
        () =>
            camera.seeLabels(<String, double>{'pizza': 0.07, 'burrito': 0.04}),
        6,
      );
      expect(session.state.value.of(web).label!.name, 'pizza');
      expect(
        session.state.value.of(web).label!.confidence,
        closeTo(0.11, 1e-9),
      );

      await session.dispose();
    });

    testWidgets('appears after 300 ms and is gone after 600 ms', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[food]),
      );

      await film(tester, camera.seeFood, 3);
      expect(events.whereType<LabelAppeared>(), isEmpty);
      await film(tester, camera.seeFood, 1);
      expect(events.whereType<LabelAppeared>(), hasLength(1));

      await film(tester, camera.seeNothing, 6);
      expect(events.whereType<LabelLeft>(), isEmpty);
      await film(tester, camera.seeNothing, 1);
      expect(events.whereType<LabelLeft>(), hasLength(1));

      await session.dispose();
    });

    testWidgets('says why it does not run', (WidgetTester tester) async {
      const LabelDetector nowhere = LabelDetector();
      final CameraSession session = await open(
        CameraSession(detect: <CameraDetector>[food, nowhere]),
      );
      expect(
        session.state.value.of(nowhere).issue,
        DetectorIssue.unsupportedPlatform,
      );

      camera.setIssue(DetectorKind.labels, DetectorIssue.missingLibrary);
      expect(session.state.value.of(food).issue, DetectorIssue.missingLibrary);

      await session.dispose();
    });
  });

  testWidgets('a model names its classes and counts the wanted ones', (
    WidgetTester tester,
  ) async {
    const ModelDetector model = ModelDetector(
      apple: 'a.mlmodel',
      android: 'a.tflite',
      match: <String>{'cup'},
    );
    final CameraSession session = await open(
      CameraSession(detect: <CameraDetector>[model]),
    );
    void frame() =>
        camera.seeClasses(<String, double>{'nothing': 0.9, 'cup': 0.6});
    await film(tester, frame, 4);
    expect(session.state.value.of(model).label!.name, 'cup');

    await session.dispose();
  });

  group('the automatic photo', () {
    const CodeDetector codes = CodeDetector();
    CameraSession auto() => CameraSession(
      detect: <CameraDetector>[codes],
      video: true,
      autoCapture: const AutoCapture(on: codes),
    );

    testWidgets('fires once, and again after the thing left', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(auto());

      await film(tester, () => camera.seeCode('A'), 9);
      camera.assertNothingCaptured();
      await film(tester, () => camera.seeCode('A'), 20);
      camera.assertCaptured();
      expect(events.whereType<AutoCaptured>(), hasLength(1));

      await film(tester, camera.seeNothing, 11);
      await film(tester, () => camera.seeCode('A'), 11);
      camera.assertCaptured(2);

      await session.dispose();
    });

    testWidgets('waits for the end of a recording', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(auto());
      await session.startRecording();
      await film(tester, () => camera.seeCode('A'), 20);
      camera.assertNothingCaptured();

      await session.stopRecording();
      await film(tester, () => camera.seeCode('A'), 11);
      camera.assertCaptured();

      await session.dispose();
    });
  });

  group('a photo', () {
    testWidgets('is one at a time, and needs no detector', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(CameraSession());
      final Future<MagicFile> photo = session.capture();
      await expectLater(session.capture(), throwsStateError);
      expect((await photo).name, 'photo.jpg');
      await session.capture();
      camera.assertCaptured(2);

      await session.dispose();
    });

    testWidgets('keeps what the view shows, or the window', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(
        CameraSession(
          cropWindow: const CameraWindow.rect(Rect.fromLTWH(0, 0, 400, 300)),
        ),
      );
      await expectLater(
        session.capture(crop: CameraCrop.preview),
        throwsA(isA<CameraException>()),
      );

      camera.turn(const Size(1000, 1000));
      final GlobalKey view = GlobalKey();
      await tester.pumpWidget(SizedBox.expand(key: view));
      session.attachView(
        view.currentContext!.findRenderObject()! as RenderBox,
        fit: BoxFit.cover,
        mirrored: true,
      );
      await session.capture(crop: CameraCrop.preview);
      expect(
        camera.captures.last.crop,
        rectMoreOrLessEquals(
          const Rect.fromLTWH(0, 0.125, 1, 0.75),
          epsilon: 1e-9,
        ),
      );

      // The left half as shown is the right half of the world.
      await session.capture(crop: CameraCrop.window);
      expect(
        camera.captures.last.crop,
        rectMoreOrLessEquals(
          const Rect.fromLTWH(0.5, 0.125, 0.5, 0.375),
          epsilon: 1e-9,
        ),
      );

      await session.dispose();
    });
  });

  group('a recording', () {
    testWidgets('ends by its longest duration as by a stop', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(CameraSession(video: true));
      await session.startRecording(maxDuration: const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      expect(
        session.state.value.recording!.elapsed,
        const Duration(seconds: 1),
      );

      await tester.pump(const Duration(seconds: 1));
      expect(session.state.value.recording, isNull);
      expect(events.whereType<RecordingFinished>(), hasLength(1));
      expect(session.state.value.isLive, isTrue);

      await session.dispose();
    });

    testWidgets('delivers what an interruption left, or says there is none', (
      WidgetTester tester,
    ) async {
      final CameraSession session = await open(CameraSession(video: true));
      await session.startRecording();
      camera.interrupt(CameraInterruption.inUse);
      await tester.pump();
      expect(events.whereType<RecordingInterrupted>().single.file, isNotNull);
      expect(events.last, isA<PhaseChanged>());

      camera.video = null;
      await session.start();
      await session.startRecording();
      camera.interrupt(CameraInterruption.disconnected);
      await tester.pump();
      expect(events.whereType<RecordingInterrupted>().last.file, isNull);

      await session.dispose();
    });

    testWidgets('does not start with sound without the microphone', (
      WidgetTester tester,
    ) async {
      camera = Camera.fake(microphone: CameraPermission.denied);
      final CameraSession session = await open(CameraSession(video: true));
      await expectLater(
        session.startRecording(audio: true),
        throwsA(
          isA<CameraException>().having(
            (CameraException error) => error.failure,
            'failure',
            CameraFailure.microphoneDenied,
          ),
        ),
      );
      expect(camera.isRecording, isFalse);

      await session.startRecording();
      expect((await session.stopRecording()).name, 'video.mp4');

      await session.dispose();
    });
  });

  testWidgets('a camera that is stopped while it opens stays closed', (
    WidgetTester tester,
  ) async {
    camera = Camera.fake(openingTime: const Duration(seconds: 1));
    final CameraSession session = CameraSession();
    session.start().ignore();
    await tester.pump(step);
    await session.stop();
    await tester.pump(const Duration(seconds: 2));
    camera.assertClosed();
    expect(camera.timesOpened, 0);

    await session.dispose();
  });

  testWidgets('the camera changes sides', (WidgetTester tester) async {
    final CameraSession session = await open(CameraSession());
    await tester.pump();
    await session.switchCamera();
    expect(camera.lens, CameraLens.front);
    expect(session.state.value.isLive, isTrue);

    await session.dispose();
    camera.assertClosed();
  });

  testWidgets('a stored photo is read without a camera', (
    WidgetTester tester,
  ) async {
    const CodeDetector codes = CodeDetector();
    const LabelDetector food = LabelDetector.food();
    camera.setStored(
      codes: <CameraCode>[const CameraCode(value: 'A', format: CodeFormat.qr)],
      labels: <String, double>{'food': 0.9},
    );
    final CameraReading reading = await Camera.read(
      MagicFile(name: 'stored.jpg'),
      detect: <CameraDetector>[codes, food],
    );
    expect(reading.of(codes).codes.single.value, 'A');
    expect(reading.of(food).isPresent, isTrue);

    camera.setStored(issue: DetectorIssue.missingLibrary);
    final CameraReading unread = await Camera.read(
      MagicFile(name: 'stored.jpg'),
      detect: <CameraDetector>[food],
    );
    expect(unread.of(food).issue, DetectorIssue.missingLibrary);
    camera.assertClosed();
  });
}
