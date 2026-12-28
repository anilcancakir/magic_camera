// Runs the package's id and view rules over the links of a movie and the
// detections of its frames. README.md has the command.

// The rules need no Flutter, so this runs with `dart` alone.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/region_layout.dart';
import 'package:magic_camera/src/tracking/track_box.dart';
import 'package:magic_camera/src/tracking/tracker.dart';
import 'package:magic_camera/src/tracking/views.dart';

void main(List<String> arguments) {
  if (arguments.length < 3 || arguments.length > 4) {
    stderr.writeln(
      'usage: dart tool/replay/replay.dart <detections.json> <links.json> '
      '<ids.json> [plan.json]',
    );
    exit(64);
  }
  final Map<String, dynamic> detections = _read(arguments[0]);
  final List<dynamic> times = detections['at'] as List<dynamic>;
  final List<dynamic> boxes = detections['det'] as List<dynamic>;
  final List<dynamic> linked = _read(arguments[1])['frames'] as List<dynamic>;

  int lastId = 0;
  final Tracker tracker = Tracker(nextId: () => ++lastId);
  final List<Map<int, int>> found = <Map<int, int>>[];
  final List<Join> joins = <Join>[];
  final _Views? views = arguments.length == 4 ? _Views() : null;
  for (int i = 0; i < times.length; i++) {
    final LinkedFrame frame = _frame(linked[i], times[i] as num, boxes[i]);
    tracker.hear(frame);
    tracker.work(1 << 30);
    final List<Join> now = tracker.takeJoins();
    joins.addAll(now);
    views?.see(linked[i] as Map<String, dynamic>, frame, tracker.tracks, now);
    found.add(<int, int>{
      for (final Track track in tracker.tracks)
        if (track.found != null) track.found!: track.id,
    });
  }
  tracker.joinAll();
  final List<Join> last = tracker.takeJoins();
  joins.addAll(last);
  views?.join(last);

  final Set<int> confirmed = <int>{
    for (final Track track in tracker.tracks)
      if (track.isConfirmed) track.id,
  };
  final List<List<Map<String, Object>>> frames = <List<Map<String, Object>>>[];
  for (int i = 0; i < times.length; i++) {
    // Two boxes of one frame never share an id: of two that were joined only
    // the surer one keeps it.
    final Map<int, int> boxOf = <int, int>{};
    final List<dynamic> here = boxes[i] as List<dynamic>;
    double score(int d) => ((here[d] as List<dynamic>)[4] as num).toDouble();
    for (final MapEntry<int, int> one in found[i].entries) {
      final int id = tracker.idOf(one.value);
      final int? other = boxOf[id];
      if (other == null || score(one.key) > score(other)) boxOf[id] = one.key;
    }
    frames.add(<Map<String, Object>>[
      for (final MapEntry<int, int> one in boxOf.entries)
        <String, Object>{
          'box': (here[one.value] as List<dynamic>).sublist(0, 4),
          'id': one.key,
          'confirmed': confirmed.contains(one.key),
        },
    ]);
  }

  File(arguments[2]).writeAsStringSync(
    jsonEncode(<String, Object>{
      'frames': frames,
      'joins': <List<int>>[
        for (final Join join in joins) <int>[join.kept, join.gone],
      ],
    }),
  );
  if (views != null) {
    File(arguments[3]).writeAsStringSync(jsonEncode(views.plan(confirmed)));
  }
  print('${confirmed.length} confirmed ids over ${times.length} frames');
}

/// What an app would ask of the views at the end: a region of every confirmed
/// thing, and the parts that its text is read of.
class _Views {
  final ViewBook _book = ViewBook();

  /// The second of the movie that each picture comes from.
  final Map<int, double> _at = <int, double>{};

  void see(
    Map<String, dynamic> linked,
    LinkedFrame frame,
    Iterable<Track> tracks,
    List<Join> joins,
  ) {
    join(joins);
    final List<dynamic> sharpness = linked['sharpness'] as List<dynamic>;
    final ViewOrders orders = _book.see(
      seen: <int, Sighting>{
        for (final Track track in tracks)
          if (track.isConfirmed && track.found != null)
            track.id: Sighting(
              frame.detections[track.found!].box,
              (sharpness[track.found!] as num).toDouble(),
            ),
      },
      frameSize: (
        width: (linked['fullWidth'] as num).toDouble(),
        height: (linked['fullHeight'] as num).toDouble(),
      ),
      at: frame.at,
    );
    for (final CutOrder cut in orders.crops) {
      _at[cut.as] = _at[cut.from]!;
    }
    if (orders.keep case final int picture) {
      _at[picture] = frame.at.inMicroseconds / 1e6;
    }
  }

  void join(List<Join> joins) {
    for (final Join one in joins) {
      _book.join(one.kept, one.gone);
    }
  }

  Map<String, Object> plan(Set<int> ids) {
    final List<Map<String, Object>> regions = <Map<String, Object>>[];
    int number = 1;
    for (final Region region in _book.plan(ids, margin: .25)) {
      final RegionLayout layout = RegionLayout(
        area: region.area,
        frameSize: region.picture.frameSize,
        boxes: <TrackBox>[
          for (final int id in region.ids) region.picture.on[id]!.box,
        ],
        edge: 1024,
        firstNumber: number,
      );
      regions.add(<String, Object>{
        'at': _at[region.picture.id]!,
        'area': _area(region.area),
        'width': layout.partWidth,
        'height': layout.partHeight,
        'pad': layout.pad,
        'quality': 55,
        'line': layout.line,
        'outlines': <int>[
          for (final (:left, :top, :right, :bottom)
              in layout.outlines) ...<int>[left, top, right, bottom],
        ],
        'plates': <int>[
          for (final (:x, :y, :dot, :number) in layout.plates) ...<int>[
            x,
            y,
            dot,
            number,
          ],
        ],
        'marks': <Map<String, int>>[
          for (final (int at, int id) in region.ids.indexed)
            <String, int>{'number': number + at, 'id': id},
        ],
      });
      number += region.ids.length;
    }

    return <String, Object>{
      'regions': regions,
      'text': <Map<String, Object>>[
        for (final int id in ids)
          <String, Object>{
            'id': id,
            'views': <Map<String, Object>>[
              for (final (KeptPicture picture, Sighting seen) in _book.viewsOf(
                id,
              ))
                <String, Object>{
                  'at': _at[picture.id]!,
                  'area': _area(seen.box.grown(.08).within(picture.area)),
                },
            ],
          },
      ],
    };
  }

  static List<double> _area(TrackBox box) => <double>[
    box.left,
    box.top,
    box.width,
    box.height,
  ];
}

Map<String, dynamic> _read(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

LinkedFrame _frame(dynamic linked, num at, dynamic boxes) {
  final Map<String, dynamic> frame = linked as Map<String, dynamic>;

  return LinkedFrame(
    frame: frame['frame'] as int,
    isKey: frame['key'] as bool,
    size: (
      width: (frame['width'] as num).toDouble(),
      height: (frame['height'] as num).toDouble(),
    ),
    at: Duration(microseconds: (at * 1e6).round()),
    detections: <Detection>[
      for (final dynamic box in boxes as List<dynamic>) _detection(box),
    ],
    links: <int, PointLink>{
      for (final dynamic link in frame['links'] as List<dynamic>)
        (link as Map<String, dynamic>)['frame'] as int: PointLink(
          Float32List.fromList(<double>[
            for (final dynamic number in link['points'] as List<dynamic>)
              (number as num).toDouble(),
          ]),
        ),
    },
  );
}

Detection _detection(dynamic box) {
  final List<num> numbers = (box as List<dynamic>).cast<num>();

  return Detection(
    TrackBox(
      numbers[0].toDouble(),
      numbers[1].toDouble(),
      numbers[2].toDouble(),
      numbers[3].toDouble(),
    ),
    numbers[4].toDouble(),
    numbers[5].toInt(),
  );
}
