/// The CLI surface of `magic_camera`, kept apart from the runtime barrel.
///
/// The dowel dispatcher is a pure Dart process with no engine behind it, so
/// nothing reachable from here may import the UI toolkit or this package's
/// runtime barrel: only `dart:` libraries, the dowel barrel and
/// `package:crypto`. The rule is asserted in
/// `test/cli/camera_dowel_provider_test.dart`.
library;

export 'src/cli/camera_dowel_provider.dart';
