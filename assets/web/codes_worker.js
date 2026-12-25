// Reads codes with zxing-wasm, off the page's own thread. A classic worker.
//
// `{call, open: {reader, wasm}}` with two URLs, then `{call, frame, formats}`
// with an ImageBitmap that this side closes. Every call is answered with
// `{call, ...}`, and with `error` in it when it failed.

onmessage = async ({ data }) => {
  const { call, open, frame, formats } = data;
  try {
    if (open) {
      importScripts(open.reader);
      await ZXingWASM.prepareZXingModule({
        overrides: { locateFile: () => open.wasm },
        fireImmediately: true,
      });
      postMessage({ call });
    } else {
      postMessage({ call, codes: await codesIn(frame, formats) });
    }
  } catch (error) {
    postMessage({ call, error: String(error) });
  } finally {
    frame?.close();
  }
};

let canvas;

async function codesIn(frame, formats) {
  const { width, height } = frame;
  canvas ??= new OffscreenCanvas(width, height);
  if (canvas.width !== width) canvas.width = width;
  if (canvas.height !== height) canvas.height = height;

  const context = canvas.getContext('2d', { willReadFrequently: true });
  context.drawImage(frame, 0, 0);
  const codes = await ZXingWASM.readBarcodes(
    context.getImageData(0, 0, width, height),
    // The content as it is, where the default writes GS1 separators out.
    { formats, textMode: 'Plain' },
  );

  return codes.map(({ format, text, extra, position }) => ({
    format,
    // The text of a UPC-E code is the EAN-13 it stands for.
    value: format === 'UPCE' ? JSON.parse(extra).UPCE : text,
    corners: [
      position.topLeft,
      position.topRight,
      position.bottomRight,
      position.bottomLeft,
    ].flatMap(({ x, y }) => [x / width, y / height]),
  }));
}
