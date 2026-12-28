// Runs the package's id rules over the links of a movie and the detections of
// its frames. README.md has the command.

// The rules need no Flutter, so this runs with `dart` alone.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/track_box.dart';
import 'package:magic_camera/src/tracking/tracker.dart';

void main(List<String> arguments) {
  if (arguments.length != 3) {
    stderr.writeln(
      'usage: dart tool/replay/replay.dart <detections.json> <links.json> '
      '<ids.json>',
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
  for (int i = 0; i < times.length; i++) {
    tracker.hear(_frame(linked[i], times[i] as num, boxes[i]));
    tracker.work(1 << 30);
    found.add(<int, int>{
      for (final Track track in tracker.tracks)
        if (track.found != null) track.found!: track.id,
    });
  }
  tracker.joinAll();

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
        for (final Join join in tracker.takeJoins())
          <int>[join.kept, join.gone],
      ],
    }),
  );
  print('${confirmed.length} confirmed ids over ${times.length} frames');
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
