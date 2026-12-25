import 'package:dowel/dowel.dart';

import 'web_vision_command.dart';

/// The dowel provider for Magic Camera.
///
/// Dowel `plugin:install` resolves a plugin through
/// `package:magic_camera/cli.dart` and registers the class named
/// `<PascalCase package>DowelProvider` from it.
class MagicCameraDowelProvider extends DowelServiceProvider {
  @override
  String get providerName => 'magic_camera';

  @override
  List<DowelCommand> commands() => <DowelCommand>[WebVisionCommand()];
}
