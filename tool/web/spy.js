// Runs in the page before the app. It counts what the browser hands out, and
// makes it slow or forgetful where a test asks for that.

window.spy = {
  tracks: [],
  videos: [],
  workers: [],
  bitmaps: [],
  screens: [],
  codeTimes: [],
  frameTimes: [],
  answerAfter: 0,
};

{
  const devices = MediaDevices.prototype;
  const { getUserMedia } = devices;
  devices.getUserMedia = async function (constraints) {
    const stream = await getUserMedia.call(this, constraints);
    spy.tracks.push(...stream.getTracks());
    await new Promise((done) => setTimeout(done, spy.answerAfter));
    return stream;
  };

  const { request } = WakeLock.prototype;
  WakeLock.prototype.request = async function (type) {
    const screen = await request.call(this, type);
    spy.screens.push(screen);
    return screen;
  };

  const { play } = HTMLMediaElement.prototype;
  HTMLMediaElement.prototype.play = function () {
    spy.videos.push(this);
    return play.call(this);
  };

  const { createImageBitmap } = window;
  window.createImageBitmap = async (...given) => {
    const bitmap = await createImageBitmap(...given);
    spy.bitmaps.push(bitmap);
    return bitmap;
  };

  const { Worker } = window;
  window.Worker = class extends Worker {
    constructor(...given) {
      super(...given);
      this.isRunning = true;
      this.sent = new Map();
      this.addEventListener('message', ({ data }) => {
        const start = this.sent.get(data.call);
        if (start) spy.frameTimes.push(performance.now() - start);
      });
      spy.workers.push(this);
    }

    postMessage(message, transfer) {
      if (message.frame) this.sent.set(message.call, performance.now());
      super.postMessage(message, transfer);
    }

    terminate() {
      this.isRunning = false;
      super.terminate();
    }
  };

  const query = new URLSearchParams(location.search);
  if (query.has('noBarcodeDetector')) {
    delete window.BarcodeDetector;
  } else if (query.has('brokenBarcodeDetector')) {
    BarcodeDetector.prototype.detect = () =>
      Promise.reject(new DOMException('for the test', 'NotSupportedError'));
  } else if (query.has('silentBarcodeDetector')) {
    const { detect } = BarcodeDetector.prototype;
    BarcodeDetector.prototype.detect = async function (image) {
      const codes = await detect.call(this, image);
      return codes.map(({ format, cornerPoints }) => ({ format, cornerPoints, rawValue: '' }));
    };
  } else if (window.BarcodeDetector) {
    const { detect } = BarcodeDetector.prototype;
    BarcodeDetector.prototype.detect = async function (image) {
      const start = performance.now();
      const codes = await detect.call(this, image);
      spy.codeTimes.push(performance.now() - start);
      return codes;
    };
  }
}

/// What still runs or was not given back.
spy.leftovers = () => ({
  tracks: spy.tracks.filter((track) => track.readyState !== 'ended').length,
  workers: spy.workers.filter((worker) => worker.isRunning).length,
  bitmaps: spy.bitmaps.filter((bitmap) => bitmap.width > 0).length,
  screens: spy.screens.filter((screen) => !screen.released).length,
});

/// Size and colours of a picture. `points` are x and y in turn, from 0 to 1.
spy.look = async (base64, points = []) => {
  const bytes = Uint8Array.from(atob(base64), (char) => char.charCodeAt(0));
  const bitmap = await createImageBitmap(new Blob([bytes]));
  const { width, height } = bitmap;
  const context = new OffscreenCanvas(width, height).getContext('2d');
  context.drawImage(bitmap, 0, 0);
  bitmap.close();
  const colours = [];
  for (let i = 0; i < points.length; i += 2) {
    const [red, green, blue] = context.getImageData(
      Math.floor(points[i] * width), Math.floor(points[i + 1] * height), 1, 1,
    ).data;
    colours.push(
      red > 180 && green > 180 && blue > 180 ? 'white'
      : red > 150 && green < 90 && blue < 90 ? 'red'
      : red < 80 && green < 80 && blue < 80 ? 'black'
      : `${red},${green},${blue}`,
    );
  }

  return { width, height, colours };
};
