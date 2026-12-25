// Classifies pictures with MediaPipe Tasks Vision, off the page's own thread.
// A module worker, since the engine is a module.
//
// `{call, open: {engine, loader, wasm, model, floor}}` with four URLs and the
// confidence below which a label is left out, then `{call, frame}` with an
// ImageBitmap that this side closes. Every call is answered with `{call, ...}`,
// and with `error` in it when it failed. An opening that fails also says in
// `missing` which one it was, `engine` or `model`, or neither.

let classifier;

onmessage = async ({ data }) => {
  const { call, open, frame } = data;
  try {
    if (open) {
      await prepare(open);
      postMessage({ call });
    } else {
      const { categories } = classifier.classify(frame).classifications[0];
      postMessage({
        call,
        labels: categories.map(({ index, score, categoryName }) => ({
          index,
          name: categoryName,
          confidence: score,
        })),
      });
    }
  } catch (error) {
    postMessage({ call, error: String(error), missing: error.missing });
  } finally {
    frame?.close();
  }
};

async function prepare({ engine, loader, wasm, model, floor }) {
  // The small one first: without it nothing large is fetched for nothing.
  const bundle = await import(engine).catch((error) => {
    throw missing('engine', error);
  });

  const bytes = await fetchModel(model);
  try {
    classifier = await bundle.ImageClassifier.createFromOptions(
      { wasmLoaderPath: loader, wasmBinaryPath: wasm },
      {
        baseOptions: { modelAssetBuffer: bytes, delegate: 'CPU' },
        scoreThreshold: floor,
        maxResults: -1,
      },
    );
  } catch (error) {
    // The engine names a file of its own that is not there and a model it
    // cannot use in the same way.
    throw (await isThere(loader, wasm)) ? error : missing('engine', error);
  }
}

// Many a host answers a path it does not have with the start page and 200, so
// only the content tells.
async function fetchModel(url) {
  let bytes;
  try {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`${url} answered ${response.status}`);
    bytes = new Uint8Array(await response.arrayBuffer());
  } catch (error) {
    throw missing('model', error);
  }
  if (String.fromCharCode(...bytes.slice(4, 8)) !== 'TFL3') {
    throw missing('model', `${url} is no TensorFlow Lite model`);
  }

  return bytes;
}

async function isThere(loader, wasm) {
  try {
    const [script, binary] = await Promise.all([fetch(loader), fetch(wasm)]);
    const { value } = await binary.body.getReader().read();

    return (
      script.ok &&
      !script.headers.get('content-type')?.includes('html') &&
      binary.ok &&
      String.fromCharCode(...value.slice(0, 4)) === '\0asm'
    );
  } catch {
    return false;
  }
}

function missing(what, cause) {
  return Object.assign(new Error(String(cause)), { missing: what });
}
