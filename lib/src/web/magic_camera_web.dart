import 'package:flutter_web_plugins/flutter_web_plugins.dart';

/// Named in `pubspec.yaml`, where pub.dev reads that the package runs on the
/// web.
abstract final class MagicCameraWeb {
  // Nothing to do: `default_camera_platform.dart` picks the browser's half.
  static void registerWith(Registrar registrar) {}
}
