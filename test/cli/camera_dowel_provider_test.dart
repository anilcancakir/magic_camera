import 'dart:io';

import 'package:dowel/dowel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/cli.dart';

/// Every `import`/`export` target declared by `lib/cli.dart` and the whole
/// `lib/src/cli/` tree, read off disk so a file added later is covered too.
Iterable<String> _cliTreeImportTargets() {
  final RegExp directive = RegExp(
    '''^\\s*(?:import|export)\\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  final List<File> files = <File>[
    File('lib/cli.dart'),
    ...Directory('lib/src/cli')
        .listSync(recursive: true)
        .whereType<File>()
        .where((File file) => file.path.endsWith('.dart')),
  ];

  return files.expand(
    (File file) => directive
        .allMatches(file.readAsStringSync())
        .map((RegExpMatch match) => match.group(1)!),
  );
}

void main() {
  test('the provider contributes camera:web-vision', () {
    expect(
      MagicCameraDowelProvider().commands().map(
        (DowelCommand command) => command.name,
      ),
      <String>['camera:web-vision'],
    );
  });

  // The dowel dispatcher is a pure Dart process: one import that reaches the UI
  // toolkit, directly or through the runtime barrel, breaks every command.
  test('the CLI tree imports only dart:, the dowel barrel and crypto', () {
    for (final String target in _cliTreeImportTargets()) {
      final bool allowed =
          target.startsWith('dart:') ||
          target == 'package:dowel/dowel.dart' ||
          target == 'package:crypto/crypto.dart' ||
          !target.contains(':');

      expect(allowed, isTrue, reason: target);
    }
  });

  test('install.yaml names the camera steps and writes neither', () {
    final InstallManifest manifest = ManifestParser.parseFile('install.yaml');

    expect(manifest.pluginName, 'magic_camera');
    expect(manifest.native.ios, isNull);
    expect(manifest.native.macos, isNull);
    expect(
      manifest.postInstall.message,
      allOf(
        contains('NSCameraUsageDescription'),
        contains('com.apple.security.device.camera'),
        contains('magic_camera.codes=true'),
        contains('magic_camera.labels=true'),
        contains('magic_camera.model=true'),
      ),
    );
  });
}
