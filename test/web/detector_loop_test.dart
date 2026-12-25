import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/web/detector_loop.dart';

void main() {
  const Duration every = Duration(milliseconds: 100);

  late int looks;
  late int breaks;
  late Future<void> Function() look;
  late DetectorLoop loop;

  setUp(() {
    looks = 0;
    breaks = 0;
    look = () async {};
    loop = DetectorLoop(
      every: every,
      look: () {
        looks++;
        return look();
      },
      onBroken: (Object _) => breaks++,
    );
  });

  testWidgets('looks no more often than it was asked to', (
    WidgetTester tester,
  ) async {
    loop.start();
    await tester.pump(const Duration(milliseconds: 99));
    expect(looks, 1);

    await tester.pump(const Duration(milliseconds: 1));
    expect(looks, 2);

    loop.stop();
  });

  testWidgets('drops the frames that come while it looks at one', (
    WidgetTester tester,
  ) async {
    final Completer<void> slow = Completer<void>();
    look = () => slow.future;

    loop.start();
    await tester.pump(every * 5);
    expect(looks, 1);

    look = () async {};
    slow.complete();
    await tester.pump();
    expect(looks, 2, reason: 'one frame, and not the five that were missed');

    loop.stop();
  });

  testWidgets('looks no more after it was stopped', (
    WidgetTester tester,
  ) async {
    final Completer<void> slow = Completer<void>();
    look = () => slow.future;

    loop.start();
    loop.stop();
    slow.complete();
    await tester.pump(every * 5);

    expect(looks, 1);
  });

  testWidgets('goes on after a frame that failed', (WidgetTester tester) async {
    look = () async {
      if (looks.isOdd) throw StateError('no picture');
    };

    loop.start();
    for (int i = 0; i < 20; i++) {
      await tester.pump(every);
    }

    expect(looks, 21);
    expect(breaks, 0);

    loop.stop();
  });

  testWidgets('says that it is broken when every frame fails', (
    WidgetTester tester,
  ) async {
    look = () async => throw StateError('no picture');

    loop.start();
    for (int i = 0; i < 20; i++) {
      await tester.pump(every);
    }

    expect(looks, DetectorLoop.patience);
    expect(breaks, 1);
  });

  testWidgets('a frame that fails after the stop breaks nothing', (
    WidgetTester tester,
  ) async {
    look = () async {
      if (looks == DetectorLoop.patience) loop.stop();
      throw StateError('no picture');
    };

    loop.start();
    for (int i = 0; i < 20; i++) {
      await tester.pump(every);
    }

    expect(breaks, 0);
  });
}
