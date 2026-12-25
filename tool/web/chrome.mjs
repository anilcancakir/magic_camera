// A headless Chrome with a camera that shows a file, driven over its debugging
// port. Only what Node 24 brings: `fetch` and `WebSocket`.

import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:http';
import { extname, join, normalize } from 'node:path';

const chromePath =
  process.env.CHROME ??
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

const types = {
  '.html': 'text/html',
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.wasm': 'application/wasm',
  '.json': 'application/json',
};

export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/// Serves `root` on a free port, and `extra` paths from elsewhere. A path that
/// is not there answers with the start page and 200, as the usual host of a
/// single page app does.
export async function serve(root, extra = {}) {
  const server = createServer((request, response) => {
    const path = decodeURIComponent(new URL(request.url, 'http://x').pathname);
    const file = extra[path] ?? join(root, normalize(path === '/' ? 'index.html' : path));
    let body;
    let type = types[extname(file)] ?? 'application/octet-stream';
    try {
      body = readFileSync(file);
    } catch {
      body = readFileSync(join(root, 'index.html'));
      type = 'text/html';
    }
    response.writeHead(200, { 'content-type': type, 'cache-control': 'no-store' });
    response.end(body);
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));

  return {
    url: `http://127.0.0.1:${server.address().port}/`,
    close() {
      server.close();
      server.closeAllConnections();
    },
  };
}

export class Chrome {
  requests = [];
  logs = [];
  #process;
  #profile;
  #socket;
  #session;
  #lastId = 0;
  #kill = () => this.#process.kill();
  #waiting = new Map();

  /// `camera` is a `.mjpeg` file that repeats, `before` a script that runs
  /// before anything of the page.
  static async open(url, { camera, before = '' }) {
    const chrome = new Chrome();
    try {
      await chrome.#start(camera);
      await chrome.#attach(url, before);
    } catch (error) {
      await chrome.close();
      throw error;
    }

    return chrome;
  }

  async #start(camera) {
    this.#profile = mkdtempSync('/private/tmp/magic-camera-chrome-');
    this.#process = spawn(chromePath, [
      '--headless=new',
      '--remote-debugging-port=0',
      `--user-data-dir=${this.#profile}`,
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-background-networking',
      '--window-size=900,700',
      '--use-fake-ui-for-media-stream',
      '--use-fake-device-for-media-stream',
      ...(camera ? [`--use-file-for-fake-video-capture=${camera}`] : []),
      'about:blank',
    ]);
    process.once('exit', this.#kill);

    const endpoint = await new Promise((done, fail) => {
      let text = '';
      this.#process.stderr.on('data', (data) => {
        text += data;
        const match = text.match(/DevTools listening on (ws:\S+)/);
        if (match) done(match[1]);
      });
      this.#process.on('exit', () => fail(new Error(`Chrome ended:\n${text}`)));
    });
    this.#socket = new WebSocket(endpoint);
    await new Promise((done, fail) => {
      this.#socket.onopen = done;
      this.#socket.onerror = fail;
    });
    this.#socket.onmessage = (message) => this.#hear(JSON.parse(message.data));
  }

  async #attach(url, before) {
    const { targetInfos } = await this.send('Target.getTargets');
    const page = targetInfos.find((target) => target.type === 'page');
    const attached = await this.send('Target.attachToTarget', {
      targetId: page.targetId,
      flatten: true,
    });
    this.#session = attached.sessionId;
    // A worker makes its requests itself.
    await this.send('Target.setAutoAttach', {
      autoAttach: true,
      waitForDebuggerOnStart: true,
      flatten: true,
    });
    await this.send('Page.enable');
    await this.send('Runtime.enable');
    await this.send('Network.enable');
    await this.send('Page.addScriptToEvaluateOnNewDocument', { source: before });
    await this.send('Page.navigate', { url });
  }

  #hear(message) {
    const { id, method, params, sessionId } = message;
    if (id !== undefined) {
      const { done, fail } = this.#waiting.get(id);
      this.#waiting.delete(id);
      message.error ? fail(new Error(message.error.message)) : done(message.result);
      return;
    }

    if (method === 'Network.requestWillBeSent') this.requests.push(params.request.url);
    if (method === 'Runtime.exceptionThrown') {
      const { text, exception } = params.exceptionDetails;
      this.logs.push(`uncaught: ${text} ${exception?.description ?? ''}`);
    }
    if (method === 'Runtime.consoleAPICalled') {
      const words = params.args.map((arg) => arg.value ?? arg.description);
      this.logs.push(`${params.type}: ${words.join(' ')}`);
    }
    if (method === 'Target.attachedToTarget') {
      const child = params.sessionId;
      // The worker may be gone before it hears any of these.
      this.send('Network.enable', {}, child).catch(() => {});
      this.send('Runtime.enable', {}, child).catch(() => {});
      this.send('Runtime.runIfWaitingForDebugger', {}, child).catch(() => {});
    }
  }

  send(method, params = {}, sessionId = this.#session) {
    const id = ++this.#lastId;
    this.#socket.send(JSON.stringify({ id, method, params, sessionId }));

    return new Promise((done, fail) => this.#waiting.set(id, { done, fail }));
  }

  /// To the browser and not to the page.
  sendToBrowser(method, params) {
    return this.send(method, params, undefined);
  }

  /// Runs `expression` in the page and waits for what it promises.
  async run(expression) {
    const { result, exceptionDetails } = await this.send('Runtime.evaluate', {
      expression,
      awaitPromise: true,
      returnByValue: true,
      userGesture: true,
    });
    if (exceptionDetails) {
      throw new Error(
        exceptionDetails.exception?.description ?? exceptionDetails.text,
      );
    }

    return result.value;
  }

  /// Waits until `expression` is true in the page.
  async until(expression, ms = 20000) {
    const end = Date.now() + ms;
    while (Date.now() < end) {
      const value = await this.run(expression);
      if (value) return value;
      await sleep(50);
    }
    throw new Error(`Not true within ${ms} ms: ${expression}\n${this.logs.slice(-15).join('\n')}`);
  }

  async screenshot() {
    const { data } = await this.send('Page.captureScreenshot', { format: 'png' });

    return Buffer.from(data, 'base64');
  }

  async close() {
    this.#socket?.close();
    process.off('exit', this.#kill);
    if (this.#process.exitCode === null) {
      const ended = new Promise((done) => this.#process.once('exit', done));
      this.#process.kill();
      await ended;
    }
    rmSync(this.#profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
  }
}
