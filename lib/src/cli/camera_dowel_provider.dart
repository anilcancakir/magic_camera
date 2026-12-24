import 'package:dowel/dowel.dart';

/// The dowel provider for Magic Camera.
///
/// Contributes no commands. It exists because dowel `plugin:install` resolves
/// a plugin through `package:magic_camera/cli.dart` and registers the class
/// named `<PascalCase package>DowelProvider` from it.
class MagicCameraDowelProvider extends DowelServiceProvider {
  @override
  String get providerName => 'magic_camera';

  @override
  List<DowelCommand> commands() => <DowelCommand>[];
}
