# zxing-wasm 3.1.9, reader only

Unchanged files of the npm package [`zxing-wasm`](https://www.npmjs.com/package/zxing-wasm/v/3.1.9). The JavaScript is under the MIT licence in `LICENSE`. The WebAssembly is compiled from [`zxing-cpp`](https://github.com/zxing-cpp/zxing-cpp) at `16f1d281` and the bindings of `zxing-wasm`, both under the Apache License 2.0 in `LICENSE-APACHE`.

| File here | File in the package | SHA-256 |
|:----------|:--------------------|:--------|
| `zxing_reader.js` | `dist/iife/reader/index.js` | `456a27a109cfc6019695f19de634e8aac9e92b0b984757036de467a3c4f31057` |
| `zxing_reader.wasm` | `dist/reader/zxing_reader.wasm` | `98354cd653ca45dd875673c34ab4b0e995672f3eda758d6ab79a1ed8b77811f1` |

To change the version: take both files from one npm tarball, check that against its `dist.integrity`, then change this table and `test/web/browser_words_test.dart`.
