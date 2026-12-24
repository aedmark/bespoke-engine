// Chrome CDP check for The Paper Kingdom standalone page (P58-03): 375 px touch targets and
// layout, the hint button, a refusal taking no move, a move describing its room in the same
// move (D-270), and the whole walkthrough winning 15/15 through #command-form.
//
//   node check_chrome.js <page.html> <walkthrough.txt>
'use strict';

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');

const htmlPath = path.resolve(process.argv[2]);
const htmlBytes = fs.readFileSync(htmlPath);
const walkthrough = fs.readFileSync(path.resolve(process.argv[3]), 'utf8').split('\n')
  .map((l) => l.trim()).filter((l) => l && !l.startsWith('#'))
  .map((l) => l.replace(/^\d+\s+/, ''));
const chrome = process.env.CHROME || 'google-chrome';
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-pk-chrome-'));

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
    if (req.url === '/' || req.url === '/index.html') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(htmlBytes);
    } else {
      res.writeHead(404);
      res.end();
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}/index.html`;

  const args = [
    '--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
    '--remote-debugging-port=0', `--user-data-dir=${profile}`,
  ];
  if (process.env.BESPOKE_BENCH_CHROME_NO_SANDBOX === '1' || process.getuid() === 0) args.push('--no-sandbox');
  args.push('about:blank');

  const proc = spawn(chrome, args, { stdio: ['ignore', 'ignore', 'pipe'] });
  let stderr = '';
  proc.stderr.on('data', (c) => { stderr += c.toString(); });

  try {
    const activePortPath = path.join(profile, 'DevToolsActivePort');
    const portText = await waitFor('Chrome DevToolsActivePort', () =>
      fs.existsSync(activePortPath) ? fs.readFileSync(activePortPath, 'utf8').trim() : null, 45000
    );
    const [cdpPort] = portText.split('\n');
    const targets = await (await fetch(`http://127.0.0.1:${cdpPort}/json/list`)).json();
    const cdp = new Cdp(targets.find((t) => t.type === 'page').webSocketDebuggerUrl);
    await cdp.open();

    const evalJs = async (expression) => {
      const res = await cdp.send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
      if (res.exceptionDetails) throw new Error(res.exceptionDetails.text);
      return res.result.value;
    };
    const moves = () => evalJs("document.querySelector('#turn-count').textContent");
    const replies = () => evalJs("[...document.querySelectorAll('#turns p')].map(p => p.textContent).join('\\n')");

    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 375, height: 812, deviceScaleFactor: 1, mobile: true });
    await cdp.send('Page.enable');
    await cdp.send('Page.navigate', { url: baseUrl });
    await waitFor('Paper Kingdom boot', () => evalJs(
      "document.querySelector('#room-name')?.textContent === 'The Workbench' && [...document.querySelectorAll('#turns p.room')].some(p => p.textContent === 'The Workbench')"
    ));

    // Touch targets >= 44 px and no horizontal overflow at 375 px.
    const layout = await evalJs(`(() => {
      const nodes = [...document.querySelectorAll('a, button, input, summary')];
      const short = nodes.filter(n => { const b = n.getBoundingClientRect(); return (b.width || b.height) && b.height < 44; });
      return { shortCount: short.length, overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth };
    })()`);
    if (layout.shortCount > 0 || layout.overflow) throw new Error(`375px layout check failed: ${JSON.stringify(layout)}`);
    if ((await moves()) !== '0') throw new Error(`expected 0 moves at the start, got ${await moves()}`);

    // The hint button answers without taking a move.
    await evalJs("document.querySelector('#hint-btn').click()");
    await waitFor('hint row', () => evalJs("document.querySelectorAll('#turns .hint').length === 1"));
    if ((await moves()) !== '0') throw new Error('hint took a move');

    const submit = (line) => evalJs(`(() => {
      document.querySelector('#command').value = ${JSON.stringify(line)};
      document.querySelector('#command-form').dispatchEvent(new Event('submit', { cancelable: true }));
    })()`);

    // A refusal takes no move; a move describes the new room in the same move (D-270).
    await submit('xyzzy');
    await waitFor('refusal', async () => (await replies()).includes("don't know the word"));
    if ((await moves()) !== '0') throw new Error('refusal took a move');
    await submit('west');
    await waitFor('bench edge heading', () => evalJs(
      "[...document.querySelectorAll('#turns p.room')].some(p => p.textContent === 'The Edge of the Bench') && document.querySelector('#turn-count').textContent === '1'"
    ));

    // SAVE keeps the game in the page's storage, and RESTORE brings it back after a reload
    // (P59-07, D-277).
    await submit('save');
    await waitFor('saved', async () => (await replies()).includes('[Game saved.]'));
    await submit('east');
    await waitFor('back on the workbench', () => evalJs("document.querySelector('#room-name').textContent === 'The Workbench'"));
    await evalJs('location.reload()');
    await waitFor('reload before restore', () => evalJs("document.querySelectorAll('#turns p.room').length === 1 && document.querySelector('#turn-count').textContent === '0'"));
    await submit('restore');
    await waitFor('restored to the bench edge', () => evalJs(
      "document.querySelector('#room-name').textContent === 'The Edge of the Bench' && document.querySelector('#turn-count').textContent === '1'"
    ));

    // The menu on a page with no picture up (P76-04, D-386): it saves, loads, restarts, and
    // gives the command line back; the page shows a picture only while it is open.
    const menuClick = () => evalJs("[...document.querySelectorAll('#controls button')].find((b) => /^(Menu|Resume)/.test(b.textContent)).click()");
    const key = (name) => evalJs(`document.body.dispatchEvent(new KeyboardEvent('keydown', { key: ${JSON.stringify(name)}, bubbles: true, cancelable: true }))`);
    const keys = async (names) => { for (const name of names) await key(name); };
    const pictureUp = () => evalJs("!document.querySelector('#picture-wrap').hidden");
    if (await pictureUp()) throw new Error('a picture shows before the menu is opened');
    await menuClick();
    if (!await pictureUp()) throw new Error('the menu has no picture to draw on');
    const lit = await evalJs(`(() => {
      const d = document.querySelector('#stage').getContext('2d').getImageData(0, 0, 1280, 720).data;
      const seen = new Set();
      for (let i = 0; i < d.length; i += 64) seen.add(d[i] << 16 | d[i + 1] << 8 | d[i + 2]);
      return seen.size;
    })()`);
    if (lit < 4) throw new Error(`the menu was not drawn (${lit} colours)`);
    await keys(['ArrowDown', 'Enter', '2', 'p']);
    if (await pictureUp() || !await evalJs("document.activeElement.id === 'command'")) throw new Error('closing the menu did not give the page back');
    await submit('east');
    await waitFor('east of the save', () => evalJs("document.querySelector('#room-name').textContent === 'The Workbench'"));
    await menuClick();
    await keys(['ArrowDown', 'ArrowDown', 'Enter', '2']);
    await waitFor('slot 2 loaded, and the transcript says so', async () =>
      (await evalJs("document.querySelector('#room-name').textContent === 'The Edge of the Bench' && document.querySelector('#turns').lastElementChild.textContent")) === '[Game restored.]');
    await menuClick();
    await submit('east');
    if (await pictureUp() || await moves() !== '2') throw new Error(`typing did not close the menu and take its turn (${await moves()} moves)`);
    await menuClick();
    // Restart asks first, with Back chosen.
    await keys(['ArrowDown', 'ArrowDown', 'ArrowDown', 'Enter', 'ArrowDown', 'Enter']);
    await waitFor('the menu restarts the game', async () => await moves() === '0' && !await pictureUp());

    // The full walkthrough wins with every point.
    await evalJs('location.reload()');
    await waitFor('Paper Kingdom reboot', () => evalJs("document.querySelectorAll('#turns p.room').length === 1 && document.querySelector('#turn-count').textContent === '0'"));
    for (const cmd of walkthrough) await submit(cmd);
    await waitFor('victory', async () => (await evalJs("document.querySelector('#score').textContent")) === '15');
    const finalMoves = await moves();
    if (finalMoves !== String(walkthrough.length)) throw new Error(`expected ${walkthrough.length} moves, got ${finalMoves}`);
    const still = await evalJs(`(() => {
      const b = document.querySelector('#command-form').getBoundingClientRect();
      return document.documentElement.scrollWidth <= document.documentElement.clientWidth && b.bottom <= window.innerHeight + 1;
    })()`);
    if (!still) throw new Error('after the walkthrough the page overflows or the command bar is off screen');
    // The end offers RESTORE, which loads the game saved at the bench edge.
    await submit('look');
    await waitFor('prompt with restore', async () => (await replies()).includes('RESTART, RESTORE a saved game, or UNDO'));
    await submit('restore');
    await waitFor('restored after the end', () => evalJs(
      "document.querySelector('#room-name').textContent === 'The Edge of the Bench' && document.querySelector('#score').textContent === '0'"
    ));

    console.log(`ok  Paper Kingdom Chrome: 375px touch targets, hint, same-move room text, save and restore across a reload, the menu's save, load, and restart, ${walkthrough.length}-move win at 15/15, and RESTORE after the end`);
    cdp.close();
  } finally {
    proc.kill('SIGTERM');
    server.close();
    try { fs.rmSync(profile, { recursive: true, force: true }); } catch (err) { console.warn(`WARN could not remove Chrome profile: ${err.message}`); }
    if (stderr.includes('FATAL')) console.error(stderr);
  }
}

main().catch((err) => {
  console.error(`FAIL Paper Kingdom Chrome: ${err.message}`);
  process.exit(1);
});
