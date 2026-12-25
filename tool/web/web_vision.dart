// Runs `camera:web-vision` in the app it lies in, without the dispatcher that
// `dart run magic:dowel` goes through.

import 'dart:io';

import 'package:dowel/dowel.dart';
import 'package:magic_camera/cli.dart';

Future<void> main() async {
  final DowelCommand command = MagicCameraDowelProvider().commands().single;

  final BufferedOutput output = BufferedOutput();
  exitCode = await command.handle(
    DowelContext.bare(MapInput(const <String, dynamic>{}), output),
  );
  stdout.write(output.content);
}
