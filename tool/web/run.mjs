// Checks the web half in a real Chrome, with files as the camera's picture.
//
//   node tool/web/run.mjs              builds the app and runs everything
//   node tool/web/run.mjs --no-build   runs on the build that is there
//   node tool/web/run.mjs --only codes the checks whose name has this in it
//
// Needs a Mac with Node 24, Chrome (or its path in CHROME), ffmpeg, ffprobe,
// qrencode and Flutter. It writes to /private/tmp/magic-camera-harness.

import { execFileSync } from 'node:child_process';
import {
  cpSync, existsSync, mkdirSync, readFileSync, writeFileSync,
} from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { Chrome, serve, sleep } from './chrome.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '../..');
const work = '/private/tmp/magic-camera-harness';
const app = join(work, 'app');
const built = join(app, 'build/web');
const fixtures = join(root, 'test/fixtures');
const text = 'magic-camera-harness';

// -----------------------------------------------------------------------------
// The app and the camera's pictures
// -----------------------------------------------------------------------------

const run = (command, given, cwd = work) =>
  execFileSync(command, given, { cwd, stdio: ['ignore', 'pipe', 'inherit'] }).toString();

function build() {
  if (!existsSync(app)) {
    run('flutter', ['create', '--empty', '--platforms=web', '--project-name=harness', app]);
    run('flutter', ['pub', 'add', `magic_camera:{"path":"${root}"}`, 'magic'], app);
  }
  cpSync(join(here, 'main.dart'), join(app, 'lib/main.dart'));
  cpSync(join(here, 'web_vision.dart'), join(app, 'bin/web_vision.dart'));
  // `?js` takes the JavaScript build, which is in the same folder.
  writeFileSync(
    join(app, 'web/flutter_bootstrap.js'),
    `{{flutter_js}}
{{flutter_build_config}}
_flutter.loader.load({
  config: location.search.includes('js') ? { renderer: 'canvaskit' } : {},
});
`,
  );
  console.log(run('dart', ['run', 'bin/web_vision.dart'], app).trim());

  const start = Date.now();
  run('nice', ['-n', '10', 'flutter', 'build', 'web', '--wasm', '--no-web-resources-cdn'], app);
  console.log(`built in ${Math.round((Date.now() - start) / 1000)} s`);
}

function film() {
  // Chrome shows nothing of a file with another sampling than this one.
  const ffmpeg = (...given) =>
    run('ffmpeg', ['-v', 'error', '-y', ...given.slice(0, -1), '-pix_fmt', 'yuvj420p', given.at(-1)]);
  run('qrencode', ['-s', '10', '-m', '4', '-o', 'qr.png', text]);
  // Three seconds again and again: a code top left in the first half of them,
  // a red square bottom right in all of them.
  const scene = (shown) =>
    `[0][1]overlay=80:80:enable='${shown}',drawbox=x=1180:y=620:w=100:h=100:c=red:t=fill`;
  const paper = ['-f', 'lavfi', '-i', 'color=c=white:s=1280x720:r=30:d=3', '-i', 'qr.png'];
  ffmpeg(...paper, '-filter_complex', scene('lt(t,1.5)'), '-q:v', '3', '-f', 'mjpeg', 'qr.mjpeg');
  ffmpeg(...paper, '-filter_complex', scene('1'), '-frames:v', '1', 'qr.jpg');
  for (const [name, photo] of [['food', 'foodbig_113589'], ['other', 'other_7386']]) {
    ffmpeg(
      '-loop', '1', '-i', join(fixtures, `${photo}.jpg`),
      '-vf', 'scale=1280:720:force_original_aspect_ratio=increase,crop=1280:720',
      '-frames:v', '30', '-q:v', '2', '-f', 'mjpeg', `${name}.mjpeg`,
    );
  }
}

// -----------------------------------------------------------------------------
// One page
// -----------------------------------------------------------------------------

const failures = [];
const measured = {};

class Page {
  constructor(name, chrome) {
    this.name = name;
    this.chrome = chrome;
  }

  ask(command, given = {}) {
    const words = `${JSON.stringify(command)}, ${JSON.stringify(JSON.stringify(given))}`;

    return this.chrome.run(`harness(${words}).then(JSON.parse)`);
  }

  js(expression) {
    return this.chrome.run(expression);
  }

  check(what, isSo, seen) {
    if (!isSo) failures.push(`${this.name}: ${what}`);
    const words = isSo ? '' : `  saw ${JSON.stringify(seen)}`;
    console.log(`  ${isSo ? 'ok  ' : 'FAIL'} ${what}${words}`);
  }

  equal(what, seen, wanted) {
    this.check(what, JSON.stringify(seen) === JSON.stringify(wanted), seen);
  }

  /// Waits for an event, and answers with the first of them.
  async event(type, ms = 15000) {
    const end = Date.now() + ms;
    while (Date.now() < end) {
      const found = (await this.ask('events')).find((event) => event.type === type);
      if (found) return found;
      await sleep(50);
    }

    return null;
  }

  async open(given) {
    await this.ask('make', given);

    return this.ask('start');
  }

  /// Nobody waits for the browser's answer about the screen.
  async keepsScreenOn(when) {
    const isKept = await this.chrome
      .until('spy.leftovers().screens === 1', 3000)
      .catch(() => false);
    this.check(`the screen is kept on ${when}`, isKept, await this.js('spy.leftovers()'));
  }

  /// As the browser does by itself when the page is hidden.
  loseScreen() {
    return this.js('Promise.all(spy.screens.map((screen) => screen.release()))');
  }

  look(bytes, points = []) {
    return this.js(`spy.look(${JSON.stringify(bytes)}, ${JSON.stringify(points)})`);
  }

  /// After the camera is off nothing may be left, however it went off.
  async nothingLeft(when) {
    const nothing = JSON.stringify({ tracks: 0, workers: 0, bitmaps: 0, screens: 0 });
    const end = Date.now() + 3000;
    let left;
    do {
      await sleep(150);
      left = await this.js('spy.leftovers()');
    } while (JSON.stringify(left) !== nothing && Date.now() < end);
    this.check(`nothing runs ${when}`, JSON.stringify(left) === nothing, left);
  }

  /// Waits until the browser has handed out more than [count] tracks.
  async handedOut(count) {
    await this.chrome.until(`spy.tracks.length > ${count}`);
  }

  requested(part) {
    return this.chrome.requests.filter((url) => url.includes(part));
  }
}

const vision = ['vision_', 'efficientnet', 'own.tflite'];
const zxing = ['codes_worker', 'zxing_reader'];

function askedForNone(page, parts) {
  const seen = parts.flatMap((part) => page.requested(part));
  page.check(`requests none of ${parts.join(', ')}`, seen.length === 0, seen);
}

// -----------------------------------------------------------------------------
// The checks
// -----------------------------------------------------------------------------

async function codes(page, { isBrowsers }) {
  const none = await page.open({ detect: {} });
  page.equal('the picture is live', [none.phase, none.size], ['live', [1280, 720]]);
  askedForNone(page, [...vision, ...zxing]);
  await page.ask('stop');

  // The browser on a Mac does not know every format, so the whole set would go
  // to zxing.
  const detect = { codes: isBrowsers ? ['qr', 'ean13'] : null };
  const state = await page.open({ detect });
  page.check('the camera has an id', state.cameraId !== '', state);
  await page.keepsScreenOn('from the start');
  await page.loseScreen();
  await page.js("document.dispatchEvent(new Event('visibilitychange'))");
  await page.keepsScreenOn('after the page was hidden');
  page.equal('says what this camera cannot do', state.abilities, {
    torch: false, zoom: false, exposure: false, focus: false, video: true,
  });

  // The preview, as it is on the screen.
  const entered = await page.event('entered');
  page.equal('the code enters', [entered?.about.value, entered?.about.format], [text, 'qr']);
  const [left, top, right, bottom] = entered?.about.bounds ?? [];
  page.check(
    'the code is where it was drawn',
    Math.abs(left - 120 / 1280) < 0.02 && Math.abs(top - 120 / 720) < 0.03 &&
      Math.abs(right - 370 / 1280) < 0.02 && Math.abs(bottom - 370 / 720) < 0.03,
    entered?.about.bounds,
  );
  const screen = (await page.chrome.screenshot()).toString('base64');
  const { width, height } = await page.look(screen);
  const shown = await page.look(screen, [
    620 / width, 340 / height, 400 / width, 100 / height,
  ]);
  page.equal('the preview shows it', shown.colours, ['red', 'white']);
  const leaves = await page.event('left');
  page.equal('the code leaves', leaves?.about.value, text);

  if (isBrowsers) askedForNone(page, [...vision, ...zxing]);
  else {
    askedForNone(page, vision);
    page.check('fetched zxing', page.requested('zxing_reader.wasm').length > 0);
  }

  await page.loseScreen();
  for (const type of ['mousePressed', 'mouseReleased']) {
    await page.chrome.send('Input.dispatchMouseEvent', {
      type, x: 320, y: 180, button: 'left', clickCount: 1,
    });
  }
  page.equal('a tap goes through the preview', await page.ask('taps'), 1);
  await page.keepsScreenOn('from a tap, when the browser had refused');

  // Photos. The view has half the size of the picture.
  const photo = await page.ask('photo');
  page.equal('a photo has the size of the picture', await page.look(photo.bytes, [0.96, 0.93, 0.6, 0.2]), {
    width: 1280, height: 720, colours: ['red', 'white'],
  });
  page.check(
    'a photo is a file with bytes, a name and a type',
    photo.type === 'image/jpeg' && photo.name.endsWith('.jpg') &&
      photo.path === null && photo.size === photo.length,
    { ...photo, bytes: undefined },
  );
  const cropped = await page.ask('photo', { crop: [590, 310, 50, 50] });
  page.equal('a crop keeps its own pixels', await page.look(cropped.bytes, [0.1, 0.1, 0.9, 0.9]), {
    width: 100, height: 100, colours: ['red', 'red'],
  });
  const small = await page.ask('photo', { maxSide: 320, mirror: true });
  page.equal('a small and mirrored one', await page.look(small.bytes, [0.04, 0.93, 0.96, 0.93]), {
    width: 320, height: 180, colours: ['red', 'white'],
  });
  page.equal('no flash', (await page.ask('photo', { flash: 'on' })).failure, 'unsupported');
  page.equal('no torch', (await page.ask('torch')).failure, 'unsupported');

  // A turned phone changes the size of the picture.
  await page.js('spy.tracks.at(-1).applyConstraints({ width: 360, height: 640 })');
  await sleep(500);
  page.equal('follows a picture that turned', (await page.ask('state')).size, [360, 640]);

  await page.ask('stop');
  page.equal('stops', (await page.ask('state')).phase, 'idle');
  await page.nothingLeft('after stop');

  const stored = readFileSync(join(work, 'qr.jpg')).toString('base64');
  const read = await page.ask('read', { bytes: stored, detect });
  page.equal('reads a stored picture', read.codes.codes.map((code) => code.value), [text]);
  page.equal(
    'refuses a file that is no picture',
    (await page.ask('read', { bytes: 'AAAA', detect })).failure, 'failed',
  );
  await page.nothingLeft('after a stored picture');

  const times = await page.js(isBrowsers ? 'spy.codeTimes' : 'spy.frameTimes');
  measured[`codes, ${isBrowsers ? 'the browser' : 'zxing'}, 1280x720`] = times;
}

/// The browser has a detector and nothing behind it, or one that finds a code
/// and keeps its text, as Chrome on a Mac does with PDF417.
async function brokenCodes(page) {
  await page.open({ detect: { codes: ['qr'] } });
  page.equal('zxing takes over', (await page.event('entered'))?.about.value, text);
  await page.ask('stop');
  await page.nothingLeft('after stop');
}

async function devices(page) {
  // As a hot restart leaves it: a camera that runs, and a new Dart side.
  await page.js(`(async () => {
    const stream = await navigator.mediaDevices.getUserMedia({ video: true });
    window.magicCameraRunning = new Set(stream.getTracks());
  })()`);
  page.equal('a camera from before', (await page.js('spy.leftovers()')).tracks, 1);
  await page.ask('cameras');
  await page.nothingLeft('after the first call');

  page.equal('a camera is listed', (await page.ask('cameras')).length, 1);
  page.equal('the camera is allowed', await page.ask('permission', { kind: 'camera' }), 'granted');
  page.equal(
    'asks for the microphone',
    await page.ask('permission', { kind: 'microphone', ask: true }), 'granted',
  );
  await page.nothingLeft('after a question');
}

async function food(page) {
  const state = await page.open({ detect: { food: null, model: '/own.tflite', codes: ['qr'] } });
  page.equal('the picture does not wait for the engine', state.phase, 'live');
  page.check('food appears', (await page.event('appeared')) !== null);
  await sleep(1500);
  const { detectors } = await page.ask('state');
  page.check('food is present', detectors.food.label !== null, detectors.food);
  page.check('the own model answers', detectors.model.label !== null, detectors.model);
  console.log(
    `       food ${detectors.food.confidence?.toFixed(2)} (${detectors.food.label}), ` +
    `own model ${detectors.model.label} ${detectors.model.confidence?.toFixed(2)}`,
  );
  const outside = page.chrome.requests.filter(
    (url) => /^http/.test(url) && !url.startsWith(page.chrome.origin),
  );
  page.equal('requests nothing from anywhere else', outside, []);

  // One goes while its frame is on its way, the others run on.
  await page.ask('use', { detect: ['codes'] });
  await sleep(200);
  page.equal('a removed detector takes its worker along',
    (await page.js('spy.leftovers()')).workers, 0);
  await page.ask('use', { detect: ['food'] });
  await page.ask('stop');
  await page.nothingLeft('when stopped while the engine loads');

  measured['labels, 640x360'] = await page.js('spy.frameTimes');
  const start = Date.now();
  for (const [photo, isFood] of [['foodbig_113589', true], ['foodbig_116208', true], ['other_7386', false]]) {
    const bytes = readFileSync(join(fixtures, `${photo}.jpg`)).toString('base64');
    const read = await page.ask('read', { bytes, detect: { food: null } });
    page.check(
      `a stored photo ${isFood ? 'of food' : 'without food'}: ${read.food.confidence?.toFixed(2) ?? 'none'}`,
      read.food.issue === null && (read.food.label !== null) === isFood, read,
    );
  }
  measured['Camera.read with food, engine included'] = [(Date.now() - start) / 3];
  await page.nothingLeft('after the stored photos');

  const broken = await page.open({ detect: { model: '/not-there.tflite' } });
  page.equal('a model that is not there', (await page.event('issue'))?.about, 'modelFailed');
  page.equal('the picture goes on', broken.phase, 'live');
  await page.ask('stop');
  await page.open({ detect: { model: '/qr.jpg' } });
  page.equal('a model that is none', (await page.event('issue'))?.about, 'modelFailed');
  await page.ask('dispose');
  await page.nothingLeft('after dispose');
}

async function other(page) {
  await page.open({ detect: { food: null, model: '/own.tflite' } });
  await page.event('appeared');
  await sleep(2500);
  const { detectors } = await page.ask('state');
  page.check('the engine sees something', detectors.model.label !== null, detectors);
  page.check('and no food', detectors.food.issue === null && detectors.food.label === null, detectors);
  await page.ask('stop');
  await page.nothingLeft('after stop');
}

async function notInstalled(page) {
  await page.open({ detect: { food: null, codes: ['qr'] } });
  page.equal('says what is missing', (await page.event('issue'))?.about, 'missingLibrary');
  const state = await page.ask('state');
  page.equal('and goes on with the rest', [state.phase, state.detectors.codes.issue], ['live', null]);
  await page.ask('stop');

  await page.open({ detect: { model: '/own.tflite' } });
  page.equal('the same for an own model', (await page.event('issue'))?.about, 'missingLibrary');
  await page.ask('stop');
  await page.nothingLeft('after stop');
}

async function halfInstalled(page) {
  await page.open({ detect: { food: null } });
  page.equal('says that the engine is missing', (await page.event('issue'))?.about, 'missingLibrary');
  await page.ask('stop');
  await page.nothingLeft('after stop');
}

/// Writes the file and answers with its length in seconds, as ffprobe reads it.
function lengthOf(page, file, name) {
  const path = join(work, `${page.name.replaceAll(/\W+/g, '-')}-${name}.${file.name.split('.').pop()}`);
  writeFileSync(path, Buffer.from(file.bytes, 'base64'));
  const { format, streams } = JSON.parse(run('ffprobe', [
    '-v', 'error', '-show_entries', 'format=duration:stream=codec_name,width,height', '-of', 'json', path,
  ]));

  return {
    seconds: Number(format.duration),
    codecs: streams.map((stream) => stream.codec_name),
    size: [streams[0].width, streams[0].height],
  };
}

async function video(page) {
  await page.open({ video: true });
  await page.ask('record');
  await sleep(1500);
  const file = await page.ask('finish');
  const film = lengthOf(page, file, 'plain');
  page.check(
    `a recording plays: ${film.seconds} s ${film.codecs}`,
    film.seconds > 1.2 && film.seconds < 2.5 && file.type === 'video/mp4' && file.name.endsWith('.mp4'),
    { film, type: file.type, name: file.name },
  );
  page.equal('without sound, whole', [film.codecs, film.size], [['h264'], [1280, 720]]);

  await page.ask('record', { audio: true });
  await sleep(1200);
  const loud = lengthOf(page, await page.ask('finish'), 'sound');
  page.equal('with sound when asked for', loud.codecs.sort(), ['aac', 'h264']);
  page.equal('the microphone is given back',
    await page.js(`spy.tracks.filter((t) => t.kind === 'audio' && t.readyState === 'live').length`), 0);

  await page.ask('record', { limit: 1000 });
  const ended = await page.event('recorded', 5000);
  await sleep(1200);
  const events = (await page.ask('events')).filter((event) => event.type === 'recorded');
  page.equal('the longest duration ends it', [ended !== null, events.length], [true, 3]);
  const limited = lengthOf(page, await page.ask('file', { index: events.at(-1).about }), 'limit');
  page.check(`after ${limited.seconds} s`, limited.seconds > 0.8 && limited.seconds < 1.7, limited);

  // A recorder that never says that it stopped.
  await page.ask('record');
  await page.js(`(() => {
    const { stop } = MediaRecorder.prototype;
    MediaRecorder.prototype.stop = () => { MediaRecorder.prototype.stop = stop; };
  })()`);
  page.equal('a recorder that never stops fails', (await page.ask('finish')).failure, 'failed');
  page.equal('and the picture goes on', (await page.ask('state')).phase, 'live');

  // Thrown away.
  await page.ask('record', { audio: true });
  await page.ask('dispose');
  await page.nothingLeft('after dispose during a recording');
}

async function frames(page) {
  await page.open({ detect: { frames: null } });
  await sleep(1600);
  await page.ask('stop');
  const seen = (await page.ask('events')).filter((event) => event.type === 'frame');
  page.check(`frames arrive: ${seen.length} in 1.6 s`, seen.length >= 5 && seen.length <= 9, seen.length);
  page.equal('upright JPEG of the size asked for',
    await page.look(seen[0]?.about.bytes, [0.96, 0.93, 0.6, 0.2]),
    { width: 320, height: 180, colours: ['red', 'white'] });
  await page.nothingLeft('after stop');
}

async function endings(page) {
  // The answer to the question comes when nobody waits for it any more.
  await page.js('spy.answerAfter = 600');
  await page.ask('make', {});
  page.js(`void harness('start', '{}')`);
  await sleep(200);
  await page.ask('stop');
  await page.handedOut(0);
  await page.nothingLeft('when the camera is handed out after stop');
  page.equal('stays closed', (await page.ask('state')).phase, 'idle');
  page.js(`void harness('start', '{}')`);
  await sleep(200);
  await page.ask('stop');
  const again = await page.ask('start');
  page.equal('and opens again', again.phase, 'live');
  await sleep(800);
  page.equal('with one camera',
    (await page.js('spy.leftovers()')).tracks, 1);
  await page.ask('stop');
  await page.js('spy.answerAfter = 0');

  // Stopped while the microphone is asked for.
  await page.open({ video: true });
  await page.js('spy.answerAfter = 600');
  const before = await page.js('spy.tracks.length');
  const start = page.ask('record', { audio: true });
  await sleep(200);
  await page.ask('stop');
  page.equal('a recording that never began', (await start).failure, 'interrupted');
  await page.handedOut(before);
  await page.nothingLeft('when the microphone is handed out after stop');
  await page.js('spy.answerAfter = 0');

  // Refused.
  await refuse(page, 'NotAllowedError', {});
  page.equal('a refused camera', (await page.ask('state')).phase, 'denied');
  await refuse(page, 'NotReadableError', {});
  page.equal('a camera in use', (await page.ask('state')).phase, 'interrupted inUse');
  await refuse(page, 'NotFoundError', {});
  page.equal('no camera', (await page.ask('state')).phase, 'unavailable noCamera');
  await page.open({ video: true });
  await page.js(refusal('NotAllowedError'));
  page.equal('a refused microphone',
    (await page.ask('record', { audio: true })).failure, 'microphoneDenied');
  page.equal('starts nothing and leaves the picture',
    [(await page.ask('state')).phase, (await page.ask('state')).recording], ['live', null]);
  await page.js('navigator.mediaDevices.getUserMedia = spy.getUserMedia');
  await page.ask('stop');
  await page.nothingLeft('after the refusals');

  // Another program took the camera: the browser mutes it and says no more.
  await page.open({ detect: { codes: null } });
  await page.js(`(() => {
    const track = spy.tracks.at(-1);
    Object.defineProperty(track, 'muted', { get: () => true });
    track.dispatchEvent(new Event('mute'));
  })()`);
  await sleep(3400);
  page.equal('a camera that was taken', (await page.ask('state')).phase, 'interrupted inUse');
  await page.nothingLeft('after that');

  // Stopped by the app and by the camera at once: the file is not lost.
  await page.open({ video: true });
  await page.ask('record');
  await sleep(1200);
  const [last] = await page.js(`Promise.all([
    harness('finish', '{}').then(JSON.parse),
    spy.tracks.at(-1).dispatchEvent(new Event('ended')),
  ])`);
  page.check('a stop during an interruption has its file', last.length > 0, last);
  await page.event('recorded', 3000);
  const reports = (await page.ask('events')).map(({ type }) => type)
    .filter((type) => type.startsWith('record'));
  page.equal('and is reported once', reports, ['recording', 'recorded']);
  await page.nothingLeft('after both');

  // The picture breaks off.
  await page.open({ detect: { codes: null } });
  await sleep(300);
  page.check('the page knows what runs', await page.js('magicCameraRunning.size') >= 2);
  await page.js(`spy.videos.at(-1).dispatchEvent(new Event('error'))`);
  page.equal('a picture that breaks off',
    (await page.ask('state')).phase, 'interrupted failed');
  page.equal('the page knows of nothing', await page.js('magicCameraRunning.size'), 0);
  await page.nothingLeft('after that');
}

const refusal = (name) => `(() => {
  spy.getUserMedia ??= navigator.mediaDevices.getUserMedia;
  navigator.mediaDevices.getUserMedia =
    () => Promise.reject(new DOMException('for the test', '${name}'));
})()`;

async function refuse(page, name, given) {
  await page.js(refusal(name));
  await page.open(given);
  await page.js('navigator.mediaDevices.getUserMedia = spy.getUserMedia');
}

/// The person takes the permission back while a video is recorded.
async function interruption(page) {
  await page.open({ video: true, detect: { codes: ['qr'] } });
  await page.ask('record');
  await sleep(1500);
  await page.chrome.sendToBrowser('Browser.setPermission', {
    origin: page.chrome.origin, permission: { name: 'camera' }, setting: 'denied',
  });
  const cut = await page.event('recording interrupted', 8000);
  page.check('the recording is handed out', typeof cut?.about === 'number', cut);
  await sleep(200);
  const types = (await page.ask('events'))
    .filter(({ type }) => type === 'recording interrupted' || type === 'phase')
    .map(({ type, about }) => (type === 'phase' ? about : type)).slice(-2);
  page.equal('the session is interrupted', [...types].sort(),
    ['interrupted disconnected', 'recording interrupted']);
  const film = lengthOf(page, await page.ask('file', { index: cut.about }), 'cut');
  page.check(`it plays: ${film.seconds} s`, film.seconds > 1 && film.seconds < 3, film);
  await page.nothingLeft('after an interruption');

  // The camera is back.
  await page.js(`navigator.mediaDevices.dispatchEvent(new Event('devicechange'))`);
  await page.event('resumable', 3000);
  await sleep(500);
  page.equal('opens again when the camera is back', (await page.ask('state')).phase, 'live');
  await page.ask('dispose');
  await page.nothingLeft('after dispose');
}

// -----------------------------------------------------------------------------

const engine = (name) => join(app, 'web/magic_camera', name);
const own = { '/own.tflite': engine('efficientnet_lite0.tflite'), '/qr.jpg': join(work, 'qr.jpg') };
const index = join(built, 'index.html');
const hidden = Object.fromEntries([
  'vision_bundle.js', 'vision_wasm_module_internal.js',
  'vision_wasm_module_internal.wasm', 'efficientnet_lite0.tflite',
].map((name) => [`/magic_camera/${name}`, index]));

const checks = [
  ['codes with the browser', 'qr', codes, { isBrowsers: true }],
  ['codes with zxing', 'qr', codes, { isBrowsers: false, query: 'noBarcodeDetector' }],
  ['codes with a broken browser', 'qr', brokenCodes, { query: 'brokenBarcodeDetector' }],
  ['codes with a silent browser', 'qr', brokenCodes, { query: 'silentBarcodeDetector' }],
  ['devices', 'qr', devices, {}],
  ['food', 'food', food, {}],
  ['no food', 'other', other, {}],
  ['vision not installed', 'food', notInstalled, { files: hidden }],
  ['vision without its wasm', 'food', halfInstalled, {
    files: { '/magic_camera/vision_wasm_module_internal.wasm': index },
  }],
  ['frames', 'qr', frames, {}],
  ['video', 'qr', video, {}],
  ['interruption', 'qr', interruption, {}],
  ['endings', 'qr', endings, {}],
];

const only = process.argv.includes('--only')
  ? process.argv[process.argv.indexOf('--only') + 1]
  : '';
mkdirSync(work, { recursive: true });
film();
if (!process.argv.includes('--no-build')) build();

const start = Date.now();
const spy = readFileSync(join(here, 'spy.js'), 'utf8');
for (const isWasm of [true, false]) {
  for (const [title, camera, check, setting] of checks) {
    const name = `${title}, ${isWasm ? 'WebAssembly' : 'JavaScript'}`;
    if (!name.includes(only)) continue;

    console.log(`\n${name}`);
    const server = await serve(built, { ...own, ...setting.files });
    const query = [isWasm ? 'wasm' : 'js', setting.query].filter(Boolean).join('&');
    const chrome = await Chrome.open(`${server.url}?${query}`, {
      camera: join(work, `${camera}.mjpeg`), before: spy,
    });
    chrome.origin = server.url.slice(0, -1);
    const page = new Page(name, chrome);
    try {
      await chrome.until('typeof harness === "function"');
      page.equal('is the right build', await page.ask('info'), { wasm: isWasm, supported: true });
      await check(page, setting);
      const uncaught = chrome.logs.filter((line) => line.startsWith('uncaught'));
      page.equal('no error went unheard', uncaught, []);
    } catch (error) {
      page.check(`runs to its end: ${error.message}`, false, chrome.logs.slice(-10));
    } finally {
      await chrome.close();
      server.close();
    }
  }
}

console.log('\nper frame, in ms');
for (const [what, times] of Object.entries(measured)) {
  const sorted = [...times].sort((a, b) => a - b);
  const at = (share) => sorted[Math.floor((sorted.length - 1) * share)]?.toFixed(1);
  console.log(`  ${what}: median ${at(0.5)}, 95% ${at(0.95)}, of ${sorted.length}`);
}
console.log(`\n${failures.length === 0 ? 'all green' : `${failures.length} failed`} in ${Math.round((Date.now() - start) / 1000)} s`);
for (const failure of failures) console.log(`  ${failure}`);
// The sockets of the browsers that are gone would keep Node waiting.
process.exit(failures.length === 0 ? 0 : 1);
