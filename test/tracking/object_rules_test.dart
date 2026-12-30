import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/tracking/object_rules.dart';
import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/track_box.dart';
import 'package:magic_camera/src/tracking/tracker.dart';

/// An upright picture of 9 by 16.
const FrameSize _picture = (width: 360, height: 640);

Detection _box(
  double left,
  double top,
  double width,
  double height, {
  double score = 0.5,
  int index = 0,
}) => Detection(TrackBox(left, top, left + width, top + height), score, index);

void main() {
  List<Detection> kept(ObjectRules rules, List<Detection> look) =>
      rules.kept(look, _picture);

  test('a never class is no thing', () {
    final Detection thing = _box(0.1, 0.1, 0.2, 0.2);
    final Detection other = _box(0.5, 0.5, 0.2, 0.2, index: 1);

    expect(
      kept(const ObjectRules(never: <int>{1}), <Detection>[thing, other]),
      <Detection>[thing],
    );
  });

  test('a wide class goes when wider than three times high, in pixels', () {
    // In pixels 216 by 64 and 180 by 64: 3.4 and 2.8 to one.
    final Detection wide = _box(0.1, 0.1, 0.6, 0.1, index: 2);
    final Detection squat = _box(0.1, 0.5, 0.5, 0.1, index: 2);
    final Detection unnamed = _box(0.1, 0.8, 0.6, 0.1);

    expect(
      kept(const ObjectRules(neverWide: <int>{2}), <Detection>[
        wide,
        squat,
        unnamed,
      ]),
      <Detection>[squat, unnamed],
    );
  });

  test('a small class goes under three hundredths of the picture', () {
    final Detection small = _box(0.1, 0.1, 0.1, 0.2, index: 3);
    final Detection larger = _box(0.5, 0.5, 0.2, 0.2, index: 3);
    final Detection unnamed = _box(0.8, 0.8, 0.1, 0.1);

    expect(
      kept(const ObjectRules(neverSmall: <int>{3}), <Detection>[
        small,
        larger,
        unnamed,
      ]),
      <Detection>[larger, unnamed],
    );
  });

  test('a large class goes over a tenth of the picture', () {
    final Detection large = _box(0.1, 0.1, 0.4, 0.3, index: 4);
    final Detection smaller = _box(0.6, 0.6, 0.3, 0.3, index: 4);

    expect(
      kept(const ObjectRules(neverLarge: <int>{4}), <Detection>[
        large,
        smaller,
      ]),
      <Detection>[smaller],
    );
  });

  test('anything over two fifths of the picture goes', () {
    final Detection view = _box(0, 0, 0.9, 0.5);
    final Detection near = _box(0, 0.6, 0.9, 0.4);

    expect(kept(const ObjectRules(), <Detection>[view, near]), <Detection>[
      near,
    ]);
  });

  group('a part of a thing', () {
    final Detection holder = _box(0.1, 0.1, 0.3, 0.3, score: 0.6);

    test('goes when it lies in it, is small beside it and less sure', () {
      final Detection part = _box(0.15, 0.15, 0.1, 0.1, score: 0.3);

      expect(kept(const ObjectRules(), <Detection>[holder, part]), <Detection>[
        holder,
      ]);
    });

    test('stays when it is as sure as the holder', () {
      final Detection part = _box(0.15, 0.15, 0.1, 0.1, score: 0.6);

      expect(
        kept(const ObjectRules(), <Detection>[holder, part]),
        hasLength(2),
      );
    });

    test('stays when it lies less than nine tenths in it', () {
      final Detection half = _box(0.35, 0.15, 0.1, 0.1, score: 0.3);

      expect(
        kept(const ObjectRules(), <Detection>[holder, half]),
        hasLength(2),
      );
    });

    test('stays when it is a quarter of the holder or more', () {
      final Detection big = _box(0.1, 0.1, 0.2, 0.2, score: 0.3);

      expect(kept(const ObjectRules(), <Detection>[holder, big]), hasLength(2));
    });

    test('stays when the holder is a large part of the picture', () {
      final Detection shelf = _box(0.1, 0.1, 0.6, 0.6, score: 0.6);
      final Detection thing = _box(0.15, 0.15, 0.1, 0.1, score: 0.3);

      expect(
        kept(const ObjectRules(largest: 1), <Detection>[shelf, thing]),
        hasLength(2),
      );
    });
  });

  group('the same thing twice', () {
    test('keeps the surer one, whatever the order', () {
      final Detection weak = _box(0.1, 0.1, 0.18, 0.2, score: 0.3);
      final Detection sure = _box(0.1, 0.1, 0.2, 0.2, score: 0.7);
      final Detection other = _box(0.7, 0.7, 0.2, 0.2, score: 0.2);

      expect(
        kept(const ObjectRules(), <Detection>[weak, sure, other]),
        <Detection>[sure, other],
      );
    });

    test('takes no box of half the size for the same', () {
      final Detection inner = _box(0.1, 0.1, 0.2, 0.09, score: 0.3);
      final Detection outer = _box(0.1, 0.1, 0.2, 0.2, score: 0.7);

      expect(
        kept(const ObjectRules(), <Detection>[outer, inner]),
        hasLength(2),
      );
    });

    test('takes no overlap under the limit', () {
      final Detection one = _box(0.1, 0.1, 0.2, 0.2);
      final Detection beside = _box(0.2, 0.1, 0.2, 0.2);

      expect(kept(const ObjectRules(), <Detection>[one, beside]), hasLength(2));
    });
  });

  group('the order of the rules', () {
    test('a box that is no thing takes no part with it', () {
      final Detection surface = _box(0.1, 0.1, 0.3, 0.3, score: 0.6, index: 1);
      final Detection thing = _box(0.15, 0.15, 0.1, 0.1, score: 0.3);

      expect(
        kept(const ObjectRules(never: <int>{1}), <Detection>[surface, thing]),
        <Detection>[thing],
      );
    });

    test('a part goes by a holder that goes itself for being twice there', () {
      final Detection twin = _box(0.1, 0.1, 0.25, 0.3, score: 0.7);
      final Detection holder = _box(0.1, 0.1, 0.29, 0.3, score: 0.6);
      final Detection part = _box(0.36, 0.2, 0.03, 0.1, score: 0.3);

      expect(
        kept(const ObjectRules(), <Detection>[twin, holder, part]),
        <Detection>[twin],
      );
    });
  });
}
