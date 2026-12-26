// Captures the showcase's game screenshots (P58-03): each featured game is played a few moves in
// headless Chrome and saved as WebP under site/shots/, which the homepage shows as a link that
// opens the game in a new tab. Rerun after a game's look changes; the images are committed.
//
//   CHROME=/path/to/chrome node tools/capture_shots.js
'use strict';

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const SITE = path.join(ROOT, 'site');
const OUT = path.join(SITE, 'shots');
const chrome = process.env.CHROME || 'google-chrome';
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-shots-'));

// Each shot: the page, the window it is taken in, what to do first, and when it is ready.
const SHOTS = [
  {
    name: 'signal-47.webp', page: 'signal-47.html', width: 1280, height: 720,
    // The panel's buttons exist once the game has drawn. Its first row is Start (P76-07).
    ready: "document.querySelectorAll('#controls button').length > 1",
    key: 'Enter',
    settleMs: 2500,
  },
  {
    name: 'paper-kingdom.webp', page: 'paper-kingdom.html', width: 960, height: 720,
    ready: "document.querySelectorAll('#turns p.room').length >= 1",
    commands: ['take thimble', 'wear it', 'east'],
    settleMs: 500,
  },
];

function delay(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function waitFor(label, fn, timeoutMs = 15000) {
  const deadline = Date.now() + timeoutMs;
  let last;
  while (Date.now() < deadline) {
    try {
      last = await fn();
      if (last) return last;
    } catch (err) {
      last = err.message;
    }
    await delay(50);
  }
  throw new Error(`timed out waiting for ${label}${last ? ` (${last})` : ''}`);
}

class Cdp {
  constructor(url) {
    this.nextId = 1;
    this.pending = new Map();
    this.ws = new WebSocket(url);
    this.ws.addEventListener('message', (ev) => {
      const msg = JSON.parse(ev.data);
      if (!msg.id || !this.pending.has(msg.id)) return;
      const { resolve, reject } = this.pending.get(msg.id);
      this.pending.delete(msg.id);
      if (msg.error) reject(new Error(msg.error.message));
      else resolve(msg.result);
    });
  }
  async open() {
    if (this.ws.readyState === WebSocket.OPEN) return;
    await new Promise((resolve, reject) => {
      this.ws.addEventListener('open', resolve, { once: true });
      this.ws.addEventListener('error', () => reject(new Error('CDP WebSocket failed')), { once: true });
    });
  }
  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }
  close() { this.ws.close(); }
}

async function main() {
  const server = http.createServer((req, res) => {
    const name = path.basename(decodeURIComponent(req.url.split('?')[0]));
    const file = path.join(SITE, name);
    if (name.endsWith('.html') && fs.existsSync(file)) {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(fs.readFileSync(file));
    } else {
      res.writeHead(404);
      res.end();
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const { port } = server.address();

  const args = ['--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
    '--hide-scrollbars', '--remote-debugging-port=0', `--user-data-dir=${profile}`];
  if (process.env.BESPOKE_BENCH_CHROME_NO_SANDBOX === '1' || process.getuid() === 0) args.push('--no-sandbox');
  args.push('about:blank');
  const proc = spawn(chrome, args, { stdio: ['ignore', 'ignore', 'pipe'] });

  try {
    const activePortPath = path.join(profile, 'DevToolsActivePort');
    const portText = await waitFor('Chrome DevToolsActivePort', () =>
      fs.existsSync(activePortPath) ? fs.readFileSync(activePortPath, 'utf8').trim() : null, 45000);
    const [cdpPort] = portText.split('\n');
    const targets = await (await fetch(`http://127.0.0.1:${cdpPort}/json/list`)).json();
    const cdp = new Cdp(targets.find((t) => t.type === 'page').webSocketDebuggerUrl);
    await cdp.open();
    const evalJs = async (expression) => {
      const res = await cdp.send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
      if (res.exceptionDetails) throw new Error(res.exceptionDetails.text);
      return res.result.value;
    };
    await cdp.send('Page.enable');
    // The pages follow the reader's colour scheme; the shots use the light one.
    await cdp.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: 'light' }] });
    fs.mkdirSync(OUT, { recursive: true });

    for (const shot of SHOTS) {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: shot.width, height: shot.height, deviceScaleFactor: 1, mobile: false });
      await cdp.send('Page.navigate', { url: `http://127.0.0.1:${port}/${shot.page}` });
      await waitFor(`${shot.page} ready`, () => evalJs(shot.ready), 30000);
      if (shot.key) await evalJs(`window.dispatchEvent(new KeyboardEvent('keydown', { key: ${JSON.stringify(shot.key)}, bubbles: true }))`);
      for (const line of shot.commands || []) {
        await evalJs(`(() => {
          document.querySelector('#command').value = ${JSON.stringify(line)};
          document.querySelector('#command-form').dispatchEvent(new Event('submit', { cancelable: true }));
        })()`);
      }
      await evalJs('document.activeElement && document.activeElement.blur()');
      await delay(shot.settleMs);
      const { data } = await cdp.send('Page.captureScreenshot', { format: 'webp', quality: 82 });
      const file = path.join(OUT, shot.name);
      fs.writeFileSync(file, Buffer.from(data, 'base64'));
      console.log(`wrote ${path.relative(ROOT, file)} (${fs.statSync(file).size.toLocaleString()} bytes)`);
    }
    cdp.close();
  } finally {
    proc.kill('SIGTERM');
    server.close();
    try { fs.rmSync(profile, { recursive: true, force: true }); } catch (_) { /* Chrome may still hold it */ }
  }
}

main().catch((err) => {
  console.error(`FAIL capture_shots: ${err.message}`);
  process.exit(1);
});
