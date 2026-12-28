import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import '../camera_failure.dart';
import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../tracking/point_link.dart';
import '../tracking/region_layout.dart';
import '../tracking/track_box.dart';
import '../tracking/views.dart';
import 'text_lines.dart';

/// The margin around a thing in its cut-out and in the text that is read of it.
const double _cutOutMargin = 0.08;

/// The pictures of the tracks of one session: which frames the native half
/// keeps of them, and what is asked of those.
class TrackViews {
  TrackViews(this._platform);

  final CameraPlatform Function() _platform;
  final ViewBook _book = ViewBook();

  /// The frame memory of each picture, which the native half holds it under.
  final Map<int, int> _memories = <int, int>{};

  /// The ids that turned out to be others, by the one they were.
  final Map<int, int> _joined = <int, int>{};

  /// The reading that waits or runs for each track.
  final Map<int, Future<List<CameraTextLine>>> _reading =
      <int, Future<List<CameraTextLine>>>{};

  /// One reading at a time: the one that ends last.
  Future<void> _turn = Future<void>.value();

  int idOf(int id) {
    int now = id;
    while (_joined[now] != null) {
      now = _joined[now]!;
    }

    return now;
  }

  /// The frame [frame] of the memory [follow] showed [seen]. The native half
  /// holds it until it is told what to do, which this does.
  void see({
    required int follow,
    required int frame,
    required Map<int, Sighting> seen,
    required FrameSize frameSize,
    required Duration at,
  }) {
    final ViewOrders orders = _book.see(
      seen: seen,
      frameSize: frameSize,
      at: at,
    );
    final int? keep = orders.keep;
    for (final CutOrder cut in orders.crops) {
      _memories[cut.as] = _memories[cut.from]!;
    }
    if (keep != null) _memories[keep] = follow;

    _send(
      follow,
      frame: frame,
      keep: keep,
      crops: orders.crops,
      drop: orders.drop,
    );
  }

  void join(int kept, int gone) {
    _joined[gone] = kept;
    _drop(_book.join(kept, gone));
  }

  void release(int id) => _drop(_book.release(idOf(id)));

  /// Drops the pictures of the memory [follow], which starts anew or goes.
  void forget(int follow) {
    final List<int> gone = <int>[
      for (final MapEntry<int, int> one in _memories.entries)
        if (one.value == follow) one.key,
    ];
    gone.forEach(_book.lose);
    _drop(gone);
  }

  void clear() {
    _drop(_book.clear());
    _joined.clear();
  }

  Future<CameraCutOut?> cutOut(
    int id, {
    required int edge,
    required int quality,
  }) async {
    final List<(KeptPicture, Sighting)> views = _book.viewsOf(idOf(id));
    if (views.isEmpty) return null;

    final (KeptPicture picture, Sighting seen) = views.first;
    final TrackBox area = seen.box.grown(_cutOutMargin).within(picture.area);
    final RegionLayout layout = RegionLayout(
      area: area,
      frameSize: picture.frameSize,
      boxes: const <TrackBox>[],
      edge: edge,
      isMarked: false,
    );
    final Uint8List? bytes = await _render(
      picture.id,
      area,
      layout,
      quality,
      idOf(id),
    );
    if (bytes == null) return null;

    return CameraCutOut(
      bytes: bytes,
      size: Size(layout.width.toDouble(), layout.height.toDouble()),
    );
  }

  Future<List<CameraRegion>> regions(
    Iterable<int> ids, {
    required int edge,
    required double margin,
    required int quality,
    required bool outlines,
  }) async {
    // Planned at once, so that frames that come meanwhile change nothing.
    final List<(Region, RegionLayout, int)> planned =
        <(Region, RegionLayout, int)>[];
    int number = 1;
    for (final Region region in _book.plan(ids.map(idOf), margin: margin)) {
      planned.add((
        region,
        RegionLayout(
          area: region.area,
          frameSize: region.picture.frameSize,
          boxes: <TrackBox>[
            for (final int id in region.ids) region.picture.on[id]!.box,
          ],
          edge: edge,
          firstNumber: number,
          isMarked: outlines,
        ),
        number,
      ));
      number += region.ids.length;
    }

    final List<Future<Uint8List?>> drawn = <Future<Uint8List?>>[
      for (final (Region region, RegionLayout layout, _) in planned)
        _render(
          region.picture.id,
          region.area,
          layout,
          quality,
          region.ids.first,
        ),
    ];
    final List<Uint8List?> pictures = await Future.wait(drawn);

    return <CameraRegion>[
      for (final (int i, (Region region, RegionLayout layout, int first))
          in planned.indexed)
        if (pictures[i] case final Uint8List bytes)
          CameraRegion(
            bytes: bytes,
            size: Size(layout.width.toDouble(), layout.height.toDouble()),
            marks: <CameraMark>[
              for (final (int at, int id) in region.ids.indexed)
                CameraMark(
                  number: first + at,
                  id: id,
                  bounds: _rect(layout.marks[at]),
                ),
            ],
          ),
    ];
  }

  /// A second request for a track that is read joins the first.
  Future<List<CameraTextLine>> readText(
    int id, {
    required List<String> words,
    required List<String> languages,
  }) {
    final int now = idOf(id);

    return _reading[now] ??= _readInTurn(now, words, languages);
  }

  Future<List<CameraTextLine>> _readInTurn(
    int id,
    List<String> words,
    List<String> languages,
  ) {
    final Future<List<CameraTextLine>> read = _turn.then(
      (_) => _read(id, words, languages),
    );
    // Its error goes to who asked; the next one runs either way. A block body,
    // as `remove` answers the reading itself, which would be waited for.
    void done() {
      _reading.remove(id);
    }

    _turn = read.then<void>((_) => done(), onError: (Object _) => done());

    return read;
  }

  Future<List<CameraTextLine>> _read(
    int id,
    List<String> words,
    List<String> languages,
  ) async {
    final List<CameraTextLine> lines = <CameraTextLine>[];
    for (final (KeptPicture picture, Sighting seen) in _book.viewsOf(
      idOf(id),
    )) {
      final List<CameraTextLine>? read = await _platform().readText(
        TextRequest(
          picture: picture.id,
          area: _rect(seen.box.grown(_cutOutMargin).within(picture.area)),
          words: words,
          languages: languages,
          track: id,
        ),
      );
      lines.addAll(read ?? const <CameraTextLine>[]);
    }

    return mergedLines(lines);
  }

  Future<Uint8List?> _render(
    int picture,
    TrackBox area,
    RegionLayout layout,
    int quality,
    int track,
  ) => _platform().render(
    RenderRequest(
      picture: picture,
      area: _rect(area),
      width: layout.partWidth,
      height: layout.partHeight,
      pad: layout.pad,
      quality: quality,
      line: layout.line,
      outlines: layout.outlines,
      plates: layout.plates,
      track: track,
    ),
  );

  void _drop(List<int> pictures) {
    final Map<int, List<int>> byMemory = <int, List<int>>{};
    for (final int picture in pictures) {
      if (_memories.remove(picture) case final int follow) {
        (byMemory[follow] ??= <int>[]).add(picture);
      }
    }
    for (final MapEntry<int, List<int>> one in byMemory.entries) {
      _send(one.key, drop: one.value);
    }
  }

  void _send(
    int follow, {
    int? frame,
    int? keep,
    List<CutOrder> crops = const <CutOrder>[],
    List<int> drop = const <int>[],
  }) {
    for (final int picture in drop) {
      _memories.remove(picture);
    }
    unawaited(
      _ask(
        KeepRequest(
          follow: follow,
          frame: frame,
          keep: keep,
          crops: <PictureCut>[
            for (final CutOrder cut in crops)
              (
                from: cut.from,
                as: cut.as,
                area: _rect(cut.area),
                maxSide: cut.maxSide,
              ),
          ],
          drop: drop,
        ),
      ),
    );
  }

  Future<void> _ask(KeepRequest request) async {
    final bool isKept;
    try {
      isKept = await _platform().keep(request);
    } on CameraException {
      // A camera that just closed keeps what it has; why it closed is
      // reported.
      return;
    }

    // The frame was gone before this reached the native half.
    if (request.keep case final int picture when !isKept) {
      _book.lose(picture);
      _memories.remove(picture);
    }
  }

  static Rect _rect(TrackBox box) =>
      Rect.fromLTRB(box.left, box.top, box.right, box.bottom);
}
