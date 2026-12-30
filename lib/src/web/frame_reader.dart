import '../detectors/camera_result.dart';
import '../platform/camera_platform.dart';
import '../platform/native_event.dart';
import 'browser.dart';
import 'code_reader.dart';
import 'vision_reader.dart';

/// Looks for one thing in pictures. Everything it loads it loads in [open], and
/// gives back in [close].
abstract interface class FrameReader {
  /// Null for frames, in which nothing is looked for.
  static FrameReader? of(DetectorRequest request) => switch (request.kind) {
    DetectorKind.codes => CodeReader(request),
    DetectorKind.labels || DetectorKind.model => VisionReader(request),
    DetectorKind.frames ||
    DetectorKind.objects ||
    DetectorKind.signals ||
    DetectorKind.flow => null,
  };

  /// Throws a [ReaderFailure], and may be closed before it is done.
  Future<void> open();

  /// Any error is about this one picture, until it comes for every picture.
  Future<NativeReading> read(WebPicture picture);

  void close();

  /// What it is when [read] fails for every picture.
  DetectorIssue get issueWhenBroken;
}

/// Why a reader cannot look at anything.
class ReaderFailure implements Exception {
  const ReaderFailure(this.issue, this.message);

  final DetectorIssue issue;

  /// For a log.
  final String message;

  @override
  String toString() => '${issue.name}: $message';
}
