import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';
import 'package:magic_camera/src/platform/channel_camera_platform.dart';
import 'package:magic_camera/src/session/camera_hub.dart';
import 'package:magic_camera/src/ui/camera_gestures.dart';

import '../support/fake_camera_channel.dart';
import 'ui_harness.dart';

/// The ready page, on the fake camera.
void main() {
  late FakeCamera camera;

  setUp(() => camera = Camera.fake());
  tearDown(Camera.unfake);

  const CameraTexts texts = CameraTexts();
  late BuildContext root;

  /// Opens [page] over an empty screen. The answer sits in a record, since a
  /// future alone would be awaited.
  Future<(Future<MagicFile?>,)> open(
    WidgetTester tester, [
    CameraPage page = const CameraPage(),
  ]) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (BuildContext context) {
            root = context;

            return const SizedBox.expand();
          },
        ),
      ),
    );
    final Future<MagicFile?> result = Camera.open(root, page: page);
    await tester.pumpAndSettle();

    return (result,);
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, CameraPage page) async {
    await tester.pumpWidget(app(page));
    await tester.pumpAndSettle();
  }

  /// Removes a page that is the home of the app.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpAndSettle();
  }

  group('Camera.open', () {
    testWidgets('answers the photo and releases the camera', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(tester);
      camera.assertOpen();

      await press(tester, button(texts.shutter));
      expect((await result)!.name, 'photo.jpg');
      expect(find.byType(CameraPage), findsNothing);
      camera.assertCaptured();
      camera.assertClosed();
    });

    testWidgets('answers null when the person closes it', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(tester);

      await press(tester, button(texts.close));
      expect(await result, isNull);
      camera.assertNothingCaptured();
      camera.assertClosed();
    });

    testWidgets('answers the automatic photo', (WidgetTester tester) async {
      const CodeDetector codes = CodeDetector();
      final (Future<MagicFile?> result,) = await open(
        tester,
        const CameraPage(
          detect: <CameraDetector>[codes],
          autoCapture: AutoCapture(on: codes),
        ),
      );

      for (int i = 0; i < 12; i++) {
        camera.seeCode('A');
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect((await result)!.name, 'photo.jpg');
      camera.assertClosed();
    });

    testWidgets('gets the photo although something lies over the page', (
      WidgetTester tester,
    ) async {
      const CodeDetector codes = CodeDetector();
      final (Future<MagicFile?> result,) = await open(
        tester,
        const CameraPage(
          detect: <CameraDetector>[codes],
          autoCapture: AutoCapture(on: codes),
        ),
      );
      unawaited(
        Navigator.of(root).push<void>(
          PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (BuildContext context, _, _) => const Text('over'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The page is removed at once, and its camera with it.
      for (int i = 0; i < 12 && camera.isOpen; i++) {
        camera.seeCode('A');
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect((await result)!.name, 'photo.jpg');
      expect(find.text('over'), findsOneWidget);
    });

    testWidgets('is not closed by what a detector finds', (
      WidgetTester tester,
    ) async {
      final List<CameraEvent> events = <CameraEvent>[];
      await open(
        tester,
        CameraPage(
          detect: const <CameraDetector>[CodeDetector()],
          onEvent: events.add,
        ),
      );

      camera.seeCode('4006381333931', format: CodeFormat.ean13);
      await tester.pumpAndSettle();
      expect(events.whereType<CodeEntered>(), hasLength(1));
      expect(find.byType(CameraPage), findsOneWidget);
      camera.assertNothingCaptured();

      await press(tester, button(texts.close));
    });

    testWidgets('can open over a screen that shows a camera', (
      WidgetTester tester,
    ) async {
      final CameraSession inline = CameraSession();
      await inline.start();
      await tester.pumpWidget(
        app(
          Builder(
            builder: (BuildContext context) {
              root = context;

              return CameraView(session: inline);
            },
          ),
        ),
      );

      unawaited(Camera.open(root));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        inline.state.value.phase,
        const CameraInterrupted(CameraInterruption.replaced),
      );

      await press(tester, button(texts.close));
      await inline.dispose();
    });

    testWidgets('gives the view back to a screen with the same session', (
      WidgetTester tester,
    ) async {
      final CameraSession session = CameraSession();
      await session.start();
      await tester.pumpWidget(
        app(
          Builder(
            builder: (BuildContext context) {
              root = context;

              return Center(
                child: SizedBox.square(
                  dimension: 200,
                  child: CameraView(session: session),
                ),
              );
            },
          ),
        ),
      );
      expect(session.viewport!.view, const Size.square(200));

      unawaited(Camera.open(root, page: CameraPage(session: session)));
      await tester.pumpAndSettle();
      expect(session.viewport!.view, tester.view.physicalSize / 3);

      await press(tester, button(texts.close));
      expect(session.viewport!.view, const Size.square(200));
      await session.dispose();
    });
  });

  group('the buttons', () {
    testWidgets('light, flash and switch the camera', (
      WidgetTester tester,
    ) async {
      late CameraSession session;
      final (Future<MagicFile?> result,) = await open(
        tester,
        CameraPage(
          hintBuilder: (BuildContext context, CameraPageScope page) {
            session = page.session;

            return const SizedBox();
          },
        ),
      );

      await press(tester, button(texts.torchOn));
      expect(session.state.value.controls.torch, isTrue);
      await press(tester, button(texts.torchOff));
      expect(session.state.value.controls.torch, isFalse);

      await press(tester, button(texts.switchCamera));
      expect(camera.lens, CameraLens.front);

      await press(tester, button(texts.flashOff));
      await press(tester, button(texts.shutter));
      expect(camera.captures.single.flash, CameraFlash.on);
      await result;
    });

    testWidgets('are there only for what the camera can', (
      WidgetTester tester,
    ) async {
      camera
        ..abilities = const CameraAbilities()
        ..cameras = const <CameraDevice>[
          CameraDevice(id: 'back', name: 'Back', lens: CameraLens.back),
        ];
      await show(tester, const CameraPage(video: true));

      expect(button(texts.shutter), findsOneWidget);
      expect(button(texts.close), findsOneWidget);
      for (final String label in <String>[
        texts.torchOn,
        texts.flashOff,
        texts.switchCamera,
        texts.startRecording,
      ]) {
        expect(button(label), findsNothing);
      }

      await leave(tester);
    });

    testWidgets('take one photo for two presses before the next frame', (
      WidgetTester tester,
    ) async {
      late CameraPageScope scope;
      await show(
        tester,
        CameraPage(
          onCapture: (MagicFile file) {},
          hintBuilder: (BuildContext context, CameraPageScope page) {
            scope = page;

            return const SizedBox();
          },
        ),
      );

      final VoidCallback press = scope.capture!;
      press();
      press();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      camera.assertCaptured();

      await leave(tester);
    });
  });

  group('a video', () {
    testWidgets('is recorded, stopped and answered', (
      WidgetTester tester,
    ) async {
      late CameraPageScope scope;
      final (Future<MagicFile?> result,) = await open(
        tester,
        CameraPage(
          video: true,
          hintBuilder: (BuildContext context, CameraPageScope page) {
            scope = page;

            return const SizedBox();
          },
        ),
      );

      await press(tester, button(texts.startRecording));
      expect(camera.isRecording, isTrue);
      expect(scope.capture, isNull);
      expect(scope.switchCamera, isNull);

      await press(tester, button(texts.stopRecording));
      expect((await result)!.name, 'video.mp4');
      camera.assertClosed();
    });

    testWidgets('that reaches its longest duration is answered', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(
        tester,
        const CameraPage(video: true, maxDuration: Duration(seconds: 2)),
      );

      await press(tester, button(texts.startRecording));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect((await result)!.name, 'video.mp4');
    });

    testWidgets('with sound without the microphone says why', (
      WidgetTester tester,
    ) async {
      camera = Camera.fake(microphone: CameraPermission.denied);
      final List<CameraException> errors = <CameraException>[];
      await show(
        tester,
        CameraPage(video: true, audio: true, onError: errors.add),
      );

      await press(tester, button(texts.startRecording));
      expect(errors.single.failure, CameraFailure.microphoneDenied);
      expect(button(texts.startRecording), findsOneWidget);
      expect(camera.isRecording, isFalse);

      await leave(tester);
    });
  });

  group('a failure', () {
    testWidgets('of a press goes to onError', (WidgetTester tester) async {
      camera.captureFailure = CameraFailure.failed;
      final List<CameraException> errors = <CameraException>[];
      await show(tester, CameraPage(onError: errors.add));

      await press(tester, button(texts.shutter));
      expect(errors.single.failure, CameraFailure.failed);
      expect(tester.takeException(), isNull);

      await leave(tester);
    });

    testWidgets('without onError is reported to Flutter', (
      WidgetTester tester,
    ) async {
      camera.captureFailure = CameraFailure.failed;
      await show(tester, const CameraPage());

      await press(tester, button(texts.shutter));
      expect(tester.takeException(), isA<CameraException>());

      await leave(tester);
    });
  });

  group('closing the page', () {
    testWidgets('while a photo is taken is no failure', (
      WidgetTester tester,
    ) async {
      final FakeCameraChannel native = FakeCameraChannel(
        tester.binding.defaultBinaryMessenger,
      );
      CameraHub.fake = CameraHub(ChannelCameraPlatform());
      final Completer<void> gate = native.gates['capture'] = Completer<void>();
      final List<CameraException> errors = <CameraException>[];
      await show(tester, CameraPage(onError: errors.add));

      await tester.tap(button(texts.shutter));
      await tester.pump();
      expect(native.methods, contains('capture'));

      await leave(tester);
      expect(errors, isEmpty);
      expect(tester.takeException(), isNull);
      gate.complete();
    });
  });

  group('the keyboard', () {
    testWidgets('reaches the buttons and presses them', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(tester);

      // The close button comes first.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(CameraPage), findsNothing);
      expect(await result, isNull);
    });

    testWidgets('presses them with Enter in a browser', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      Actions.invoke(primaryFocus!.context!, const ButtonActivateIntent());
      await tester.pumpAndSettle();
      expect(await result, isNull);
    });
  });

  group('a phase without a picture', () {
    testWidgets('opens when the person comes back with the camera allowed', (
      WidgetTester tester,
    ) async {
      Future<void> visitSettings() async {
        for (final AppLifecycleState state in const <AppLifecycleState>[
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
      }

      camera = Camera.fake(permission: CameraPermission.denied);
      await show(tester, const CameraPage());
      await visitSettings();
      expect(find.text(texts.denied), findsOneWidget);

      camera.permission = CameraPermission.granted;
      await visitSettings();
      expect(find.text(texts.denied), findsNothing);
      camera.assertOpen();

      await leave(tester);
    });

    testWidgets('has a button to try again', (WidgetTester tester) async {
      camera.openFailure = CameraFailure.inUse;
      await show(tester, const CameraPage());
      expect(find.text(texts.interrupted), findsOneWidget);

      camera.openFailure = null;
      await press(tester, button(texts.retry));
      expect(find.text(texts.interrupted), findsNothing);
      camera.assertOpen();

      await leave(tester);
    });

    testWidgets('says that the camera was refused', (
      WidgetTester tester,
    ) async {
      camera = Camera.fake(permission: CameraPermission.denied);
      await show(tester, const CameraPage());

      expect(find.text(texts.denied), findsOneWidget);
      expect(find.text(texts.settingsHint), findsOneWidget);

      await leave(tester);
    });

    testWidgets('says that there is no camera', (WidgetTester tester) async {
      camera.openFailure = CameraFailure.noCamera;
      await show(tester, const CameraPage());

      expect(find.text(texts.unavailable), findsOneWidget);

      await leave(tester);
    });

    testWidgets('says that the camera was interrupted, in the app words', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        const CameraPage(texts: CameraTexts(interrupted: 'Kamera kesildi.')),
      );

      camera.interrupt(CameraInterruption.inUse);
      await tester.pumpAndSettle();
      expect(find.text('Kamera kesildi.'), findsOneWidget);

      await leave(tester);
    });
  });

  group('the session', () {
    testWidgets('of the page is disposed with it', (WidgetTester tester) async {
      await show(tester, const CameraPage());
      camera.assertOpen();

      await leave(tester);
      camera.assertClosed();
    });

    testWidgets('of the page leaves the screen to the device when asked', (
      WidgetTester tester,
    ) async {
      late CameraSession session;
      await show(
        tester,
        CameraPage(
          keepScreenOn: false,
          builder: (BuildContext context, CameraPageScope page) {
            session = page.session;

            return const SizedBox.expand();
          },
        ),
      );

      expect(session.keepScreenOn, isFalse);
      await leave(tester);
    });

    testWidgets('of the page makes way for one of the app', (
      WidgetTester tester,
    ) async {
      await show(tester, const CameraPage());
      camera.assertOpen();

      final CameraSession session = CameraSession();
      await show(tester, CameraPage(session: session));
      camera.assertClosed();

      await session.start();
      await tester.pumpAndSettle();
      await leave(tester);
      camera.assertOpen();
      await session.dispose();
    });

    testWidgets('of the app is neither started nor disposed', (
      WidgetTester tester,
    ) async {
      final CameraSession session = CameraSession();
      await show(tester, CameraPage(session: session));
      expect(camera.timesOpened, 0);

      await session.start();
      await tester.pumpAndSettle();
      await leave(tester);
      camera.assertOpen();

      await session.dispose();
    });
  });

  group('the slots', () {
    Widget Function(BuildContext, CameraPageScope) named(String name) =>
        (BuildContext context, CameraPageScope page) => Text(name);

    const List<String> names = <String>[
      'close',
      'torch',
      'flash',
      'switch',
      'shutter',
      'record',
      'title',
      'hint',
      'frame',
    ];

    testWidgets('each take a widget of the app', (WidgetTester tester) async {
      await show(
        tester,
        CameraPage(
          video: true,
          closeBuilder: named('close'),
          torchBuilder: named('torch'),
          flashBuilder: named('flash'),
          switchBuilder: named('switch'),
          shutterBuilder: named('shutter'),
          recordBuilder: named('record'),
          titleBuilder: named('title'),
          hintBuilder: named('hint'),
          frameBuilder: named('frame'),
        ),
      );

      for (final String name in names) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(button(texts.shutter), findsNothing);
      expect(button(texts.close), findsNothing);

      await leave(tester);
    });

    testWidgets('give the default action to the widget of the app', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(
        tester,
        CameraPage(
          shutterBuilder: (BuildContext context, CameraPageScope page) =>
              GestureDetector(onTap: page.capture, child: const Text('snap')),
        ),
      );

      await press(tester, find.text('snap'));
      expect((await result)!.name, 'photo.jpg');
    });

    testWidgets('can be left out', (WidgetTester tester) async {
      await show(
        tester,
        const CameraPage(
          video: true,
          closeBuilder: CameraPage.removed,
          torchBuilder: CameraPage.removed,
          shutterBuilder: CameraPage.removed,
        ),
      );

      expect(button(texts.close), findsNothing);
      expect(button(texts.torchOn), findsNothing);
      expect(button(texts.shutter), findsNothing);
      expect(button(texts.flashOff), findsOneWidget);
      expect(button(texts.startRecording), findsOneWidget);

      await leave(tester);
    });

    testWidgets('give way to a builder for the whole layout', (
      WidgetTester tester,
    ) async {
      final (Future<MagicFile?> result,) = await open(
        tester,
        CameraPage(
          builder: (BuildContext context, CameraPageScope page) => Column(
            children: <Widget>[
              Expanded(child: CameraView(session: page.session)),
              GestureDetector(
                onTap: page.capture,
                child: Text(page.state.isLive ? 'ready' : 'wait'),
              ),
            ],
          ),
        ),
      );

      expect(button(texts.shutter), findsNothing);
      expect(find.byType(CameraFrame), findsNothing);
      await press(tester, find.text('ready'));
      expect((await result)!.name, 'photo.jpg');
    });

    testWidgets('show the title, hint and icon of the app', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        const CameraPage(
          texts: CameraTexts(title: 'Scan', hint: 'Hold still'),
          style: CameraPageStyle(closeIcon: Text('x')),
        ),
      );

      expect(find.text('Scan'), findsOneWidget);
      expect(find.text('Hold still'), findsOneWidget);
      expect(find.text('x'), findsOneWidget);

      await leave(tester);
    });

    testWidgets('frame what the session looks for, and nothing else', (
      WidgetTester tester,
    ) async {
      await show(tester, const CameraPage());
      expect(find.byType(CameraFrame), findsNothing);
      await leave(tester);

      await show(
        tester,
        const CameraPage(detect: <CameraDetector>[CodeDetector()]),
      );
      expect(find.byType(CameraFrame), findsOneWidget);
      await leave(tester);

      const CameraWindow window = CameraWindow.fraction(
        width: 0.5,
        height: 0.5,
      );
      final (Future<MagicFile?> result,) = await open(
        tester,
        const CameraPage(cropWindow: window),
      );
      expect(
        tester.widget<CameraFrame>(find.byType(CameraFrame)).window,
        window,
      );
      await press(tester, button(texts.shutter));
      expect(camera.captures.last.crop, isNotNull);
      await result;
    });
  });

  group('the gestures', () {
    testWidgets('zoom by two fingers', (WidgetTester tester) async {
      late CameraSession session;
      await show(
        tester,
        CameraPage(
          hintBuilder: (BuildContext context, CameraPageScope page) {
            session = page.session;

            return const SizedBox();
          },
        ),
      );
      final Offset middle = tester.getCenter(find.byType(CameraPage));

      final TestGesture left = await tester.startGesture(
        middle - const Offset(40, 0),
      );
      final TestGesture right = await tester.startGesture(
        middle + const Offset(40, 0),
        pointer: 7,
      );
      await left.moveBy(const Offset(-60, 0));
      await right.moveBy(const Offset(60, 0));
      await left.moveBy(const Offset(-40, 0));
      await right.moveBy(const Offset(40, 0));
      await tester.pumpAndSettle();
      await left.up();
      await right.up();

      expect(session.state.value.controls.zoom, greaterThan(1));
      await leave(tester);
    });

    testWidgets('focus where the view is tapped', (WidgetTester tester) async {
      final CameraSession session = CameraSession();
      await session.start();
      int calls = 0;
      await tester.pumpWidget(
        app(
          CameraView(
            session: session,
            builder: (BuildContext context, CameraState state) =>
                CameraGestures(
                  session: session,
                  focusOnTap: true,
                  zoomOnPinch: true,
                  run: (Future<void> Function() action) {
                    calls++;

                    return action();
                  },
                ),
          ),
        ),
      );

      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(tester.takeException(), isNull);

      await session.dispose();
    });
  });

  group('a screen reader', () {
    const CameraTexts spoken = CameraTexts(
      present: 'Code found',
      recordingStarted: 'Recording',
      recordingStopped: 'Recorded',
    );

    /// Pages behind a MediaQuery that says whether announcements work.
    Future<void> showAnnouncing(
      WidgetTester tester,
      CameraPage page, {
      required bool supported,
    }) async {
      await show(tester, page);
      await tester.pumpWidget(
        app(
          Builder(
            builder: (BuildContext context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(supportsAnnounce: supported),
              child: page,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<List<String>> run(WidgetTester tester) async {
      camera.seeCode('A');
      await tester.pumpAndSettle();
      await press(tester, button(spoken.startRecording));
      await press(tester, button(spoken.stopRecording));

      return tester
          .takeAnnouncements()
          .map((CapturedAccessibilityAnnouncement one) => one.message)
          .toList();
    }

    testWidgets('hears the changes in the words of the app', (
      WidgetTester tester,
    ) async {
      await showAnnouncing(
        tester,
        CameraPage(
          video: true,
          detect: const <CameraDetector>[CodeDetector()],
          texts: spoken,
          onCapture: (MagicFile file) {},
        ),
        supported: true,
      );

      expect(await run(tester), <String>[
        'Code found',
        'Recording',
        'Recorded',
      ]);
      await leave(tester);
    });

    testWidgets('hears nothing when the app has no words', (
      WidgetTester tester,
    ) async {
      await showAnnouncing(
        tester,
        CameraPage(
          video: true,
          detect: const <CameraDetector>[CodeDetector()],
          onCapture: (MagicFile file) {},
        ),
        supported: true,
      );

      expect(await run(tester), isEmpty);
      await leave(tester);
    });

    testWidgets('reads a live region where nothing can be announced', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await showAnnouncing(
        tester,
        const CameraPage(
          detect: <CameraDetector>[CodeDetector()],
          texts: spoken,
        ),
        supported: false,
      );

      camera.seeCode('A');
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.bySemanticsLabel('Code found')),
        isSemantics(isLiveRegion: true, label: 'Code found'),
      );
      expect(tester.takeAnnouncements(), isEmpty);

      await leave(tester);
      semantics.dispose();
    });
  });

  group('the layout', () {
    const Map<String, Size> screens = <String, Size>{
      'a phone held upright': Size(390, 844),
      'a phone on its side': Size(844, 390),
      'a tablet': Size(820, 1180),
      'a wide window': Size(1440, 900),
      'a small dialog': Size(280, 320),
      'a low dialog': Size(360, 220),
    };

    for (final MapEntry<String, Size> screen in screens.entries) {
      testWidgets('fits ${screen.key}', (WidgetTester tester) async {
        useScreen(tester, screen.value);
        await show(
          tester,
          const CameraPage(
            video: true,
            detect: <CameraDetector>[CodeDetector()],
            texts: CameraTexts(title: 'A title', hint: 'A hint'),
          ),
        );

        expect(tester.takeException(), isNull);
        final Rect bounds = Offset.zero & screen.value;
        for (final String label in <String>[
          texts.close,
          texts.shutter,
          texts.startRecording,
          texts.switchCamera,
          texts.torchOn,
          texts.flashOff,
        ]) {
          final Rect place = tester.getRect(button(label));
          expect(bounds.contains(place.topLeft), isTrue, reason: label);
          expect(
            bounds.contains(place.bottomRight - const Offset(1, 1)),
            isTrue,
            reason: label,
          );
        }

        await leave(tester);
      });
    }

    testWidgets('keeps out of the safe areas', (WidgetTester tester) async {
      useScreen(tester, const Size(390, 844));
      tester.view.padding = const FakeViewPadding(top: 50, bottom: 34);
      await show(tester, const CameraPage());

      expect(tester.getRect(button(texts.close)).top, greaterThanOrEqualTo(50));
      expect(
        tester.getRect(button(texts.shutter)).bottom,
        lessThanOrEqualTo(844 - 34),
      );

      await leave(tester);
    });
  });
}
