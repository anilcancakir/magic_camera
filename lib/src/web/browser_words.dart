import 'dart:math';
import 'dart:ui';

import '../camera_device.dart';
import '../detectors/camera_result.dart';

/// The names a reader has for the formats. Two of them may mean the same one.
extension type const FormatNames(Map<String, CodeFormat> _formats) {
  CodeFormat? operator [](String name) => _formats[name];

  String nameOf(CodeFormat format) => _formats.entries
      .firstWhere((MapEntry<String, CodeFormat> entry) => entry.value == format)
      .key;
}

/// The names of the browser's own `BarcodeDetector`.
const FormatNames browserFormats = FormatNames(<String, CodeFormat>{
  'qr_code': CodeFormat.qr,
  'ean_13': CodeFormat.ean13,
  'ean_8': CodeFormat.ean8,
  'upc_a': CodeFormat.upcA,
  'upc_e': CodeFormat.upcE,
  'code_128': CodeFormat.code128,
  'code_39': CodeFormat.code39,
  'code_93': CodeFormat.code93,
  'itf': CodeFormat.itf,
  'codabar': CodeFormat.codabar,
  'data_matrix': CodeFormat.dataMatrix,
  'pdf417': CodeFormat.pdf417,
  'aztec': CodeFormat.aztec,
});

const FormatNames zxingFormats = FormatNames(<String, CodeFormat>{
  'QRCode': CodeFormat.qr,
  'MicroQRCode': CodeFormat.qr,
  'EAN13': CodeFormat.ean13,
  'EAN8': CodeFormat.ean8,
  'UPCA': CodeFormat.upcA,
  'UPCE': CodeFormat.upcE,
  'Code128': CodeFormat.code128,
  'Code39': CodeFormat.code39,
  'Code93': CodeFormat.code93,
  'ITF': CodeFormat.itf,
  'Codabar': CodeFormat.codabar,
  'DataMatrix': CodeFormat.dataMatrix,
  'PDF417': CodeFormat.pdf417,
  'Aztec': CodeFormat.aztec,
});

/// A reader may take a UPC-A code for the EAN-13 it also is.
Set<CodeFormat> searchedFor(Set<CodeFormat> asked) => <CodeFormat>{
  ...asked,
  if (asked.contains(CodeFormat.upcA)) CodeFormat.ean13,
};

Rect boundsOf(List<Offset> corners) {
  final Iterable<double> xs = corners.map((Offset corner) => corner.dx);
  final Iterable<double> ys = corners.map((Offset corner) => corner.dy);

  return Rect.fromLTRB(
    xs.reduce(min),
    ys.reduce(min),
    xs.reduce(max),
    ys.reduce(max),
  );
}

/// The whole pixels of [picture] that [crop], from 0 to 1, covers.
Rect cropOf(Size picture, Rect? crop) {
  if (crop == null) return Offset.zero & picture;

  final double left = _within(crop.left * picture.width, picture.width - 1);
  final double top = _within(crop.top * picture.height, picture.height - 1);
  final double right = _within(crop.right * picture.width, picture.width);
  final double bottom = _within(crop.bottom * picture.height, picture.height);

  return Rect.fromLTRB(left, top, max(left + 1, right), max(top + 1, bottom));
}

double _within(double pixels, double limit) =>
    pixels.roundToDouble().clamp(0, limit);

/// [size] made smaller, never larger, until its longest side is [maxSide].
Size fittedTo(Size size, int? maxSide) {
  if (maxSide == null || size.longestSide <= maxSide) return size;

  final double scale = maxSide / size.longestSide;

  return Size(
    max(1, (size.width * scale).roundToDouble()),
    max(1, (size.height * scale).roundToDouble()),
  );
}

/// Where a camera looks, from the browser's `facingMode` or else from its
/// name. A browser on a computer says nothing about its cameras, and one that
/// is built in looks at the person.
CameraLens lensOf(String? facingMode, String label) {
  if (facingMode == 'user') return CameraLens.front;
  if (facingMode == 'environment') return CameraLens.back;

  final String name = label.toLowerCase();
  if (_frontNames.any(name.contains)) return CameraLens.front;
  if (_backNames.any(name.contains)) return CameraLens.back;

  return CameraLens.external;
}

const List<String> _frontNames = <String>[
  'front',
  'facetime',
  'built-in',
  'integrated',
];
const List<String> _backNames = <String>['back', 'rear'];
