import 'point_link.dart';
import 'track_box.dart';
import 'tracker.dart';

/// Rules over the boxes of one look that take wrong finds out before an
/// `ObjectDetector` that follows tracks them. Give them as
/// `ObjectDetector(rules: ...)`.
///
/// They judge a box by its class number, its size and the other boxes, so a
/// model whose classes are groups of names (never a thing, a thing only when
/// small, and so on) gets a short list of numbers. A share of the picture is the
/// area of the box over that of the whole picture.
///
/// They run in this order, each over what the one before left: [never] and
/// [neverWide], [neverSmall], [neverLarge], [largest], the parts of a thing
/// and then the same thing twice. Every class set is empty by default; the size
/// limits always apply.
class ObjectRules {
  const ObjectRules({
    this.never = const <int>{},
    this.neverWide = const <int>{},
    this.wideRatio = 3,
    this.neverSmall = const <int>{},
    this.smallUnder = 0.03,
    this.neverLarge = const <int>{},
    this.largeOver = 0.1,
    this.largest = 0.4,
    this.partInside = 0.9,
    this.partSize = 0.25,
    this.holderLargest = 0.15,
    this.twiceInside = 0.85,
    this.twiceSize = 0.5,
  });

  /// Classes that are never a thing, such as a surface of the room.
  final Set<int> never;

  /// Classes that are no thing when wide and low, such as a name that is right
  /// for a thing and also said of a board.
  final Set<int> neverWide;

  /// A box of a class in [neverWide] goes when its width in pixels is over this
  /// many times its height.
  final double wideRatio;

  /// Classes that are no thing when small, such as a fitting a model takes for a
  /// tool.
  final Set<int> neverSmall;

  /// The share of the picture under which a box of a class in [neverSmall]
  /// goes.
  final double smallUnder;

  /// Classes that are no thing when large, such as the name of a whole view.
  final Set<int> neverLarge;

  /// The share of the picture over which a box of a class in [neverLarge] goes.
  final double largeOver;

  /// The share of the picture over which every box goes, whatever its class. It
  /// takes a thing held close to the lens too.
  final double largest;

  /// A box is a part of another one, and goes, when at least this share of its
  /// area lies in the other, [partSize] and [holderLargest] hold, and it is
  /// less sure than the other.
  final double partInside;

  /// The part is under this share of the other box's area.
  final double partSize;

  /// The other box is at most this share of the picture, so that a shelf or a
  /// group takes nothing with it.
  final double holderLargest;

  /// Two boxes are the same thing, and the less sure goes, when over this share
  /// of the smaller one lies in the larger one and [twiceSize] holds. 1 or more
  /// keeps both.
  final double twiceInside;

  /// The smaller of the two is over this share of the larger one's area.
  final double twiceSize;
}

/// The rules at work. Not exported, because its types are the tracker's own.
extension ObjectRulesFilter on ObjectRules {
  /// What the rules leave of [look], in its order. [picture] is the size of the
  /// picture the boxes are in, in any unit that keeps its proportions.
  List<Detection> kept(List<Detection> look, FrameSize picture) {
    // 1. The rules over one box alone: its class and its size.
    final List<Detection> single = <Detection>[
      for (final Detection one in look)
        if (_mayBeThing(one, picture)) one,
    ];

    // 2. Parts, judged against every box that passed, the ones that go too.
    final List<Detection> whole = <Detection>[
      for (final Detection one in single)
        if (!single.any((Detection other) => _isPartOf(one, other))) one,
    ];

    // 3. The same thing twice, the surest first; a tie keeps the order.
    final List<int> surest = List<int>.generate(whole.length, (int i) => i)
      ..sort((int a, int b) {
        final int by = whole[b].score.compareTo(whole[a].score);

        return by != 0 ? by : a - b;
      });
    final List<bool> isKept = List<bool>.filled(whole.length, true);
    for (int i = 0; i < surest.length; i++) {
      if (!isKept[surest[i]]) continue;

      for (int j = i + 1; j < surest.length; j++) {
        if (_isSameThing(whole[surest[i]].box, whole[surest[j]].box)) {
          isKept[surest[j]] = false;
        }
      }
    }

    return <Detection>[
      for (int i = 0; i < whole.length; i++)
        if (isKept[i]) whole[i],
    ];
  }

  bool _mayBeThing(Detection one, FrameSize picture) {
    final TrackBox box = one.box;
    final double share = box.area;
    final bool isWide =
        box.width * picture.width > wideRatio * box.height * picture.height;

    return !never.contains(one.index) &&
        !(neverWide.contains(one.index) && isWide) &&
        !(neverSmall.contains(one.index) && share < smallUnder) &&
        !(neverLarge.contains(one.index) && share > largeOver) &&
        share <= largest;
  }

  bool _isPartOf(Detection one, Detection other) =>
      one.score < other.score &&
      other.box.area <= holderLargest &&
      one.box.area < partSize * other.box.area &&
      // Of the smaller box, which is this one.
      one.box.insideShare(other.box) >= partInside;

  bool _isSameThing(TrackBox one, TrackBox other) {
    final double a = one.area;
    final double b = other.area;
    final bool isAlike = (a < b ? a / b : b / a) > twiceSize;

    return isAlike && one.insideShare(other) > twiceInside;
  }
}
