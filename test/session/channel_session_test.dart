import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' show MagicFile, MagicPlatform;
import 'package:magic_camera/magic_camera.dart';
import 'package:magic_camera/src/platform/channel_camera_platform.dart';
import 'package:magic_camera/src/session/camera_hub.dart';

import '../support/fake_camera_channel.dart';

/// The session against the native contract, through the real channel code.
void main() {
  late FakeCameraChannel native;
  const CodeDetector codes = CodeDetector();

  setUp(() {
    native = FakeCameraChannel(
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger,
    );
    CameraHub.fake = CameraHub(ChannelCameraPlatform());
  });
  tearDown(() => CameraHub.fake = null);

  testWidgets('a model is prepared without an open camera', (
    WidgetTester tester,
  ) async {
    await Camera.prepare(const <CameraDetector>[
      codes,
      ObjectDetector(android: 'things.tflite', labels: <String>['cup']),
    ]);

    expect(native.methods, <String>['reset', 'prepare']);
    final Object? detectors = native.lastOf('prepare')['detectors'];
    expect(
      (detectors! as List<Object?>).cast<Map<Object?, Object?>>().map(
        (Map<Object?, Object?> detector) => detector['asset'],
      ),
      <String>['things.tflite'],
    );
  });

  void goTo(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);

  void leaveApp(WidgetTester tester) => goTo(tester, <AppLifecycleState>[
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]);

  void comeBack(WidgetTester tester) => goTo(tester, <AppLifecycleState>[
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]);

  testWidgets('reset comes first, and once', (WidgetTester tester) async {
    await Camera.cameras();
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    await session.start();

    expect(native.methods.take(3), <String>['reset', 'cameras', 'open']);
    expect(session.state.value.phase, isA<CameraLive>());
    expect(session.state.value.picture!.size, const Size(1080, 1920));
    expect(session.state.value.abilities.maxZoom, 8);
    await tester.pump();
    expect(session.state.value.abilities.cameraSwitch, isTrue);
    expect(native.methods.where((String m) => m == 'reset'), hasLength(1));

    await session.dispose();
  });

  testWidgets('the screen stays on unless the session says otherwise', (
    WidgetTester tester,
  ) async {
    final CameraSession filming = CameraSession(
      detect: <CameraDetector>[codes],
    );
    await filming.start();
    expect(native.lastOf('open')['keepScreenOn'], isTrue);
    await filming.dispose();

    final CameraSession mirror = CameraSession(keepScreenOn: false);
    await mirror.start();
    expect(native.lastOf('open')['keepScreenOn'], isFalse);
    await mirror.dispose();
  });

  testWidgets('a focus lock outlives a new focus point', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: CameraView(session: session),
      ),
    );
    await session.start();
    await tester.pump();

    await session.focusOn(const Offset(400, 300));
    expect(native.lastOf('set').containsKey('focusLocked'), isFalse);

    await session.lockFocus(true);
    await session.focusOn(const Offset(400, 300));
    expect(native.lastOf('set')['focus'], isNotNull);
    expect(native.lastOf('set')['focusLocked'], isTrue);

    await tester.pumpWidget(const SizedBox());
    await session.dispose();
  });

  testWidgets('a report about another opening is dropped', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    await session.start();
    final int first = native.lastId;
    await session.stop();
    await session.start();
    expect(native.lastId, greaterThan(first));

    await native.code('old', id: first);
    expect(session.state.value.of(codes).codes, isEmpty);
    await native.report('interrupted', <String, Object?>{
      'id': first,
      'reason': 'inUse',
    });
    expect(session.state.value.isLive, isTrue);

    await native.code('new');
    expect(session.state.value.of(codes).codes.single.value, 'new');
    expect(session.state.value.of(codes).codes.single.corners, hasLength(2));

    await session.dispose();
  });

  testWidgets('the next opening waits for the last close', (
    WidgetTester tester,
  ) async {
    final CameraSession first = CameraSession();
    final CameraSession second = CameraSession();
    await first.start();

    final Completer<void> gate = native.gates['close'] = Completer<void>();
    unawaited(second.start());
    await tester.pump();
    expect(
      first.state.value.phase,
      const CameraInterrupted(CameraInterruption.replaced),
    );
    expect(second.state.value.phase, isA<CameraOpening>());
    expect(native.methods.where((String m) => m == 'open'), hasLength(1));

    gate.complete();
    await tester.pump();
    expect(second.state.value.isLive, isTrue);

    // It may have the camera back.
    await first.start();
    expect(first.state.value.isLive, isTrue);
    expect(
      second.state.value.phase,
      const CameraInterrupted(CameraInterruption.replaced),
    );
    expect(native.overlapped, isFalse);

    await first.dispose();
    await second.dispose();
  });

  testWidgets('a stop while it opens leaves it closed', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    final Completer<void> gate = native.gates['open'] = Completer<void>();
    final Future<void> started = session.start();
    await tester.pump();
    await session.stop();
    gate.complete();
    await started;
    await tester.pump();

    expect(session.state.value.phase, isA<CameraIdle>());
    expect(native.methods.last, 'close');

    await session.dispose();
  });

  testWidgets('it closes behind another app and opens on return', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    await session.start();

    leaveApp(tester);
    await tester.pump();
    expect(
      session.state.value.phase,
      const CameraInterrupted(CameraInterruption.background),
    );
    expect(native.methods.last, 'close');

    comeBack(tester);
    await tester.pump();
    await tester.pump();
    expect(session.state.value.isLive, isTrue);

    // A session the app stopped stays closed.
    await session.stop();
    leaveApp(tester);
    comeBack(tester);
    await tester.pump();
    expect(session.state.value.phase, isA<CameraIdle>());

    await session.dispose();
  });

  testWidgets('a session that does not follow the lifecycle stays open', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession(followLifecycle: false);
    await session.start();
    leaveApp(tester);
    await tester.pump();
    expect(session.state.value.isLive, isTrue);

    comeBack(tester);
    await session.dispose();
  });

  testWidgets('it opens again once the cause of an interruption is gone', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    await session.start();
    final int id = native.lastId;

    await native.report('interrupted', <String, Object?>{
      'id': id,
      'reason': 'multitasking',
    });
    expect(
      session.state.value.phase,
      const CameraInterrupted(CameraInterruption.multitasking),
    );
    await native.report('resumable', <String, Object?>{'id': id});
    await tester.pump();
    expect(session.state.value.isLive, isTrue);
    expect(native.lastId, isNot(id));

    await session.dispose();
  });

  testWidgets('a refusal and a missing camera are phases', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    native.errors['open'] = 'denied';
    await session.start();
    expect(session.state.value.phase, isA<CameraDenied>());

    native.errors['open'] = 'noCamera';
    await session.start();
    expect(
      session.state.value.phase,
      const CameraUnavailable(CameraUnavailability.noCamera),
    );

    await session.dispose();
  });

  testWidgets('a stop ends a photo that is being taken', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    await session.start();
    native.gates['capture'] = Completer<void>();

    final Future<MagicFile> photo = session.capture();
    expect(session.state.value.isCapturing, isTrue);
    final Future<void> failed = expectLater(
      photo,
      throwsA(
        isA<CameraException>().having(
          (CameraException error) => error.failure,
          'failure',
          CameraFailure.interrupted,
        ),
      ),
    );
    await expectLater(session.capture(), throwsStateError);
    await session.stop();
    await failed;

    await session.dispose();
  });

  testWidgets('leaving the app finishes the video before it closes', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession(video: true);
    final List<CameraEvent> events = <CameraEvent>[];
    session.events.listen(events.add);
    await session.start();
    await session.startRecording();

    leaveApp(tester);
    await tester.pump();
    expect(
      native.methods.skipWhile((String m) => m != 'startRecording').skip(1),
      <String>['stopRecording', 'close'],
    );
    expect(
      events.whereType<RecordingInterrupted>().single.file!.path,
      '/cache/video.mp4',
    );

    comeBack(tester);
    await tester.pump();
    await session.dispose();
  });

  testWidgets('a dispose keeps no video', (WidgetTester tester) async {
    final CameraSession session = CameraSession(video: true);
    final List<CameraEvent> events = <CameraEvent>[];
    session.events.listen(events.add);
    await session.start();
    await session.startRecording();
    await session.dispose();
    await tester.pump();

    // A close without a stop before it is what deletes the file.
    expect(
      native.methods.skipWhile((String m) => m != 'startRecording').skip(1),
      <String>['close'],
    );
    expect(events.whereType<RecordingFinished>(), isEmpty);
    expect(events.whereType<RecordingInterrupted>(), isEmpty);
  });

  testWidgets('detectors change without a restart', (
    WidgetTester tester,
  ) async {
    const FrameSampler frames = FrameSampler();
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    final List<CameraEvent> events = <CameraEvent>[];
    session.events.listen(events.add);
    await session.start();
    await native.code('one');

    await session.setDetectors(<CameraDetector>[frames, codes]);
    final List<Map<Object?, Object?>> sent =
        (native.lastOf('setDetectors')['detectors']! as List<Object?>).cast();
    expect(
      sent.map((Map<Object?, Object?> detector) => detector['kind']),
      <String>['frames', 'codes'],
    );
    expect(sent.last['key'], native.keyOf('codes'));
    expect(native.methods.where((String m) => m == 'open'), hasLength(1));
    expect(native.methods, isNot(contains('close')));

    // The one that stayed did not forget what it saw.
    await native.code('one');
    await tester.pump();
    expect(events.whereType<CodeEntered>(), hasLength(1));
    expect(session.state.value.of(codes).isPresent, isTrue);

    await session.setDetectors(<CameraDetector>[frames]);
    await native.code('two');
    await tester.pump();
    expect(events.whereType<CodeEntered>(), hasLength(1));
    expect(session.detectors, <CameraDetector>[frames]);

    await session.dispose();
  });

  testWidgets('a detector that rests during a recording says so', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
      video: true,
    );
    final List<CameraEvent> events = <CameraEvent>[];
    session.events.listen(events.add);
    await session.start();
    await native.code('one');

    Future<void> report(String? reason) =>
        native.report('detector', <String, Object?>{
          'id': native.lastId,
          'detector': native.keyOf('codes'),
          'reason': reason,
        });
    await report('pausedWhileRecording');
    expect(
      session.state.value.of(codes).issue,
      DetectorIssue.pausedWhileRecording,
    );
    expect(session.state.value.of(codes).isPresent, isFalse);

    await report(null);
    await tester.pump();
    expect(session.state.value.of(codes).issue, isNull);
    expect(
      events.whereType<DetectorIssueChanged>().map(
        (DetectorIssueChanged event) => event.issue,
      ),
      <DetectorIssue?>[DetectorIssue.pausedWhileRecording, null],
    );
    await native.code('one');
    await tester.pump();
    expect(events.whereType<CodeEntered>(), hasLength(2));

    await session.dispose();
  });

  test('phones, tablets and Macs have a camera, other systems do not', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    expect(
      TargetPlatform.values.where((TargetPlatform platform) {
        debugDefaultTargetPlatformOverride = platform;

        return Camera.isSupported;
      }),
      <TargetPlatform>[
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      ],
    );
  });

  testWidgets('no camera on tvOS, and nothing is asked', (
    WidgetTester tester,
  ) async {
    MagicPlatform.debugTvOSOverride = true;
    addTearDown(() => MagicPlatform.debugTvOSOverride = null);
    final CameraSession session = CameraSession();
    await session.start();

    expect(Camera.isSupported, isFalse);
    expect(
      session.state.value.phase,
      const CameraUnavailable(CameraUnavailability.unsupportedPlatform),
    );
    expect(native.calls, isEmpty);

    await session.dispose();
  });
}
