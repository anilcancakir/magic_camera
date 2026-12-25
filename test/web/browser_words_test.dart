import 'dart:io';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';
import 'package:magic_camera/src/web/browser_words.dart';

void main() {
  group('the part of a picture to keep', () {
    const Size picture = Size(1280, 720);

    test('is all of it without a crop', () {
      expect(cropOf(picture, null), Offset.zero & picture);
    });

    test('is in whole pixels', () {
      expect(
        cropOf(picture, const Rect.fromLTWH(0.1, 0.25, 0.333, 0.5)),
        const Rect.fromLTWH(128, 180, 426, 360),
      );
    });

    test('never leaves the picture', () {
      expect(
        cropOf(picture, const Rect.fromLTRB(0.5, -1, 2, 2)),
        const Rect.fromLTWH(640, 0, 640, 720),
      );
    });

    test('has at least one pixel', () {
      expect(
        cropOf(picture, const Rect.fromLTWH(1, 1, 0.0001, 0.0001)).size,
        const Size(1, 1),
      );
    });
  });

  group('the longest side', () {
    test('makes a picture smaller and keeps its shape', () {
      expect(fittedTo(const Size(1280, 720), 640), const Size(640, 360));
      expect(fittedTo(const Size(720, 1280), 640), const Size(360, 640));
    });

    test('never makes it larger', () {
      expect(fittedTo(const Size(320, 200), 640), const Size(320, 200));
      expect(fittedTo(const Size(320, 200), null), const Size(320, 200));
    });
  });

  group('where a camera looks', () {
    test('is what the browser says', () {
      expect(lensOf('user', 'Back Camera'), CameraLens.front);
      expect(lensOf('environment', ''), CameraLens.back);
    });

    test('is read from the name where the browser does not say', () {
      expect(lensOf(null, 'camera2 1, facing front'), CameraLens.front);
      expect(lensOf(null, 'Back Dual Wide Camera'), CameraLens.back);
      expect(
        lensOf(null, 'FaceTime HD Camera (Built-in) (05ac:8514)'),
        CameraLens.front,
      );
    });

    test('is open for a webcam', () {
      expect(lensOf(null, 'HD Pro Webcam C920'), CameraLens.external);
      expect(lensOf(null, ''), CameraLens.external);
    });
  });

  group('the camera that a computer should have opened', () {
    const CameraDevice front = CameraDevice(
      id: 'a',
      name: 'FaceTime HD Camera',
      lens: CameraLens.front,
    );
    const CameraDevice webcam = CameraDevice(
      id: 'b',
      name: 'HD Pro Webcam C920',
      lens: CameraLens.external,
    );
    String? better(CameraLens lens, String openId) => betterCamera(
      const <CameraDevice>[webcam, front],
      lens: lens,
      openId: openId,
    );

    test('is the one that looks to the asked side', () {
      expect(better(CameraLens.front, 'b'), 'a');
      expect(better(CameraLens.external, 'a'), 'b');
    });

    test('is the open one when it does, or when none does', () {
      expect(better(CameraLens.front, 'a'), isNull);
      expect(better(CameraLens.back, 'b'), isNull);
    });
  });

  group('code formats', () {
    test('have a name in the browser and one in zxing, and back', () {
      for (final CodeFormat format in CodeFormat.values) {
        expect(browserFormats[browserFormats.nameOf(format)], format);
        expect(zxingFormats[zxingFormats.nameOf(format)], format);
      }
    });

    test('look for EAN-13 too when UPC-A is asked for', () {
      expect(searchedFor(<CodeFormat>{CodeFormat.upcA}), <CodeFormat>{
        CodeFormat.upcA,
        CodeFormat.ean13,
      });
      expect(searchedFor(<CodeFormat>{CodeFormat.qr}), <CodeFormat>{
        CodeFormat.qr,
      });
    });

    test('have more names in zxing, one per variant', () {
      expect(zxingFormats['MicroQRCode'], CodeFormat.qr);
      expect(zxingFormats['ITF14'], CodeFormat.itf);
      expect(zxingFormats['AztecRune'], CodeFormat.aztec);
      expect(zxingFormats['MicroPDF417'], CodeFormat.pdf417);
    });

    test('Code 39 is asked for as it is written', () {
      expect(zxingFormats.nameOf(CodeFormat.code39), 'Code39Std');
      expect(zxingFormats['Code39'], CodeFormat.code39);
    });
  });

  test('the bounds of a code hold all of its corners', () {
    expect(
      boundsOf(const <Offset>[
        Offset(0.2, 0.1),
        Offset(0.5, 0.2),
        Offset(0.4, 0.6),
        Offset(0.1, 0.5),
      ]),
      const Rect.fromLTRB(0.1, 0.1, 0.5, 0.6),
    );
  });

  // They are somebody else's: a change that is not a new version is a mistake.
  test('the zxing files are the ones of the version named beside them', () {
    const Map<String, String> files = <String, String>{
      'zxing_reader.js':
          '456a27a109cfc6019695f19de634e8aac9e92b0b984757036de467a3c4f31057',
      'zxing_reader.wasm':
          '98354cd653ca45dd875673c34ab4b0e995672f3eda758d6ab79a1ed8b77811f1',
    };
    final String named = File('assets/web/zxing/README.md').readAsStringSync();

    files.forEach((String name, String hash) {
      final List<int> bytes = File('assets/web/zxing/$name').readAsBytesSync();
      expect(sha256.convert(bytes).toString(), hash, reason: name);
      expect(named, contains(hash));
    });
  });
}
