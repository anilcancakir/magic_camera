import 'package:flutter/widgets.dart';

/// The kinds of code that a `CodeDetector` can look for.
enum CodeFormat {
  qr,
  ean13,
  ean8,
  upcA,
  upcE,
  code128,
  code39,
  code93,
  itf,
  codabar,
  dataMatrix,
  pdf417,
  aztec,
}

/// A code in the picture.
///
/// Two are equal when format and value are: the place moves with every frame.
@immutable
class CameraCode {
  const CameraCode({
    required this.value,
    required this.format,
    this.bounds = const Rect.fromLTWH(0.25, 0.25, 0.5, 0.5),
    this.corners = const <Offset>[],
  });

  final String value;
  final CodeFormat format;

  /// Where it is in the upright, unmirrored picture, from 0 to 1. A
  /// `CameraViewport` turns it into a place in the view.
  final Rect bounds;

  /// The corners in the same measure, empty where the platform names none.
  final List<Offset> corners;

  @override
  bool operator ==(Object other) =>
      other is CameraCode && other.value == value && other.format == format;

  @override
  int get hashCode => Object.hash(value, format);

  @override
  String toString() => 'CameraCode(${format.name}, $value)';
}

/// What a classifier says about the whole picture.
@immutable
class CameraLabel {
  const CameraLabel(this.name, this.confidence, {this.index});

  final String name;

  /// From 0 to 1. The scales of two platforms do not compare.
  final double confidence;

  /// The position in the model's own list, null where it has none.
  final int? index;

  @override
  String toString() => 'CameraLabel($name, $confidence)';
}

/// Why a detector does not run. "Not supported" is never "nothing there".
enum DetectorIssue {
  /// There is no such detector on this platform.
  unsupportedPlatform,

  /// The app was built without the library it needs.
  missingLibrary,

  /// The model could not be loaded. It is tried again at the next start only.
  modelFailed,

  /// The device cannot analyse and record at once. It comes back by itself.
  pausedWhileRecording,
}
