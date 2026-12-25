import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dowel/dowel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/cli/web_vision_command.dart';

/// The command in an app of its own, downloading from this machine.
class _Command extends WebVisionCommand {
  _Command(this._root, List<PinnedFile> files) : super(files: files);

  final String _root;

  @override
  String getProjectRoot() => _root;
}

void main() {
  late Directory app;
  late HttpServer server;
  late int port;
  late Map<String, String> served;
  late List<String> requested;
  late BufferedOutput output;

  setUp(() async {
    app = Directory.systemTemp.createTempSync('magic_camera_web_vision_');
    Directory('${app.path}/web').createSync();
    served = <String, String>{'/engine': 'the engine', '/model': 'the model'};
    requested = <String>[];
    output = BufferedOutput();

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((HttpRequest request) {
      final String path = request.uri.path;
      requested.add(path);
      final String? body = served[path];
      request.response.statusCode = body == null
          ? HttpStatus.notFound
          : HttpStatus.ok;
      request.response.write(body ?? 'no such file');
      request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    app.deleteSync(recursive: true);
  });

  PinnedFile pinned(String name, String path, String content) => PinnedFile(
    name,
    url: 'http://127.0.0.1:$port$path',
    sha256: sha256.convert(utf8.encode(content)).toString(),
  );

  Future<int> run() => _Command(app.path, <PinnedFile>[
    pinned('engine.js', '/engine', 'the engine'),
    pinned('model.tflite', '/model', 'the model'),
  ]).handle(DowelContext.bare(MapInput(const <String, dynamic>{}), output));

  Directory target() => Directory('${app.path}/web/magic_camera');

  String read(String name) => File('${target().path}/$name').readAsStringSync();

  test('writes every file under its own name', () async {
    expect(await run(), 0);

    expect(read('engine.js'), 'the engine');
    expect(read('model.tflite'), 'the model');
    expect(target().listSync(), hasLength(2));
  });

  test('writes nothing at all when one hash is wrong', () async {
    served['/model'] = 'something else';

    expect(await run(), isNot(0));

    expect(target().existsSync(), isFalse);
    expect(output.content, contains('model.tflite'));
  });

  test('keeps the files it finds when a new one is wrong', () async {
    await run();
    File('${target().path}/engine.js').writeAsStringSync('an older engine');
    File('${target().path}/model.tflite').writeAsStringSync('an older model');
    served['/model'] = 'something else';

    expect(await run(), isNot(0));

    expect(read('engine.js'), 'an older engine');
    expect(read('model.tflite'), 'an older model');
  });

  test('names the file that the server does not have', () async {
    served.remove('/engine');

    expect(await run(), isNot(0));

    expect(output.content, allOf(contains('engine.js'), contains('404')));
    expect(target().existsSync(), isFalse);
  });

  test('names the file when there is no connection', () async {
    await server.close(force: true);

    expect(await run(), isNot(0));

    expect(output.content, contains('engine.js'));
  });

  test('downloads nothing when every file is there already', () async {
    await run();
    requested.clear();

    expect(await run(), 0);

    expect(requested, isEmpty);
  });

  test('downloads only the file that was changed', () async {
    await run();
    requested.clear();
    File('${target().path}/model.tflite').writeAsStringSync('cut off');

    expect(await run(), 0);

    expect(requested, <String>['/model']);
    expect(read('model.tflite'), 'the model');
  });

  test('writes nothing into an app without a web folder', () async {
    Directory('${app.path}/web').deleteSync();

    expect(await run(), isNot(0));

    expect(requested, isEmpty);
    expect(Directory('${app.path}/web').existsSync(), isFalse);
  });

  test('pins every file to HTTPS and to a whole hash', () {
    for (final PinnedFile file in WebVisionCommand.pinned) {
      expect(Uri.parse(file.url).scheme, 'https', reason: file.name);
      expect(file.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(file.name, matches(RegExp(r'^[a-z0-9_]+\.[a-z]+$')));
    }
  });
}
