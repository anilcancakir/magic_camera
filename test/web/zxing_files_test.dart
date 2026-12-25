import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const Map<String, String> hashes = <String, String>{
    'zxing_reader.js':
        '456a27a109cfc6019695f19de634e8aac9e92b0b984757036de467a3c4f31057',
    'zxing_reader.wasm':
        '98354cd653ca45dd875673c34ab4b0e995672f3eda758d6ab79a1ed8b77811f1',
  };

  for (final MapEntry<String, String>(key: name, value: hash)
      in hashes.entries) {
    test('$name is the file that was published on npm', () {
      final File file = File('assets/web/zxing/$name');

      expect(sha256.convert(file.readAsBytesSync()).toString(), hash);
    });
  }
}
