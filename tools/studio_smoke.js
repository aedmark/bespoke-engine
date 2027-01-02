// P47-01 (D-192): BeSpoke Studio in real headless Chrome, through the DevTools protocol, with no
// browser package. The project folder is the page's origin-private file system, a real
// directory handle the Studio opens exactly as it opens one from the folder picker.
//
// Run after `zig build studio && python3 tools/build_studio.py`:
//   CHROME=/path/to/chrome node tools/studio_smoke.js
//
// Checks, in order:
//   1. the workspace starts with the compiler ready and no fault;
//   2. opening and saving a project without edits leaves every file byte-identical and
//      unwritten (the P47-01 acceptance), including bytes a text round trip would change;
//   3. a project that does not compile opens to a working Studio with its diagnostic shown,
//      and the held secondary-button menu and a command key still work beside it;
//   4. a compiler module that fails to load falls back to the workspace with a fault panel,
//      and the Studio still opens a project (D-192 item 5);
//   5. a saved setting the page cannot use is reported and replaced for the visit;
//   6. (P47-06, D-195) The Sunken Vault, PNG art and all, builds and plays in the play
//      window's own module: the clock runs, the gadgets drive it, a package the runtime refuses
//      and a trap mid-run each leave a working Studio, and Run starts the game again;
//   7. (P47-02, D-196) the pixel editor paints one pixel of a Vault sheet in a palette colour,
//      undoes and redoes it, Check and Play use the edit before Save, and Save writes that one
//      PNG and nothing else; the command line then compiles the saved project;
//   8. (P47-10, D-197) a new image and a PNG import each add one `image` line after the Vault's
//      last image and one PNG; an import outside the palette is refused with its pixel and adds
//      nothing; Save creates both files and writes the script, and nothing else changes;
//   9. (P47-03, D-200) the room editor moves a mark, adds a walkway and an exit, each written as
//      the scene's room block after its `scene` block and checked; Undo restores the script's
//      exact bytes; a block with comments asks first; Save changes only that script, and the
//      command line walks through the new exit;
//  10. (P47-12, D-201) the Grid tool adds a grid through its settings form, paints cells,
//      places a mark on a cell (leaving the room block in the same edit), and Save writes the
//      grid block beside the room block; the command line holds the painted cells as facts;
//  11. (P47-05, D-202) the Cast window adds a mark (with its room-block line), sets a display
//      name, declares an axis, and sets a starting value, each one checked line; Save writes
//      exactly those lines, and the command line holds the new value as a fact;
//  12. (P47-13, D-203) the Dilemmas window writes a new dilemma from its form, previews the tier
//      from the actor's starting value and a lean, the Cast window ticks a red line, and the
//      command line plays the saved dilemma to the previewed tier's line;
//  13. (P47-04, D-204) the Dialogue window maps a conversation's choices, nested sets, and
//      guards, marks a guard nothing writes (which the CLI's check also warns about), and opens
//      the script at a clicked choice;
//  14. (P47-09, D-205) the Play window's Facts panel lists a running game's facts, and Show
//      line opens the one line that wrote a fact, lists two lines that could have, and names
//      the engine system and the dilemma behind a Chose fact;
//  15. (P47-14, D-206) the Dialogue window writes a first dialogue into a script with none,
//      edits a dialogue block from its line form, previews
//      it, writes a new one from the template, and Save changes only those blocks; the command
//      line plays the edited dialogue;
//  16. (P47-07, D-207) Export page turns The Sunken Vault into one text page and one stage
//      page from init's shells, with the packer's license template, under the page budget and
//      with nothing in the project changed; the text page, opened from disk, takes a typed
//      turn, and the stage page draws the game;
//  17. (P47-16, P47-17, D-211) New project writes init's starter into an empty folder (and
//      refuses one that is not empty), the script window edits text, keeping an edit only when
//      the project compiles and keeping the file's line endings, and New script adds a file
//      and its include line; Save writes exactly those bytes, and the command line checks them;
//  18. (P50-03, P66-03) Open example lists the bundled demos. Lantern Watch opens silently.
//      Weathercock carries its backdrop PNGs, checks, and plays; Save writes it into an empty
//      folder byte for byte as tools/build_examples.py assembles it.
'use strict';

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const zlib = require('zlib');
const { spawn, spawnSync } = require('child_process');
const { observeAudio } = require('./showcase_parity');

const root = path.resolve(__dirname, '..');
const chrome = process.env.CHROME || 'google-chrome';
const CHROME_START_TIMEOUT_MS = 60000;
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-chrome-'));
let stderr = '';

function delay(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitFor(label, read, timeoutMs = 15000) {
  const deadline = Date.now() + timeoutMs;
  let last;
  while (Date.now() < deadline) {
    try {
      last = await read();
      if (last) return last;
    } catch (error) {
      last = error.message;
    }
    await delay(50);
  }
  throw new Error(`timed out waiting for ${label}${last ? ` (${JSON.stringify(last)})` : ''}`);
}

class Cdp {
  constructor(url) {
    this.nextId = 1;
    this.pending = new Map();
    this.socket = new WebSocket(url);
    this.socket.addEventListener('message', (event) => {
      const message = JSON.parse(event.data);
      if (!message.id || !this.pending.has(message.id)) return;
      const { resolve, reject } = this.pending.get(message.id);
      this.pending.delete(message.id);
      if (message.error) reject(new Error(message.error.message));
      else resolve(message.result);
    });
  }

  async open() {
    if (this.socket.readyState === WebSocket.OPEN) return;
    await new Promise((resolve, reject) => {
      this.socket.addEventListener('open', resolve, { once: true });
      this.socket.addEventListener('error', () => reject(new Error('DevTools WebSocket failed')), { once: true });
    });
  }

  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.socket.send(JSON.stringify({ id, method, params }));
    });
  }

  close() {
    this.socket.close();
  }
}

// Writes a fixture project into the origin-private file system and returns, per file, its
// bytes (base64) and modification time, read back from disk.
const WRITE_FIXTURE = (files) => `(async () => {
  const files = ${JSON.stringify(files)};
  const top = await navigator.storage.getDirectory();
  try { await top.removeEntry('project', { recursive: true }); } catch {}
  const dir = await top.getDirectoryHandle('project', { create: true });
  for (const [p, b64] of Object.entries(files)) {
    const parts = p.split('/');
    let d = dir;
    for (const part of parts.slice(0, -1)) d = await d.getDirectoryHandle(part, { create: true });
    const fh = await d.getFileHandle(parts[parts.length - 1], { create: true });
    const w = await fh.createWritable();
    await w.write(Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)));
    await w.close();
  }
  return true;
})()`;

const SNAPSHOT = `(async () => {
  const out = {};
  async function walk(d, prefix) {
    for await (const h of d.values()) {
      const p = prefix ? prefix + '/' + h.name : h.name;
      if (h.kind === 'directory') { await walk(h, p); continue; }
      const f = await h.getFile();
      const bytes = new Uint8Array(await f.arrayBuffer());
      let s = '';
      for (const b of bytes) s += String.fromCharCode(b);
      out[p] = { b64: btoa(s), modified: f.lastModified };
    }
  }
  const top = await navigator.storage.getDirectory();
  await walk(await top.getDirectoryHandle('project'), '');
  return out;
})()`;

// The Sunken Vault as it ships: its script and the PNG sheets it names (D-193).
const VAULT = (() => {
  const dir = path.join(path.resolve(__dirname, '..'), 'scenarios', 'sunken_vault');
  const out = { 'main.bespoke': fs.readFileSync(path.join(dir, 'main.bespoke')).toString('base64') };
  for (const name of fs.readdirSync(path.join(dir, 'art')).filter((n) => n.endsWith('.png')).sort()) {
    out[`art/${name}`] = fs.readFileSync(path.join(dir, 'art', name)).toString('base64');
  }
  return out;
})();

const PROJECT_DIR = `navigator.storage.getDirectory().then((t) => t.getDirectoryHandle('project'))`;

function b64(text) {
  return Buffer.from(text, 'latin1').toString('base64');
}

const YARD = 'scene Yard:\n  cast: Walker\n  marks: Gate, Well\n\nroutine Stroll(Walker):\n  walk Walker to Well\n';
const VALID = {
  'scripts/main.bespoke': b64('include "scripts/rooms/yard.bespoke"\n'),
  'scripts/rooms/yard.bespoke': b64(YARD),
  // Bytes a decode-and-encode round trip would change: a byte-order mark, CRLF, a lone CR,
  // no final newline, and a byte that is not UTF-8. Opened, never compiled (not included).
  'scripts/notes.bespoke': b64('\xef\xbb\xbf# notes\r\nline two\rline three \xff'),
  'scripts/art/lamp.png': b64('\x89PNG\r\n\x1a\nnot really an image'),
  // Never read by the Studio at all.
  'README.md': b64('# fixture\n'),
  'zig-out/bin/ignored.bespoke': b64('scene Nope:\n'),
};

async function run(pageUrl) {
  const child = spawn(chrome, [
    '--headless=new', '--no-sandbox', '--disable-gpu',
    '--remote-debugging-port=0', `--user-data-dir=${profile}`, 'about:blank',
  ], { stdio: ['ignore', 'ignore', 'pipe'] });
  child.stderr.on('data', (chunk) => { stderr += chunk; });
  child.on('error', (error) => { stderr += error.message; });

  try {
    const portFile = path.join(profile, 'DevToolsActivePort');
    const port = await waitFor('Chrome DevTools port', () => {
      if (!fs.existsSync(portFile)) return null;
      return Number(fs.readFileSync(portFile, 'utf8').split('\n', 1)[0]) || null;
    }, CHROME_START_TIMEOUT_MS);
    const target = await waitFor('blank page target', async () => {
      const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      return targets.find((item) => item.type === 'page');
    }, CHROME_START_TIMEOUT_MS);
    const cdp = new Cdp(target.webSocketDebuggerUrl);
    await cdp.open();
    await cdp.send('Runtime.enable');
    await cdp.send('Page.enable');
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 800, deviceScaleFactor: 1, mobile: false });

    const evaluate = async (expression) => {
      const result = await cdp.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
      if (result.exceptionDetails) {
        throw new Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text);
      }
      return result.result.value;
    };
    const state = () => evaluate('window.bespokeStudio && window.bespokeStudio.state()');
    const load = async (label) => {
      await cdp.send('Page.navigate', { url: pageUrl });
      // The state is read after the compiler settles: read before, it could still say loading.
      return waitFor(`${label}: Studio ready`, async () => {
        const s = await state();
        if (!s || !s.ready || !(await evaluate('window.bespokeStudio.compilerReady()'))) return null;
        return state();
      });
    };
    const centre = (selector) => evaluate(`(() => {
      const el = document.querySelector(${JSON.stringify(selector)});
      if (!el) return null;
      const b = el.getBoundingClientRect();
      return { x: b.left + b.width / 2, y: b.top + b.height / 2 };
    })()`);
    const mouse = (type, at, button = 'left', buttons = 0, modifiers = 0) => cdp.send('Input.dispatchMouseEvent', {
      type, x: at.x, y: at.y, button, buttons, modifiers, clickCount: type === 'mouseMoved' ? 0 : 1, pointerType: 'mouse',
    });
    const click = async (selector) => {
      const at = await waitFor(`${selector} on screen`, () => centre(selector));
      await mouse('mousePressed', at, 'left', 1);
      await mouse('mouseReleased', at, 'left', 0);
    };
    const key = async (keyName, code, vk, modifiers = 0) => {
      await cdp.send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: keyName, code, windowsVirtualKeyCode: vk, modifiers });
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key: keyName, code, windowsVirtualKeyCode: vk, modifiers });
    };
    const requester = (title) => waitFor(`requester "${title}"`, async () => ((await state()).requester === title ? true : null));
    const noRequester = () => waitFor('requester to close', async () => ((await state()).requester === null ? true : null));

    // 1. Start.
    let s = await load('start');
    if (s.compiler.state !== 'ready' || s.fault || s.faults.length) throw new Error(`start: ${JSON.stringify(s)}`);
    if (!s.windows.includes('project')) throw new Error('start: no Project window');
    if (s.windows.includes('about')) throw new Error('start: About opened by default on startup');
    await evaluate('window.bespokeStudio.openAbout()');
    await waitFor('About window opened', async () => ((await state()).windows.includes('about') ? true : null));
    const aboutFits = await evaluate(`(() => { const b = document.querySelector('[data-window="about"] .body'); return b.scrollHeight <= b.clientHeight; })()`);
    if (!aboutFits) throw new Error('the About window cuts its text off');
    // Resizing About wider dynamically re-wraps its lines into fewer rows.
    const aboutLinesBefore = await evaluate(`document.querySelectorAll('[data-window="about"] .body .line').length`);
    await evaluate(`(() => {
      const w = document.querySelector('[data-window="about"]');
      const s = w.querySelector('.g-size');
      const r = s.getBoundingClientRect();
      s.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 2, clientY: r.top + 2 }));
      s.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 200, clientY: r.top + 2 }));
      s.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 200, clientY: r.top + 2 }));
      return true;
    })()`);
    const aboutLinesAfter = await evaluate(`document.querySelectorAll('[data-window="about"] .body .line').length`);
    if (aboutLinesAfter >= aboutLinesBefore) throw new Error(`About did not reflow on resize (${aboutLinesBefore} -> ${aboutLinesAfter})`);
    console.log(`ok  workspace up, compiler ready, About stays closed at start, fits its text, and reflows on resize (${aboutLinesBefore} -> ${aboutLinesAfter} lines)`);

    // A click anywhere on a window raises it, not only on the windows that raise themselves:
    // the bar and the body take the same path (P51-01).
    const topWindow = () => evaluate("(() => { const ws = [...document.querySelectorAll('.area > .win')]; if (!ws.length) return null; return ws.map((w) => [w, Number(w.style.zIndex) || 0]).sort((a, b) => b[1] - a[1])[0][0].dataset.window; })()");
    if ((await topWindow()) !== 'about') throw new Error(`start: About is not in front (${await topWindow()})`);
    await click('[data-window="project"] .bar .title');
    await waitFor('a click on the project bar raises it', async () => ((await topWindow()) === 'project' ? true : null));
    await click('[data-window="about"] .body');
    await waitFor('a click on the About body raises it', async () => ((await topWindow()) === 'about' ? true : null));
    await click('[data-window="about"] .g-depth');
    await waitFor('the Depth gadget sends About behind', async () => ((await topWindow()) === 'project' ? true : null));
    await click('[data-window="about"] .bar .title');
    await waitFor('a click after Depth raises About again', async () => ((await topWindow()) === 'about' ? true : null));
    console.log('ok  a click on a window raises it: the project bar, the About body, and again after Depth');

    // Bottom status bar and open-window tab tracker (.bbar): lists open windows, raises on click,
    // and shows compiler/project status.
    const tabsOpen = await evaluate("[...document.querySelectorAll('.bbar-tabs [data-tab]')].map((b) => b.dataset.tab)");
    if (!tabsOpen.includes('project') || !tabsOpen.includes('about')) {
      throw new Error(`bottom bar missing tabs: ${JSON.stringify(tabsOpen)}`);
    }
    await click('.bbar-tabs [data-tab="project"]');
    await waitFor('tab click raises project', async () => ((await topWindow()) === 'project' ? true : null));
    const projTabSelected = await evaluate("document.querySelector('.bbar-tabs [data-tab=\"project\"]').classList.contains('selected')");
    if (!projTabSelected) throw new Error('active tab was not marked selected');
    await click('.bbar-tabs [data-tab="about"]');
    await waitFor('tab click raises about', async () => ((await topWindow()) === 'about' ? true : null));
    const statusText = await evaluate("document.querySelector('.bbar-status').textContent.trim()");
    if (!statusText) throw new Error('bottom status bar is empty');
    console.log(`ok  bottom bar tracks open windows (${tabsOpen.join(', ')}) and shows status (${statusText})`);

    // Windows cannot be resized smaller than the buttons they hold.
    const projClip = await evaluate(`(() => {
      const w = document.querySelector('[data-window="project"]');
      const s = w.querySelector('.g-size');
      const r = s.getBoundingClientRect();
      s.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 2, clientY: r.top + 2 }));
      s.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, button: 0, pointerId: 1, clientX: r.left - 400, clientY: r.top - 400 }));
      s.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, button: 0, pointerId: 1, clientX: r.left - 400, clientY: r.top - 400 }));
      const wr = w.getBoundingClientRect();
      const btns = [...w.querySelectorAll('.row .gad')];
      const clipped = btns.filter((b) => {
        const br = b.getBoundingClientRect();
        return br.right > wr.right + 1 || br.bottom > wr.bottom + 1;
      }).map((b) => b.textContent);
      // Restore the Project window back to its starting size so later layout-persistence checks start unshrunk.
      const r2 = s.getBoundingClientRect();
      s.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, pointerId: 1, clientX: r2.left + 2, clientY: r2.top + 2 }));
      s.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 2, clientY: r.top + 2 }));
      s.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, button: 0, pointerId: 1, clientX: r.left + 2, clientY: r.top + 2 }));
      return clipped;
    })()`);
    if (projClip.length) throw new Error(`Project window shrank past its buttons: ${JSON.stringify(projClip)}`);
    console.log('ok  windows clamp resize to keep their buttons inside');

    // 2. Open and save without edits.
    await evaluate(WRITE_FIXTURE(VALID));
    const before = await evaluate(SNAPSHOT);
    await delay(20);
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    s = await state();
    if (!s.result || !s.result.valid || s.project.main !== 'scripts/main.bespoke') throw new Error(`open: ${JSON.stringify(s)}`);
    const opened = s.project.files.map((f) => f.path).sort();
    const expected = ['scripts/art/lamp.png', 'scripts/main.bespoke', 'scripts/notes.bespoke', 'scripts/rooms/yard.bespoke'];
    if (JSON.stringify(opened) !== JSON.stringify(expected)) throw new Error(`open read ${opened.join(', ')}`);
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const saved = await evaluate('window.__save');
    if (saved.written !== 0 || saved.changed.length) throw new Error(`save: ${JSON.stringify(saved)}`);
    const after = await evaluate(SNAPSHOT);
    for (const [p, was] of Object.entries(before)) {
      const now = after[p];
      if (!now || now.b64 !== was.b64) throw new Error(`save changed the bytes of ${p}`);
      if (now.modified !== was.modified) throw new Error(`save wrote ${p} (modified ${was.modified} -> ${now.modified})`);
    }
    if (Object.keys(after).length !== Object.keys(before).length) throw new Error('save added or removed files');
    console.log(`ok  open and save without edits: ${Object.keys(before).length} files byte-identical and unwritten`);

    // A folder with nothing the Studio reads replaces nothing: the open project stays, and the
    // author is told why (D-193).
    await evaluate(WRITE_FIXTURE({ 'README.md': b64('# nothing here\n') }));
    // Not awaited: the open ends in a requester, so the evaluate would never settle.
    await evaluate(`${PROJECT_DIR}.then((d) => { window.bespokeStudio.openDirectory(d); return true; })`);
    await requester('Open');
    s = await state();
    if (!s.project || s.project.main !== 'scripts/main.bespoke') throw new Error(`an empty folder replaced the project: ${JSON.stringify(s.project)}`);
    await key('Escape', 'Escape', 27);
    await noRequester();
    console.log('ok  a folder with no scripts leaves the open project in place');

    // Text typed in a script window and not applied is not thrown away by opening another
    // project: the Studio asks first, and Cancel keeps the project and the text.
    await evaluate(WRITE_FIXTURE(VALID));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    await evaluate("window.bespokeStudio.openScript('scripts/rooms/yard.bespoke', 1, 0, { edit: true }); true");
    await evaluate("window.bespokeStudio.scriptText('scripts/rooms/yard.bespoke', 'scene Yard:\\n'); true");
    await evaluate(`${PROJECT_DIR}.then((d) => { window.bespokeStudio.openDirectory(d); return true; })`);
    await requester('Open');
    await key('Escape', 'Escape', 27);
    await noRequester();
    if (!(await state()).windows.includes('script:scripts/rooms/yard.bespoke')) throw new Error('Cancel closed the script window');
    const keptText = await evaluate("window.bespokeStudio.scriptState('scripts/rooms/yard.bespoke').text");
    if (!String(keptText).startsWith('scene Yard:')) throw new Error(`Cancel lost the unapplied text: ${JSON.stringify(keptText)}`);
    // The window's own close prompt still offers to lose the text, so the fixture can move on.
    await evaluate("document.querySelector('[data-window=\"script:scripts/rooms/yard.bespoke\"] .g-close').click(); true");
    await requester('scripts/rooms/yard.bespoke');
    await click('.req-buttons .gad');
    await noRequester();
    console.log('ok  unapplied script text survives a cancelled open, and closing the window asks');

    // 3. A project that does not compile.
    await evaluate(WRITE_FIXTURE({ ...VALID, 'scripts/rooms/yard.bespoke': b64('scene Yard:\n  cast: Walker\n\nroutine Stroll(Walker):\n  walk Walker to\n') }));
    await evaluate(`${PROJECT_DIR}.then((d) => { window.bespokeStudio.openDirectory(d); return true; })`);
    await requester('Script check');
    s = await state();
    const r = s.result;
    if (r.valid || r.file !== 'scripts/rooms/yard.bespoke' || r.line !== 6 || r.kind !== 'UnexpectedToken') {
      throw new Error(`broken project diagnostic: ${JSON.stringify(r)}`);
    }
    if (!s.windows.includes('diagnostics')) throw new Error('broken project: no Diagnostics window');
    await click('.req-buttons .gad');
    await waitFor('script window', async () => ((await state()).windows.includes('script:scripts/rooms/yard.bespoke') ? true : null));
    const marked = await evaluate("document.querySelector('[data-window=\"script:scripts/rooms/yard.bespoke\"] .mark .sr').textContent");
    if (!/^6\b/.test(marked)) throw new Error(`script window marked ${JSON.stringify(marked)}`);
    console.log(`ok  broken project opens: ${r.file}:${r.line}:${r.column} ${r.kind}, line ${r.line} shown`);

    // The held menu: secondary button down on the workspace, across to Project, down to an
    // item, release. The About window was open from the start; close it so the pick shows.
    await evaluate("document.querySelector('[data-window=\"about\"] .g-close').click(); true");
    await waitFor('About closed', async () => (!(await state()).windows.includes('about') ? true : null));
    if (await evaluate("document.querySelector('.bbar-tabs [data-tab=\"about\"]') !== null")) {
      throw new Error('closed About window still has a tab in .bbar-tabs');
    }
    const desk = { x: 1000, y: 700 };
    await mouse('mouseMoved', desk);
    await mouse('mousePressed', desk, 'right', 2);
    await waitFor('menu strip', () => evaluate("document.querySelector('.sbar.menus-open') !== null"));
    const title = await centre('.strip .m-title');
    await mouse('mouseMoved', title, 'none', 2);
    const item = await waitFor('About item', () => evaluate(`(() => {
      const el = [...document.querySelectorAll('.m-title.open .m-item')].find((b) => b.dataset.gadget === 'about');
      if (!el) return null;
      const b = el.getBoundingClientRect();
      return { x: b.left + b.width / 2, y: b.top + b.height / 2 };
    })()`));
    await mouse('mouseMoved', item, 'none', 2);
    await mouse('mouseReleased', item, 'right', 0);
    await waitFor('About from the held menu', async () => ((await state()).windows.includes('about') ? true : null));
    if (await evaluate("document.querySelector('.sbar.menus-open') !== null")) throw new Error('menu strip stayed open');
    console.log('ok  held secondary-button menu picks About the Studio');

    // A command key re-checks; Escape answers the requester with its last gadget.
    await key('k', 'KeyK', 75, 2);
    await requester('Script check');
    await key('Escape', 'Escape', 27);
    await noRequester();
    console.log('ok  Ctrl K checks again; Escape closes the requester');

    // Play on a project that does not compile shows the check's diagnostic and runs nothing.
    await evaluate('window.bespokeStudio.play(); true');
    await requester('Script check');
    await key('Escape', 'Escape', 27);
    await noRequester();
    s = await state();
    if (s.play.status !== 'idle' || s.windows.includes('play')) throw new Error(`broken play: ${JSON.stringify(s.play)}`);
    console.log('ok  Play on a broken project shows its diagnostic and starts nothing');

    // 6. Play. A real-time project first: the clock runs on its own, Pause holds it, Step
    // moves it one tick.
    await evaluate(WRITE_FIXTURE(VALID));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    const toolbarOk = await evaluate(`(() => {
      const bar = document.querySelector('[role="toolbar"]');
      const proj = document.querySelector('[data-window="project"]');
      if (!bar || bar.hidden || !proj) return false;
      const inProj = proj.querySelector('[data-gadget="check"]');
      const ids = ['check', 'play', 'art', 'rooms', 'cast', 'dilemmas', 'dialogue', 'save', 'open-folder', 'tool-float'];
      return !inProj && ids.every((id) => {
        const g = bar.querySelector('[data-gadget="' + id + '"]');
        return g && !g.disabled;
      });
    })()`);
    if (!toolbarOk) throw new Error('tools did not move cleanly to top toolbar');
    await click('[role="toolbar"] [data-gadget="tool-float"]');
    const floatedOk = await evaluate(`(() => {
      const bar = document.querySelector('[role="toolbar"]');
      const win = document.querySelector('[data-window="tools"]');
      return Boolean(bar && bar.hidden && win && win.querySelector('[data-gadget="play"]') && win.querySelector('[data-gadget="tool-dock"]'));
    })()`);
    if (!floatedOk) throw new Error('tools did not float into its own window');
    await click('[data-window="tools"] [data-gadget="tool-dock"]');
    const dockedOk = await evaluate(`(() => {
      const bar = document.querySelector('[role="toolbar"]');
      const win = document.querySelector('[data-window="tools"]');
      return Boolean(bar && !bar.hidden && !win);
    })()`);
    if (!dockedOk) throw new Error('tools did not dock back to top bar');
    await click('[role="toolbar"] [data-gadget="play"]');
    await waitFor('the yard running', async () => {
      const p = (await state()).play;
      return p.status === 'running' && p.tick >= 3 ? p : null;
    });
    await click('[data-window="play"] [data-gadget="play-pause"]');
    await delay(200);
    const held = (await state()).play.tick;
    await delay(1200);
    if ((await state()).play.tick !== held) throw new Error('Pause did not stop the clock');
    await click('[data-window="play"] [data-gadget="play-step"]');
    await waitFor('one step', async () => ((await state()).play.tick === held + 1 ? true : null));
    await click('[data-window="play"] [data-gadget="play-pause"]');
    await waitFor('the clock again', async () => ((await state()).play.tick > held + 2 ? true : null));
    if ((await state()).play.title !== 'Play scripts/main.bespoke') throw new Error(`play title: ${(await state()).play.title}`);
    console.log(`ok  a real-time game plays in its own module, titled with its script; Pause holds tick ${held}, Step moves one`);

    // The Sunken Vault, PNG art and all, on its turn clock: a typed command is one turn.
    await evaluate(WRITE_FIXTURE(VAULT));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    s = await state();
    if (!s.result || !s.result.valid) throw new Error(`vault check: ${JSON.stringify(s.result)}`);
    await click('[role="toolbar"] [data-gadget="play"]');
    const playing = await waitFor('the Vault running', async () => {
      const p = (await state()).play;
      return p.status === 'running' && p.runs === 2 ? p : null;
    });
    await delay(300);
    const painted = await evaluate(`(() => {
      const c = document.querySelector('[data-window="play"] canvas');
      const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
      const seen = new Set();
      for (let i = 0; i < d.length; i += 4 * 97) seen.add((d[i] << 16) | (d[i + 1] << 8) | d[i + 2]);
      return seen.size;
    })()`);
    if (painted < 8) throw new Error(`the play frame shows ${painted} colours`);
    const turn = (await state()).play.tick;
    await click('[data-window="play"] .bar');
    await key('Enter', 'Enter', 13);
    for (const ch of 'look') await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch, code: `Key${ch.toUpperCase()}`, windowsVirtualKeyCode: ch.toUpperCase().charCodeAt(0) });
    await key('Enter', 'Enter', 13);
    await waitFor('a turn for "look"', async () => ((await state()).play.tick > turn ? true : null));
    await click('[data-window="play"] [data-gadget="play-hint"]');
    await click('[data-window="play"] [data-gadget="play-state"]');
    await click('[data-window="play"] [data-gadget="play-state"]');
    if ((await state()).play.status !== 'running') throw new Error(`gadgets: ${JSON.stringify((await state()).play)}`);
    console.log(`ok  the Vault plays from its PNGs (${painted} colours sampled); "look" took turn ${turn} to ${(await state()).play.tick}; Hint, State`);

    await evaluate('window.bespokeStudio.playBytes([0x42, 0x53, 0x50, 0x4b, 9, 9]); true');
    await requester('Play');
    await key('Escape', 'Escape', 27);
    await noRequester();
    s = await state();
    if (s.play.status !== 'failed' || !s.play.failure || s.compiler.state !== 'ready') throw new Error(`refused package: ${JSON.stringify(s.play)}`);
    console.log(`ok  a refused package: requester (${s.play.failure}), Studio still ready`);

    await click('[data-window="play"] [data-gadget="play-run"]');
    await waitFor('the Vault again', async () => ((await state()).play.status === 'running' ? true : null));
    await evaluate("window.bespokeStudio.playTrap('test trap'); true");
    await waitFor('fault panel', async () => ((await state()).fault ? true : null));
    s = await state();
    if (s.play.status !== 'stopped' || !/test trap/.test(s.play.failure)) throw new Error(`trap: ${JSON.stringify(s.play)}`);
    await click('.fault');
    await waitFor('fault panel to close', async () => (!(await state()).fault ? true : null));
    const rechecked = await evaluate('window.bespokeStudio.check().then((r) => r && r.valid)');
    if (!rechecked) throw new Error('the compiler did not check after the game trapped');
    const runsBefore = (await state()).play.runs;
    await click('[data-window="play"] [data-gadget="play-run"]');
    const again = await waitFor('a fresh play module', async () => {
      const p = (await state()).play;
      return p.status === 'running' && p.runs === runsBefore + 1 ? p : null;
    });
    await evaluate("document.querySelector('[data-window=\"play\"] .g-close').click(); true");
    await waitFor('Play closed', async () => (!(await state()).windows.includes('play') ? true : null));
    console.log(`ok  a trap mid-run: fault panel, Studio checks on, Run starts a fresh module (run ${again.runs})`);

    // 7. The pixel editor on the Vault.
    await evaluate(WRITE_FIXTURE(VAULT));
    await delay(20);
    const vaultBefore = await evaluate(SNAPSHOT);
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    await evaluate('window.bespokeStudio.openArt().then(() => true)');
    s = await state();
    if (!s.windows.includes('art') || !s.paint.images.length || !s.paint.palette) throw new Error(`art listing: ${JSON.stringify(s.paint)}`);
    const sheet = s.paint.images.find((i) => i.file);
    await evaluate(`window.bespokeStudio.openImage(${JSON.stringify(sheet.name)}).then(() => true)`);
    const paintWin = `[data-window="paint:${sheet.name}"]`;
    // The sheet must fit the paint view at the window's default size: an editor whose rows grow
    // past the window hides the picture behind a scrollbar, so the panel is held to it here.
    const fit = await evaluate(`(() => {
      const v = document.querySelector('${paintWin} .paint-view');
      const c = document.querySelector('${paintWin} .paint-canvas');
      const r = c.getBoundingClientRect();
      const rows = [...v.parentElement.children].map((e) => String(e.className || e.tagName).split(' ')[0] + ':' + Math.round(e.getBoundingClientRect().height)).join(' ');
      const panel = [...v.parentElement.children].find((e) => e.querySelector && e.querySelector('[data-gadget="remap-"]'));
      const kids = panel ? [...panel.children].map((e) => (e.textContent || '?').slice(0, 12) + ':' + Math.round(e.getBoundingClientRect().width)).join(' ') : '';
      return { vw: v.clientWidth, vh: v.clientHeight, sw: v.scrollWidth, sh: v.scrollHeight, cw: Math.round(r.width), ch: Math.round(r.height), rows, kids };
    })()`);
    if (fit.sw > fit.vw + 1 || fit.sh > fit.vh + 1) {
      throw new Error(`the ${fit.cw}x${fit.ch} sheet overflows the ${fit.vw}x${fit.vh} paint view (content ${fit.sw}x${fit.sh}); rows ${fit.rows}); panel ${fit.kids}`);
    }
    console.log(`ok  the ${fit.cw}x${fit.ch} sheet fits the ${fit.vw}x${fit.vh} paint view at the window's default size, ${fit.sh <= fit.vh ? 'with no' : 'with a'} scrollbar`);
    const was = await evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, 0, 0)`);
    // A palette colour other than the pixel's own.
    const swatchIndex = await evaluate(`(() => {
      const list = [...document.querySelectorAll('${paintWin} .swatch')];
      const want = ${JSON.stringify(was)};
      return list.findIndex((b) => b.getAttribute('aria-label') !== 'Colour ' + want.slice(0, 3).join(' '));
    })()`);
    if (swatchIndex < 0) throw new Error('no other palette colour to paint with');
    await click(`${paintWin} [data-gadget="colour:${swatchIndex}"]`);
    await waitFor('colour chosen', async () => ((await state()).paint.editors[0].tool === 'pencil' ? true : null));
    const colour = (await state()).paint.editors[0].colour;
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 0, 0, 'pencil')`);
    const now = await evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, 0, 0)`);
    if (JSON.stringify(now) !== JSON.stringify([...colour, 255])) throw new Error(`painted ${JSON.stringify(now)}, wanted ${JSON.stringify(colour)}`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('undo', async () => (JSON.stringify(await evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, 0, 0)`)) === JSON.stringify(was) ? true : null));
    s = await state();
    if (s.project.files.find((f) => f.path === sheet.file).dirty) throw new Error('undo to the opened pixels left the file marked edited');
    await click(`${paintWin} [data-gadget="redo"]`);
    await waitFor('redo', async () => ((await state()).project.files.find((f) => f.path === sheet.file).dirty ? true : null));
    // P52-01: the right button paints the second colour, which a right-click on a swatch sets,
    // and the left button keeps the colour it had.
    const sw2 = await evaluate(`(() => {
      const list = [...document.querySelectorAll('${paintWin} .swatch')];
      const i = list.findIndex((b) => !b.classList.contains('selected'));
      if (i < 0) return null;
      const r = list[i].getBoundingClientRect();
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    })()`);
    if (!sw2) throw new Error('no second palette colour for the right button');
    await mouse('mousePressed', sw2, 'right', 2);
    await mouse('mouseReleased', sw2, 'right', 0);
    const two = await waitFor('the right colour set by a right-click', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.colour2 ? ed : null;
    });
    if (JSON.stringify(two.colour) !== JSON.stringify(colour)) throw new Error(`the right-click moved the left colour: ${JSON.stringify(two.colour)}`);
    const beforeRight = await evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, 1, 0)`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 1, 0, 'pencil', 2)`);
    const rightPainted = await evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, 1, 0)`);
    if (JSON.stringify(rightPainted) !== JSON.stringify([...two.colour2, 255])) throw new Error(`the right button painted ${JSON.stringify(rightPainted)}, wanted ${JSON.stringify(two.colour2)}`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the right-button stroke undone', async () => (JSON.stringify(await evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, 1, 0)`)) === JSON.stringify(beforeRight) ? true : null));
    console.log('ok  two buttons: a right-click on a swatch sets the second colour, and the right button paints it while the left keeps its own');

    // P52-02: brush sizes 1, 2, 3, 5, and 8, a dotted setting, and a footprint cursor that shows
    // what the next click covers. A stroke at each size paints exactly its footprint.
    const sheetEd = (await state()).paint.editors.find((e) => e.name === sheet.name);
    const [bw, bh] = sheetEd.size;
    // A pixel that does not already hold the brush's colour, with room for the largest footprint
    // and its ring: painting the colour that is already there would take no undo step at size 1.
    const blankAt = await evaluate(`(() => {
      const want = ${JSON.stringify([...colour, 255])};
      for (let y = 6; y <= ${bh} - 7; y += 1) {
        for (let x = 6; x <= ${bw} - 7; x += 1) {
          const p = window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, x, y);
          if (p && (p[3] !== want[3] || p[0] !== want[0] || p[1] !== want[1] || p[2] !== want[2])) return [x, y];
        }
      }
      return null;
    })()`);
    if (!blankAt) throw new Error(`${sheet.name} is already the brush's colour everywhere`);
    const [bx, by] = blankAt;
    const origin = (n) => -Math.floor((n - 1) / 2);
    const patchAt = (x, y, w, h) => evaluate(`window.bespokeStudio.pixelsAt(${JSON.stringify(sheet.name)}, ${x}, ${y}, ${w}, ${h})`);
    const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
    const brushNow = async () => {
      const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
      if (!e) throw new Error('the editor closed');
      return e.brush;
    };
    const undoDepth = async () => (await state()).paint.editors.find((e) => e.name === sheet.name).undo;
    for (const n of [1, 2, 3, 5, 8]) {
      await click(`${paintWin} [data-gadget="brush:${n}"]`);
      const brush = await waitFor(`brush ${n}`, async () => ((await brushNow()).size === n ? true : null));
      if (brush && (await brushNow()).dotted) throw new Error(`brush ${n} started dotted`);
      const o = origin(n);
      const x0 = bx + o;
      const y0 = by + o;
      const before = await patchAt(x0 - 1, y0 - 1, n + 2, n + 2);
      const depth = await undoDepth();
      await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${bx}, ${by}, 'pencil')`);
      // A stroke that wrote nothing would take no undo step, and the undo below would then pop
      // an earlier edit instead; the step count catches that here, by size.
      const grew = await undoDepth();
      if (grew !== depth + 1) throw new Error(`brush ${n} added ${grew - depth} undo steps`);
      const after = await patchAt(x0 - 1, y0 - 1, n + 2, n + 2);
      for (let j = 0; j < after.length; j += 1) {
        for (let i = 0; i < after[j].length; i += 1) {
          // The footprint is the square; the 9-pixel ring around it is untouched.
          const inside = i >= 1 && i <= n && j >= 1 && j <= n;
          const want = inside ? [...colour, 255] : before[j][i];
          if (!same(after[j][i], want)) throw new Error(`brush ${n}: pixel ${x0 - 1 + i},${y0 - 1 + j} is ${JSON.stringify(after[j][i])}, wanted ${JSON.stringify(want)}`);
        }
      }
      await click(`${paintWin} [data-gadget="undo"]`);
      await waitFor(`brush ${n} undone`, async () => (same(await patchAt(x0 - 1, y0 - 1, n + 2, n + 2), before) ? true : null));
    }
    console.log('ok  brush sizes 1, 2, 3, 5, and 8 each paint exactly their square footprint and nothing around it, and one undo takes the footprint back');

    // Dotted keeps the checker's own pixels, anchored to the sheet, so an 8-pixel brush dithers.
    await click(`${paintWin} [data-gadget="brush:8"]`);
    await waitFor('brush 8', async () => ((await brushNow()).size === 8 ? true : null));
    await click(`${paintWin} [data-gadget="brush-dotted"]`);
    await waitFor('the dotted setting', async () => ((await brushNow()).dotted ? true : null));
    const o8 = origin(8);
    const dx0 = bx + o8;
    const dy0 = by + o8;
    const dotBefore = await patchAt(dx0, dy0, 8, 8);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${bx}, ${by}, 'pencil')`);
    const dotAfter = await patchAt(dx0, dy0, 8, 8);
    let written = 0;
    for (let j = 0; j < 8; j += 1) {
      for (let i = 0; i < 8; i += 1) {
        const skip = ((dx0 + i) + (dy0 + j)) & 1;
        const want = skip ? dotBefore[j][i] : [...colour, 255];
        if (!same(dotAfter[j][i], want)) throw new Error(`dotted: ${dx0 + i},${dy0 + j} is ${JSON.stringify(dotAfter[j][i])}, wanted ${JSON.stringify(want)}`);
        if (!skip && !same(dotAfter[j][i], dotBefore[j][i])) written += 1;
      }
    }
    // Some of the checker's pixels already held the colour, so only that it wrote something is
    // fixed here; the loop above fixes which pixels may change and that the other 32 may not.
    if (!written) throw new Error('the dotted brush painted nothing');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the dotted stroke undone', async () => (same(await patchAt(dx0, dy0, 8, 8), dotBefore) ? true : null));
    await click(`${paintWin} [data-gadget="brush-dotted"]`);
    await waitFor('the dense setting', async () => ((await brushNow()).dotted ? null : true));
    console.log(`ok  the dotted setting paints only the checker's pixels of an 8-pixel footprint (${written} wrote), leaves the other 32 as they were, and one undo takes them back`);

    // Every painting tool uses the same brush: the Eraser takes a 3x3 footprint too, and the
    // footprint cursor over the sheet covers exactly the pixels the next click would paint.
    await click(`${paintWin} [data-gadget="brush:3"]`);
    await waitFor('brush 3', async () => ((await brushNow()).size === 3 ? true : null));
    // A block of colour first, so the Eraser has something to erase: an eraser stroke over
    // transparent pixels writes nothing, and so takes no undo step.
    const solid = await patchAt(bx - 1, by - 1, 3, 3);
    const depth3 = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${bx}, ${by}, 'pencil')`);
    if (await undoDepth() !== depth3 + 1) throw new Error('the 3x3 block took no undo step');
    const painted3 = await patchAt(bx - 1, by - 1, 3, 3);
    for (const row of painted3) for (const p of row) if (!same(p, [...colour, 255])) throw new Error(`a 3x3 brush painted ${JSON.stringify(p)}`);
    await click(`${paintWin} [data-gadget="tool:eraser"]`);
    const depthE = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${bx}, ${by}, 'eraser')`);
    if (await undoDepth() !== depthE + 1) throw new Error('the Eraser took no undo step');
    const erased = await patchAt(bx - 1, by - 1, 3, 3);
    for (const row of erased) for (const p of row) if (p[3] !== 0) throw new Error(`the Eraser left ${JSON.stringify(p)} in its 3x3 footprint`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the erased block and the block back', async () => (same(await patchAt(bx - 1, by - 1, 3, 3), solid) ? true : null));
    await click(`${paintWin} [data-gadget="tool:pencil"]`);
    await click(`${paintWin} [data-gadget="brush:5"]`);
    await waitFor('brush 5', async () => ((await brushNow()).size === 5 ? true : null));
    const canvasBox = await evaluate(`(() => {
      const r = document.querySelector('${paintWin} .paint-canvas').getBoundingClientRect();
      return { l: r.left, t: r.top, w: r.width, h: r.height };
    })()`);
    const cursorBox = () => evaluate(`(() => {
      const k = document.querySelector('${paintWin} .paint-cursor');
      const r = k.getBoundingClientRect();
      return { l: r.left, t: r.top, w: r.width, h: r.height, hidden: k.hidden, dotted: k.classList.contains('dotted') };
    })()`);
    const per = canvasBox.w / bw;
    const near = (got, want, what) => { if (Math.abs(got - want) > 1.5) throw new Error(`${what}: ${got}, wanted ${want}`); };
    await mouse('mouseMoved', { x: canvasBox.l + (bx + 0.5) * per, y: canvasBox.t + (by + 0.5) * per });
    const cur = await waitFor('the footprint cursor', async () => { const c = await cursorBox(); return c.hidden ? null : c; });
    near(cur.w, 5 * per, 'the cursor is five pixels wide');
    near(cur.h, 5 * per, 'the cursor is five pixels tall');
    near(cur.l, canvasBox.l + (bx - 2) * per, 'the cursor starts two pixels left of the pointer');
    near(cur.t, canvasBox.t + (by - 2) * per, 'the cursor starts two pixels above the pointer');
    if (cur.dotted) throw new Error('the dense cursor shows as dotted');
    // The readout names the pixel the pointer is over, and clears off the sheet.
    const readout = () => evaluate(`document.querySelector('${paintWin} .paint-xy').textContent`);
    const shown = await readout();
    if (shown !== `${bx}, ${by}`) throw new Error(`the readout says ${JSON.stringify(shown)}, wanted "${bx}, ${by}"`);
    // Off the sheet the cursor goes, and back over it, it returns.
    const over = { x: canvasBox.l + (bx + 0.5) * per, y: canvasBox.t + (by + 0.5) * per };
    await mouse('mouseMoved', desk);
    await waitFor('the cursor hidden off the sheet', async () => ((await cursorBox()).hidden ? true : null));
    if (await readout() !== '--, --') throw new Error(`the readout off the sheet says ${JSON.stringify(await readout())}`);
    await mouse('mouseMoved', over);
    await waitFor('the cursor back on the sheet', async () => { const c = await cursorBox(); return c.hidden ? null : c; });
    // A dotted brush shows the checker it paints, at the same footprint.
    await click(`${paintWin} [data-gadget="brush-dotted"]`);
    await waitFor('the dotted setting', async () => ((await brushNow()).dotted ? true : null));
    await mouse('mouseMoved', over);
    const dottedCur = await waitFor('the dotted footprint cursor', async () => { const c = await cursorBox(); return c.dotted && !c.hidden ? c : null; });
    near(dottedCur.w, 5 * per, 'the dotted cursor is still five pixels wide');
    await click(`${paintWin} [data-gadget="brush-dotted"]`);
    await waitFor('the dense setting again', async () => ((await brushNow()).dotted ? null : true));
    console.log('ok  the Eraser paints the same 3x3 footprint, the footprint cursor covers the 5 pixels the next click paints, and its readout names that pixel, clears off the sheet, and shows the checker when dotted');

    // P52-03: the Grab tool takes a box of the sheet as the brush, stamps it where it lands, and a
    // brush size restores the square brush. The source is a 3x3 of at least two colours, with one
    // pixel erased first, so a stamp of it can be told from a square of one colour and the grab's
    // transparency has something to keep.
    const src3 = await evaluate(`(() => {
      for (let y = 6; y <= ${bh} - 7; y += 1) {
        for (let x = 6; x <= ${bw} - 7; x += 1) {
          if (Math.abs(x + 1 - ${bx}) <= 4 && Math.abs(y + 1 - ${by}) <= 4) continue;
          let ok = true;
          const seen = new Set();
          for (let j = 0; j < 3 && ok; j += 1) {
            for (let i = 0; i < 3 && ok; i += 1) {
              const p = window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, x + i, y + j);
              if (!p || p[3] === 0) ok = false;
              else seen.add(p.join(','));
            }
          }
          if (ok && seen.size >= 2) return [x, y];
        }
      }
      return null;
    })()`);
    if (!src3) throw new Error(`${sheet.name} has no 3x3 of two opaque colours to pick up`);
    const [gx, gy] = src3;
    const at3 = (x, y) => ({ x: canvasBox.l + (x + 0.5) * per, y: canvasBox.t + (y + 0.5) * per });
    const sourceBefore = await patchAt(gx, gy, 3, 3);
    const targetBefore = await patchAt(bx - 1, by - 1, 3, 3);
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await waitFor('brush 1', async () => ((await brushNow()).size === 1 ? true : null));
    await click(`${paintWin} [data-gadget="tool:eraser"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${gx + 1}, ${gy + 1}, 'eraser')`);
    // Drag the box: press on its first pixel, over to its last, release.
    await click(`${paintWin} [data-gadget="tool:grab"]`);
    await mouse('mousePressed', at3(gx, gy), 'left', 1);
    await mouse('mouseMoved', at3(gx + 1, gy + 1), 'left', 1);
    await mouse('mouseMoved', at3(gx + 2, gy + 2), 'left', 1);
    await mouse('mouseReleased', at3(gx + 2, gy + 2), 'left', 0);
    const picked = await waitFor('the picked-up brush', async () => {
      const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
      return e && e.brush.custom ? e : null;
    });
    if (picked.brush.custom.w !== 3 || picked.brush.custom.h !== 3) throw new Error(`picked up ${picked.brush.custom.w}x${picked.brush.custom.h}`);
    if (JSON.stringify(picked.brush.custom.from) !== JSON.stringify([gx, gy])) throw new Error(`picked up from ${JSON.stringify(picked.brush.custom.from)}, wanted ${gx},${gy}`);
    if (picked.tool !== 'pencil') throw new Error(`the grab left the ${picked.tool} tool`);
    // The strip names one brush at a time: no size claims to be the chosen brush while one is
    // picked up.
    const markedSizes = () => evaluate(`[...document.querySelectorAll('${paintWin} [data-gadget^="brush:"]')]
      .filter((b) => b.classList.contains('selected') || b.getAttribute('aria-pressed') === 'true')
      .map((b) => b.dataset.gadget)`);
    const stillMarked = await markedSizes();
    if (stillMarked.length) throw new Error(`a picked-up brush still shows ${stillMarked.join(', ')} as chosen`);
    // The brush's own pixels, hole and all, as the sheet holds them now.
    const grabbed = await patchAt(gx, gy, 3, 3);
    const markDepth = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${bx}, ${by})`);
    if (await undoDepth() !== markDepth + 1) throw new Error('a picked-up stamp took no undo step');
    const stamped = await patchAt(bx - 1, by - 1, 3, 3);
    for (let j = 0; j < 3; j += 1) {
      for (let i = 0; i < 3; i += 1) {
        // The erased pixel of the grab paints nothing, so its target keeps what it held.
        const want = i === 1 && j === 1 ? targetBefore[j][i] : grabbed[j][i];
        if (!same(stamped[j][i], want)) throw new Error(`the stamp at ${bx - 1 + i},${by - 1 + j} is ${JSON.stringify(stamped[j][i])}, wanted ${JSON.stringify(want)}`);
      }
    }
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the stamp undone', async () => (same(await patchAt(bx - 1, by - 1, 3, 3), targetBefore) ? true : null));
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the grab hole undone', async () => (same(await patchAt(gx, gy, 3, 3), sourceBefore) ? true : null));
    console.log('ok  a 3x3 grab stamps its own pixels identically, its erased pixel paints nothing, and one undo removes the stamp');

    // A brush size drops the picked-up brush, and the footprint cursor is the square again.
    await click(`${paintWin} [data-gadget="brush:5"]`);
    await waitFor('the square brush back', async () => {
      const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
      return e && e.brush.size === 5 && !e.brush.custom ? e : null;
    });
    await mouse('mouseMoved', at3(bx, by));
    const squareCur = await waitFor('the square cursor again', async () => { const c = await cursorBox(); return c.hidden ? null : c; });
    near(squareCur.w, 5 * per, 'the square cursor is five pixels wide again');
    const oneSize = await markedSizes();
    if (JSON.stringify(oneSize) !== JSON.stringify(['brush:5'])) throw new Error(`the strip marks ${JSON.stringify(oneSize)} after a size, wanted brush:5`);
    console.log('ok  a brush size drops the picked-up brush and the 5-pixel square cursor comes back, and the strip marks one brush at a time');

    // P52-04: line, curve, box, filled box, ellipse, and filled ellipse, each dragged with a live
    // outline and written as one undo step on release; Escape abandons one, and Shift squares a box
    // and locks a line to 45 degrees. The box is the acceptance: its outline, pixel for pixel.
    const shapeRect = { x0: bx - 4, y0: by - 3, x1: bx + 4, y1: by + 3 };
    const paint = [...colour, 255];
    const here = (x, y) => evaluate(`window.bespokeStudio.pixelAt(${JSON.stringify(sheet.name)}, ${x}, ${y})`);
    const pickTool = async (tool) => {
      await click(`${paintWin} [data-gadget="tool:${tool}"]`);
      await waitFor(`the ${tool} tool`, async () => {
        const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
        return e && e.tool === tool ? e : null;
      });
    };
    const dragShape = async (tool, from, to, shift = false) => {
      await pickTool(tool);
      const box = await evaluate(`(() => {
        const r = document.querySelector('${paintWin} .paint-canvas').getBoundingClientRect();
        return { l: r.left, t: r.top, per: r.width / ${bw} };
      })()`);
      const pt = (x, y) => ({ x: box.l + (x + 0.5) * box.per, y: box.t + (y + 0.5) * box.per });
      const mods = shift ? 8 : 0;
      await mouse('mousePressed', pt(from[0], from[1]), 'left', 1, mods);
      await mouse('mouseMoved', pt(to[0], to[1]), 'left', 1, mods);
      await mouse('mouseReleased', pt(to[0], to[1]), 'left', 0, mods);
    };
    const frame = () => patchAt(shapeRect.x0 - 1, shapeRect.y0 - 1, 11, 9);
    const frameBefore = await frame();
    const shapeDepth = await undoDepth();
    // The box: the drag previews, writes nothing until release, and lands on its outline itself.
    await pickTool('box');
    await mouse('mousePressed', at3(shapeRect.x0, shapeRect.y0), 'left', 1);
    await mouse('mouseMoved', at3(shapeRect.x1, shapeRect.y1), 'left', 1);
    const live = await waitFor('the shape being dragged', async () => {
      const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
      return e && e.shape ? e.shape : null;
    });
    if (live.kind !== 'box' || JSON.stringify(live.to) !== JSON.stringify([shapeRect.x1, shapeRect.y1])) throw new Error(`the drag is ${JSON.stringify(live)}`);
    if (!same(await frame(), frameBefore)) throw new Error('a dragged shape wrote into the sheet before its release');
    if (await undoDepth() !== shapeDepth) throw new Error('a dragged shape took an undo step before its release');
    await mouse('mouseReleased', at3(shapeRect.x1, shapeRect.y1), 'left', 0);
    const boxAfter = await frame();
    for (let j = 0; j < 9; j += 1) {
      for (let i = 0; i < 11; i += 1) {
        const x = shapeRect.x0 - 1 + i;
        const y = shapeRect.y0 - 1 + j;
        const edge = (y === shapeRect.y0 || y === shapeRect.y1) && x >= shapeRect.x0 && x <= shapeRect.x1;
        const side = (x === shapeRect.x0 || x === shapeRect.x1) && y >= shapeRect.y0 && y <= shapeRect.y1;
        const want = edge || side ? paint : frameBefore[j][i];
        if (!same(boxAfter[j][i], want)) throw new Error(`the box at ${x},${y} is ${JSON.stringify(boxAfter[j][i])}, wanted ${JSON.stringify(want)}`);
      }
    }
    if (await undoDepth() !== shapeDepth + 1) throw new Error('the box did not take exactly one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the box undone', async () => (same(await frame(), frameBefore) ? true : null));
    console.log('ok  a box previews for its whole drag, lands on its outline pixel for pixel, and one undo takes it back');

    // Escape: the drag is abandoned, so no pixel is written and no undo step is taken.
    await pickTool('fellipse');
    await mouse('mousePressed', at3(shapeRect.x0, shapeRect.y0), 'left', 1);
    await mouse('mouseMoved', at3(shapeRect.x1, shapeRect.y1), 'left', 1);
    await waitFor('a shape under the pointer', async () => {
      const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
      return e && e.shape ? true : null;
    });
    await key('Escape', 'Escape', 27);
    await waitFor('the shape abandoned', async () => {
      const e = (await state()).paint.editors.find((q) => q.name === sheet.name);
      return e && !e.shape ? true : null;
    });
    await mouse('mouseReleased', at3(shapeRect.x1, shapeRect.y1), 'left', 0);
    if (!same(await frame(), frameBefore)) throw new Error('Escape left pixels in the sheet');
    if (await undoDepth() !== shapeDepth) throw new Error('Escape left an undo step');
    console.log('ok  Escape abandons a dragged shape: no pixel, no undo step, the sheet where it was');

    // Shift: an 8x2 box drag lands as an 8x8 square, and a 4x3 line drag as 45 degrees.
    const corners = [[shapeRect.x0 + 8, shapeRect.y0], [shapeRect.x0, shapeRect.y0 + 8], [shapeRect.x0 + 8, shapeRect.y0 + 8]];
    const cornersBefore = [];
    for (const [x, y] of corners) cornersBefore.push(await here(x, y));
    await dragShape('box', [shapeRect.x0, shapeRect.y0], [shapeRect.x0 + 8, shapeRect.y0 + 2], true);
    for (const [x, y] of corners) {
      if (!same(await here(x, y), paint)) throw new Error(`the Shift box has no corner at ${x},${y}`);
    }
    if (same(await here(shapeRect.x0 + 4, shapeRect.y0 + 4), paint)) throw new Error('the Shift box is filled');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the Shift box undone', async () => {
      for (let i = 0; i < corners.length; i += 1) if (!same(await here(corners[i][0], corners[i][1]), cornersBefore[i])) return null;
      return true;
    });
    const lineSpot = [shapeRect.x0 + 4, shapeRect.y0 + 3];
    const lineSpotBefore = await here(lineSpot[0], lineSpot[1]);
    const diagBefore = await here(shapeRect.x0 + 4, shapeRect.y0 + 4);
    await dragShape('line', [shapeRect.x0, shapeRect.y0], lineSpot, true);
    for (let k = 0; k <= 4; k += 1) {
      if (!same(await here(shapeRect.x0 + k, shapeRect.y0 + k), paint)) throw new Error(`the 45-degree line is missing its step at ${k}`);
    }
    if (same(await here(lineSpot[0], lineSpot[1]), paint)) throw new Error('the Shift line did not snap to 45 degrees');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the Shift line undone', async () => (same(await here(shapeRect.x0 + 4, shapeRect.y0 + 4), diagBefore) ? true : null));
    console.log('ok  Shift squares a box and locks a line to a 45-degree step');

    // Filled shapes cover their interior; the outline ones leave it alone.
    await dragShape('fbox', [shapeRect.x0, shapeRect.y0], [shapeRect.x1, shapeRect.y1]);
    if (!same(await here(bx, by), paint)) throw new Error('the filled box left its centre');
    // The canvas, not just the sheet: the release draws the pixels it wrote, so the shape is still
    // there when the canvas is drawn again and a fill shows as a fill, not as its drag's outline.
    const onCanvas = async (x, y) => {
      const c = await evaluate(`window.bespokeStudio.shownAt(${JSON.stringify(sheet.name)}, ${x}, ${y})`);
      return Boolean(c) && c[0] === paint[0] && c[1] === paint[1] && c[2] === paint[2] && c[3] === 255;
    };
    if (!await onCanvas(bx, by)) throw new Error('the filled box is in the sheet but the canvas still shows its drag preview');
    await click(`${paintWin} [data-gadget="grid"]`);
    await click(`${paintWin} [data-gadget="grid"]`);
    if (!await onCanvas(bx, by)) throw new Error('the filled box left the canvas when it was drawn again');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the filled box undone', async () => (same(await frame(), frameBefore) ? true : null));
    await dragShape('ellipse', [shapeRect.x0, shapeRect.y0], [shapeRect.x1, shapeRect.y1]);
    if (same(await here(bx, by), paint)) throw new Error('the ellipse filled its centre');
    for (const [x, y] of [[shapeRect.x0, by], [shapeRect.x1, by], [bx, shapeRect.y0], [bx, shapeRect.y1]]) {
      if (!same(await here(x, y), paint)) throw new Error(`the ellipse misses its rim at ${x},${y}`);
    }
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the ellipse undone', async () => (same(await frame(), frameBefore) ? true : null));
    await dragShape('fellipse', [shapeRect.x0, shapeRect.y0], [shapeRect.x1, shapeRect.y1]);
    if (!same(await here(bx, by), paint)) throw new Error('the filled ellipse left its centre');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the filled ellipse undone', async () => (same(await frame(), frameBefore) ? true : null));
    console.log('ok  a filled box and a filled ellipse cover their interiors, the canvas shows the fill after a redraw, and the ellipse outline leaves its centre alone');

    // The curve bends away from the straight line between its corners.
    await dragShape('curve', [shapeRect.x0, shapeRect.y0], [shapeRect.x1, shapeRect.y1]);
    const curvePatch = await frame();
    const curveSet = new Set();
    for (let j = 0; j < 9; j += 1) {
      for (let i = 0; i < 11; i += 1) {
        // Only pixels the stroke wrote: the art underneath may hold the same colour already.
        if (!same(curvePatch[j][i], paint) || same(curvePatch[j][i], frameBefore[j][i])) continue;
        curveSet.add(`${shapeRect.x0 - 1 + i},${shapeRect.y0 - 1 + j}`);
      }
    }
    const lineSet = new Set();
    {
      let x0 = shapeRect.x0;
      let y0 = shapeRect.y0;
      const x1 = shapeRect.x1;
      const y1 = shapeRect.y1;
      const dx = Math.abs(x1 - x0);
      const dy = -Math.abs(y1 - y0);
      const sx = x0 < x1 ? 1 : -1;
      const sy = y0 < y1 ? 1 : -1;
      let err = dx + dy;
      for (;;) {
        lineSet.add(`${x0},${y0}`);
        if (x0 === x1 && y0 === y1) break;
        const e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
      }
    }
    let offLine = 0;
    for (const p of curveSet) if (!lineSet.has(p)) offLine += 1;
    if (offLine < 3) throw new Error(`the curve wrote ${curveSet.size} pixels, only ${offLine} off the straight line`);
    if (!same(await here(shapeRect.x0, shapeRect.y0), paint) || !same(await here(shapeRect.x1, shapeRect.y1), paint)) throw new Error('the curve misses one of its ends');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the curve undone', async () => (same(await frame(), frameBefore) ? true : null));
    console.log(`ok  a curve bends off the straight line between its corners (${offLine} pixels off) and lands as one undo step`);

    // P52-05: the drawing modes choose their colours from the declared palette, so a stroke stays
    // inside it. The row is clear of the pixels the brush and shape sections used.
    if (bw < 60 || bh < 6) throw new Error(`the modes need a bigger sheet than ${bw}x${bh}`);
    const palCols = (await state()).paint.paletteColours;
    if (palCols.length < 5) throw new Error(`the palette lists ${palCols.length} colours, too few to step Shade twice`);
    const bandY = 2;
    const bandX = 20;
    const A = palCols[1];
    const B = palCols[2];
    const C = palCols[3];
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await waitFor('the palette colour for the modes', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && same(ed.colour, A) ? ed : null;
    });
    const modeNow = async () => (await state()).paint.editors.find((e) => e.name === sheet.name).mode;
    const pickMode = async (m) => {
      await click(`${paintWin} [data-gadget="mode:${m}"]`);
      await waitFor(`the ${m} mode`, async () => ((await modeNow()) === m ? true : null));
    };
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await waitFor('brush 1 for the modes', async () => ((await brushNow()).size === 1 ? true : null));
    // The shapes left the Curve tool chosen; the modes are the freehand brush's.
    await click(`${paintWin} [data-gadget="tool:pencil"]`);
    await waitFor('the pencil for the modes', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.tool === 'pencil' ? true : null;
    });
    const rowAt = (x, y, n) => patchAt(x, y, n, 1);

    // Dither: two neighbouring palette entries in a checker, anchored to the sheet.
    await pickMode('dither');
    const ditherBefore = await rowAt(bandX, bandY, 8);
    const ditherDepth = await undoDepth();
    await mouse('mousePressed', at3(bandX, bandY), 'left', 1);
    await mouse('mouseMoved', at3(bandX + 7, bandY), 'left', 1);
    await mouse('mouseReleased', at3(bandX + 7, bandY), 'left', 0);
    const pairSeen = new Set();
    for (let k = 0; k < 8; k += 1) {
      const want = ((bandX + k + bandY) & 1) ? B : A;
      const got = await here(bandX + k, bandY);
      if (!same(got, [...want, 255])) throw new Error(`the dither at ${bandX + k},${bandY} is ${JSON.stringify(got)}, wanted ${JSON.stringify(want)}`);
      pairSeen.add(got.slice(0, 3).join(','));
    }
    if (pairSeen.size !== 2) throw new Error(`the dither wrote ${pairSeen.size} colours instead of two neighbours`);
    if (await undoDepth() !== ditherDepth + 1) throw new Error('the dither stroke did not take one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the dither undone', async () => (same(await rowAt(bandX, bandY, 8), ditherBefore) ? true : null));

    // Shade: with full strip active on a declared palette, left darkens and right lightens by
    // luminance; with a Shift-clicked sub-range, Shade walks that ramp (A -> B -> C).
    await pickMode('color');
    const shadeX = bandX + 10;
    const shadeBefore = await here(shadeX, bandY);
    const luma = (c) => 299 * c[0] + 587 * c[1] + 114 * c[2];
    const byLuma = palCols.map((c, idx) => ({ idx, c, l: luma(c) })).sort((a, b) => a.l - b.l);
    const midLuma = byLuma[Math.floor(byLuma.length / 2)];
    await click(`${paintWin} [data-gadget="colour:${midLuma.idx}"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil')`);
    await pickMode('shade');
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil', 0)`);
    const darkened = await here(shadeX, bandY);
    if (luma(darkened) >= midLuma.l) throw new Error(`full-palette Shade left-click did not darken (${luma(darkened)} >= ${midLuma.l})`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil', 2)`);
    const lightened = await here(shadeX, bandY);
    if (luma(lightened) <= luma(darkened)) throw new Error(`full-palette Shade right-click did not lighten (${luma(lightened)} <= ${luma(darkened)})`);
    for (let u = 0; u < 3; u += 1) await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('full-palette shade undone', async () => (same(await here(shadeX, bandY), shadeBefore) ? true : null));

    // Sub-range Shade: Shift-click 1..3 steps A -> B -> C.
    const shiftCellAt = async (idx) => {
      const box = await evaluate(`(() => {
        const c = document.querySelectorAll('${paintWin} .swatch-cell')[${idx}];
        if (!c) return null;
        const r = c.getBoundingClientRect();
        return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
      })()`);
      if (!box) throw new Error(`no swatch cell ${idx}`);
      await mouse('mousePressed', box, 'left', 1, 8);
      await mouse('mouseReleased', box, 'left', 0, 8);
    };
    await shiftCellAt(1);
    await shiftCellAt(3);
    await pickMode('color');
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil')`);
    if (!same(await here(shadeX, bandY), [...A, 255])) throw new Error(`the shade test painted ${JSON.stringify(await here(shadeX, bandY))}, wanted ${JSON.stringify(A)}`);
    await pickMode('shade');
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil')`);
    if (!same(await here(shadeX, bandY), [...B, 255])) throw new Error('Shade did not step one entry along the palette');
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil')`);
    if (!same(await here(shadeX, bandY), [...C, 255])) throw new Error('Shade did not take a second step along the palette');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the second shade step undone', async () => (same(await here(shadeX, bandY), [...B, 255]) ? true : null));
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the first shade step undone', async () => (same(await here(shadeX, bandY), [...A, 255]) ? true : null));
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the shade test undone', async () => (same(await here(shadeX, bandY), shadeBefore) ? true : null));
    await click(`${paintWin} [data-gadget="bar:cycling"]`);
    await click(`${paintWin} [data-gadget="range-all"]`);

    // Smear: a four-pixel band of the chosen colour drags out to nine, carrying the colour the
    // brush just moved off.
    await pickMode('color');
    const smearX = bandX + 14;
    const smearBefore = await rowAt(smearX, bandY, 10);
    await mouse('mousePressed', at3(smearX, bandY), 'left', 1);
    await mouse('mouseMoved', at3(smearX + 3, bandY), 'left', 1);
    await mouse('mouseReleased', at3(smearX + 3, bandY), 'left', 0);
    await pickMode('smear');
    await mouse('mousePressed', at3(smearX + 3, bandY), 'left', 1);
    await mouse('mouseMoved', at3(smearX + 9, bandY), 'left', 1);
    await mouse('mouseReleased', at3(smearX + 9, bandY), 'left', 0);
    for (let k = 4; k <= 9; k += 1) {
      const got = await here(smearX + k, bandY);
      if (!same(got, [...A, 255])) throw new Error(`the smear left ${JSON.stringify(got)} at ${smearX + k},${bandY}`);
    }
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the smear undone', async () => {
      const row = await rowAt(smearX, bandY, 10);
      for (let k = 4; k < 10; k += 1) if (!same(row[0][k], smearBefore[0][k])) return null;
      return true;
    });
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the smear band undone', async () => (same(await rowAt(smearX, bandY, 10), smearBefore) ? true : null));

    // Replace: one entry onto another. The secondary colour is set to the next palette entry and
    // painted with the right button, then the left button's Replace maps it onto the primary colour.
    const sw2At = await evaluate(`(() => {
      const b = document.querySelectorAll('${paintWin} .swatch')[2];
      if (!b) return null;
      const r = b.getBoundingClientRect();
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    })()`);
    if (!sw2At) throw new Error('no third swatch to set the secondary colour with');
    await mouse('mousePressed', sw2At, 'right', 2);
    await mouse('mouseReleased', sw2At, 'right', 0);
    await waitFor('the secondary colour at the next entry', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && same(ed.colour2, B) ? ed : null;
    });
    const tintX = bandX + 26;
    const tintBefore = await here(tintX, bandY);
    const tintNeighbour = await here(tintX + 1, bandY);
    await pickMode('color');
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${tintX}, ${bandY}, 'pencil', 2)`);
    if (!same(await here(tintX, bandY), [...B, 255])) throw new Error('the replace test did not paint with the right button');
    const tintDepth = await undoDepth();
    await pickMode('replace');
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${tintX}, ${bandY}, 'pencil')`);
    if (!same(await here(tintX, bandY), [...A, 255])) throw new Error('Replace did not map the secondary colour onto the primary one');
    if (!same(await here(tintX + 1, bandY), tintNeighbour)) throw new Error('Replace painted a pixel that did not hold the secondary colour');
    if (await undoDepth() !== tintDepth + 1) throw new Error('the Replace stroke did not take one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the replace undone', async () => (same(await here(tintX, bandY), [...B, 255]) ? true : null));
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the replace test undone', async () => (same(await here(tintX, bandY), tintBefore) ? true : null));

    // Shade with a 3x3 drag on a sub-range steps each pixel once per stroke, and right-button Shade steps back.
    await shiftCellAt(1);
    await shiftCellAt(3);
    await pickMode('color');
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil')`);
    await click(`${paintWin} [data-gadget="brush:3"]`);
    await pickMode('shade');
    await mouse('mousePressed', at3(shadeX - 1, bandY), 'left', 1);
    await mouse('mouseMoved', at3(shadeX + 1, bandY), 'left', 1);
    await mouse('mouseReleased', at3(shadeX + 1, bandY), 'left', 0);
    if (!same(await here(shadeX, bandY), [...B, 255])) throw new Error(`3x3 Shade drag stepped to ${JSON.stringify(await here(shadeX, bandY))}, wanted B once`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${shadeX}, ${bandY}, 'pencil', 2)`);
    if (!same(await here(shadeX, bandY), [...A, 255])) throw new Error('right-button Shade did not step back to A');
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="range-all"]`);

    // Smear with a 3x3 brush across a transparent edge does not erase opaque pixels.
    await pickMode('color');
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${smearX}, ${bandY}, 'pencil')`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${smearX - 1}, ${bandY}, 'eraser')`);
    await click(`${paintWin} [data-gadget="tool:pencil"]`);
    await click(`${paintWin} [data-gadget="brush:3"]`);
    await pickMode('smear');
    await mouse('mousePressed', at3(smearX - 1, bandY), 'left', 1);
    await mouse('mouseMoved', at3(smearX + 1, bandY), 'left', 1);
    await mouse('mouseReleased', at3(smearX + 1, bandY), 'left', 0);
    const smeared = await here(smearX, bandY);
    if (smeared[3] !== 255) throw new Error('3x3 Smear from transparent air erased an opaque pixel');
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="undo"]`);

    // True Tint blends opaque pixels halfway toward the active colour and snaps to the palette.
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await pickMode('color');
    await click(`${paintWin} [data-gadget="colour:0"]`);
    const tintTarget = [bandX + 32, bandY];
    const tintOrig = await here(tintTarget[0], tintTarget[1]);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${tintTarget[0]}, ${tintTarget[1]}, 'pencil')`);
    await click(`${paintWin} [data-gadget="colour:4"]`);
    await pickMode('tint');
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${tintTarget[0]}, ${tintTarget[1]}, 'pencil')`);
    const tinted = await here(tintTarget[0], tintTarget[1]);
    if (same(tinted, [...palCols[0], 255])) throw new Error('Tint left the pixel unchanged');
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('true Tint undone', async () => (same(await here(tintTarget[0], tintTarget[1]), tintOrig) ? true : null));
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await pickMode('color');

    // The acceptance: every colour the sheet holds is one the palette declares.
    const palSet = new Set(palCols.map((c) => c.slice(0, 3).join(',')));
    const strays = (await evaluate(`window.bespokeStudio.sheetColours(${JSON.stringify(sheet.name)})`))
      .filter((c) => c[3] && !palSet.has(c.slice(0, 3).join(',')));
    if (strays.length) throw new Error(`the modes wrote ${JSON.stringify(strays)} outside the palette`);
    console.log(`ok  dither alternates two neighbouring palette entries in a checker, Shade steps one entry at a time, Smear carries the colour the brush moved off, Tint maps the secondary onto the primary colour, and the sheet holds only the palette's ${palSet.size} colours`);

    // P52-06: the palette panel. The strip numbers its entries, Shift-click picks a range, Remap
    // recolours pixels through the declared entries, and Spread and Mix are refused while the
    // script declares palette: (D-241). The pixels it works on sit clear of the modes' row.
    const panelCols = (await state()).paint.editors.find((e) => e.name === sheet.name).panelColours;
    if (!same(panelCols, palCols)) throw new Error(`the panel lists ${JSON.stringify(panelCols.slice(0, 3))}, the declared palette ${JSON.stringify(palCols.slice(0, 3))}`);
    const indices = await evaluate(`[...document.querySelectorAll('${paintWin} .swatch-cell .swatch-index')].map((s) => s.textContent)`);
    if (!same(indices, panelCols.map((_, i) => String(i)))) throw new Error(`the index ruler reads ${JSON.stringify(indices.slice(0, 8))}`);
    const shiftCell = async (win, i) => {
      const at = await waitFor(`swatch ${i}`, () => centre(`${win} [data-gadget="colour:${i}"]`));
      await mouse('mousePressed', at, 'left', 1, 8);
      await mouse('mouseReleased', at, 'left', 0, 8);
    };
    const primaryBefore = (await state()).paint.editors.find((e) => e.name === sheet.name).colour;
    await shiftCell(paintWin, 1);
    await shiftCell(paintWin, 2);
    const ranged = await waitFor('the panel range over entries 1-2', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.range.start === 1 && ed.range.len === 2 ? ed : null;
    });
    if (!same(ranged.colour, primaryBefore)) throw new Error('a Shift-click changed the primary colour');
    const rangeCells = await evaluate(`[...document.querySelectorAll('${paintWin} .swatch-cell')].map((c, i) => (c.classList.contains('in-range') ? i : null)).filter((i) => i !== null)`);
    if (!same(rangeCells, [1, 2])) throw new Error(`the marked range is ${JSON.stringify(rangeCells)}`);
    // The picker where the panel is the declaration: no list of its own to add to, so the pick must
    // not throw on a missing one (D-244). The readout is what a throw would leave unredrawn.
    const pickerStayed = await evaluate(`(() => {
      const el = document.querySelector('${paintWin} input[type="color"]');
      el.value = '#abcdef';
      el.dispatchEvent(new Event('input', { bubbles: true }));
      return el.isConnected;
    })()`);
    if (!pickerStayed) throw new Error('the colour picker detached during render()');
    const leftLine = await evaluate(`[...document.querySelectorAll('${paintWin} .line')].map((l) => l.textContent).find((t) => t.startsWith('Left')) || ''`);
    if (!/^Left #abcdef/.test(leftLine)) throw new Error(`a pick on a declared palette left the readout as ${JSON.stringify(leftLine)}`);
    if (!same((await state()).paint.editors.find((e) => e.name === sheet.name).panelColours, palCols)) throw new Error('a pick changed a declared palette');
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await waitFor('entry 1 as the brush colour again', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && same(ed.colour, A) ? ed : null;
    });

    // Remap: entries 1 and 2 swap, entry 3 stays, and one undo puts both back.
    const rp = bandX + 30;
    const D = panelCols[3];
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${rp}, ${bandY}, 'pencil')`);
    if (!same(await here(rp, bandY), [...A, 255])) throw new Error('the remap test did not paint entry 1');
    await click(`${paintWin} [data-gadget="colour:2"]`);
    await waitFor('entry 2 as the brush colour', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && same(ed.colour, B) ? ed : null;
    });
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${rp + 1}, ${bandY}, 'pencil')`);
    await click(`${paintWin} [data-gadget="colour:3"]`);
    await waitFor('entry 3 as the brush colour', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && same(ed.colour, D) ? ed : null;
    });
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${rp + 2}, ${bandY}, 'pencil')`);
    const remapDepth = await undoDepth();
    await click(`${paintWin} [data-gadget="remap+"]`);
    await waitFor('the remap swap', async () => (same(await here(rp, bandY), [...B, 255]) && same(await here(rp + 1, bandY), [...A, 255]) ? true : null));
    if (!same(await here(rp + 2, bandY), [...D, 255])) throw new Error('the remap recoloured a pixel outside its range');
    if (await undoDepth() !== remapDepth + 1) throw new Error('the remap did not take one undo step');
    const remapStrays = (await evaluate(`window.bespokeStudio.sheetColours(${JSON.stringify(sheet.name)})`))
      .filter((c) => c[3] && !palSet.has(c.slice(0, 3).join(',')));
    if (remapStrays.length) throw new Error(`the remap left ${JSON.stringify(remapStrays)} outside the palette`);
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('the remap undone', async () => (same(await here(rp, bandY), [...A, 255]) && same(await here(rp + 1, bandY), [...B, 255]) ? true : null));

    // Spread and Mix are refused here, name the declaration, and leave the sheet and the file alone.
    const beforeRefusal = await rowAt(rp, bandY, 3);
    const refusalDepth = await undoDepth();
    const refusalDirty = (await state()).project.files.find((f) => f.path === sheet.file).dirty;
    for (const [gadget, what] of [['spread', 'Spread'], ['mix', 'Mix']]) {
      await click(`${paintWin} [data-gadget="${gadget}"]`);
      await requester('Palette');
      const text = await evaluate(`document.querySelector('${paintWin} .req .req-text').textContent`);
      if (!new RegExp(`${what} writes`).test(text) || !/palette:/.test(text)) throw new Error(`the ${what} refusal reads ${JSON.stringify(text)}`);
      await key('Escape', 'Escape', 27);
      await noRequester();
    }
    if (!same(await rowAt(rp, bandY, 3), beforeRefusal)) throw new Error('a refused Spread or Mix touched the sheet');
    if (await undoDepth() !== refusalDepth) throw new Error('a refused Spread or Mix took an undo step');
    if ((await state()).project.files.find((f) => f.path === sheet.file).dirty !== refusalDirty) throw new Error('a refused Spread or Mix marked the file');
    await click(`${paintWin} [data-gadget="range-all"]`);
    await waitFor('the whole palette as the range', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.range.start === 0 && ed.range.len === panelCols.length ? true : null;
    });
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await waitFor('entry 1 as the brush colour again', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && same(ed.colour, A) ? ed : null;
    });
    console.log(`ok  the palette panel numbers its ${panelCols.length} entries, Shift-click picks 1-2, Remap swaps their pixels and leaves entry 3, and Spread and Mix refuse with the palette: declaration named`);

    // P52-07: colour cycling is a display rotation of the range. The canvas shows the range's colours
    // moving on, the sheet keeps the author's, and nothing is written, undone, or marked (D-245).
    const cycleEd = async () => (await state()).paint.editors.find((e) => e.name === sheet.name);
    const cycAt = async (name, x, y) => (await evaluate(`window.bespokeStudio.shownAt(${JSON.stringify(name)}, ${x}, ${y})`)).join(',');
    await shiftCell(paintWin, 1);
    await shiftCell(paintWin, 3);
    await waitFor('the cycling range over entries 1-3', async () => {
      const ed = await cycleEd();
      return ed && ed.range.start === 1 && ed.range.len === 3 ? true : null;
    });
    const cycDepth = await undoDepth();
    const cycDirty = (await state()).project.files.find((f) => f.path === sheet.file).dirty;
    await click(`${paintWin} [data-gadget="cycle"]`);
    await waitFor('the cycle running', async () => ((await cycleEd()).cycle.on ? true : null));
    const seenCyc = new Set();
    for (let i = 0; i < 24; i += 1) {
      seenCyc.add(await cycAt(sheet.name, rp, bandY));
      await delay(60);
    }
    const cycAllowed = new Set([A, B, D].map((c) => [...c, 255].join(',')));
    for (const c of seenCyc) if (!cycAllowed.has(c)) throw new Error(`the cycle showed ${c}, outside the range`);
    if (seenCyc.size < 2) throw new Error(`the cycle never moved the canvas off ${[...seenCyc][0]}`);
    if (!same(await here(rp, bandY), [...A, 255])) throw new Error('cycling changed the sheet');
    if (await undoDepth() !== cycDepth) throw new Error('cycling took an undo step');
    if ((await state()).project.files.find((f) => f.path === sheet.file).dirty !== cycDirty) throw new Error('cycling marked the file');
    await click(`${paintWin} [data-gadget="cycle"]`);
    await waitFor('the cycle stopped on the authored frame', async () => (same(await cycAt(sheet.name, rp, bandY), [...A, 255].join(',')) ? true : null));
    const rateWas = (await cycleEd()).cycle.rate;
    await click(`${paintWin} [data-gadget="cycle-rate"]`);
    await waitFor('the next cycle rate', async () => {
      const ed = await cycleEd();
      return ed && ed.cycle.rate !== rateWas ? ed.cycle.rate : null;
    });
    console.log('ok  cycling rotates the range\'s three colours on the canvas while the sheet keeps its own, stops on the authored frame, and takes no undo step, no sheet pixel, and no edited marker');

    // P52-08: a stencil confines every write, the locked colour cannot be painted over, and a matte
    // drops one colour of a grabbed brush (D-246).
    const maskEd = async () => (await state()).paint.editors.find((e) => e.name === sheet.name);
    const dragOnCanvas = async (from, to) => {
      const box = await evaluate(`(() => {
        const r = document.querySelector('${paintWin} .paint-canvas').getBoundingClientRect();
        return { l: r.left, t: r.top, per: r.width / ${bw} };
      })()`);
      const pt = (x, y) => ({ x: box.l + (x + 0.5) * box.per, y: box.t + (y + 0.5) * box.per });
      await mouse('mousePressed', pt(from[0], from[1]), 'left', 1);
      await mouse('mouseMoved', pt(to[0], to[1]), 'left', 1);
      await mouse('mouseReleased', pt(to[0], to[1]), 'left', 0);
    };
    await click(`${paintWin} [data-gadget="bar:stencils"]`);
    await click(`${paintWin} [data-gadget="stencil-box"]`);
    await dragOnCanvas([62, 8], [66, 10]);
    await waitFor('the box stencil', async () => {
      const ed = await maskEd();
      return ed && ed.stencil === 15 ? true : null;
    });
    const stencilDepth = await undoDepth();
    const outsidePatch = await patchAt(70, 8, 3, 3);
    await dragShape('fbox', [70, 8], [72, 10]);
    if (!same(await patchAt(70, 8, 3, 3), outsidePatch)) throw new Error('a shape outside the stencil changed a pixel');
    if (await undoDepth() !== stencilDepth) throw new Error('a shape outside the stencil took an undo step');
    const insidePatch = await patchAt(62, 8, 5, 3);
    await dragShape('fbox', [62, 8], [66, 10]);
    const insideAfter = await patchAt(62, 8, 5, 3);
    if (!insideAfter.some((row, j) => row.some((c, i) => !same(c, insidePatch[j][i])))) {
      throw new Error('a filled box inside the stencil wrote nothing');
    }
    if (await undoDepth() !== stencilDepth + 1) throw new Error('a filled box inside the stencil did not take one undo step');
    // Freehand adds to the stencil, and the mask follows the brush's footprint.
    await click(`${paintWin} [data-gadget="stencil-free"]`);
    await dragOnCanvas([70, 14], [74, 14]);
    const grown = await waitFor('the freehand stencil', async () => {
      const ed = await maskEd();
      return ed && ed.stencil > 15 ? ed.stencil : null;
    });
    if (grown < 20) throw new Error(`the freehand stencil covers ${grown} pixels, wanted at least 20`);
    const freeDepth = await undoDepth();
    await dragShape('fbox', [72, 16], [72, 16]);
    if (await undoDepth() !== freeDepth) throw new Error('a stroke outside the freehand stencil took an undo step');
    await dragShape('fbox', [72, 14], [72, 14]);
    if (await undoDepth() !== freeDepth + 1) throw new Error('a stroke inside the freehand stencil took no undo step');
    // Clearing the stencil lets the same stroke land again.
    await click(`${paintWin} [data-gadget="stencil-clear"]`);
    await waitFor('the stencil cleared', async () => {
      const ed = await maskEd();
      return ed && ed.stencil === 0 ? true : null;
    });
    const clearDepth = await undoDepth();
    await dragShape('fbox', [70, 8], [72, 10]);
    if (await undoDepth() !== clearDepth + 1) throw new Error('the stroke outside the cleared stencil took no undo step');
    await click(`${paintWin} [data-gadget="undo"]`);

    // The locked colour is the sheet's background: nothing paints over it, under any mode.
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await waitFor('entry 1 for the lock', async () => {
      const ed = await maskEd();
      return ed && same(ed.colour, A) ? true : null;
    });
    await click(`${paintWin} [data-gadget="lock"]`);
    const locked = await waitFor('the locked colour', async () => {
      const ed = await maskEd();
      return ed && ed.lock ? ed : null;
    });
    if (!same(locked.lock, A)) throw new Error(`the lock took ${JSON.stringify(locked.lock)}`);
    const lockPix = [rp, bandY];
    if (!same(await here(lockPix[0], lockPix[1]), [...A, 255])) throw new Error(`the lock test needs entry 1 at ${lockPix}`);
    await click(`${paintWin} [data-gadget="colour:2"]`);
    const lockDepth = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${lockPix[0]}, ${lockPix[1]}, 'pencil')`);
    if (!same(await here(lockPix[0], lockPix[1]), [...A, 255])) throw new Error('the locked colour was painted over');
    if (await undoDepth() !== lockDepth) throw new Error('a stroke on the locked colour took an undo step');
    await click(`${paintWin} [data-gadget="mode:dither"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${lockPix[0]}, ${lockPix[1]}, 'pencil')`);
    if (!same(await here(lockPix[0], lockPix[1]), [...A, 255])) throw new Error('a mode painted over the locked colour');
    await click(`${paintWin} [data-gadget="mode:color"]`);
    await click(`${paintWin} [data-gadget="lock"]`);
    await waitFor('the unlock', async () => {
      const ed = await maskEd();
      return ed && ed.lock === null ? true : null;
    });
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${lockPix[0]}, ${lockPix[1]}, 'pencil')`);
    await waitFor('the unlocked pixel painted', async () => (same(await here(lockPix[0], lockPix[1]), [...B, 255]) ? true : null));

    // The matte drops one colour of a grabbed brush: a 3x3 of entry 1 with its centre in entry 2.
    // The targets are painted in entry 3 first, so a centre that keeps its colour proves it was
    // skipped rather than painted in something the brush also holds.
    const mattePix = [96, 12];
    const plainPix = [96, 16];
    await click(`${paintWin} [data-gadget="colour:3"]`);
    await dragShape('fbox', mattePix, mattePix);
    await dragShape('fbox', plainPix, plainPix);
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await dragShape('fbox', [90, 12], [92, 14]);
    await click(`${paintWin} [data-gadget="colour:2"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 91, 13, 'pencil')`);
    await click(`${paintWin} [data-gadget="tool:grab"]`);
    await dragOnCanvas([90, 12], [92, 14]);
    await waitFor('the 3x3 grab', async () => {
      const ed = await maskEd();
      return ed && ed.brush.custom && ed.brush.custom.w === 3 ? true : null;
    });
    await click(`${paintWin} [data-gadget="matte"]`);
    const matteState = await waitFor('the matte', async () => {
      const ed = await maskEd();
      return ed && ed.matte ? ed : null;
    });
    if (!same(matteState.matte, B)) throw new Error(`the matte took ${JSON.stringify(matteState.matte)}`);
    if (!same(await here(mattePix[0], mattePix[1]), [...D, 255])) throw new Error(`the matte target is not entry 3: ${JSON.stringify(await here(mattePix[0], mattePix[1]))}`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${mattePix[0]}, ${mattePix[1]}, 'pencil')`);
    if (!same(await here(mattePix[0], mattePix[1]), [...D, 255])) throw new Error('the matted colour was stamped');
    if (!same(await here(mattePix[0] - 1, mattePix[1]), [...A, 255])) throw new Error('the matte dropped the whole brush instead of one colour');
    await click(`${paintWin} [data-gadget="matte"]`);
    await waitFor('the matte cleared', async () => {
      const ed = await maskEd();
      return ed && ed.matte === null ? true : null;
    });
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, ${plainPix[0]}, ${plainPix[1]}, 'pencil')`);
    if (!same(await here(plainPix[0], plainPix[1]), [...B, 255])) throw new Error('the stamp without a matte dropped its centre');
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await waitFor('the square brush back', async () => {
      const ed = await maskEd();
      return ed && !ed.brush.custom ? true : null;
    });
    console.log('ok  a stencil confines a filled box to its mask and leaves the pixels outside it, the locked colour survives a pencil and a mode, and the matte drops one colour of a grabbed brush');

    // P52-09: symmetry mirrors pencil, shapes, and stamps about the frame's centre (D-248).
    const symEd = async () => (await state()).paint.editors.find((e) => e.name === sheet.name);
    await click(`${paintWin} [data-gadget="sym-x"]`);
    await waitFor('Sym X on', async () => {
      const ed = await symEd();
      return ed && ed.sym && ed.sym.x && !ed.sym.y ? true : null;
    });
    const symCornersBefore = [await here(10, 12), await here(309, 12), await here(10, 167), await here(309, 167)];
    let symIdx = 1;
    let symCol = A;
    for (const [idx, col] of [[1, A], [2, B], [3, D]]) {
      if (!symCornersBefore.some((p) => same(p, [...col, 255]))) { symIdx = idx; symCol = col; break; }
    }
    await click(`${paintWin} [data-gadget="colour:${symIdx}"]`);
    const symDepth1 = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 10, 12, 'pencil')`);
    if (!same(await here(10, 12), [...symCol, 255]) || !same(await here(309, 12), [...symCol, 255])) {
      throw new Error('Sym X pencil did not mirror horizontally');
    }
    if (await undoDepth() !== symDepth1 + 1) throw new Error('Sym X pencil did not take one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('Sym X pencil undone', async () => (
      same(await here(10, 12), symCornersBefore[0]) && same(await here(309, 12), symCornersBefore[1]) ? true : null
    ));
    // Shapes mirror in one undo step too.
    const boxLeftBefore = await patchAt(14, 16, 3, 3);
    const boxRightBefore = await patchAt(303, 16, 3, 3);
    const symBoxDepth = await undoDepth();
    await dragShape('fbox', [14, 16], [16, 18]);
    const boxLeftAfter = await patchAt(14, 16, 3, 3);
    const boxRightAfter = await patchAt(303, 16, 3, 3);
    if (!same(boxLeftAfter[0][0], [...symCol, 255]) || !same(boxRightAfter[0][0], [...symCol, 255])) {
      throw new Error('Sym X filled box did not mirror');
    }
    if (await undoDepth() !== symBoxDepth + 1) throw new Error('Sym X filled box did not take one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('Sym X box undone', async () => (
      same(await patchAt(14, 16, 3, 3), boxLeftBefore) && same(await patchAt(303, 16, 3, 3), boxRightBefore) ? true : null
    ));
    // A grabbed 2x2 asymmetric brush stamps mirrored across the frame's X axis.
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await dragShape('fbox', [90, 12], [91, 13]);
    await click(`${paintWin} [data-gadget="colour:2"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 90, 12, 'pencil')`);
    await click(`${paintWin} [data-gadget="tool:grab"]`);
    await dragOnCanvas([90, 12], [91, 13]);
    await waitFor('the 2x2 grab for symmetry', async () => {
      const ed = await symEd();
      return ed && ed.brush.custom && ed.brush.custom.w === 2 ? true : null;
    });
    const stampDepth = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 20, 20, 'pencil')`);
    if (!same(await here(20, 20), [...B, 255]) || !same(await here(21, 20), [...A, 255])
        || !same(await here(299, 20), [...B, 255]) || !same(await here(298, 20), [...A, 255])) {
      throw new Error('Sym X custom brush stamp did not mirror its asymmetric pixels');
    }
    if (await undoDepth() !== stampDepth + 1) throw new Error('Sym X stamp did not take one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="brush:1"]`);
    await waitFor('the 1x1 brush restored after symmetry stamp', async () => {
      const ed = await symEd();
      return ed && !ed.brush.custom ? true : null;
    });
    // Both X and Y active mirrors into all four quadrants in one undo step.
    await click(`${paintWin} [data-gadget="colour:${symIdx}"]`);
    await click(`${paintWin} [data-gadget="sym-y"]`);
    await waitFor('Sym X and Sym Y on', async () => {
      const ed = await symEd();
      return ed && ed.sym && ed.sym.x && ed.sym.y ? true : null;
    });
    const quadDepth = await undoDepth();
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 10, 12, 'pencil')`);
    for (const [qx, qy] of [[10, 12], [309, 12], [10, 167], [309, 167]]) {
      if (!same(await here(qx, qy), [...symCol, 255])) throw new Error(`4-way symmetry missed (${qx}, ${qy})`);
    }
    if (await undoDepth() !== quadDepth + 1) throw new Error('4-way symmetry did not take one undo step');
    await click(`${paintWin} [data-gadget="undo"]`);
    await waitFor('4-way symmetry undone', async () => (
      same(await here(10, 12), symCornersBefore[0]) && same(await here(309, 167), symCornersBefore[3]) ? true : null
    ));
    // Sym Y alone mirrors vertically without touching the opposite X side.
    await click(`${paintWin} [data-gadget="sym-x"]`);
    await waitFor('Sym Y only', async () => {
      const ed = await symEd();
      return ed && ed.sym && !ed.sym.x && ed.sym.y ? true : null;
    });
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 10, 12, 'pencil')`);
    if (!same(await here(10, 12), [...symCol, 255]) || !same(await here(10, 167), [...symCol, 255])) {
      throw new Error('Sym Y pencil did not mirror vertically');
    }
    if (!same(await here(309, 12), symCornersBefore[1])) throw new Error('Sym Y mirrored horizontally when Sym X was off');
    await click(`${paintWin} [data-gadget="undo"]`);
    await click(`${paintWin} [data-gadget="sym-y"]`);
    await waitFor('symmetry off', async () => {
      const ed = await symEd();
      return ed && ed.sym && !ed.sym.x && !ed.sym.y ? true : null;
    });
    console.log('ok  Sym X, Sym Y, and both mirror pencil, shapes, and stamps about the frame centre in one undo step');

    // PNG export returns valid PNG bytes with the sheet's filename without touching project files.
    const pngExp = await evaluate(`(() => {
      const r = window.bespokeStudio.exportPng(${JSON.stringify(sheet.name)}, { download: false });
      return r ? { ok: r.ok, filename: r.filename, sig: Array.from(r.bytes.slice(0, 8)), len: r.bytes.length } : null;
    })()`);
    if (!pngExp || !pngExp.ok || pngExp.filename !== 'courtyard.png'
        || JSON.stringify(pngExp.sig) !== '[137,80,78,71,13,10,26,10]' || pngExp.len < 50) {
      throw new Error(`exportPng failed: ${JSON.stringify(pngExp)}`);
    }
    console.log(`ok  exportPng builds ${pngExp.filename} (${pngExp.len} bytes)`);

    // P52-12: Text tool stamps built-in 5x7 and 8x8 fonts at 1x and 2x in the chosen palette
    // colour as a floating stamp committed in one undo step.
    const textWin = `[data-window="paint-text:${sheet.name}"]`;
    const beforeText5 = await patchAt(10, 10, 11, 7);
    await click(`${paintWin} [data-gadget="colour:1"]`);
    const stampCol = (await state()).paint.editors.find((e) => e.name === sheet.name).colour;
    await click(`${paintWin} [data-gadget="tool:text"]`);
    await waitFor('text dialog open', async () => ((await state()).windows.includes(`paint-text:${sheet.name}`) ? true : null));
    await evaluate(`(() => {
      const el = document.querySelector('${textWin} input[name="text"]');
      el.value = 'Hi';
      el.dispatchEvent(new Event('input', { bubbles: true }));
      return true;
    })()`);
    await click(`${textWin} [data-gadget="tfont:5x7"]`);
    await click(`${textWin} [data-gadget="tscale:1"]`);
    await click(`${textWin} [data-gadget="text-stamp"]`);
    await waitFor('floating 5x7 text', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating && ed.floating.w === 11 && ed.floating.h === 7 ? ed : null;
    });
    const textBox = await evaluate(`(() => {
      const r = document.querySelector('${paintWin} .paint-canvas').getBoundingClientRect();
      return { l: r.left, t: r.top, per: r.width / ${bw} };
    })()`);
    const stampAt5 = { x: textBox.l + (10 + 5 + 0.5) * textBox.per, y: textBox.t + (10 + 3 + 0.5) * textBox.per };
    await mouse('mousePressed', stampAt5, 'left', 1);
    await mouse('mouseReleased', stampAt5, 'left', 0);
    await waitFor('5x7 text committed', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating === null ? ed : null;
    });
    const afterText5 = await patchAt(10, 10, 11, 7);
    const glyphH = await evaluate("window.bespokeStudio.fontGlyph('5x7', 'H')");
    const glyphI = await evaluate("window.bespokeStudio.fontGlyph('5x7', 'i')");
    for (let y = 0; y < 7; y += 1) {
      for (let x = 0; x < 11; x += 1) {
        const bit = x < 5 ? ((glyphH.cols[x] >> y) & 1) : x === 5 ? 0 : ((glyphI.cols[x - 6] >> y) & 1);
        const want = bit ? [...stampCol, 255] : beforeText5[y][x];
        if (!same(afterText5[y][x], want)) throw new Error(`5x7 text mismatch at (${x},${y}): got ${afterText5[y][x]}, want ${want}`);
      }
    }
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z removed 5x7 text stamp', async () => (same(await patchAt(10, 10, 11, 7), beforeText5) ? true : null));

    const beforeText8 = await patchAt(10, 10, 16, 16);
    await click(`${paintWin} [data-gadget="tool:text"]`);
    await waitFor('text dialog open for 8x8', async () => ((await state()).windows.includes(`paint-text:${sheet.name}`) ? true : null));
    await evaluate(`(() => {
      const el = document.querySelector('${textWin} input[name="text"]');
      el.value = 'A';
      el.dispatchEvent(new Event('input', { bubbles: true }));
      return true;
    })()`);
    await click(`${textWin} [data-gadget="tfont:8x8"]`);
    await click(`${textWin} [data-gadget="tscale:2"]`);
    await click(`${textWin} [data-gadget="text-stamp"]`);
    await waitFor('floating 8x8 2x text', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating && ed.floating.w === 16 && ed.floating.h === 16 ? ed : null;
    });
    const stampAt8 = { x: textBox.l + (10 + 7 + 0.5) * textBox.per, y: textBox.t + (10 + 7 + 0.5) * textBox.per };
    await mouse('mousePressed', stampAt8, 'left', 1);
    await mouse('mouseReleased', stampAt8, 'left', 0);
    await waitFor('8x8 2x text committed', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating === null ? ed : null;
    });
    const afterText8 = await patchAt(10, 10, 16, 16);
    const glyphA = await evaluate("window.bespokeStudio.fontGlyph('8x8', 'A')");
    for (let y = 0; y < 16; y += 1) {
      for (let x = 0; x < 16; x += 1) {
        const bit = (glyphA.rows[y >> 1] >> (7 - (x >> 1))) & 1;
        const want = bit ? [...stampCol, 255] : beforeText8[y][x];
        if (!same(afterText8[y][x], want)) throw new Error(`8x8 2x text mismatch at (${x},${y}): got ${afterText8[y][x]}, want ${want}`);
      }
    }
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z removed 8x8 2x text stamp', async () => (same(await patchAt(10, 10, 16, 16), beforeText8) ? true : null));
    console.log('ok  P52-12 Text: 5x7 1x and 8x8 2x stamps match font bitmaps in declared palette colour and undo in one step');

    // P52-13: Warps (rotate, scale, shear, perspective) on a floating selection with live preview,
    // nearest-neighbour sampling into declared colours, one-step commit, and Ctrl+Z undo.
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 10, 10, 'pencil')`);
    await click(`${paintWin} [data-gadget="colour:2"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 13, 11, 'pencil')`);
    const warpWin = `[data-window="paint-warp:${sheet.name}"]`;
    const beforeWarp = await patchAt(6, 6, 16, 16);
    await click(`${paintWin} [data-gadget="tool:select"]`);
    const selStart = { x: textBox.l + (10 + 0.5) * textBox.per, y: textBox.t + (10 + 0.5) * textBox.per };
    const selEnd = { x: textBox.l + (13 + 0.5) * textBox.per, y: textBox.t + (11 + 0.5) * textBox.per };
    await mouse('mousePressed', selStart, 'left', 1);
    await mouse('mouseMoved', selEnd, 'none', 1);
    await mouse('mouseReleased', selEnd, 'left', 0);
    await waitFor('4x2 selection for warp', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.sel && ed.sel.w === 4 && ed.sel.h === 2 ? ed : null;
    });
    const undoBeforeWarp = (await state()).paint.editors.find((e) => e.name === sheet.name).undo;
    await click(`${paintWin} [data-gadget="warp"]`);
    await waitFor('warp dialog open', async () => ((await state()).windows.includes(`paint-warp:${sheet.name}`) ? true : null));
    const setWarpField = (name, val) => evaluate(`(() => {
      const el = document.querySelector('${warpWin} input[name="${name}"]');
      el.value = '${val}';
      el.dispatchEvent(new Event('input', { bubbles: true }));
      return true;
    })()`);
    await setWarpField('angle', '90');
    await waitFor('90-degree rotation updates floating box to 2x4', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating && ed.floating.w === 2 && ed.floating.h === 4 ? ed : null;
    });
    if ((await state()).paint.editors.find((e) => e.name === sheet.name).undo !== undoBeforeWarp) {
      throw new Error('warp preview took an undo step');
    }
    if (!same(await patchAt(6, 6, 16, 16), beforeWarp)) {
      throw new Error('warp preview modified sheet pixels before Stamp');
    }
    await setWarpField('angle', '0');
    await setWarpField('sx', '2');
    await setWarpField('sy', '2');
    await setWarpField('shx', '0.5');
    await setWarpField('persp', '0.3');
    await waitFor('scale+shear+persp updates floating box', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating && ed.floating.w > 4 && ed.floating.h === 4 ? ed : null;
    });
    await click(`${warpWin} [data-gadget="warp-commit"]`);
    await waitFor('warped float stamped', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.floating === null && ed.undo === undoBeforeWarp + 1 ? ed : null;
    });
    const allowedVault = new Set(palCols.map((c) => c.slice(0, 3).join(',')));
    for (const c of await evaluate(`window.bespokeStudio.sheetColours(${JSON.stringify(sheet.name)})`)) {
      if (c[3] && !allowedVault.has(c.slice(0, 3).join(','))) {
        throw new Error(`warp wrote off-palette colour ${JSON.stringify(c)}`);
      }
    }
    if (!(await evaluate('window.bespokeStudio.check().then((r) => r && r.valid)'))) {
      throw new Error('bespoke check failed after warp');
    }
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z undid warp stamp', async () => (same(await patchAt(6, 6, 16, 16), beforeWarp) ? true : null));
    console.log('ok  P52-13 Warps: rotate, scale, shear, and perspective preview on float, stamp into declared palette, pass check, and undo in one step');

    // P52-14: Session-only opaque pixel layers composited to the flat PNG.
    const layerWin = `[data-window="paint-layers:${sheet.name}"]`;
    const beforeLayer12 = await here(12, 12);
    await click(`${paintWin} [data-gadget="bar:layers"]`);
    await click(`${paintWin} [data-gadget="layers"]`);
    await waitFor('layers dialog open', async () => ((await state()).windows.includes(`paint-layers:${sheet.name}`) ? true : null));
    if ((await state()).paint.editors.find((e) => e.name === sheet.name).layers.length !== 1) {
      throw new Error('expected 1 initial layer');
    }
    await click(`${layerWin} [data-gadget="layer-add"]`);
    await waitFor('added layer 2', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === sheet.name);
      return ed && ed.layers.length === 2 && ed.activeLayer === 1 ? ed : null;
    });
    await click(`${paintWin} [data-gadget="colour:1"]`);
    await evaluate(`window.bespokeStudio.paintAt(${JSON.stringify(sheet.name)}, 12, 12, 'pencil')`);
    await waitFor('painted (12,12) on layer 2', async () => (same(await here(12, 12), [...stampCol, 255]) ? true : null));
    await click(`.bbar-tabs [data-tab="paint-layers:${sheet.name}"]`);
    await waitFor('layers window raised', async () => ((await topWindow()) === `paint-layers:${sheet.name}` ? true : null));
    await click(`${layerWin} [data-gadget="layer-vis:1"]`);
    await waitFor('hidden layer 2 removes pixel from composited sheet', async () => (same(await here(12, 12), beforeLayer12) ? true : null));
    if (!(await evaluate('window.bespokeStudio.check().then((r) => r && r.valid)'))) {
      throw new Error('bespoke check failed with hidden layer');
    }
    await click(`${layerWin} [data-gadget="layer-vis:1"]`);
    await waitFor('shown layer 2 restores pixel', async () => (same(await here(12, 12), [...stampCol, 255]) ? true : null));
    await click(`${layerWin} [data-gadget="layer-down"]`);
    await waitFor('moved layer 2 under layer 1', async () => (same(await here(12, 12), beforeLayer12) ? true : null));
    await click(`${layerWin} [data-gadget="layer-up"]`);
    await waitFor('moved layer 2 back on top', async () => (same(await here(12, 12), [...stampCol, 255]) ? true : null));
    await click(`${layerWin} [data-gadget="layer-dup"]`);
    await waitFor('duplicated layer 2 -> 3 layers', async () => ((await state()).paint.editors.find((e) => e.name === sheet.name).layers.length === 3 ? true : null));
    await click(`${layerWin} [data-gadget="layer-merge"]`);
    await waitFor('merged down -> 2 layers', async () => ((await state()).paint.editors.find((e) => e.name === sheet.name).layers.length === 2 ? true : null));
    await click(`${layerWin} [data-gadget="layer-flatten"]`);
    await waitFor('flattened -> 1 layer', async () => ((await state()).paint.editors.find((e) => e.name === sheet.name).layers.length === 1 ? true : null));
    if (!same(await here(12, 12), [...stampCol, 255])) throw new Error('flattened layer lost painted pixel');
    if (!(await evaluate('window.bespokeStudio.check().then((r) => r && r.valid)'))) {
      throw new Error('bespoke check failed after flatten');
    }
    await click(`${layerWin} .g-close`);
    await waitFor('layers dialog closed', async () => (!(await state()).windows.includes(`paint-layers:${sheet.name}`) ? true : null));
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z undid flatten back to 2 layers', async () => ((await state()).paint.editors.find((e) => e.name === sheet.name).layers.length === 2 ? true : null));
    console.log('ok  P52-14 Layers: Add, paint, Show/Hide, Up/Down reorder, Dup, Merge, Flatten, and undo keep valid PNGs');

    // Partitioned dockable/undockable toolbars with top toggle menu (.paint-menu):
    await click(`${paintWin} [data-gadget="bar:animation"]`);
    const dockedBars = await evaluate(`[...document.querySelectorAll('${paintWin} [data-toolbar]')].map((el) => el.dataset.toolbar)`);
    for (const k of ['modes', 'stencils', 'animation', 'tools', 'layers', 'cycling']) {
      if (!dockedBars.includes(k)) throw new Error(`missing docked toolbar ${k}: ${JSON.stringify(dockedBars)}`);
    }
    await click(`${paintWin} [data-gadget="bar:stencils"]`);
    if (await evaluate(`document.querySelector('${paintWin} [data-toolbar="stencils"]') !== null`)) {
      throw new Error('bar:stencils toggle did not hide stencils toolbar');
    }
    await click(`${paintWin} [data-gadget="bar:stencils"]`);
    if (await evaluate(`document.querySelector('${paintWin} [data-toolbar="stencils"]') === null`)) {
      throw new Error('bar:stencils toggle did not show stencils toolbar');
    }
    await click(`${paintWin} [data-gadget="undock:stencils"]`);
    await waitFor('stencils toolbar undocked', async () => ((await state()).windows.includes(`paint-bar:stencils:${sheet.name}`) ? true : null));
    if (await evaluate(`document.querySelector('${paintWin} [data-toolbar="stencils"]') !== null`)) {
      throw new Error('undocked stencils toolbar still inside Paint window');
    }
    await click(`[data-window="paint-bar:stencils:${sheet.name}"] [data-gadget="lock"]`);
    await waitFor('undocked stencils lock toggles E.lock', async () => ((await state()).paint.editors.find((e) => e.name === sheet.name).lock !== null ? true : null));
    await click(`[data-window="paint-bar:stencils:${sheet.name}"] [data-gadget="lock"]`);
    await waitFor('undocked stencils lock clears E.lock', async () => ((await state()).paint.editors.find((e) => e.name === sheet.name).lock === null ? true : null));
    await click(`[data-window="paint-bar:stencils:${sheet.name}"] [data-gadget="dock:stencils"]`);
    await waitFor('stencils toolbar re-docked', async () => (!(await state()).windows.includes(`paint-bar:stencils:${sheet.name}`) ? true : null));
    if (await evaluate(`document.querySelector('${paintWin} [data-toolbar="stencils"]') === null`)) {
      throw new Error('re-docked stencils toolbar missing from Paint window');
    }
    for (const k of ['cycling', 'animation']) {
      await click(`${paintWin} [data-gadget="undock:${k}"]`);
      await waitFor(`${k} undocked`, async () => ((await state()).windows.includes(`paint-bar:${k}:${sheet.name}`) ? true : null));
      await click(`[data-window="paint-bar:${k}:${sheet.name}"] [data-gadget="dock:${k}"]`);
      await waitFor(`${k} re-docked`, async () => (!(await state()).windows.includes(`paint-bar:${k}:${sheet.name}`) ? true : null));
    }
    console.log('ok  partitioned toolbars (modes, stencils, animation, tools, layers, cycling) undock, act on the sheet, and re-dock');

    const checked = await evaluate('window.bespokeStudio.check().then((r) => r && r.valid)');
    if (!checked) throw new Error('the edited sheet does not check');
    const anim = await evaluate(`document.querySelector('${paintWin} [data-gadget="anim:0"]') !== null`);
    if (anim) {
      await click(`${paintWin} [data-gadget="anim:0"]`);
      await waitFor('animation preview', async () => ((await state()).paint.editors[0].frame !== null ? true : null));
    }
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const wrote = await evaluate('window.__save');
    if (wrote.written !== 1 || wrote.failed.length || wrote.changed.length) throw new Error(`paint save: ${JSON.stringify(wrote)}`);
    const vaultAfter = await evaluate(SNAPSHOT);
    for (const [p, before] of Object.entries(vaultBefore)) {
      const after = vaultAfter[p];
      if (p === sheet.file) {
        if (after.b64 === before.b64) throw new Error(`Save did not write ${p}`);
      } else if (!after || after.b64 !== before.b64 || after.modified !== before.modified) throw new Error(`Save touched ${p}`);
    }
    s = await state();
    if (s.project.files.some((f) => f.dirty)) throw new Error('files still marked edited after Save');
    // The command line compiles the saved project, PNG and all, when the CLI is built.
    const cli = path.join(root, 'zig-out', 'bin', 'bespoke');
    let cliNote = 'command line not built, not run';
    if (fs.existsSync(cli)) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-vault-'));
      try {
        for (const [p, f] of Object.entries(vaultAfter)) {
          fs.mkdirSync(path.dirname(path.join(dir, p)), { recursive: true });
          fs.writeFileSync(path.join(dir, p), Buffer.from(f.b64, 'base64'));
        }
        const run = spawnSync(cli, ['check', path.join(dir, 'main.bespoke')], { encoding: 'utf8' });
        if (run.status !== 0) throw new Error(`bespoke check on the saved Vault: ${run.stdout}${run.stderr}`);
        cliNote = 'bespoke check passes on the saved files';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    // The animation preview plays the script's own steps: a two-frame idle shows both frames.
    const LAMP_PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAwAAAAICAYAAADN5B7xAAAAHklEQVR4nGNgIAecmKbxHxmTrcGm4sR/ZDysNJACAPPNbhWGp3A1AAAAAElFTkSuQmCC';
    await evaluate(WRITE_FIXTURE({
      'main.bespoke': b64('scene Quay:\n  cast: Hero\n  props: Lamp\n  marks: Steps, Pier\n\nimage LampSheet from "art/lamp.png" frames 6x8\n\nsprite Lamp: LampSheet\n  idle: 0 for 12, 1 for 12\n\nroutine Walk(Hero):\n  walk Hero to Pier\n'),
      'art/lamp.png': LAMP_PNG,
    }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate("window.bespokeStudio.openImage('LampSheet').then(() => true)");
    await click('[data-window="paint:LampSheet"] [data-gadget="bar:animation"]');
    await click('[data-window="paint:LampSheet"] [data-gadget="anim:0"]');
    const seen = new Set();
    await waitFor('both idle frames in the preview', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === 'LampSheet');
      if (ed && ed.frame !== null) seen.add(ed.frame);
      return seen.size === 2 ? true : null;
    });
    console.log(`ok  pixel editor: painted ${sheet.file} (0,0) in a palette colour, undo/redo, Check uses it, Save wrote 1 file and touched no other; ${cliNote}; the preview plays frames 0 and 1`);

    // P52-05 with no declared palette: the modes choose among the colours the sheet itself held, so
    // a dither alternates two of them and the sheet's colour set does not grow.
    const lampWin = '[data-window="paint:LampSheet"]';
    const lampCols = await evaluate("window.bespokeStudio.sheetColours('LampSheet')");
    if ((await state()).paint.palette !== 0) throw new Error('LampSheet should declare no palette');
    if (lampCols.length < 2) throw new Error(`LampSheet holds ${lampCols.length} colour(s), too few to dither`);
    await click(`${lampWin} [data-gadget="brush:1"]`);
    await click(`${lampWin} [data-gadget="mode:dither"]`);
    const lampPx = (x, y) => evaluate(`window.bespokeStudio.pixelAt('LampSheet', ${x}, ${y})`);
    const lampPaint = (x, y) => evaluate(`window.bespokeStudio.paintAt('LampSheet', ${x}, ${y}, 'pencil')`);
    await lampPaint(1, 3);
    await lampPaint(2, 3);
    const lampPair = [await lampPx(1, 3), await lampPx(2, 3)];
    if (same(lampPair[0], lampPair[1])) throw new Error('dither painted one colour with no palette declared');
    const lampAllowed = new Set(lampCols.map((c) => c.slice(0, 3).join(',')));
    for (const c of await evaluate("window.bespokeStudio.sheetColours('LampSheet')")) {
      if (c[3] && !lampAllowed.has(c.slice(0, 3).join(','))) throw new Error(`dither wrote ${JSON.stringify(c)}, a colour LampSheet never held`);
    }
    // On a free-colour sheet (no declared palette), Shade left-click darkens and right-click
    // lightens directly, and Tint blends toward Left, without adding to the swatch strip.
    const lampEd = async () => (await state()).paint.editors.find((e) => e.name === 'LampSheet');
    const findColour = (c) => evaluate(`(() => {
      for (let y = 0; y < 8; y += 1) for (let x = 0; x < 12; x += 1) {
        const p = window.bespokeStudio.pixelAt('LampSheet', x, y);
        if (p[3] && p[0] === ${c[0]} && p[1] === ${c[1]} && p[2] === ${c[2]}) return [x, y];
      }
      return null;
    })()`);
    const stripBeforeModes = (await lampEd()).panelColours.length;
    const midLamp = await findColour(lampCols[1]);
    if (!midLamp) throw new Error('LampSheet missing second colour for shade/tint test');
    const lampOrig = await lampPx(midLamp[0], midLamp[1]);
    await click(`${lampWin} [data-gadget="mode:shade"]`);
    await evaluate(`window.bespokeStudio.paintAt('LampSheet', ${midLamp[0]}, ${midLamp[1]}, 'pencil', 0)`);
    const lampDark = await lampPx(midLamp[0], midLamp[1]);
    if ((299 * lampDark[0] + 587 * lampDark[1] + 114 * lampDark[2]) >= (299 * lampOrig[0] + 587 * lampOrig[1] + 114 * lampOrig[2])) {
      throw new Error(`LampSheet Shade left-click did not darken: ${JSON.stringify(lampOrig)} -> ${JSON.stringify(lampDark)}`);
    }
    await evaluate(`window.bespokeStudio.paintAt('LampSheet', ${midLamp[0]}, ${midLamp[1]}, 'pencil', 2)`);
    const lampLight = await lampPx(midLamp[0], midLamp[1]);
    if ((299 * lampLight[0] + 587 * lampLight[1] + 114 * lampLight[2]) <= (299 * lampDark[0] + 587 * lampDark[1] + 114 * lampDark[2])) {
      throw new Error(`LampSheet Shade right-click did not lighten: ${JSON.stringify(lampDark)} -> ${JSON.stringify(lampLight)}`);
    }
    await click(`${lampWin} [data-gadget="mode:tint"]`);
    await lampPaint(midLamp[0], midLamp[1]);
    if ((await lampEd()).panelColours.length !== stripBeforeModes) {
      throw new Error('Shade/Tint on a free-colour sheet modified the swatch strip');
    }
    await click(`${lampWin} [data-gadget="mode:color"]`);
    for (let k = 0; k < 5; k += 1) {
      await click(`${lampWin} [data-gadget="undo"]`);
      await delay(50);
    }
    await waitFor('LampSheet back to its own bytes', async () => {
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return f && !f.dirty ? true : null;
    });
    console.log(`ok  with no palette declared, dither alternates two of LampSheet's own ${lampCols.length} colours, shade steps along them, and no mode writes a colour the sheet never held`);

    // P52-06 without a declared palette: the panel's list is the sheet's own colours plus the
    // picker's, so Spread rewrites the range's entries in place and only their pixels follow, Mix
    // moves each entry halfway to the next, and both undo with the strip.
    const lampList = (await lampEd()).panelColours;
    if (lampList.length < 2) throw new Error(`LampSheet's panel lists ${lampList.length} colours, wanted at least 2`);
    const lp = (x, y) => evaluate(`window.bespokeStudio.pixelAt('LampSheet', ${x}, ${y})`);
    const pickColour = async (hex) => {
      const want = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16)).join(',');
      const before = (await lampEd()).panelColours;
      const had = before.length;
      const probe = await evaluate(`(() => {
        const el = document.querySelector('${lampWin} input[type="color"]');
        if (!el) return 'no input';
        el.value = '${hex}';
        el.dispatchEvent(new Event('input', { bubbles: true }));
        return el.value;
      })()`);
      const list = (await lampEd()).panelColours;
      const last = list[list.length - 1].join(',');
      if (list.length === had || last !== want) {
        throw new Error(`the picker did not add ${hex}: input ${JSON.stringify(probe)}, had ${had} ${JSON.stringify(before)}, panel ${JSON.stringify(list)}, brush ${JSON.stringify((await lampEd()).colour)}`);
      }
      return list;
    };
    const withD = await pickColour('#123456');
    const dIdx = withD.length - 1;
    const D4 = withD[dIdx];
    const withE = await pickColour('#fedcba');
    const eIdx = withE.length - 1;
    const E4 = withE[eIdx];
    const dPix = [9, 6];
    const ePix = [10, 6];
    await click(`${lampWin} [data-gadget="colour:${dIdx}"]`);
    await waitFor('the first picked colour as the brush', async () => (same((await lampEd()).colour.slice(0, 3), D4) ? true : null));
    await evaluate(`window.bespokeStudio.paintAt('LampSheet', ${dPix[0]}, ${dPix[1]}, 'pencil')`);
    await click(`${lampWin} [data-gadget="colour:${eIdx}"]`);
    await waitFor('the second picked colour as the brush', async () => (same((await lampEd()).colour.slice(0, 3), E4) ? true : null));
    await evaluate(`window.bespokeStudio.paintAt('LampSheet', ${ePix[0]}, ${ePix[1]}, 'pencil')`);
    if (!same(await lp(ePix[0], ePix[1]), [...E4, 255])) throw new Error('the second picked colour did not paint');
    const mid1 = await findColour(withE[1]);
    const pix0 = await findColour(withE[0]);
    if (!mid1 || !pix0) throw new Error('LampSheet does not hold both of its first two colours');
    await shiftCell(lampWin, 0);
    await shiftCell(lampWin, 2);
    await waitFor('the LampSheet range over entries 0-2', async () => ((await lampEd()).range.start === 0 && (await lampEd()).range.len === 3 ? true : null));
    const at2 = withE[2];
    const mid = [0, 1, 2].map((k) => Math.round(withE[0][k] + (at2[k] - withE[0][k]) * 0.5));
    await click(`${lampWin} [data-gadget="bar:cycling"]`);
    await click(`${lampWin} [data-gadget="spread"]`);
    await waitFor('the spread midpoint', async () => (same(await lp(mid1[0], mid1[1]), [...mid, 255]) ? true : null));
    const spreadPanel = (await lampEd()).panelColours;
    if (!same(spreadPanel[1], mid)) throw new Error(`the strip shows ${JSON.stringify(spreadPanel[1])}, wanted ${JSON.stringify(mid)}`);
    if (!same(await lp(dPix[0], dPix[1]), [...D4, 255]) || !same(await lp(ePix[0], ePix[1]), [...E4, 255])) {
      throw new Error('Spread recoloured a pixel outside its range');
    }
    if (!same(await lp(pix0[0], pix0[1]), [...withE[0], 255])) throw new Error('Spread moved an entry outside its range');
    await click(`${lampWin} [data-gadget="undo"]`);
    await waitFor('the spread undone with the strip', async () => {
      const ed = await lampEd();
      return same(ed.panelColours[1], withE[1]) && same(await lp(mid1[0], mid1[1]), [...withE[1], 255]) ? true : null;
    });
    const mixed = [0, 1, 2].map((k) => [0, 1, 2].map((n) => Math.round(withE[k][n] + (withE[(k + 1) % 3][n] - withE[k][n]) * 0.5)));
    await click(`${lampWin} [data-gadget="mix"]`);
    await waitFor('the mixed entries', async () => same((await lampEd()).panelColours.slice(0, 3), mixed) ? true : null);
    if (!same(await lp(ePix[0], ePix[1]), [...E4, 255])) throw new Error('Mix recoloured a pixel outside its range');
    await click(`${lampWin} [data-gadget="undo"]`);
    await waitFor('the mix undone', async () => same((await lampEd()).panelColours.slice(0, 3), withE.slice(0, 3)) ? true : null);
    await click(`${lampWin} [data-gadget="undo"]`);
    await click(`${lampWin} [data-gadget="undo"]`);
    await waitFor('LampSheet back to its own bytes', async () => {
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return f && !f.dirty ? true : null;
    });
    console.log(`ok  with no palette declared, Spread rewrites the range's entries in place and Mix moves each halfway to the next, neither touching the entries the range leaves out, and both undo with the strip`);

    // P52-07 on a sheet with no declared palette: the cycle turns its own colours, and closing the
    // window stops it, so no timer outlives the editor that started it.
    await shiftCell(lampWin, 0);
    await shiftCell(lampWin, 2);
    await waitFor('the LampSheet cycling range', async () => {
      const ed = await lampEd();
      return ed && ed.range.start === 0 && ed.range.len === 3 ? true : null;
    });
    await click(`${lampWin} [data-gadget="cycle"]`);
    await waitFor('the LampSheet cycle running', async () => ((await lampEd()).cycle.on ? true : null));
    const seenLamp = new Set();
    for (let i = 0; i < 16; i += 1) {
      seenLamp.add(await cycAt('LampSheet', mid1[0], mid1[1]));
      await delay(60);
    }
    const lampCycAllowed = new Set([withE[0], withE[1], withE[2]].map((c) => [...c, 255].join(',')));
    for (const c of seenLamp) if (!lampCycAllowed.has(c)) throw new Error(`the LampSheet cycle showed ${c}, outside the range`);
    if (seenLamp.size < 2) throw new Error(`the LampSheet cycle never moved the canvas off ${[...seenLamp][0]}`);
    if (!same(await lp(mid1[0], mid1[1]), [...withE[1], 255])) throw new Error('cycling changed the LampSheet pixels');
    await click(`${lampWin} .g-close`);
    await waitFor('the Art window to close', async () => ((await state()).windows.includes('paint:LampSheet') ? null : true));
    await delay(700);
    await evaluate("window.bespokeStudio.openImage('LampSheet').then(() => true)");
    await waitFor('Paint LampSheet to reopen', async () => ((await state()).windows.includes('paint:LampSheet') ? true : null));
    if ((await lampEd()).cycle.on) throw new Error('a reopened editor was still cycling');
    if (!same(await cycAt('LampSheet', mid1[0], mid1[1]), [...withE[1], 255].join(','))) throw new Error('a reopened editor did not show the authored frame');
    if ((await state()).project.files.find((q) => q.path === 'art/lamp.png').dirty) throw new Error('cycling marked the file');
    console.log('ok  with no palette declared, cycling turns the sheet\'s own three colours on the canvas and stops when the window closes, reopening on the authored frame');

    // P52-09 on a multi-frame sheet (12x8, frames 6x8): symmetry mirrors within the active frame.
    const l00 = await lp(0, 0);
    const l50 = await lp(5, 0);
    const l110 = await lp(11, 0);
    let lampSymIdx = 0;
    for (let idx = 0; idx < withE.length; idx += 1) {
      const cand = [...withE[idx], 255];
      if (!same(cand, l00) && !same(cand, l50)) { lampSymIdx = idx; break; }
    }
    const lampSymCol = [...withE[lampSymIdx], 255];
    await click(`${lampWin} [data-gadget="colour:${lampSymIdx}"]`);
    await click(`${lampWin} [data-gadget="sym-x"]`);
    await waitFor('LampSheet Sym X on', async () => ((await lampEd()).sym.x ? true : null));
    await evaluate("window.bespokeStudio.paintAt('LampSheet', 0, 0, 'pencil')");
    if (!same(await lp(0, 0), lampSymCol) || !same(await lp(5, 0), lampSymCol)) {
      throw new Error('LampSheet Sym X did not mirror within the 6x8 frame');
    }
    if (!same(await lp(11, 0), l110)) throw new Error('LampSheet Sym X mirrored across into the second frame');
    await click(`${lampWin} [data-gadget="undo"]`);
    await waitFor('LampSheet symmetry undone', async () => {
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return f && !f.dirty ? true : null;
    });
    await click(`${lampWin} [data-gadget="sym-x"]`);
    console.log('ok  on a multi-frame sheet, Sym X mirrors about the active frame centre without crossing into the next frame');

    // Grid toggle flips E.grid even on single-frame or zoomed sheets, and Edit updates an existing
    // swatch and its pixels in one undo step when no palette is declared.
    const gridWas = (await lampEd()).grid;
    await click(`${lampWin} [data-gadget="grid"]`);
    await waitFor('LampSheet grid toggled', async () => ((await lampEd()).grid === !gridWas ? true : null));
    await click(`${lampWin} [data-gadget="grid"]`);
    await waitFor('LampSheet grid restored', async () => ((await lampEd()).grid === gridWas ? true : null));

    await click(`${lampWin} [data-gadget="colour:1"]`);
    await click(`${lampWin} [data-gadget="edit-colour"]`);
    await evaluate(`(() => {
      const el = document.querySelector('${lampWin} input[type="color"]');
      el.value = '#1188cc';
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    })()`);
    await waitFor('edited swatch and pixel', async () => {
      const ed = await lampEd();
      return ed && same(ed.panelColours[1], [17, 136, 204]) && same(await lp(mid1[0], mid1[1]), [17, 136, 204, 255]) ? true : null;
    });
    await click(`${lampWin} [data-gadget="undo"]`);
    await waitFor('swatch edit undone', async () => {
      const ed = await lampEd();
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return ed && same(ed.panelColours[1], withE[1]) && f && !f.dirty ? true : null;
    });
    console.log('ok  grid toggles on zoomed sheets, the colour picker stays mounted, and Edit updates a swatch and its pixels in one undo step');

    // P52-10: copy buffer, floating paste (moves with pointer, commits once, cancels on Escape),
    // cut, and horizontal/vertical flips.
    const lampAt = (x, y) => evaluate(`(() => {
      const c = document.querySelector('${lampWin} .paint-canvas');
      const r = c.getBoundingClientRect();
      return { x: r.left + (${x} + 0.5) * r.width / 12, y: r.top + (${y} + 0.5) * r.height / 8 };
    })()`);
    const lampDrag = async (from, to) => {
      const p0 = await lampAt(from[0], from[1]);
      const p1 = await lampAt(to[0], to[1]);
      await mouse('mousePressed', p0, 'left', 1);
      await mouse('mouseMoved', p1, 'left', 1);
      await mouse('mouseReleased', p1, 'left', 0);
    };
    const c1 = [...withE[0], 255];
    const c2 = [...withE[1], 255];
    const pasteTargetBefore = [await lp(7, 4), await lp(8, 4), await lp(9, 4)];
    await click(`${lampWin} [data-gadget="brush:1"]`);
    await click(`${lampWin} [data-gadget="colour:0"]`);
    await evaluate("window.bespokeStudio.paintAt('LampSheet', 0, 0, 'pencil')");
    await evaluate("window.bespokeStudio.paintAt('LampSheet', 1, 0, 'pencil')");
    await click(`${lampWin} [data-gadget="colour:1"]`);
    await evaluate("window.bespokeStudio.paintAt('LampSheet', 2, 0, 'pencil')");
    await evaluate("window.bespokeStudio.paintAt('LampSheet', 0, 1, 'pencil')");
    await click(`${lampWin} [data-gadget="tool:select"]`);
    await lampDrag([0, 0], [2, 1]);
    await waitFor('3x2 selection', async () => {
      const ed = await lampEd();
      return ed && ed.sel && ed.sel.w === 3 && ed.sel.h === 2 ? true : null;
    });
    await click(`${lampWin} [data-gadget="copy"]`);
    await waitFor('3x2 copy buffer', async () => {
      const ed = await lampEd();
      return ed && ed.copyBuffer && ed.copyBuffer.w === 3 && ed.copyBuffer.h === 2 ? true : null;
    });
    const pasteDepthBefore = (await lampEd()).undo;
    await click(`${lampWin} [data-gadget="paste"]`);
    await waitFor('floating paste', async () => {
      const ed = await lampEd();
      return ed && ed.floating && ed.floating.w === 3 && ed.floating.h === 2 ? true : null;
    });
    if ((await lampEd()).undo !== pasteDepthBefore) throw new Error('paste took an undo step before commit');
    const moveTarget = await lampAt(8, 4);
    await mouse('mouseMoved', moveTarget);
    await waitFor('floating paste followed pointer', async () => {
      const ed = await lampEd();
      return ed && ed.floating && ed.floating.x === 7 && ed.floating.y === 4 ? true : null;
    });
    await click(`${lampWin} [data-gadget="flip-h"]`);
    await mouse('mousePressed', moveTarget, 'left', 1);
    await mouse('mouseReleased', moveTarget, 'left', 0);
    await waitFor('floating paste committed', async () => ((await lampEd()).floating === null ? true : null));
    if (!same(await lp(7, 4), c2) || !same(await lp(8, 4), c1) || !same(await lp(9, 4), c1)) {
      throw new Error(`flipped paste landed as ${JSON.stringify([await lp(7, 4), await lp(8, 4), await lp(9, 4)])}`);
    }
    if ((await lampEd()).undo !== pasteDepthBefore + 1) throw new Error('paste commit did not take one undo step');
    await click(`${lampWin} [data-gadget="undo"]`);
    await waitFor('paste commit undone', async () => (
      same(await lp(7, 4), pasteTargetBefore[0]) && same(await lp(8, 4), pasteTargetBefore[1]) && same(await lp(9, 4), pasteTargetBefore[2]) ? true : null
    ));
    // Escape cancels a floating paste without touching pixels or undo.
    await click(`${lampWin} [data-gadget="paste"]`);
    await waitFor('floating paste for Escape', async () => ((await lampEd()).floating !== null ? true : null));
    await key('Escape', 'Escape', 27);
    await waitFor('floating paste cancelled', async () => ((await lampEd()).floating === null ? true : null));
    if ((await lampEd()).undo !== pasteDepthBefore) throw new Error('cancelled paste took an undo step');
    // Cut clears the selection and Flip V flips the floating paste vertically.
    await click(`${lampWin} [data-gadget="tool:select"]`);
    await lampDrag([0, 0], [2, 1]);
    await click(`${lampWin} [data-gadget="cut"]`);
    await waitFor('cut cleared (0,0)', async () => ((await lp(0, 0))[3] === 0 ? true : null));
    await click(`${lampWin} [data-gadget="paste"]`);
    await click(`${lampWin} [data-gadget="flip-v"]`);
    await mouse('mousePressed', moveTarget, 'left', 1);
    await mouse('mouseReleased', moveTarget, 'left', 0);
    await waitFor('flip-v paste committed', async () => ((await lampEd()).floating === null ? true : null));
    if (!same(await lp(7, 4), c2)) throw new Error('Flip V did not put row 1 at the top of the paste');
    // Undo back to clean bytes.
    while ((await lampEd()).undo > 0) {
      await click(`${lampWin} [data-gadget="undo"]`);
      await delay(30);
    }
    await waitFor('LampSheet clean after P52-10', async () => {
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return f && !f.dirty ? true : null;
    });
    console.log('ok  Select, Cut, Copy, floating Paste (follow, Flip H/V, Escape cancel, one-step commit and undo)');

    // Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z undo/redo shortcuts in the active Paint window.
    const beforeKeyStroke = await lp(0, 0);
    await click(`${lampWin} [data-gadget="tool:pencil"]`);
    await click(`${lampWin} [data-gadget="colour:0"]`);
    await evaluate("window.bespokeStudio.paintAt('LampSheet', 0, 0, 'pencil')");
    await waitFor('pencil stroke at (0,0)', async () => ((await lampEd()).undo > 0 ? true : null));
    const afterKeyStroke = await lp(0, 0);
    if (same(beforeKeyStroke, afterKeyStroke)) {
      await click(`${lampWin} [data-gadget="colour:1"]`);
      await evaluate("window.bespokeStudio.paintAt('LampSheet', 0, 0, 'pencil')");
      await waitFor('second colour stroke at (0,0)', async () => (!same(await lp(0, 0), beforeKeyStroke) ? true : null));
    }
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z undid stroke', async () => (same(await lp(0, 0), beforeKeyStroke) ? true : null));
    await key('y', 'KeyY', 89, 2);
    await waitFor('Ctrl+Y redid stroke', async () => (!same(await lp(0, 0), beforeKeyStroke) ? true : null));
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z undid before Ctrl+Shift+Z', async () => (same(await lp(0, 0), beforeKeyStroke) ? true : null));
    await key('Z', 'KeyZ', 90, 10);
    await waitFor('Ctrl+Shift+Z redid stroke', async () => (!same(await lp(0, 0), beforeKeyStroke) ? true : null));
    await key('z', 'KeyZ', 90, 2);
    await waitFor('LampSheet clean after Ctrl+Z/Y', async () => {
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return f && !f.dirty ? true : null;
    });
    console.log('ok  Ctrl+Z, Ctrl+Y, and Ctrl+Shift+Z undo and redo in the Paint window');

    // P52-11: Frame animation aids (Prev/Next, Onion skin preview-only, Ins/Dup/Del re-slicing
    // and byte-exact `frames WxH` rewrite with compiler check & rollback on refusal).
    const scriptBeforeFrames = await evaluate("window.bespokeStudio.fileText('main.bespoke')");
    const pngBeforeFrames = await evaluate("(window.bespokeStudio.projectState ? null : null)");
    void pngBeforeFrames;
    await click(`${lampWin} [data-gadget="bar:animation"]`);
    await click(`${lampWin} [data-gadget="frame-next"]`);
    await waitFor('stepped to frame 1', async () => ((await lampEd()).frameIdx === 1 ? true : null));
    const [ox, oy] = await evaluate(`(() => {
      for (let y = 0; y < 8; y += 1) for (let x = 0; x < 6; x += 1) {
        if (window.bespokeStudio.pixelAt('LampSheet', x, y)[3] > 0) return [x, y];
      }
      return [0, 0];
    })()`);
    const frame1PxBeforeOnion = await lp(ox + 6, oy);
    const frame1ShownBeforeOnion = await evaluate(`window.bespokeStudio.shownAt('LampSheet', ${ox + 6}, ${oy})`);
    await click(`${lampWin} [data-gadget="onion"]`);
    await waitFor('onion skin enabled', async () => ((await lampEd()).onion ? true : null));
    const frame1PxAfterOnion = await lp(ox + 6, oy);
    const frame1ShownAfterOnion = await evaluate(`window.bespokeStudio.shownAt('LampSheet', ${ox + 6}, ${oy})`);
    if (!same(frame1PxBeforeOnion, frame1PxAfterOnion)) throw new Error('onion skin modified sheet pixels');
    if (same(frame1ShownBeforeOnion, frame1ShownAfterOnion)) throw new Error('onion skin did not draw onto frame 1 canvas');
    if ((await state()).project.files.find((q) => q.path === 'art/lamp.png').dirty) throw new Error('onion skin marked PNG edited');
    await click(`${lampWin} [data-gadget="onion"]`);
    await waitFor('onion skin disabled', async () => (!(await lampEd()).onion ? true : null));

    // Step back to frame 0, then Insert a blank frame: 12x8 frames 6x8 (2 frames) -> 4x8 (3 frames).
    await click(`${lampWin} [data-gadget="frame-prev"]`);
    await waitFor('stepped back to frame 0', async () => ((await lampEd()).frameIdx === 0 ? true : null));
    await click(`${lampWin} [data-gadget="frame-ins"]`);
    await waitFor('inserted frame -> 3 frames of 4x8', async () => ((await lampEd()).frameCount === 3 ? true : null));
    const afterIns = await lampEd();
    if (!same(afterIns.frameSize, [4, 8]) || afterIns.frameIdx !== 1) throw new Error(`unexpected Ins state: ${JSON.stringify(afterIns)}`);
    const scriptAfterIns = await evaluate("window.bespokeStudio.fileText('main.bespoke')");
    if (scriptAfterIns !== scriptBeforeFrames.replace('frames 6x8', 'frames 4x8')) {
      throw new Error(`Ins changed more than frames WxH:\n${scriptAfterIns}`);
    }
    await evaluate('window.bespokeStudio.check()');
    await waitFor('Check passes after Ins', async () => ((await state()).result && (await state()).result.valid ? true : null));

    // Duplicate frame 1 (the blank frame) -> 4 frames of 3x8.
    await click(`${lampWin} [data-gadget="frame-dup"]`);
    await waitFor('duplicated frame -> 4 frames of 3x8', async () => ((await lampEd()).frameCount === 4 ? true : null));

    // Refused Ins (4 -> 5 frames on 12x8): requester appears, script & PNG stay unchanged.
    const scriptBeforeRefusedIns = await evaluate("window.bespokeStudio.fileText('main.bespoke')");
    await click(`${lampWin} [data-gadget="frame-ins"]`);
    await requester('Frames');
    await click('.req-buttons .gad');
    await noRequester();
    if ((await lampEd()).frameCount !== 4) throw new Error('refused Ins changed frameCount');
    if (await evaluate("window.bespokeStudio.fileText('main.bespoke')") !== scriptBeforeRefusedIns) throw new Error('refused Ins changed script');

    // Undo Dup and Ins with Ctrl+Z back to clean 2 frames of 6x8.
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z undid Dup', async () => ((await lampEd()).frameCount === 3 ? true : null));
    await key('z', 'KeyZ', 90, 2);
    await waitFor('Ctrl+Z undid Ins', async () => ((await lampEd()).frameCount === 2 ? true : null));
    if (await evaluate("window.bespokeStudio.fileText('main.bespoke')") !== scriptBeforeFrames) throw new Error('Ctrl+Z did not restore script bytes');

    // Refused Del (2 -> 1 frame on LampSheet: compiler rejects because `idle` uses frame 1).
    await click(`${lampWin} [data-gadget="frame-del"]`);
    await requester('Script check');
    await key('Escape', 'Escape', 27);
    await noRequester();
    if ((await lampEd()).frameCount !== 2) throw new Error('compiler-refused Del changed frameCount');
    if (await evaluate("window.bespokeStudio.fileText('main.bespoke')") !== scriptBeforeFrames) throw new Error('compiler-refused Del changed script');
    await waitFor('LampSheet PNG clean after refused Del', async () => {
      const f = (await state()).project.files.find((q) => q.path === 'art/lamp.png');
      return f && !f.dirty ? true : null;
    });
    console.log('ok  P52-11 frames: Prev/Next, Onion preview-only, Ins/Dup re-slice & rewrite frames WxH, Ctrl+Z undo, and refused Ins/Del roll back');

    // 8. New images and import on the Vault.
    await evaluate(WRITE_FIXTURE(VAULT));
    await delay(20);
    const addBefore = await evaluate(SNAPSHOT);
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openArt().then(() => true)');
    const fillForm = (values) => evaluate(`(() => {
      const v = ${JSON.stringify(values)};
      for (const [k, val] of Object.entries(v)) {
        const el = document.querySelector('[data-window="new-image"] input[name="' + k + '"]');
        el.value = val;
        el.dispatchEvent(new Event('input', { bubbles: true }));
      }
      return true;
    })()`);
    await evaluate('window.bespokeStudio.newImageForm()');
    await fillForm({ name: 'Torch', width: '12', height: '12', fw: '6', fh: '12' });
    const fileField = await evaluate(`document.querySelector('[data-window="new-image"] input[name="file"]').value`);
    if (fileField !== 'art/torch.png') throw new Error(`new image file field: ${fileField}`);
    await click('[data-window="new-image"] [data-gadget="form-add"]');
    await waitFor('Paint Torch', async () => ((await state()).windows.includes('paint:Torch') ? true : null));
    // An import in colours the Vault's palette does not hold: refused, nothing added.
    await evaluate(`window.bespokeStudio.importForm('lamp.png', Array.from(atob(${JSON.stringify(LAMP_PNG)}), (c) => c.charCodeAt(0)))`);
    await click('[data-window="new-image"] [data-gadget="form-add"]');
    await requester('Script check');
    s = await state();
    if (!/palette/.test(s.result.message) || s.project.files.some((f) => f.path === 'art/lamp.png')) throw new Error(`off-palette import: ${JSON.stringify(s.result)}`);
    await key('Escape', 'Escape', 27);
    await noRequester();
    // A transparent sheet imports, under a name taken from its file.
    const CLEAR_PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAC0lEQVR4nGNgQAcAABIAAXfx+gAAAAAASUVORK5CYII=';
    await evaluate(`window.bespokeStudio.importForm('crest.png', Array.from(atob(${JSON.stringify(CLEAR_PNG)}), (c) => c.charCodeAt(0)))`);
    await click('[data-window="new-image"] [data-gadget="form-add"]');
    await waitFor('Crest listed', async () => ((await state()).paint.images.some((i) => i.name === 'Crest') ? true : null));
    s = await state();
    const added = s.project.files.filter((f) => f.isNew).map((f) => f.path).sort();
    if (JSON.stringify(added) !== JSON.stringify(['art/crest.png', 'art/torch.png'])) throw new Error(`new files: ${added.join(', ')}`);
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const addSaved = await evaluate('window.__save');
    if (addSaved.written !== 3 || addSaved.failed.length) throw new Error(`add save: ${JSON.stringify(addSaved)}`);
    const addAfter = await evaluate(SNAPSHOT);
    const text = (f) => Buffer.from(f.b64, 'base64').toString('latin1');
    const beforeLines = text(addBefore['main.bespoke']).split('\n');
    const afterLines = text(addAfter['main.bespoke']).split('\n');
    const last = beforeLines.findIndex((l) => l.startsWith('image ReliquaryArt'));
    const expectLines = [...beforeLines.slice(0, last + 1), 'image Torch from "art/torch.png" frames 6x12', 'image Crest from "art/crest.png"', ...beforeLines.slice(last + 1)];
    if (afterLines.join('\n') !== expectLines.join('\n')) throw new Error('main.bespoke is not the old script plus the two image lines after the last image');
    if (addAfter['art/crest.png'].b64 !== CLEAR_PNG) throw new Error('the import was not copied byte for byte');
    if (!addAfter['art/torch.png']) throw new Error('art/torch.png was not created');
    for (const [p, before] of Object.entries(addBefore)) {
      if (p === 'main.bespoke') continue;
      const after = addAfter[p];
      if (!after || after.b64 !== before.b64 || after.modified !== before.modified) throw new Error(`adding images touched ${p}`);
    }
    if (Object.keys(addAfter).length !== Object.keys(addBefore).length + 2) throw new Error('adding images made other files');
    let addCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-add-'));
      try {
        for (const [p, f] of Object.entries(addAfter)) {
          fs.mkdirSync(path.dirname(path.join(dir, p)), { recursive: true });
          fs.writeFileSync(path.join(dir, p), Buffer.from(f.b64, 'base64'));
        }
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['check', path.join(dir, 'main.bespoke')], { encoding: 'utf8' });
        if (run.status !== 0) throw new Error(`bespoke check after adding images: ${run.stdout}${run.stderr}`);
        addCli = 'bespoke check passes';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  new image and import: two lines after the last image, two PNGs created, an off-palette import refused, nothing else touched; ${addCli}`);

    // 9. The room editor.
    const ROOMS_SRC = 'scene Yard:\r\n  cast: Hero\r\n  props: Bucket\r\n  marks: Gate, Well, Shed\r\n\r\nscene Hall:\r\n  marks: Door, Hearth\r\n\r\nroutine Stroll(Hero):\r\n  wait 1 ticks\r\n  walk Hero to Shed\r\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(ROOMS_SRC) }));
    await delay(20);
    const roomBefore = await evaluate(SNAPSHOT);
    const faultsBefore = (await state()).faults.length;
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openRooms()');
    await evaluate("window.bespokeStudio.openScene('Yard')");
    const yard = async () => (await state()).rooms.editors.find((e) => e.name === 'Yard');
    let ed = await yard();
    // The page snaps as the module does, for every place the listing gives.
    for (const p of ed.places) {
      const l = ed.listed.find((q) => q.name === p.name && q.prop === p.prop);
      if (p.drawn.x !== l.drawn_x || p.drawn.y !== l.drawn_y) throw new Error(`snap differs for ${p.name}: page ${JSON.stringify(p.drawn)}, module ${l.drawn_x},${l.drawn_y}`);
    }
    const drawnAt = (e, n) => { const p = e.places.find((q) => q.name === n); return [p.drawn.x, p.drawn.y]; };
    const scriptText = async () => evaluate(`(async () => { const f = window.bespokeStudio.state().project.files.find((x) => x.path === 'main.bespoke'); return f && f.dirty; })()`);
    // Move: the first edit adds the block after the scene block.
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Gate'))}, [30, 110], [40, 120]], 'move')`);
    await waitFor('the room block', async () => ((await yard()).block ? true : null));
    ed = await yard();
    if (ed.block.line !== 6 || ed.places.find((p) => p.name === 'Gate').x !== 40) throw new Error(`move: ${JSON.stringify(ed.block)} ${JSON.stringify(ed.places)}`);
    if (!await scriptText()) throw new Error('the moved mark did not mark main.bespoke edited');
    // Undo goes back to the script's own bytes; Redo brings the block back.
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'undo')");
    await waitFor('undo to no block', async () => (!(await yard()).block ? true : null));
    if (await scriptText()) throw new Error('undo left main.bespoke edited');
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'redo')");
    await waitFor('redo', async () => ((await yard()).block ? true : null));
    // Walkway: Gate and Shed; the default chain becomes explicit first.
    ed = await yard();
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'tool:walkway')");
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Gate'))}])`);
    await delay(150);
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Shed'))}])`);
    await waitFor('the walkway', async () => ((await yard()).walkways.some(([a, b]) => a === 'Gate' && b === 'Shed') ? true : null));
    // Exit: Shed leads to the hall's door.
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'tool:exit')");
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Shed'))}])`);
    const exitItem = await waitFor('exit targets', () => evaluate(`(() => {
      const b = [...document.querySelectorAll('[data-window="room:Yard"] .room-targets .item')].find((x) => /Hall: Door/.test(x.textContent));
      return b ? b.dataset.gadget : null;
    })()`));
    await evaluate(`window.bespokeStudio.roomGadget('Yard', ${JSON.stringify(exitItem)})`);
    await waitFor('the exit', async () => ((await yard()).exits.some((e) => e.mark === 'Shed' && e.to_scene === 'Hall') ? true : null));
    // Area: pick the bucket, then drag its rectangle.
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'tool:area')");
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Bucket'))}])`);
    await waitFor('bucket picked', async () => (((await yard()).selected || {}).name === 'Bucket' ? true : null));
    await evaluate("window.bespokeStudio.roomGesture('Yard', [[100, 60], [104, 64], [109, 69]])");
    await waitFor('the area', async () => ((await yard()).areas.some((a) => a.prop === 'Bucket' && a.in_block && a.w === 10 && a.h === 10) ? true : null));
    s = await state();
    if (s.faults.length > faultsBefore || s.requester) throw new Error(`room edits: ${JSON.stringify(s.faults.slice(faultsBefore))} ${s.requester}`);
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const roomSaved = await evaluate('window.__save');
    if (roomSaved.written !== 1) throw new Error(`room save: ${JSON.stringify(roomSaved)}`);
    const roomAfter = await evaluate(SNAPSHOT);
    const savedText = Buffer.from(roomAfter['main.bespoke'].b64, 'base64').toString('latin1');
    const wantText = ROOMS_SRC.replace('marks: Gate, Well, Shed\r\n\r\n', 'marks: Gate, Well, Shed\r\n\r\nroom Yard:\r\n  mark Gate at 40 120\r\n'
      + `  mark Well at ${ed.places.find((p) => p.name === 'Well').x} ${ed.places.find((p) => p.name === 'Well').y}\r\n`
      + `  mark Shed at ${ed.places.find((p) => p.name === 'Shed').x} ${ed.places.find((p) => p.name === 'Shed').y}\r\n`
      + `  prop Bucket at ${ed.places.find((p) => p.name === 'Bucket').x} ${ed.places.find((p) => p.name === 'Bucket').y}\r\n`
      + '  area Bucket: 100 60 10 10\r\n'
      + '  walkway Gate to Well\r\n  walkway Well to Shed\r\n  walkway Gate to Shed\r\n  exit Shed to Hall at Door\r\n\r\n');
    if (savedText !== wantText) throw new Error(`saved script:\n${JSON.stringify(savedText)}\nwanted:\n${JSON.stringify(wantText)}`);
    if (Object.keys(roomAfter).length !== Object.keys(roomBefore).length) throw new Error('the room editor made other files');
    let roomCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-room-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), Buffer.from(roomAfter['main.bespoke'].b64, 'base64'));
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['run', path.join(dir, 'main.bespoke'), '--headless', '--ticks', '20'], { encoding: 'utf8' });
        if (run.status !== 0 || !/Scene: Hall/.test(run.stdout)) throw new Error(`bespoke run after the room editor: ${run.stdout}${run.stderr}`);
        roomCli = 'bespoke run walks the Hero through the new exit to the Hall';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    // A block that holds a comment asks before it is rewritten.
    const COMMENTED = ROOMS_SRC.replace('scene Hall:', 'room Yard:\r\n  # the well is in the middle\r\n  mark Gate at 40 120\r\n  mark Well at 160 130\r\n  mark Shed at 250 120\r\n  prop Bucket at 120 80\r\n\r\nscene Hall:');
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(COMMENTED) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate("window.bespokeStudio.openScene('Yard')");
    ed = await yard();
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Gate'))}, [50, 125]], 'move')`);
    await requester('Room');
    await click('.req-buttons .gad:last-child');
    await noRequester();
    s = await state();
    if (s.project.files.find((f) => f.path === 'main.bespoke').dirty) throw new Error('Cancel on the comment requester still wrote the block');
    // Choosing another main script closes the old script's room editors and lists the new one's.
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(ROOMS_SRC), 'other.bespoke': b64('scene Cellar:\n  marks: Steps, Barrels\n') }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openRooms()');
    await evaluate("window.bespokeStudio.openScene('Yard')");
    await evaluate("window.bespokeStudio.chooseScript('other.bespoke').then(() => true)");
    s = await state();
    if (s.windows.includes('room:Yard') || JSON.stringify(s.rooms.scenes) !== '["Cellar"]') throw new Error(`switching scripts left ${JSON.stringify(s.windows)} ${JSON.stringify(s.rooms.scenes)}`);
    console.log(`ok  room editor: move, undo to the script's own bytes, walkway, exit, area, each checked; Save wrote only the block after the scene; ${roomCli}; a commented block asks first; another main script closes the old one's editors`);

    // 9b. A wide room (P64-02, D-308): the editor is the backdrop's width, scrolls sideways, and
    // a drag on the second screen lands where the pointer is, the view staying scrolled while
    // the editor redraws.
    const WIDE_SRC = 'scene Quay:\r\n  cast: Hero\r\n  marks: Steps, Crane\r\n  backdrop: Wide\r\n\r\nimage Wide from "art/wide.png"\r\n\r\nroom Quay:\r\n  mark Steps at 40 100\r\n  mark Crane at 600 100\r\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(WIDE_SRC), 'art/wide.png': fs.readFileSync(path.join(root, 'scenarios', 'harbour', 'art', 'quay.png')).toString('base64') }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openRooms()');
    await evaluate("window.bespokeStudio.openScene('Quay')");
    const quayEd = async () => (await state()).rooms.editors.find((e) => e.name === 'Quay');
    ed = await waitFor('the wide room editor', async () => { const e = await quayEd(); return e && e.width === 640 ? e : null; });
    const scrolled = await evaluate(`(() => { const v = document.querySelector('[data-window="room:Quay"] .paint-view'); v.scrollLeft = v.scrollWidth; return v.scrollLeft; })()`);
    if (!(scrolled > 0)) throw new Error(`the wide room's view did not scroll: ${scrolled}`);
    await evaluate(`window.bespokeStudio.roomGesture('Quay', [${JSON.stringify(drawnAt(ed, 'Crane'))}, [570, 104], [560, 106]], 'move')`);
    ed = await waitFor('the crane moved', async () => { const e = await quayEd(); const c = e && e.places.find((p) => p.name === 'Crane'); return c && c.x !== 600 ? e : null; });
    const crane = ed.places.find((p) => p.name === 'Crane');
    if (crane.x !== 560 || crane.y !== 106) throw new Error(`a drag on the second screen landed at ${crane.x},${crane.y}, not 560,106`);
    const kept = await evaluate(`document.querySelector('[data-window="room:Quay"] .paint-view').scrollLeft`);
    if (kept !== scrolled) throw new Error(`the view scrolled from ${scrolled} to ${kept} as the editor redrew`);
    console.log(`ok  wide room: the editor is 640 wide, scrolls to ${scrolled}, and a drag there lands on art x 560 with the view kept`);

    // 9c. Room Floor tool & D-299 lighting preview (P70-01): walk-area selection, height edits,
    // AreaShut preview toggle, and non-destructive palette/shade recoloring on backdrop pixels.
    const makeSplitPng = (w, h, leftRgba, rightRgba) => {
      const crcTable = (() => {
        const t = new Uint32Array(256);
        for (let i = 0; i < 256; i += 1) {
          let c = i;
          for (let k = 0; k < 8; k += 1) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
          t[i] = c >>> 0;
        }
        return t;
      })();
      const crc32 = (buf) => {
        let c = 0xffffffff;
        for (let i = 0; i < buf.length; i += 1) c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
        return (c ^ 0xffffffff) >>> 0;
      };
      const chunk = (type, data) => {
        const len = Buffer.alloc(4);
        len.writeUInt32BE(data.length, 0);
        const body = Buffer.concat([Buffer.from(type), data]);
        const crc = Buffer.alloc(4);
        crc.writeUInt32BE(crc32(body), 0);
        return Buffer.concat([len, body, crc]);
      };
      const raw = Buffer.alloc((w * 4 + 1) * h);
      for (let y = 0; y < h; y += 1) {
        const row = y * (w * 4 + 1);
        raw[row] = 0;
        for (let x = 0; x < w; x += 1) {
          const rgba = x < w / 2 ? leftRgba : rightRgba;
          rgba.forEach((v, k) => { raw[row + 1 + x * 4 + k] = v; });
        }
      }
      const ihdr = Buffer.alloc(13);
      ihdr.writeUInt32BE(w, 0);
      ihdr.writeUInt32BE(h, 4);
      ihdr[8] = 8;
      ihdr[9] = 6;
      return Buffer.concat([
        Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
        chunk('IHDR', ihdr),
        chunk('IDAT', zlib.deflateSync(raw)),
        chunk('IEND', Buffer.alloc(0)),
      ]).toString('base64');
    };
    const DEPTH_SRC = [
      'scene Yard:',
      '  cast: Hero',
      '  marks: Gate, Dock',
      '  backdrop: Bg',
      '',
      'palette:',
      '  "." transparent',
      '  "a" 100 120 140',
      '  "b" 200 180 80',
      '',
      'shade LanternDim: "b" to 40',
      '',
      'palette Dusk over 30:',
      '  "a" 20 30 60',
      '',
      'image Bg from "art/bg.png"',
      '',
      'room Yard:',
      '  mark Gate at 60 130',
      '  mark Dock at 240 130',
      '  walk area Lawn: 10 100, 150 100, 150 170',
      '  walk area Pond: 160 100, 300 100, 300 170 facing Up height -12',
      '',
    ].join('\n');
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(DEPTH_SRC), 'art/bg.png': makeSplitPng(320, 180, [100, 120, 140, 255], [200, 180, 80, 255]) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openRooms()');
    await evaluate("window.bespokeStudio.openScene('Yard')");
    await waitFor('room depth editor', async () => ((await yard()) ? true : null));
    // Floor tool: click inside Lawn polygon, edit height, verify commit preserves Pond's rules, and test AreaShut toggle.
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'tool:walk')");
    await evaluate("window.bespokeStudio.roomGesture('Yard', [[80, 130]])");
    await waitFor('Lawn selected', async () => ((await yard()).selectedWalk === 0 ? true : null));
    await evaluate(`(() => {
      const inp = document.querySelector('[data-window="room:Yard"] input[name="walk-height"]');
      inp.value = '24';
      window.bespokeStudio.roomGadget('Yard', 'walk-height-apply');
      return true;
    })()`);
    ed = await waitFor('Lawn height saved', async () => {
      const e = await yard();
      return e && e.walkRules[0].height === 24 ? e : null;
    });
    if (ed.walkRules[1].name !== 'Pond' || ed.walkRules[1].facing !== 'Up' || ed.walkRules[1].height !== -12) {
      throw new Error(`walk area edit disturbed Pond rule: ${JSON.stringify(ed.walkRules)}`);
    }
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'shut:Pond')");
    ed = await waitFor('AreaShut toggled', async () => {
      const e = await yard();
      return e && e.previewShut.includes('Pond') ? e : null;
    });
    // Palette & shade preview recolors backdrop pixels cleanly without mutating the script.
    const leftBase = await evaluate("window.bespokeStudio.roomPixel('Yard', 40, 90)");
    const rightBase = await evaluate("window.bespokeStudio.roomPixel('Yard', 240, 90)");
    if (JSON.stringify(leftBase) !== '[100,120,140,255]' || JSON.stringify(rightBase) !== '[200,180,80,255]') {
      throw new Error(`unexpected base backdrop pixels: ${leftBase} ${rightBase}`);
    }
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'pal:Dusk')");
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'shade:LanternDim')");
    ed = await waitFor('lighting previews active', async () => {
      const e = await yard();
      return e && e.previewPalette === 'Dusk' && e.previewShades.includes('LanternDim') ? e : null;
    });
    const leftDusk = await evaluate("window.bespokeStudio.roomPixel('Yard', 40, 90)");
    const rightDim = await evaluate("window.bespokeStudio.roomPixel('Yard', 240, 90)");
    if (JSON.stringify(leftDusk) !== '[20,30,60,255]' || JSON.stringify(rightDim) !== '[80,72,32,255]') {
      throw new Error(`D-299 lighting preview mismatch: left=${leftDusk} right=${rightDim}`);
    }
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'pal:')");
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'shade:LanternDim')");
    const leftRestored = await evaluate("window.bespokeStudio.roomPixel('Yard', 40, 90)");
    const rightRestored = await evaluate("window.bespokeStudio.roomPixel('Yard', 240, 90)");
    if (JSON.stringify(leftRestored) !== '[100,120,140,255]' || JSON.stringify(rightRestored) !== '[200,180,80,255]') {
      throw new Error(`lighting reset mismatch: left=${leftRestored} right=${rightRestored}`);
    }
    console.log('ok  room depth, AreaShut & lighting (P70-01): walk area height 24 written while keeping Pond rules, AreaShut toggled, and Dusk/LanternDim lighting preview verified');

    // 10. The Grid tool.
    const GRID_SRC = 'scene Yard:\n  cast: Hero\n  marks: Gate, Well\n\nroom Yard:\n  mark Gate at 40 120\n  mark Well at 200 132\n\nroutine Stroll(Hero):\n  wait 1 ticks\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(GRID_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate("window.bespokeStudio.openScene('Yard')");
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'tool:grid')");
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'grid-settings')");
    await waitFor('the grid form', async () => ((await state()).windows.includes('grid-form:Yard') ? true : null));
    await evaluate(`(() => {
      const v = { name: 'Floor', width: '4', height: '3', cell: '10', origin_x: '-10', origin_y: '-20', burn: '6' };
      for (const [k, val] of Object.entries(v)) {
        const el = document.querySelector('[data-window="grid-form:Yard"] input[name="' + k + '"]');
        el.value = val;
        el.dispatchEvent(new Event('input', { bubbles: true }));
      }
      return true;
    })()`);
    await click('[data-window="grid-form:Yard"] [data-gadget="grid-ok"]');
    await waitFor('the grid', async () => ((await yard()).grid ? true : null));
    // The centre of cell (x, y), on the art, as src/spatial.zig maps world to art.
    const cellCentre = (g, x, y) => {
      const wx = g.origin_x + x * g.cell + Math.trunc(g.cell / 2);
      const wy = g.origin_y + y * g.cell + Math.trunc(g.cell / 2);
      return [Math.floor((280 + 18 * wx - 2) / 4), Math.floor((380 + 12 * wy - 2) / 4)];
    };
    let grid = (await yard()).grid;
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'paint:flammable')");
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(cellCentre(grid, 0, 0))}, ${JSON.stringify(cellCentre(grid, 1, 0))}])`);
    await waitFor('painted cells', async () => (JSON.stringify((await yard()).grid.cells.flammable) === '["0,0","1,0"]' ? true : null));
    await evaluate("window.bespokeStudio.roomGadget('Yard', 'paint:place')");
    ed = await yard();
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(drawnAt(ed, 'Well'))}])`);
    await waitFor('Well picked', async () => (((await yard()).selected || {}).name === 'Well' ? true : null));
    grid = (await yard()).grid;
    await evaluate(`window.bespokeStudio.roomGesture('Yard', [${JSON.stringify(cellCentre(grid, 2, 2))}])`);
    await waitFor('Well on the grid', async () => ((await yard()).grid.places.some((pl) => pl.mark === 'Well' && pl.x === 2 && pl.y === 2) ? true : null));
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const gridAfter = await evaluate(SNAPSHOT);
    const gridText = Buffer.from(gridAfter['main.bespoke'].b64, 'base64').toString('latin1');
    const gridWant = 'scene Yard:\n  cast: Hero\n  marks: Gate, Well\n\nroom Yard:\n  mark Gate at 40 120\n\ngrid Floor in Yard:\n  size 4 3\n  cell 10\n  origin -10 -20\n  burn 6\n  flammable 0 0 2 1\n  place Well 2 2\n\nroutine Stroll(Hero):\n  wait 1 ticks\n';
    if (gridText !== gridWant) throw new Error(`grid save:\n${JSON.stringify(gridText)}\nwanted:\n${JSON.stringify(gridWant)}`);
    let gridCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-grid-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), gridText);
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['run', path.join(dir, 'main.bespoke'), '--headless', '--ticks', '2', '--facts'], { encoding: 'utf8' });
        const facts = (run.stdout.match(/CellFlammable/g) || []).length;
        if (run.status !== 0 || facts !== 2) throw new Error(`bespoke run on the saved grid: ${facts} CellFlammable facts\n${run.stdout.slice(-800)}${run.stderr}`);
        gridCli = 'bespoke run holds the two painted cells as CellFlammable facts';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  grid tool: settings form adds a grid, painted cells merge to one line, Well placed on a cell leaves the room block; ${gridCli}`);

    // 11. The Cast window.
    const CAST_SRC = 'scene Court:\n  cast: Valerius, Ines\n  marks: Bench\n\nroom Court:\n  mark Bench at 100 120\n\naxis Mercy between Vengeance and "Condoning Harm"\nremember Mercy(Valerius, -3)\n\nroutine Sit(Valerius):\n  wait 1 ticks\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(CAST_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openCast()');
    const castState = async () => (await state()).cast;
    const castStep = async (label, gadget, fill, done) => {
      if (fill) for (const [k, v] of Object.entries(fill)) await evaluate(`window.bespokeStudio.castField(${JSON.stringify(k)}, ${JSON.stringify(v)})`);
      await evaluate(`window.bespokeStudio.castGadget(${JSON.stringify(gadget)})`);
      await waitFor(label, async () => (done(await castState()) ? true : null));
    };
    await castStep('the add field', 'add:marks', null, () => true);
    await waitFor('add field shown', () => evaluate(`document.querySelector('[data-window="cast"] input[name="add-name"]') !== null`));
    await castStep('Dock added', 'add-ok', { 'add-name': 'Dock' }, (c) => c.listing.scenes[0].marks.includes('Dock'));
    await castStep('Valerius picked', 'member:cast\u0000Valerius', null, (c) => c.member && c.member.name === 'Valerius');
    await castStep('display name', 'set-name', { display: 'Judge Valerius' }, (c) => c.listing.names.some((n) => n.entity === 'Valerius' && n.text === 'Judge Valerius'));
    await castStep('axis', 'axis-set', { 'axis-name': 'Justice', 'axis-low': 'Cruelty', 'axis-high': 'Leniency' }, (c) => c.listing.axes.some((a) => a.name === 'Justice'));
    await castStep('Valerius again', 'member:cast\u0000Valerius', null, (c) => c.member && c.member.name === 'Valerius');
    await castStep('starting values', 'set-values', { 'value:Justice': '8', 'value:Mercy': '5' }, (c) => c.listing.values.some((v) => v.axis === 'Justice' && v.value === 8) && c.listing.values.some((v) => v.axis === 'Mercy' && v.value === 5));
    s = await state();
    if (s.cast.error || s.requester) throw new Error(`cast edits: ${s.cast.error} ${s.requester}`);
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const castAfter = await evaluate(SNAPSHOT);
    const castText = Buffer.from(castAfter['main.bespoke'].b64, 'base64').toString('latin1');
    const castWant = 'scene Court:\n  cast: Valerius, Ines\n  marks: Bench\n  marks: Dock\nname Valerius: "Judge Valerius"\n\nroom Court:\n  mark Bench at 100 120\n  mark Dock at 159 94\n\naxis Mercy between Vengeance and "Condoning Harm"\naxis Justice between Cruelty and Leniency\nremember Justice(Valerius, 8)\nremember Mercy(Valerius, 5)\n\nroutine Sit(Valerius):\n  wait 1 ticks\n';
    if (castText !== castWant) throw new Error(`cast save:\n${JSON.stringify(castText)}\nwanted:\n${JSON.stringify(castWant)}`);
    let castCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-cast-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), castText);
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['run', path.join(dir, 'main.bespoke'), '--headless', '--ticks', '1', '--facts'], { encoding: 'utf8' });
        if (run.status !== 0 || !/Justice\(Valerius, 8\)/.test(run.stdout)) throw new Error(`bespoke run after the cast editor:\n${run.stdout.slice(-800)}${run.stderr}`);
        castCli = 'bespoke run holds Justice(Valerius, 8)';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  cast editor: a mark with its room line, a display name, an axis, and starting values, each one checked line; ${castCli}`);

    // 12. The Dilemmas window and red lines.
    const DIL_SRC = 'scene Court:\n  cast: Valerius, Thief\n  marks: Bench\n\nrelation Accused(who)\nrelation Criminal(who)\naxis Justice between Cruelty and Leniency\naxis Mercy between Vengeance and "Condoning Harm"\nremember Justice(Valerius, 4)\n\ndecision Sentence:\n  actor Valerius\n  fires Sentenced\n  requires Accused(Thief)\n  option Execute:\n    picks 1 when Criminal(Thief)\n  option Pardon:\n    picks 1 when Accused(Thief)\n\nroutine Watch(Thief):\n  wait 1 ticks\n  remember Criminal(Thief)\n  remember Accused(Thief)\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(DIL_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openDilemmas()');
    const dil = async () => (await state()).dilemmas;
    await evaluate("window.bespokeStudio.dilemmaGadget('new')");
    await waitFor('the new form', async () => ((await dil()).selected === '' ? true : null));
    const DIL_LINES = ['actor Valerius', 'fires Judged', 'requires Accused(Thief)', 'weighs Justice against Mercy', 'strong Justice: "The law is the law." -> Hang', 'moderate Justice: "A night in the cells." -> Jail', 'neutral: "Show me why." -> Wait', 'moderate Mercy: "Pay for the loaf." -> Fine', 'strong Mercy: "Let him go." -> Free'];
    await evaluate("window.bespokeStudio.dilemmaGadget('add-line')");
    await waitFor('ten lines', async () => ((await dil()).lines.length === 10 ? true : null));
    await evaluate(`(() => {
      const lines = ${JSON.stringify([...DIL_LINES, 'leans 3 toward Justice when Criminal(Thief)'])};
      window.bespokeStudio.dilemmaField('name', 'StolenBread');
      lines.forEach((t, i) => window.bespokeStudio.dilemmaField('l' + i, t));
      return true;
    })()`);
    await evaluate("window.bespokeStudio.dilemmaGadget('apply')");
    await waitFor('the dilemma written', async () => ((await dil()).dilemmas.includes('StolenBread') ? true : null));
    if ((await state()).requester) throw new Error(`dilemma apply: ${(await state()).requester}`);
    // The preview: Justice 4 from the starting value, Mercy 0, and the lean counted: 7, strong.
    await waitFor('preview fields', () => evaluate(`document.querySelector('[data-window="dilemmas"] input[name="pv-axis"]') !== null`));
    const prefilled = await evaluate(`document.querySelector('[data-window="dilemmas"] input[name="pv-axis"]').value`);
    if (prefilled !== '4') throw new Error(`the preview did not start from Valerius's Justice 4: ${prefilled}`);
    await evaluate("window.bespokeStudio.dilemmaGadget('lean:0')");
    await delay(100);
    await evaluate("window.bespokeStudio.dilemmaGadget('preview')");
    const preview = await waitFor('the preview', async () => (await dil()).preview);
    if (preview.delta !== 7 || preview.action !== 'Hang') throw new Error(`preview: ${JSON.stringify(preview)}`);
    // A red line from the Cast window's checklist.
    await evaluate('window.bespokeStudio.openCast()');
    await evaluate("window.bespokeStudio.castGadget('member:cast\u0000Valerius')");
    await waitFor('the red line checklist', () => evaluate(`document.querySelector('[data-window="cast"] [data-gadget="red:Execute"]') !== null`));
    await evaluate("window.bespokeStudio.castGadget('red:Execute')");
    await waitFor('red line ticked', () => evaluate(`(() => { const b = document.querySelector('[data-window="cast"] [data-gadget="red:Execute"]'); return b && b.getAttribute('aria-pressed') === 'true'; })()`));
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const dilAfter = await evaluate(SNAPSHOT);
    const dilText = Buffer.from(dilAfter['main.bespoke'].b64, 'base64').toString('latin1');
    const dilBlock = `axis Mercy between Vengeance and "Condoning Harm"\n\ndilemma StolenBread:\n${[...DIL_LINES, 'leans 3 toward Justice when Criminal(Thief)'].map((t) => `  ${t}`).join('\n')}\n\nremember Justice(Valerius, 4)\n`;
    if (!dilText.includes(dilBlock) || !dilText.includes('    picks 1 when Accused(Thief)\n\nred lines Valerius: Execute\n')) throw new Error(`dilemma save:\n${dilText}`);
    // Every byte outside the two edits is the script as opened.
    const outside = dilText.replace(dilBlock, 'axis Mercy between Vengeance and "Condoning Harm"\nremember Justice(Valerius, 4)\n').replace('\nred lines Valerius: Execute\n', '');
    if (outside !== DIL_SRC) throw new Error(`the dilemma editor changed other bytes:\n${JSON.stringify(outside)}`);
    let dilCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-dilemma-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), dilText);
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['run', path.join(dir, 'main.bespoke'), '--headless', '--ticks', '6'], { encoding: 'utf8' });
        if (run.status !== 0 || !run.stdout.includes(`Valerius: "${preview.text}"`)) throw new Error(`bespoke run on the saved dilemma:\n${run.stdout.slice(-800)}${run.stderr}`);
        dilCli = `bespoke run plays it to the previewed line ("${preview.text}")`;
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  dilemma editor: a new dilemma from its form, previewed at delta ${preview.delta} (${preview.action}), a red line ticked; ${dilCli}`);

    // 13. The dialogue map.
    const TALK_SRC = 'scene Quay:\n  cast: Hero, Guide\n\nrelation Carries(who, thing)\nrelation Paid(who)\nrelation Sigil(thing)\n\non cue TalksTo(Hero, Guide):\n  say Guide: "Well, traveller?"\n  choice "Pay the toll." if not Paid(Hero):\n    remember Paid(Hero)\n    say Guide: "Thank you kindly."\n    choice "Ask the way.":\n      say Guide: "North, past the mill."\n  choice "Show the sigil." if Carries(Hero, Sigil):\n    say Guide: "Pass, friend."\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(TALK_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    s = await state();
    const talkWarning = s.result.warnings.find((x) => /never offered/.test(x.message));
    if (!talkWarning || talkWarning.line !== 15) throw new Error(`the never-offered warning: ${JSON.stringify(s.result.warnings)}`);
    if (s.requester) await key('Escape', 'Escape', 27);
    await evaluate('window.bespokeStudio.openDialogue()');
    const talk = (await state()).dialogue;
    const nodes = talk.conversations[0].nodes;
    const shape = nodes.map((n) => `${n.depth}${n.choice ? 'c' : 's'}${n.never}:${n.line}`).join(' ');
    if (talk.conversations[0].title !== 'on cue TalksTo(Hero, Guide)' || shape !== '0s0:9 0c0:10 1s0:12 1c0:13 2s0:14 0c1:15 1s0:16') throw new Error(`dialogue nodes: ${shape}`);
    await evaluate("window.bespokeStudio.dialogueClick('choice Ask the way.')");
    await waitFor('the script at the choice', async () => ((await state()).windows.includes('script:main.bespoke') ? true : null));
    const talkMarked = await evaluate("document.querySelector('[data-window=\"script:main.bespoke\"] .mark .sr').textContent");
    if (!/^13\b/.test(talkMarked.trim())) throw new Error(`clicked choice opened ${JSON.stringify(talkMarked)}`);
    let talkCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-talk-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), TALK_SRC);
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['check', path.join(dir, 'main.bespoke')], { encoding: 'utf8' });
        if (!/never offered/.test(run.stdout + run.stderr)) throw new Error(`bespoke check did not warn: ${run.stdout}${run.stderr}`);
        talkCli = 'bespoke check warns about the same choice';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  dialogue map: ${nodes.length} nodes over three depths, the never-offered guard marked, a click opens line 13; ${talkCli}`);

    // 14. Facts and their writers.
    const FACT_SRC = [
      'scene Court:', '  cast: Valerius, Thief', '', 'relation Accused(who)', 'relation Criminal(who)', 'relation Seen(who)',
      'axis Justice between Cruelty and Leniency', 'axis Mercy between Vengeance and "Condoning Harm"', 'remember Justice(Valerius, 4)', '',
      'dilemma StolenBread:', '  actor Valerius', '  fires Judged', '  requires Accused(Thief)', '  weighs Justice against Mercy',
      '  strong Justice: "The law is the law." -> Hang', '  moderate Justice: "A night in the cells." -> Jail', '  neutral: "Show me why." -> Wait',
      '  moderate Mercy: "Pay for the loaf." -> Fine', '  strong Mercy: "Let him go." -> Free', '',
      'routine Watch(Thief):', '  wait 1 ticks', '  remember Criminal(Thief)', '  remember Accused(Thief)', '  remember Seen(Thief)', '',
      'routine Look(Valerius):', '  wait 2 ticks', '  remember Seen(Thief)', '',
    ].join('\n');
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(FACT_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.play().then(() => true)');
    await waitFor('the court running', async () => ((await state()).play.tick >= 4 ? true : null));
    await evaluate("window.bespokeStudio.playGadget('play-facts')");
    const factList = await waitFor('the facts', async () => {
      const f = (await state()).play.facts;
      return f.includes('Criminal(Thief)') && f.includes('Chose(StolenBread, Jail)') ? f : null;
    });
    const factId = (text) => `fact:${factList.indexOf(text)}`;
    // One writer: the script opens at it (line 24).
    await evaluate(`window.bespokeStudio.playGadget(${JSON.stringify(factId('Criminal(Thief)'))})`);
    await waitFor('Criminal opened', async () => ((await state()).windows.includes('script:main.bespoke') ? true : null));
    let factMarked = await evaluate("document.querySelector('[data-window=\"script:main.bespoke\"] .mark .sr').textContent");
    if (!/^24\b/.test(factMarked.trim())) throw new Error(`Criminal(Thief) opened ${JSON.stringify(factMarked)}`);
    // Two writers: both are offered.
    await evaluate(`window.bespokeStudio.playGadget(${JSON.stringify(factId('Seen(Thief)'))})`);
    await requester('Seen(Thief)');
    const seenButtons = await evaluate("[...document.querySelectorAll('.req-buttons .gad')].map((b) => b.textContent.trim())");
    if (!seenButtons.some((t) => t.includes('main.bespoke:26')) || !seenButtons.some((t) => t.includes('main.bespoke:30'))) throw new Error(`Seen(Thief) offered ${JSON.stringify(seenButtons)}`);
    await key('Escape', 'Escape', 27);
    await noRequester();
    // An engine fact: its system, and the dilemma that drove it.
    await evaluate(`window.bespokeStudio.playGadget(${JSON.stringify(factId('Chose(StolenBread, Jail)'))})`);
    await requester('Chose(StolenBread, Jail)');
    const choseText = await evaluate("document.querySelector('.req').textContent");
    if (!/decisions and dilemmas/.test(choseText)) throw new Error(`Chose named no system: ${choseText}`);
    await evaluate("[...document.querySelectorAll('.req-buttons .gad')].find((b) => /dilemma StolenBread/.test(b.textContent)).click(); true");
    await noRequester();
    await waitFor('the dilemma line', async () => {
      const t = await evaluate("(document.querySelector('[data-window=\"script:main.bespoke\"] .mark .sr') || {}).textContent || ''");
      return /^11\b/.test(t.trim()) ? true : null;
    });
    await evaluate("window.bespokeStudio.playGadget('play-pause')");
    console.log(`ok  facts: ${factList.length} live facts listed; Show line opens line 24, offers lines 26 and 30, and names the engine and dilemma StolenBread for Chose`);

    // 14b. Stage UI and sidekick inspection (P70-03).
    const STAGE_SRC = [
      'scene Pier:', '  cast: Rosa, Joey, Clerk', '  marks: Steps, Bench', '',
      'party Rosa, Joey', '',
      'verbset Spirits:', '  verb Attunes: "Attune" word "attune with" at range', '  verb Releases: "Release"', '',
      'room Pier:', '  mark Steps at 80 120', '  mark Bench at 180 120', '',
      'routine Idle(Rosa):', '  wait 1 ticks', '',
    ].join('\n');
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(STAGE_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openCast()');
    await waitFor('Cast party & verbsets preview', () => evaluate(`(() => {
      const el = document.querySelector('[data-window="cast"]');
      return el && /Rosa \\[Party\\]/.test(el.textContent) && /Spirits: \\[Attune\\]/.test(el.textContent);
    })()`));
    await evaluate('window.bespokeStudio.play().then(() => true)');
    await waitFor('Stage fixture running', async () => ((await state()).play.tick >= 1 ? true : null));
    await evaluate("window.bespokeStudio.playGadget('play-stage')");
    let stage = await waitFor('Stage drawer open', async () => ((await state()).play.stageOpen ? (await state()).play.stage : null));
    if (stage.scene !== 'Pier' || stage.player !== 'Rosa' || stage.hud_hidden || stage.active_verbset !== '') {
      throw new Error(`unexpected initial stage state: ${JSON.stringify(stage)}`);
    }
    await evaluate("window.bespokeStudio.playGadget('stage-verbs:Spirits')");
    stage = await waitFor('Spirits verbset active', async () => ((await state()).play.stage.active_verbset === 'Spirits' ? (await state()).play.stage : null));
    await evaluate("window.bespokeStudio.playGadget('stage-verbs:')");
    await waitFor('Stock verb bar restored', async () => ((await state()).play.stage.active_verbset === '' ? true : null));
    await evaluate("window.bespokeStudio.playGadget('stage-hud')");
    await waitFor('HudHidden toggled on', async () => ((await state()).play.stage.hud_hidden === true ? true : null));
    await evaluate("window.bespokeStudio.playGadget('stage-hud')");
    await waitFor('HudHidden toggled off', async () => ((await state()).play.stage.hud_hidden === false ? true : null));
    await evaluate("window.bespokeStudio.playGadget('stage-play:Joey')");
    stage = await waitFor('Switched to Joey', async () => ((await state()).play.stage.player === 'Joey' ? (await state()).play.stage : null));
    await evaluate("window.bespokeStudio.playGadget('stage-party:Clerk')");
    await waitFor('Clerk added to InParty', async () => {
      const a = (await state()).play.stage.actors.find((x) => x.name === 'Clerk');
      return a && a.in_party ? true : null;
    });
    await evaluate("window.bespokeStudio.playGadget('stage-usable:Rosa')");
    await waitFor('Rosa marked Usable', async () => {
      const a = (await state()).play.stage.actors.find((x) => x.name === 'Rosa');
      return a && a.usable ? true : null;
    });
    await evaluate("window.bespokeStudio.playGadget('stage-tool:Rosa')");
    await waitFor('Rosa armed as USE tool', async () => ((await state()).play.stage.selected_tool === 'Rosa' ? true : null));
    await evaluate("window.bespokeStudio.playGadget('stage-tool:Rosa')");
    await waitFor('Rosa USE tool put away', async () => ((await state()).play.stage.selected_tool === '' ? true : null));
    await evaluate("window.bespokeStudio.playGadget('play-stage')");
    await evaluate("window.bespokeStudio.playGadget('play-pause')");
    console.log('ok  stage & sidekick inspection (P70-03): Cast shows [Party] + Spirits preview; Play Stage toggles Verbs, HudHidden, InParty, party switch, and Usable tool');

    // 15. Writing dialogue. First, a script with no conversations at all: New dialogue opens
    // the form beside an empty map without a fault, and Apply writes the first dialogue.
    const faultsBeforeDlg = (await state()).faults.length;
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64('scene Quay:\n  cast: Hero, Guide\n\nroutine Greet(Hero):\n  wait 1 ticks\n') }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openDialogue()');
    await waitFor('an empty dialogue list', async () => {
      const d = (await state()).dialogue;
      return d && d.open && d.conversations.length === 0 ? true : null;
    });
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-new')");
    await waitFor('the template beside an empty map', async () => ((((await state()).dialogue).edit || {}).name === 'NewDialogue' ? true : null));
    await evaluate(`(() => {
      const v = { 'dlg-name': 'First', 'dlg-l0': 'speaker Guide', 'dlg-l1': 'say "Hello."', 'dlg-l2': 'choice "Bye.":', 'dlg-l3': 'say "Bye."' };
      for (const [k, val] of Object.entries(v)) window.bespokeStudio.dialogueField(k, val);
      return true;
    })()`);
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-apply')");
    await waitFor('the first dialogue written', async () => ((await state()).dialogue.conversations.some((c) => c.dialogue === 'First') ? true : null));
    if ((await state()).faults.length !== faultsBeforeDlg) throw new Error(`new dialogue in an empty script: ${(await state()).faults.slice(faultsBeforeDlg).join(' | ')}`);
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-cancel')");

    const DLG_SRC = 'scene Quay:\n  cast: Hero, Guide\n\nrelation Paid(who)\n\ndialogue AskGuide:\n  speaker Guide\n  say "Well, traveller?"\n  choice "Pay the toll." if not Paid(Hero):\n    remember Paid(Hero)\n    say "Thank you kindly."\n  choice "Goodbye.":\n    say "Come back soon."\n\nroutine Greet(Hero):\n  wait 1 ticks\n  talk AskGuide\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(DLG_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openDialogue()');
    const dlg = async () => (await state()).dialogue;
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-edit')");
    await waitFor('the line form', async () => ((await dlg()).edit ? true : null));
    await evaluate(`window.bespokeStudio.dialogueField('dlg-l1', 'say "Well met, traveller."')`);
    await waitFor('the preview', async () => (((await dlg()).preview || { nodes: [] }).nodes.some((n) => n.text === 'Well met, traveller.') ? true : null));
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-apply')");
    await waitFor('the edit written', async () => ((await state()).project.files.find((f) => f.path === 'main.bespoke').dirty ? true : null));
    if ((await dlg()).error) throw new Error(`dialogue apply: ${(await dlg()).error}`);
    // A new dialogue from the template, renamed and with its own lines.
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-cancel')");
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-new')");
    await waitFor('the template', async () => (((await dlg()).edit || {}).name === 'NewDialogue' ? true : null));
    await evaluate(`(() => {
      const v = { 'dlg-name': 'Farewell', 'dlg-l0': 'speaker Guide', 'dlg-l1': 'say "Off you go."', 'dlg-l2': 'choice "Wait.":', 'dlg-l3': 'say "No."' };
      for (const [k, val] of Object.entries(v)) window.bespokeStudio.dialogueField(k, val);
      return true;
    })()`);
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-apply')");
    await waitFor('Farewell written', async () => ((await dlg()).conversations.some((c) => c.dialogue === 'Farewell') ? true : null));
    if ((await state()).requester) throw new Error(`new dialogue: ${(await state()).requester}`);
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const dlgAfter = await evaluate(SNAPSHOT);

    // 15b. Mid-dialogue staging support (P70-04, D-323).
    const STAGED_DLG_SRC = [
      'scene Quay:', '  cast: Hero, Guide', '  marks: Steps', '',
      'on cue Chime(who):', '  say Hero: "Ding."', '',
      'on cue Greets(a, b):', '  say Guide: "Well met."', '',
      'dialogue AskGuide:', '  speaker Guide', '  say "Watch."', '  choice "Goodbye.":', '    say "Bye."', '',
      'on cue TalksTo(Hero, Guide):', '  talk AskGuide', '',
    ].join('\n');
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(STAGED_DLG_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openDialogue()');
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-edit')");
    await waitFor('staged dialogue form open', async () => ((await dlg()).edit ? true : null));
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-stage:wait')");
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-stage:animate')");
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-stage:shake')");
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-stage:fire')");
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-stage:act')");
    await waitFor('five staging templates inserted', async () => ((await dlg()).edit.lines.length === 9 ? true : null));
    const idxFire = (await dlg()).edit.lines.length - 2;
    const idxAct = (await dlg()).edit.lines.length - 1;
    await evaluate(`window.bespokeStudio.dialogueField('dlg-l' + ${idxFire}, 'fire Chime(Guide)')`);
    await evaluate(`window.bespokeStudio.dialogueField('dlg-l' + ${idxAct}, 'act Greets(Hero, Guide)')`);
    await waitFor('staging nodes previewed', async () => {
      const nodes = ((await dlg()).preview || { nodes: [] }).nodes;
      return ['wait 1 ticks', 'animate(Guide, Idle)', 'shake screen for 2 ticks', 'fire Chime(Guide)', 'act Greets(Hero, Guide)'].every((t) => nodes.some((n) => n.stage && n.text === t)) ? true : null;
    });
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-apply')");
    await waitFor('staged dialogue applied', async () => {
      const conv = (await dlg()).conversations[0];
      return conv && conv.nodes.some((n) => n.stage && n.text === 'wait 1 ticks') ? true : null;
    });
    if ((await dlg()).error) throw new Error(`staged dialogue apply error: ${(await dlg()).error}`);
    await evaluate("window.bespokeStudio.dialogueGadget('dlg-cancel')");
    await evaluate("window.bespokeStudio.dialogueClick('wait 1 ticks')");
    await waitFor('script opened on wait staging line', async () => ((await state()).windows.includes('script:main.bespoke') ? true : null));
    const stageLineMark = await evaluate("document.querySelector('[data-window=\"script:main.bespoke\"] .mark .sr').textContent");
    if (!/^16\b/.test(stageLineMark.trim())) throw new Error(`clicking wait staging node opened line ${JSON.stringify(stageLineMark)} instead of 16`);
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    console.log('ok  P70-04 mid-dialogue staging: +Wait/+Animate/+Shake/+Fire/+Act preview, round-trip, pass check, and open exact script line on click');

    // P55-02: Music Tracker enters notes across channels, copies a bar, undoes, saves, and checks valid.
    const TRK_SRC = 'scene Quay:\n  cast: Hero\n  marks: Pier\n\nscore Theme:\n  lead "t120 o4 l16 @0 c4 r4"\n  bass "o3 l16 @f4 c4 r4"\n  drums "l16 k4 r4"\n  scene Quay\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(TRK_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openTracker()');
    const trk = async () => (await state()).tracker;
    await waitFor('tracker window open', async () => ((await trk()).open && (await trk()).score === 'Theme' ? true : null));
    await evaluate('window.bespokeStudio.trackerSelect(0, 0); window.bespokeStudio.trackerKey("z");');
    await click('[data-window="tracker"] .trk-cell[data-row="1"][data-ch="0"]');
    await evaluate('document.dispatchEvent(new KeyboardEvent("keydown", { key: "x", bubbles: true })); true');
    if ((await trk()).cursor.row !== 2) throw new Error(`expected document keydown to advance row to 2, got ${JSON.stringify((await trk()).cursor)}`);
    await evaluate('window.bespokeStudio.trackerGadget("note:4");');
    if ((await trk()).cursor.row !== 3) throw new Error(`expected note:4 pad click to advance row to 3, got ${JSON.stringify((await trk()).cursor)}`);
    await evaluate('window.bespokeStudio.trackerSelect(0, 1); window.bespokeStudio.trackerKey("z");');
    await evaluate('window.bespokeStudio.trackerSelect(0, 3); window.bespokeStudio.trackerKey("k");');
    await evaluate('window.bespokeStudio.trackerSelect(0, 0);');
    await evaluate('window.bespokeStudio.trackerGadget("mark");');
    await evaluate('window.bespokeStudio.trackerSelect(3, 3);');
    await evaluate('window.bespokeStudio.trackerGadget("copy");');
    await evaluate('window.bespokeStudio.trackerGadget("mark");');
    await evaluate('window.bespokeStudio.trackerSelect(4, 0);');
    await evaluate('window.bespokeStudio.trackerGadget("paste");');
    const depthBeforeUndo = (await trk()).undoDepth;
    await evaluate('window.bespokeStudio.trackerKey("z", { ctrlKey: true });');
    if ((await trk()).undoDepth !== depthBeforeUndo - 1) throw new Error('tracker Ctrl+Z did not undo paste');
    await evaluate('window.bespokeStudio.trackerGadget("apply");');
    await waitFor('tracker apply saved', async () => (!(await trk()).dirty && (await state()).project.files.find((f) => f.path === 'main.bespoke').dirty ? true : null));
    await evaluate('window.bespokeStudio.check()');
    await waitFor('tracker script valid', async () => ((await state()).result && (await state()).result.valid ? true : null));
    await click('[data-window="tracker"] .g-close');
    console.log('ok  P55-02 tracker enters notes across channels, copies a bar, undoes, applies, and passes bespoke check');

    // Save P55-02's dirty project before opening a fresh fixture for P55-03.
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();

    // P55-03: New score creation, pattern order repeats ([ ]2), mute/solo, and scene binding.
    const TRK3_SRC = 'scene Quay:\n  cast: Hero\n  marks: Pier\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(TRK3_SRC) }));
    await evaluate(`window.__open3Done = false; ${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then((ok) => { window.__open3Done = ok; }); true`);
    await waitFor('P55-03 openDirectory', async () => {
      const st = await state();
      if (st.requester) throw new Error(`unexpected requester during openDirectory: ${JSON.stringify(st.requester)}`);
      return (await evaluate('window.__open3Done')) ? true : null;
    });
    await evaluate('window.bespokeStudio.openTracker()');
    await waitFor('tracker open scoreless', async () => ((await trk()).open && (await trk()).score === null ? true : null));
    await evaluate('window.bespokeStudio.trackerNew("Fanfare")');
    await waitFor('Fanfare score created', async () => ((await trk()).score === 'Fanfare' ? true : null));
    await evaluate('window.bespokeStudio.trackerSelect(0, 0); window.bespokeStudio.trackerKey("z");');
    await evaluate('window.bespokeStudio.trackerGadget("ord-add");');
    await evaluate('window.bespokeStudio.trackerGadget("scene:Quay");');
    await evaluate('window.bespokeStudio.trackerGadget("mute:1");');
    await evaluate('window.bespokeStudio.trackerGadget("solo:0");');
    const st3 = await trk();
    if (st3.order.length !== 2 || !st3.scenes.includes('Quay') || !st3.muted[1] || st3.solo !== 0) {
      throw new Error(`P55-03 tracker state mismatch: ${JSON.stringify(st3)}`);
    }
    await evaluate('window.bespokeStudio.trackerGadget("apply");');
    await waitFor('P55-03 apply saved', async () => (!(await trk()).dirty ? true : null));
    await evaluate('window.bespokeStudio.check()');
    await waitFor('P55-03 script valid', async () => ((await state()).result && (await state()).result.valid ? true : null));
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const trk3Snap = await evaluate(SNAPSHOT);
    const trk3Text = Buffer.from(trk3Snap['main.bespoke'].b64, 'base64').toString('latin1');
    if (!trk3Text.includes('score Fanfare:') || !trk3Text.includes(']2') || !trk3Text.includes('scene Quay')) {
      throw new Error(`P55-03 saved script missing expected score/repeat/scene:\n${trk3Text}`);
    }
    await click('[data-window="tracker"] .g-close');
    console.log('ok  P55-03 tracker creates new score, serializes pattern order repeats, mute/solo, and scene binding');

    // P55-04: Live audition, transport playback, playhead advance, channel mute, and preset switch.
    await evaluate('window.bespokeStudio.openTracker()');
    await waitFor('P55-04 tracker reopen', async () => ((await trk()).open && (await trk()).score === 'Fanfare' ? true : null));
    await evaluate('window.bespokeStudio.trackerGadget("solo:0"); window.bespokeStudio.trackerGadget("mute:1");');
    await evaluate('window.bespokeStudio.trackerGadget("loop-ord");');
    // Fill all rows of Lead so active notes sound throughout the pattern regardless of AudioWorklet pre-buffering.
    await evaluate('for (let r = 0; r < 16; r++) { window.bespokeStudio.trackerSelect(r, 0); window.bespokeStudio.trackerKey("z"); }');
    await evaluate('window.bespokeStudio.trackerGadget("play-song");');
    await waitFor('P55-04 playing started', async () => ((await trk()).playing ? true : null));
    const st4a = await evaluate('window.bespokeStudio.trackerPump(12); window.bespokeStudio.trackerState()');
    if (!st4a.playing || st4a.playRow < 1 || st4a.audioPeak <= 0) {
      throw new Error(`P55-04 transport/audio mismatch: ${JSON.stringify(st4a)}`);
    }
    const st4m = await evaluate('(async () => { for (const id of ["mute:0","mute:1","mute:2","mute:3"]) window.bespokeStudio.trackerGadget(id); await Promise.resolve(); await Promise.resolve(); window.bespokeStudio.trackerPump(4); return window.bespokeStudio.trackerState(); })()');
    if (st4m.audioPeak !== 0) {
      throw new Error(`P55-04 expected muted audioPeak === 0, got ${st4m.audioPeak}`);
    }
    await evaluate('for (const id of ["mute:0","mute:1","mute:2","mute:3"]) window.bespokeStudio.trackerGadget(id);');
    await evaluate('window.bespokeStudio.trackerGadget("stop");');
    await waitFor('P55-04 stopped', async () => (!(await trk()).playing ? true : null));
    await evaluate('window.bespokeStudio.trackerPreset("@f0"); window.bespokeStudio.trackerPreset("@s0");');
    const st4aud = await evaluate('(async () => { window.bespokeStudio.trackerGadget("audition"); await Promise.resolve(); await Promise.resolve(); window.bespokeStudio.trackerPump(4); return window.bespokeStudio.trackerState(); })()');
    if (st4aud.activePreset !== '@s0' || st4aud.audioPeak <= 0) {
      throw new Error(`P55-04 preset audition mismatch: ${JSON.stringify(st4aud)}`);
    }
    await click('[data-window="tracker"] .g-close');
    console.log('ok  P55-04 tracker transport plays, advances playhead, mutes channels, switches presets, and auditions');

    // P55-05: Custom FM & SID instrument drawer creates, auditions, saves, and assigns @(Name) patches.
    await evaluate('window.bespokeStudio.openTracker()');
    await waitFor('P55-05 tracker reopen', async () => ((await trk()).open && (await trk()).score === 'Fanfare' ? true : null));
    await evaluate('window.bespokeStudio.trackerGadget("inst-drawer")');
    await waitFor('P55-05 drawer open', async () => ((await trk()).instDrawerOpen ? true : null));
    await evaluate('window.bespokeStudio.trackerGadget("inst-new-fm")');
    await evaluate(`(() => {
      const nameEl = document.querySelector('[aria-label="Instrument Name"]');
      nameEl.value = 'WarmBrass';
      nameEl.dispatchEvent(new Event('input', { bubbles: true }));
      const fbEl = document.querySelector('[aria-label="FM Feedback"]');
      fbEl.value = '5';
      fbEl.dispatchEvent(new Event('input', { bubbles: true }));
    })()`);
    const st5fmAud = await evaluate('(async () => { window.bespokeStudio.trackerGadget("inst-audition"); await Promise.resolve(); await Promise.resolve(); window.bespokeStudio.trackerPump(4); return window.bespokeStudio.trackerState(); })()');
    if (st5fmAud.audioPeak <= 0) {
      throw new Error(`P55-05 FM patch audition produced zero audio: ${JSON.stringify(st5fmAud)}`);
    }
    await evaluate('window.bespokeStudio.trackerGadget("inst-apply")');
    await waitFor('P55-05 WarmBrass saved', async () => {
      const t = await trk();
      return t.instruments && t.instruments.some((i) => i.name === 'WarmBrass') && t.activePreset === '@(WarmBrass)' ? true : null;
    });
    await evaluate('window.bespokeStudio.trackerGadget("inst-new-sid")');
    await evaluate(`(() => {
      const nameEl = document.querySelector('[aria-label="Instrument Name"]');
      nameEl.value = 'GlassPad';
      nameEl.dispatchEvent(new Event('input', { bubbles: true }));
    })()`);
    const st5sidAud = await evaluate('(async () => { window.bespokeStudio.trackerGadget("inst-audition"); await Promise.resolve(); await Promise.resolve(); window.bespokeStudio.trackerPump(4); return window.bespokeStudio.trackerState(); })()');
    if (st5sidAud.audioPeak <= 0) {
      throw new Error(`P55-05 SID patch audition produced zero audio: ${JSON.stringify(st5sidAud)}`);
    }
    await evaluate('window.bespokeStudio.trackerGadget("inst-apply")');
    await waitFor('P55-05 GlassPad saved', async () => {
      const t = await trk();
      return t.instruments && t.instruments.some((i) => i.name === 'GlassPad') && t.activePreset === '@(GlassPad)' ? true : null;
    });
    await evaluate('window.bespokeStudio.trackerPreset("@(WarmBrass)"); window.bespokeStudio.trackerSelect(0, 0); window.bespokeStudio.trackerKey("c");');
    await evaluate('window.bespokeStudio.trackerGadget("apply")');
    await waitFor('P55-05 score saved with @(WarmBrass)', async () => (!(await trk()).dirty ? true : null));
    await evaluate('window.bespokeStudio.check()');
    await waitFor('P55-05 script valid', async () => ((await state()).result && (await state()).result.valid ? true : null));
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const trk5Snap = await evaluate(SNAPSHOT);
    const trk5Text = Buffer.from(trk5Snap['main.bespoke'].b64, 'base64').toString('latin1');
    if (!trk5Text.includes('instrument WarmBrass fm:') || !trk5Text.includes('instrument GlassPad sid:') || !trk5Text.includes('@(WarmBrass)')) {
      throw new Error(`P55-05 saved script missing custom FM/SID patch or @(WarmBrass):\n${trk5Text}`);
    }
    await click('[data-window="tracker"] .g-close');
    console.log('ok  P55-05 tracker instrument drawer creates, auditions, and writes FM/SID patches and @(Name) notes');

    // P70-02: Interactive Music Tracker forms (D-301..D-305): !Name marks, jump while,
    // layer guard + fade, leave at mark, and fade lines round-trip through Apply and bespoke check.
    const TRK70_SRC = [
      'scene Quay:',
      '  cast: Hero, Guide',
      '  marks: Pier',
      '',
      'relation Danger(who)',
      'relation Calm(who)',
      '',
      'score Theme:',
      '  lead "t120 c1 c1"',
      '  bass "o3 c1 c1"',
      '  scene Quay',
      '',
      'score Outro:',
      '  lead "t120 !Done c1"',
      '',
    ].join('\n');
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(TRK70_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    await evaluate('window.bespokeStudio.openTracker()');
    await waitFor('P70-02 tracker open', async () => ((await trk()).open && (await trk()).score === 'Theme' ? true : null));
    await evaluate('window.bespokeStudio.trackerGadget("int-drawer")');
    await waitFor('P70-02 int drawer open', async () => ((await trk()).intDrawerOpen ? true : null));
    await evaluate('window.bespokeStudio.trackerSelect(0, 0)');
    await evaluate(`(() => {
      const m = document.querySelector('[data-window="tracker"] input[aria-label="Mark Name"]');
      m.value = 'Top';
      m.dispatchEvent(new Event('input', { bubbles: true }));
      window.bespokeStudio.trackerGadget('mark-add');
      return true;
    })()`);
    await waitFor('P70-02 !Top added', async () => ((await trk()).marks.some((m) => m.name === 'Top') ? true : null));
    await evaluate('window.bespokeStudio.trackerGadget("ord:1");');
    await waitFor('P70-02 order 1 active', async () => ((await trk()).curOrder === 1 ? true : null));
    await evaluate('window.bespokeStudio.trackerSelect(0, 0);');
    await evaluate(`(() => {
      const setIn = (sel, val, ev = 'input') => {
        const el = document.querySelector('[data-window="tracker"] ' + sel);
        el.value = val;
        el.dispatchEvent(new Event(ev, { bubbles: true }));
      };
      setIn('input[aria-label="Mark Name"]', 'Turn');
      setIn('input[aria-label="Layer Guard bass"]', 'Danger(Guide)');
      setIn('input[aria-label="Layer Fade bass"]', '4');
      setIn('input[aria-label="Jump From"]', 'Turn');
      setIn('select[aria-label="Jump Score"]', 'Outro', 'change');
      setIn('input[aria-label="Jump To"]', 'Done');
      setIn('input[aria-label="Jump Guard"]', 'not Calm(Guide)');
      setIn('select[aria-label="Fade Param"]', 'tempo', 'change');
      setIn('input[aria-label="Fade Target"]', '140');
      setIn('input[aria-label="Fade Beats"]', '2');
      setIn('input[aria-label="Fade Guard"]', 'Danger(Guide)');
      window.bespokeStudio.trackerGadget('mark-add');
      window.bespokeStudio.trackerGadget('leave-at-mark');
      window.bespokeStudio.trackerGadget('layer-set:1');
      window.bespokeStudio.trackerGadget('jump-add');
      window.bespokeStudio.trackerGadget('fade-add');
      return true;
    })()`);
    const trk70State = await waitFor('P70-02 interactive state ready', async () => {
      const t = await trk();
      return (t.marks.length === 2 && t.leaveAtMark && t.layers[1] && t.jumps.length === 1 && t.fades.length === 1) ? t : null;
    });
    await evaluate('window.bespokeStudio.trackerGadget("apply")');
    await waitFor('P70-02 interactive score saved', async () => (!(await trk()).dirty ? true : null));
    await evaluate('window.bespokeStudio.check()');
    await waitFor('P70-02 script valid', async () => ((await state()).result && (await state()).result.valid ? true : null));
    const trk70Reload = await trk();
    if (trk70Reload.marks.length !== 2 || !trk70Reload.leaveAtMark || trk70Reload.jumps[0].score !== 'Outro' || trk70Reload.fades[0].target !== 140) {
      throw new Error(`P70-02 round-trip reload mismatch: ${JSON.stringify(trk70Reload)}`);
    }
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const trk70Snap = await evaluate(SNAPSHOT);
    const trk70Text = Buffer.from(trk70Snap['main.bespoke'].b64, 'base64').toString('latin1');
    for (const want of ['!Top', '!Turn', 'while Danger(Guide) fade 4', 'jump Turn to Outro Done while not Calm(Guide)', 'fade tempo to 140 over 2 while Danger(Guide)', 'leave at mark']) {
      if (!trk70Text.includes(want)) throw new Error(`P70-02 saved script missing ${want}:\n${trk70Text}`);
    }
    await click('[data-window="tracker"] .g-close');
    console.log('ok  P70-02 interactive tracker forms (!Mark, jump while, layer guard/fade, fade line, leave at mark) round-trip cleanly');
    const dlgText = Buffer.from(dlgAfter['main.bespoke'].b64, 'base64').toString('latin1');
    const dlgWant = DLG_SRC.replace('say "Well, traveller?"', 'say "Well met, traveller."').replace('    say "Come back soon."\n\n', '    say "Come back soon."\n\ndialogue Farewell:\n  speaker Guide\n  say "Off you go."\n  choice "Wait.":\n    say "No."\n\n');
    if (dlgText !== dlgWant) throw new Error(`dialogue save:\n${JSON.stringify(dlgText)}\nwanted:\n${JSON.stringify(dlgWant)}`);
    let dlgCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-dlg-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), dlgText);
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['run', path.join(dir, 'main.bespoke'), '--headless', '--ticks', '4'], { encoding: 'utf8' });
        if (run.status !== 0 || !run.stdout.includes('Guide: "Well met, traveller."') || !run.stdout.includes('Choices for Hero: 1. Pay the toll. 2. Goodbye.')) throw new Error(`bespoke run on the saved dialogue:\n${run.stdout.slice(-600)}${run.stderr}`);
        dlgCli = 'bespoke run plays the edited dialogue';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  dialogue editor: an edited line previewed and written, a new dialogue from the template, Save changed only those blocks; ${dlgCli}`);

    // 16. Export The Sunken Vault as one page, of each kind, and play it from disk.
    await evaluate(WRITE_FIXTURE(VAULT));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    if (!((await state()).result || {}).valid) throw new Error('the Vault did not check for export');
    const exportBefore = await evaluate(SNAPSHOT);
    const budget = JSON.parse(fs.readFileSync(path.join(root, 'tools', 'web_budgets.json'), 'utf8')).standalonePageBytes;
    const license = fs.readFileSync(path.join(root, 'LICENSE'), 'utf8')
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#x27;');
    const exported = {};
    for (const kind of ['text', 'stage']) {
      const r = await evaluate(`window.bespokeStudio.exportPage({ kind: '${kind}', download: false }).then((r) => r && { name: r.name, page: r.page })`);
      if (!r || !r.page) throw new Error(`export ${kind}: ${JSON.stringify((await state()).result)}`);
      const page = r.page;
      const bytes = Buffer.byteLength(page, 'utf8');
      if (bytes > budget) throw new Error(`the exported ${kind} page is ${bytes} bytes, over ${budget}`);
      if (page.includes('instantiateStreaming') || page.includes('{{name}}')) throw new Error(`the ${kind} page kept init's loader or a placeholder`);
      if (!page.includes(`<template id="bespoke-license"><pre>${license}</pre></template>\n</body>`)) throw new Error(`the ${kind} page lacks the packer's license template`);
      exported[kind] = { name: r.name, page, bytes };
    }
    const exportAfter = await evaluate(SNAPSHOT);
    if (JSON.stringify(exportAfter) !== JSON.stringify(exportBefore)) throw new Error('export changed the project');
    if ((await state()).project.files.some((f) => f.dirty)) throw new Error('export marked a file edited');
    const exportDir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-export-'));
    try {
      const textFile = path.join(exportDir, `${exported.text.name}.html`);
      const stageFile = path.join(exportDir, `${exported.stage.name}-stage.html`);
      fs.writeFileSync(textFile, exported.text.page);
      fs.writeFileSync(stageFile, exported.stage.page);
      await cdp.send('Page.navigate', { url: `file://${textFile}` });
      const room = await waitFor('the exported text page', () => evaluate("(document.getElementById('room-name') || {}).textContent || null"));
      const before = await evaluate("Number(document.getElementById('turn-count').textContent)");
      await evaluate("(() => { document.getElementById('command').value = 'look'; document.getElementById('command-form').requestSubmit(); return true; })()");
      const after = await waitFor('a typed turn', () => evaluate(`(() => { const n = Number(document.getElementById('turn-count').textContent); return n > ${before} ? n : null; })()`));
      const lines = await evaluate("[...document.getElementById('turns').children].map((p) => p.textContent)");
      const said = lines.slice(lines.indexOf('> look') + 1);
      if (!said.length) throw new Error(`"look" printed nothing: ${JSON.stringify(lines.slice(-6))}`);
      const title = await evaluate('document.title');
      await cdp.send('Page.navigate', { url: `file://${stageFile}` });
      const colours = await waitFor('the exported stage page drawn', () => evaluate(`(() => {
        const c = document.querySelector('canvas');
        if (!c) return null;
        const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
        const seen = new Set();
        for (let i = 0; i < d.length; i += 4 * 97) seen.add((d[i] << 16) | (d[i + 1] << 8) | d[i + 2]);
        return seen.size >= 8 ? seen.size : null;
      })()`));
      // A player's page opens without the developer HUD (D-333, D-396); F8 still brings it, which
      // also shows that the count below sees the status line's green when it is there.
      const statusLine = `(() => {
        const c = document.querySelector('canvas');
        const d = c.getContext('2d').getImageData(0, 0, c.width, 48).data;
        let n = 0;
        for (let i = 0; i < d.length; i += 4) if (d[i] === 34 && d[i + 1] === 197 && d[i + 2] === 94) n += 1;
        return n;
      })()`;
      // The title card dims the bars, so count once play has begun: the page shows Menu then.
      const playing = () => evaluate("[...document.querySelectorAll('button')].some((b) => b.offsetParent && b.textContent.startsWith('Menu'))");
      await waitFor('play on the exported stage page', async () => {
        if (await playing()) return true;
        await key('Enter', 'Enter', 13);
        await new Promise((r) => setTimeout(r, 300));
        return playing();
      });
      await new Promise((r) => setTimeout(r, 300));
      const bars = await evaluate(statusLine);
      if (bars) throw new Error(`the exported stage page shows a player the developer HUD (${bars} status line pixels)`);
      await key('F8', 'F8', 119);
      await waitFor('the developer HUD on F8', async () => (await evaluate(statusLine)) > 500);
      console.log(`ok  export: The Sunken Vault as "${title}" (${room}), text ${exported.text.bytes} and stage ${exported.stage.bytes} bytes (budget ${budget}), license kept, project unchanged; from disk "look" took turn ${before} to ${after}, the stage page draws ${colours} colours with no developer HUD until F8`);
    } finally {
      fs.rmSync(exportDir, { recursive: true, force: true });
    }

    // 17. New project, text editing, and New script.
    // The export step left the tab on an exported page; the Studio loads again, and brings back
    // the project this section is about to rewrite. The restore must finish first: it reads the
    // folder the fixture write empties, and a restore that loses that race asks "Open" about the
    // folder it just found empty, which then hides the prompt New project needs. Any prompt a
    // restore can still leave (files it skipped) is answered here.
    await load('new project');
    await waitFor('the project the reload restores', async () => {
      const s = await state();
      if (s.requester) { await key('Escape', 'Escape', 27); return null; }
      return s.project ? true : null;
    }, 20000);
    await noRequester();
    const starter = (kind) => fs.readFileSync(path.join(root, 'src', 'scaffold', kind === 'text' ? 'text_main.bespoke.tmpl' : 'main.bespoke.tmpl'), 'utf8').split('{{name}}').join('project').split('{{title}}').join('Project');
    await evaluate(WRITE_FIXTURE({ 'notes.txt': b64('not empty') }));
    await evaluate(`${PROJECT_DIR}.then((d) => {
      window.__npError = null;
      window.__np = window.bespokeStudio.newProject({ kind: 'stage', handle: d }).then((v) => v, (err) => {
        window.__npError = String((err && err.message) || err);
        return false;
      });
      return true;
    })`);
    // The call is fire-and-forget and the page was just reloaded, so the wait reads the call's
    // own outcome too: a stalled reload or a throw before the prompt then names itself rather
    // than reporting a requester that never came.
    {
      const deadline = Date.now() + 15000;
      for (;;) {
        const s = await state();
        if (s.requester === 'New project') break;
        const failure = await evaluate('window.__npError');
        if (failure) throw new Error(`New project threw before asking: ${failure}`);
        if (s.fault) throw new Error(`New project faulted before asking: ${s.fault}`);
        if (Date.now() >= deadline) throw new Error(`New project asked for nothing in 15 s (ready ${s.ready}, compiler ${s.compiler && s.compiler.state}, requester ${JSON.stringify(s.requester)})`);
        await delay(50);
      }
    }
    await click('.req-buttons .gad');
    await noRequester();
    if (await evaluate('window.__np')) throw new Error('New project wrote into a folder that was not empty');
    for (const kind of ['text', 'stage']) {
      await evaluate(WRITE_FIXTURE({}));
      await evaluate(`${PROJECT_DIR}.then((d) => { window.__np = window.bespokeStudio.newProject({ kind: '${kind}', handle: d }); return true; })`);
      await requester('Save');
      await click('.req-buttons .gad');
      await noRequester();
      if (!await evaluate('window.__np')) throw new Error(`New project (${kind}) did not open`);
      const made = await evaluate(SNAPSHOT);
      const names = Object.keys(made);
      if (names.length !== 1 || names[0] !== 'scripts/main.bespoke') throw new Error(`New project (${kind}) wrote ${names.join(', ')}`);
      if (Buffer.from(made['scripts/main.bespoke'].b64, 'base64').toString('utf8') !== starter(kind)) throw new Error(`New project (${kind}) did not write init's starter`);
      const st = await state();
      if (!st.result || !st.result.valid || st.project.files.some((f) => f.dirty)) throw new Error(`New project (${kind}): ${JSON.stringify(st.result)}`);
    }
    // Text editing keeps a file's CRLF line endings and refuses an edit that does not compile.
    const EDIT_SRC = 'scene Yard:\r\n  cast: Hero\r\n  marks: Gate\r\n\r\nroutine Greet(Hero):\r\n  say Hero: "Hello."\r\n';
    await evaluate(WRITE_FIXTURE({ 'main.bespoke': b64(EDIT_SRC) }));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d)).then(() => true)`);
    // The Project window's own Edit button opens the picked script (the main one) as text.
    await click('[data-window="project"] [data-gadget="edit-script"]');
    await waitFor('Edit from the Project window', async () => ((await evaluate("window.bespokeStudio.scriptState('main.bespoke')")) || {}).editing ? true : null);
    await evaluate("window.bespokeStudio.openScript('main.bespoke', 6, 0, { edit: true })");
    const sstate = () => evaluate("window.bespokeStudio.scriptState('main.bespoke')");
    await waitFor('the text area', async () => ((await sstate() || {}).editing ? true : null));
    const typed = (await sstate()).text;
    if (typed !== EDIT_SRC.replace(/\r\n/g, '\n')) throw new Error(`the text area holds ${JSON.stringify(typed)}`);
    await evaluate(`window.bespokeStudio.scriptText('main.bespoke', ${JSON.stringify(typed.replace('say Hero: "Hello."', 'say Hero "Hello."'))})`);
    await evaluate("window.bespokeStudio.scriptGadget('main.bespoke', 'script-apply')");
    const refused = await waitFor('a refused edit', async () => { const t = await sstate(); return t && t.error ? t : null; });
    if (!refused.editing || !/line 6/.test(refused.error) || (await state()).project.files[0].dirty) throw new Error(`refused edit: ${JSON.stringify(refused)}`);
    await evaluate(`window.bespokeStudio.scriptText('main.bespoke', ${JSON.stringify(typed.replace('"Hello."', '"Hello, yard."'))})`);
    await evaluate("window.bespokeStudio.scriptGadget('main.bespoke', 'script-apply')");
    await waitFor('the edit kept', async () => { const t = await sstate(); return t && !t.editing ? true : null; });
    if (!(await state()).project.files[0].dirty) throw new Error('the kept edit is not waiting for Save');
    // New script: the file and its include line, checked together; then an edit in it.
    const newOne = await evaluate("window.bespokeStudio.newScript({ name: 'rooms' })");
    // Picking another script in the list offers Edit and Make main for it.
    await waitFor('rooms picked', async () => ((await evaluate(`(() => { const b = document.querySelector('[data-window="project"] [data-gadget="edit-script"]'); return b && b.textContent; })()`)) || '').replace(/\s+/g, ' ').includes('rooms.bespoke') ? true : null);
    if (!await evaluate(`Boolean(document.querySelector('[data-window="project"] [data-gadget="make-main"]'))`)) throw new Error('no Make main for a picked script that is not main');
    if (!newOne || newOne.path !== 'rooms.bespoke' || newOne.line !== 1) throw new Error(`New script: ${JSON.stringify(newOne)}`);
    await waitFor('the new script open for editing', async () => ((await evaluate("window.bespokeStudio.scriptState('rooms.bespoke')")) || {}).editing ? true : null);
    await evaluate(`window.bespokeStudio.scriptText('rooms.bespoke', ${JSON.stringify('# rooms: included by main.bespoke.\nrelation Rested(who)\n')})`);
    await evaluate("window.bespokeStudio.scriptGadget('rooms.bespoke', 'script-apply')");
    await waitFor('the new script kept', async () => (!((await evaluate("window.bespokeStudio.scriptState('rooms.bespoke')")) || {}).editing ? true : null));
    await evaluate('window.__save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const edited = await evaluate(SNAPSHOT);
    const mainText = Buffer.from(edited['main.bespoke'].b64, 'base64').toString('latin1');
    const mainWant = 'include "rooms.bespoke"\r\n\r\n' + EDIT_SRC.replace('"Hello."', '"Hello, yard."');
    if (mainText !== mainWant) throw new Error(`saved main:\n${JSON.stringify(mainText)}\nwanted:\n${JSON.stringify(mainWant)}`);
    const roomsText = Buffer.from(edited['rooms.bespoke'].b64, 'base64').toString('latin1');
    if (roomsText !== '# rooms: included by main.bespoke.\nrelation Rested(who)\n') throw new Error(`saved rooms: ${JSON.stringify(roomsText)}`);
    let textCli = 'command line not built, not run';
    if (fs.existsSync(path.join(root, 'zig-out', 'bin', 'bespoke'))) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bespoke-studio-text-'));
      try {
        fs.writeFileSync(path.join(dir, 'main.bespoke'), mainText, 'latin1');
        fs.writeFileSync(path.join(dir, 'rooms.bespoke'), roomsText, 'latin1');
        const run = spawnSync(path.join(root, 'zig-out', 'bin', 'bespoke'), ['check', path.join(dir, 'main.bespoke')], { encoding: 'utf8' });
        if (run.status !== 0) throw new Error(`bespoke check on the edited project: ${run.stdout}${run.stderr}`);
        textCli = 'bespoke check passes on the saved files';
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
    console.log(`ok  new project and text: a non-empty folder refused, init's stage and text starters written and valid, an edit refused at line 6 and one kept with CRLF, New script added rooms.bespoke and its include; ${textCli}`);

    // 18. The demo games as examples.
    const exList = await evaluate('window.bespokeStudio.examples()');
    const manifest = JSON.parse(fs.readFileSync(path.join(root, 'studio', 'examples.json'), 'utf8')).examples;
    if (exList.length !== manifest.length || exList.some((e, i) => e.id !== manifest[i].id)) throw new Error(`examples: ${exList.map((e) => e.id).join(', ')}`);
    await evaluate('window.bespokeStudio.openExamples()');
    const pickerIds = await evaluate(`[...document.querySelectorAll('[data-window="examples"] [data-gadget^="ex:"]')]
      .map(button => button.dataset.gadget.slice(3))`);
    if (JSON.stringify(pickerIds) !== JSON.stringify(exList.map(e => e.id))) throw new Error(`example picker: ${pickerIds.join(', ')}`);
    const beforeResize = await evaluate(`(() => {
      const win = document.querySelector('[data-window="examples"]');
      const body = win && win.querySelector('.body');
      const list = win && win.querySelector('.list');
      return {
        winH: win ? win.clientHeight : 0,
        bodyH: body ? body.clientHeight : 0,
        listH: list ? list.clientHeight : 0,
      };
    })()`);
    if (!(beforeResize.listH > 200) || beforeResize.bodyH - beforeResize.listH > 80) throw new Error(`examples list did not fill window: ${JSON.stringify(beforeResize)}`);
    await click('[data-window="examples"] .g-zoom');
    const afterResize = await evaluate(`(() => {
      const win = document.querySelector('[data-window="examples"]');
      const list = win && win.querySelector('.list');
      const item = win && win.querySelector('[data-gadget="ex:harbour"]');
      return {
        listH: list ? list.clientHeight : 0,
        harbour: item ? item.textContent.trim() : '',
      };
    })()`);
    if (afterResize.listH <= beforeResize.listH + 50 || afterResize.harbour !== 'Lantern Watch: The Harbour') throw new Error(`examples resize failed: ${JSON.stringify({ beforeResize, afterResize })}`);
    await click('[data-window="examples"] [data-gadget="ex:lantern_watch"]');
    const examplesGone = await evaluate(`new Promise((resolve) => {
      const deadline = Date.now() + 3000;
      const poll = () => {
        if (!document.querySelector('[data-window="examples"]')) return resolve(true);
        if (Date.now() > deadline) return resolve(false);
        setTimeout(poll, 25);
      };
      poll();
    })`);
    if (!examplesGone) throw new Error('examples window stayed open after picking an example');
    s = await state();
    if (s.requester || !s.result || !s.result.valid || s.project?.name !== 'Lantern Watch' || s.project.main !== 'main.bespoke') throw new Error(`Lantern Watch example: ${JSON.stringify({ req: s.requester, result: s.result, project: s.project?.name, main: s.project?.main })}`);
    // Every demo plays from its script now (P50-13, D-235), so none opens with a Zig note.
    if (manifest.some((e) => e.host.length > 0)) throw new Error(`examples with Zig hooks: ${manifest.filter((e) => e.host.length > 0).map((e) => e.id).join(', ')}`);
    await evaluate(`(${observeAudio})()`);
    for (const [synthId, instCount, auditions] of [
      ['fm_concert', 0, ['Brass [B]']],
      ['sid_concert', 0, ['PWM Lead [W]']],
      ['custom_synth', 8, ['FM Brass [W]', 'SID PWM [P]']],
    ]) {
      await evaluate(`window.bespokeStudio.openExample('${synthId}').then(() => true)`);
      await noRequester();
      s = await state();
      if (!s.result || !s.result.valid) throw new Error(`${synthId} example invalid: ${JSON.stringify(s.result)}`);
      await evaluate('window.bespokeStudio.openTracker()');
      const stSynth = await waitFor(`${synthId} tracker scores`, async () => {
        const ts = await evaluate('window.bespokeStudio.trackerState()');
        return ts && ts.open && ts.scores && ts.scores.length === 9 ? ts : null;
      });
      const uneditable = stSynth.scores.filter((sc) => !sc.editable);
      if (uneditable.length > 0 || (stSynth.instruments || []).length !== instCount) {
        throw new Error(`${synthId} tracker editability mismatch: ${JSON.stringify(stSynth)}`);
      }
      await click('[data-window="tracker"] .g-close');
      for (const audition of auditions) {
        const synthRun = await evaluate('window.bespokeStudio.play().then(p => p.status)');
        if (synthRun !== 'running') throw new Error(`${synthId} did not run in Play: ${synthRun}`);
        const gadget = await evaluate(`[...document.querySelectorAll('[data-window="play"] [data-gadget^="button:"]')]
          .find(button => button.textContent.trim() === ${JSON.stringify(audition)})?.dataset.gadget`);
        if (!gadget) throw new Error(`${synthId} lacks ${audition}`);
        const before = (await state()).play.tick;
        await click(`[data-window="play"] [data-gadget="${gadget}"]`);
        await waitFor(`${synthId} ${audition} button tick`, async () => (await state()).play.tick > before, 450);
        await evaluate('window.parityAudio = false');
        await waitFor(`${synthId} ${audition} audio`, () => evaluate(
          'window.bespokeStudio.state().play.sound && window.parityAudio'
        ));
      }
      await click('[data-window="play"] .g-close');
    }
    console.log('ok  Studio concerts: FM, SID, and custom FM/SID auditions play non-silent audio');
    // P72-06 (D-352): the Lamplighter declares `speech: above`, and the play window runs the engine's
    // own browser runtime, so a speaker's balloon (fill 18,22,38) appears on its canvas as the game
    // plays. The count is taken at once (no balloon yet) and then polled until one is drawn.
    await evaluate("window.bespokeStudio.openExample('lamplighter').then(() => true)");
    await noRequester();
    const balloonPixels = () => evaluate(`(() => {
      const c = document.querySelector('[data-window="play"] canvas.stage');
      if (!c) return -1;
      const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
      let n = 0;
      for (let i = 0; i < d.length; i += 4) if (d[i] === 18 && d[i + 1] === 22 && d[i + 2] === 38) n++;
      return n;
    })()`);
    const lampRun = await evaluate('window.bespokeStudio.play().then((p) => p && p.status)');
    if (lampRun !== 'running') throw new Error(`lamplighter did not play: ${lampRun}`);
    const balloonsBefore = await balloonPixels();
    const balloonsDrawn = await waitFor('lamplighter speech balloons', async () => {
      const n = await balloonPixels();
      return n > balloonsBefore + 400 ? n : null;
    }, 30000);
    await click('[data-window="play"] .g-close');
    console.log(`ok  Studio play window draws speech: above balloons (${balloonsBefore} to ${balloonsDrawn} fill pixels)`);
    await evaluate("window.bespokeStudio.openExample('weathercock').then(() => true)");
    await noRequester();
    s = await state();
    const exFiles = s.project.files.map((f) => f.path);
    if (exFiles.join(',') !== 'art/weathercock/beacon-hill.png,art/weathercock/crank.png,art/weathercock/fog-whirl.png,art/weathercock/note.png,art/weathercock/sluice.png,art/weathercock/the-customs-house.png,art/weathercock/weathercock.png,art/weathercock/wren-s-attic.png,weathercock.bespoke' || !s.result.valid || s.project.files.some((f) => f.dirty)) throw new Error(`weathercock example: ${JSON.stringify({ files: exFiles, result: s.result })}`);
    const exRun = await evaluate('window.bespokeStudio.play().then((p) => p && p.status)');
    if (exRun !== 'running') throw new Error(`the example did not play: ${exRun}`);
    const soundReady = await evaluate(`new Promise((resolve) => {
      const deadline = Date.now() + 3000;
      const poll = () => {
        const b = document.querySelector('[data-gadget="play-sound"]');
        if (b && b.textContent.trim() === 'Sound off') return resolve(true);
        if (Date.now() > deadline) return resolve(false);
        setTimeout(poll, 25);
      };
      poll();
    })`);
    if (!soundReady) throw new Error('play window sound did not turn on automatically');
    await click('[data-gadget="play-sound"]');
    const mutedLabel = await evaluate('document.querySelector(\'[data-gadget="play-sound"]\').textContent.trim()');
    if (mutedLabel !== 'Sound on') throw new Error(`mute button label: ${mutedLabel}`);
    await evaluate('window.bespokeStudio.play().then((p) => p && p.sound)');
    const stayedMuted = await evaluate('document.querySelector(\'[data-gadget="play-sound"]\').textContent.trim()');
    if (stayedMuted !== 'Sound on') throw new Error(`play again should stay muted: ${stayedMuted}`);
    await click('[data-gadget="play-sound"]');
    const unmuted = await evaluate(`new Promise((resolve) => {
      const deadline = Date.now() + 3000;
      const poll = () => {
        const b = document.querySelector('[data-gadget="play-sound"]');
        if (b && b.textContent.trim() === 'Sound off') return resolve(true);
        if (Date.now() > deadline) return resolve(false);
        setTimeout(poll, 25);
      };
      poll();
    })`);
    if (!unmuted) throw new Error('Sound on button did not restart sound');
    await evaluate("window.bespokeStudio.playGadget('play-pause')");
    await evaluate(WRITE_FIXTURE({}));
    await evaluate(`${PROJECT_DIR}.then((d) => { window.__exSave = window.bespokeStudio.save({ handle: d }); return true; })`);
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    const exSaved = await evaluate(SNAPSHOT);
    const want = JSON.parse(spawnSync('python3', ['-c', `
import sys, json, base64; sys.path.insert(0, 'tools'); import build_examples as b
ex = next(e for e in b.manifest() if e['id'] == 'weathercock')
print(json.dumps({p: base64.b64encode(d).decode() for p, d in b.example_files(ex)}))`], { cwd: root, encoding: 'utf8' }).stdout);
    const gotNames = Object.keys(exSaved).sort();
    if (gotNames.join(',') !== Object.keys(want).sort().join(',')) throw new Error(`saved example files: ${gotNames.join(', ')}`);
    for (const [p, b] of Object.entries(want)) if (exSaved[p].b64 !== b) throw new Error(`saved example ${p} differs from build_examples.py`);
    s = await state();
    if (s.project.name !== 'project' || !s.project.writable || s.project.files.some((f) => f.dirty)) throw new Error(`after saving the example: ${JSON.stringify(s.project)}`);
    console.log(`ok  examples: ${exList.length} demos listed; Lantern Watch and Weathercock (with its 8 art PNGs) open silently, no example has Zig hooks, Weathercock checks and plays; Save wrote its ${gotNames.length} files into an empty folder byte for byte`);

    // 19. Last-project restore on refresh, in-browser draft autosave, Close project prompts, and Autosave to disk.
    await load('restore last project');
    s = await waitFor('restored weathercock project', async () => {
      const cur = await state();
      return cur.project && cur.project.name === 'project' && cur.project.files.length === 9 && cur.result && cur.result.valid ? cur : null;
    });
    if (s.project.files.some((f) => f.dirty)) throw new Error('restored clean project became dirty');

    await evaluate(WRITE_FIXTURE(VALID));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    await click('[data-window="project"] [data-gadget="edit-script"]');
    await waitFor('main script editor open', async () => ((await evaluate("window.bespokeStudio.scriptState('scripts/main.bespoke')")) || {}).editing ? true : null);
    const draftedSrc = Buffer.from(VALID['scripts/main.bespoke'], 'base64').toString('utf8') + '\n# draft comment\n';
    await evaluate(`window.bespokeStudio.scriptText('scripts/main.bespoke', ${JSON.stringify(draftedSrc)})`);
    await evaluate("window.bespokeStudio.scriptGadget('scripts/main.bespoke', 'script-apply')");
    s = await waitFor('draft autosaved', async () => {
      const cur = await state();
      const mf = cur.project && cur.project.files.find((f) => f.path === 'scripts/main.bespoke');
      return cur.draftSaved && mf && mf.dirty ? cur : null;
    });
    if (s.requester !== null) throw new Error(`draft autosave opened requester: ${s.requester}`);
    const draftLabelOk = await evaluate("document.querySelector('[data-window=\"project\"] .body').textContent.includes('(draft saved)')");
    if (!draftLabelOk) throw new Error('Project window did not show (draft saved)');
    const diskWhileOff = await evaluate(SNAPSHOT);
    if (diskWhileOff['scripts/main.bespoke'].b64 !== VALID['scripts/main.bespoke']) throw new Error('draft autosave touched disk while Autosave to disk was off');
    const beforeUnloadBlocked = await evaluate('!window.dispatchEvent(new Event("beforeunload", { cancelable: true }))');
    if (!beforeUnloadBlocked) throw new Error('beforeunload did not block when edits were unsaved');

    const acceptUnload = (raw) => {
      const msg = JSON.parse(raw.data);
      if (msg.method === 'Page.javascriptDialogOpening') {
        cdp.send('Page.handleJavaScriptDialog', { accept: true }).catch(() => {});
      }
    };
    cdp.socket.addEventListener('message', acceptUnload);
    try {
      await load('restore draft on refresh');
    } finally {
      cdp.socket.removeEventListener('message', acceptUnload);
    }
    s = await waitFor('restored unsaved draft', async () => {
      const cur = await state();
      const mf = cur.project && cur.project.files.find((f) => f.path === 'scripts/main.bespoke');
      return cur.project && cur.project.files.length === 4 && mf && mf.dirty && cur.draftSaved && cur.result && cur.result.valid ? cur : null;
    });
    await click('.bbar-tabs [data-tab="project"]');
    await click('[data-window="project"] [data-gadget="edit-script"]');
    await waitFor('draft script text open', async () => ((await evaluate("window.bespokeStudio.scriptState('scripts/main.bespoke')")) || {}).editing ? true : null);
    const restoredText = await evaluate("window.bespokeStudio.scriptState('scripts/main.bespoke').text");
    if (!restoredText.includes('# draft comment')) throw new Error(`restored draft lost edit: ${restoredText}`);

    // Closing with unsaved edits: Cancel keeps it, Lose edits drops it and stays closed on refresh.
    await click('.bbar-tabs [data-tab="project"]');
    await click('[data-window="project"] [data-gadget="close-project"]');
    await requester('Close project');
    await click('.req-buttons [data-gadget="cancel"]');
    await noRequester();
    s = await state();
    if (!s.project || !s.project.files.find((f) => f.path === 'scripts/main.bespoke').dirty) throw new Error('Cancel dropped project or dirty state');

    await click('.bbar-tabs [data-tab="project"]');
    await click('[data-window="project"] [data-gadget="close-project"]');
    await requester('Close project');
    await click('.req-buttons [data-gadget="discard"]');
    await noRequester();
    s = await waitFor('Lose edits closed project', async () => {
      const cur = await state();
      return cur.project === null ? cur : null;
    });
    const diskAfterDiscard = await evaluate(SNAPSHOT);
    if (diskAfterDiscard['scripts/main.bespoke'].b64 !== VALID['scripts/main.bespoke']) throw new Error('Lose edits modified disk');
    const saveDisabled = await evaluate("Boolean(document.querySelector('.tbar [data-gadget=\"save\"]').disabled)");
    if (!saveDisabled) throw new Error('toolbar Save stayed enabled after close');
    await load('stays closed on refresh');
    await delay(100);
    if (await evaluate('window.bespokeStudio.restoreLastProject()') || (await state()).project !== null) {
      throw new Error('closed project reopened on refresh');
    }

    // Autosave to disk toggle + Save when closing.
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    await evaluate("window.bespokeStudio.command('autosave-toggle')");
    s = await state();
    if (!s.autosave) throw new Error('autosave-toggle did not enable');
    const autosaveLabelOk = await evaluate("document.querySelector('[data-window=\"project\"] .body').textContent.includes('Autosave to disk: on')");
    if (!autosaveLabelOk) throw new Error('Project window did not show Autosave to disk: on');
    await click('[data-window="project"] [data-gadget="edit-script"]');
    await waitFor('autosave edit open', async () => ((await evaluate("window.bespokeStudio.scriptState('scripts/main.bespoke')")) || {}).editing ? true : null);
    const autoSrc = Buffer.from(VALID['scripts/main.bespoke'], 'base64').toString('utf8') + '\n# disk autosave\n';
    await evaluate(`window.bespokeStudio.scriptText('scripts/main.bespoke', ${JSON.stringify(autoSrc)})`);
    await evaluate("window.bespokeStudio.scriptGadget('scripts/main.bespoke', 'script-apply')");
    s = await waitFor('disk autosave flushed', async () => {
      const cur = await state();
      const mf = cur.project && cur.project.files.find((f) => f.path === 'scripts/main.bespoke');
      return mf && !mf.dirty ? cur : null;
    });
    if (s.requester !== null) throw new Error(`disk autosave showed requester: ${s.requester}`);
    const diskAutosaved = await evaluate(SNAPSHOT);
    if (!Buffer.from(diskAutosaved['scripts/main.bespoke'].b64, 'base64').toString('utf8').includes('# disk autosave')) {
      throw new Error('Autosave to disk did not write edit');
    }
    await evaluate("window.bespokeStudio.command('autosave-toggle')");
    const secondEdit = autoSrc + '# save on close\n';
    await evaluate(`window.bespokeStudio.scriptText('scripts/main.bespoke', ${JSON.stringify(secondEdit)})`);
    await evaluate("window.bespokeStudio.scriptGadget('scripts/main.bespoke', 'script-apply')");
    await click('.bbar-tabs [data-tab="project"]');
    await click('[data-window="project"] [data-gadget="close-project"]');
    await requester('Close project');
    await click('.req-buttons [data-gadget="save"]');
    await noRequester();
    s = await waitFor('Close + Save closed project', async () => {
      const cur = await state();
      return cur.project === null ? cur : null;
    });
    const diskSavedOnClose = await evaluate(SNAPSHOT);
    if (!Buffer.from(diskSavedOnClose['scripts/main.bespoke'].b64, 'base64').toString('utf8').includes('# save on close')) {
      throw new Error('Close + Save did not write final edit');
    }
    console.log('ok  lifecycle: clean project and unsaved draft restore on refresh, beforeunload guards dirty edits, Close project offers Save/Lose edits/Cancel and stays closed, Autosave to disk writes quietly');

    // 3b. Phase 51: Window tiling (Alt+Left/Right, gadgets, Alt+G 2x2 grid, Alt+F float, reload persistence, and 1920/<900px widths).
    await evaluate(WRITE_FIXTURE(VALID));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    await evaluate('window.bespokeStudio.openAbout()');
    await evaluate('window.bespokeStudio.openScript("scripts/main.bespoke", 1, 0)');
    await evaluate('window.bespokeStudio.openScript("scripts/rooms/yard.bespoke", 1, 0)');
    const preTile = await evaluate('window.bespokeStudio.windowRects().find((w) => w.id === "script:scripts/rooms/yard.bespoke")');
    await key('ArrowLeft', 'ArrowLeft', 37, 1);
    let rects = await evaluate('window.bespokeStudio.windowRects()');
    const rRoomsL = rects.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
    const rMainR = rects.find((w) => w.id === 'script:scripts/main.bespoke');
    if (!rRoomsL || rRoomsL.tile !== 'left' || rRoomsL.rect.x !== 0 || rRoomsL.rect.w !== 640
      || !rMainR || rMainR.tile !== 'right' || rMainR.rect.x !== 640 || rMainR.rect.w !== 640) {
      throw new Error(`P51-02 Alt+Left tile mismatch: ${JSON.stringify(rects)}`);
    }
    await click('[data-window="script:scripts/rooms/yard.bespoke"] .g-tile-r');
    rects = await evaluate('window.bespokeStudio.windowRects()');
    const rRoomsR = rects.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
    if (!rRoomsR || rRoomsR.tile !== 'right' || rRoomsR.rect.x !== 640) {
      throw new Error(`P51-02 g-tile-r gadget mismatch: ${JSON.stringify(rRoomsR)}`);
    }
    await key('f', 'KeyF', 70, 1);
    await key('g', 'KeyG', 71, 1);
    rects = await evaluate('window.bespokeStudio.windowRects()');
    const tiles4 = rects.slice(0, 4).map((w) => w.tile).sort();
    if (tiles4.join(',') !== 'bl,br,tl,tr') {
      throw new Error(`P51-03 2x2 grid tiles mismatch: ${JSON.stringify(rects)}`);
    }
    await key('f', 'KeyF', 70, 1);
    rects = await evaluate('window.bespokeStudio.windowRects()');
    const restoredFloat = rects.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
    if (!restoredFloat || restoredFloat.tile !== null
      || restoredFloat.rect.x !== preTile.rect.x || restoredFloat.rect.y !== preTile.rect.y
      || restoredFloat.rect.w !== preTile.rect.w || restoredFloat.rect.h !== preTile.rect.h) {
      throw new Error(`P51-03 Alt+F float restore mismatch: got ${JSON.stringify(restoredFloat)}, want ${JSON.stringify(preTile)}`);
    }
    await key('ArrowLeft', 'ArrowLeft', 37, 1);
    await evaluate('window.bespokeStudio.flushLayout()');
    await load('P51-04 reload window layout');
    await waitFor('P51-04 tiled layout restored', async () => {
      const wr = await evaluate('window.bespokeStudio.windowRects()');
      const a = wr.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
      const b = wr.find((w) => w.id === 'script:scripts/main.bespoke');
      return a && a.tile === 'left' && b && b.tile === 'right' ? wr : null;
    });
    await load('P51-04 second reload');
    await waitFor('P51-04 tiled layout survived second reload', async () => {
      const wr = await evaluate('window.bespokeStudio.windowRects()');
      const a = wr.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
      const b = wr.find((w) => w.id === 'script:scripts/main.bespoke');
      return a && a.tile === 'left' && b && b.tile === 'right' ? wr : null;
    });
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false });
    await waitFor('P51-05 1920px split', async () => {
      const wr = await evaluate('window.bespokeStudio.windowRects()');
      const a = wr.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
      const b = wr.find((w) => w.id === 'script:scripts/main.bespoke');
      return a && b && a.rect.w === 960 && b.rect.x === 960 && b.rect.w === 960 ? wr : null;
    });
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 800, height: 600, deviceScaleFactor: 1, mobile: false });
    await waitFor('P51-05 <900px full area tile', async () => {
      const wr = await evaluate('window.bespokeStudio.windowRects()');
      const a = wr.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
      return a && a.rect.x === 0 && a.rect.w === 800 ? wr : null;
    });
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 800, deviceScaleFactor: 1, mobile: false });
    await waitFor('P51-05 restored 1280px split', async () => {
      const wr = await evaluate('window.bespokeStudio.windowRects()');
      const a = wr.find((w) => w.id === 'script:scripts/rooms/yard.bespoke');
      const b = wr.find((w) => w.id === 'script:scripts/main.bespoke');
      return a && b && a.rect.w === 640 && b.rect.x === 640 && b.rect.w === 640 ? wr : null;
    });
    await click('.bbar-tabs [data-tab="project"]');
    await click('[data-window="project"] [data-gadget="close-project"]');
    await waitFor('P51 cleanup closed', async () => ((await state()).project === null ? true : null));
    console.log('ok  P51 window tiling: Alt+Left/Right + gadgets, Alt+G 2x2 grid, Alt+F float restore, reload persistence, 1920px split, and <900px full area');

    // P67-05a: Non-FSA file pickers (<input type="file"> load, blob download save and HTML export).
    const nonFsaScript = `(() => {
      try { delete window.showDirectoryPicker; } catch {}
      try { delete window.showOpenFilePicker; } catch {}
      try { delete window.showSaveFilePicker; } catch {}
      Object.defineProperty(window, 'showDirectoryPicker', { value: undefined, configurable: true });
      Object.defineProperty(window, 'showOpenFilePicker', { value: undefined, configurable: true });
      Object.defineProperty(window, 'showSaveFilePicker', { value: undefined, configurable: true });
      window.__p67Blobs = new Map();
      window.__p67Downloads = [];
      window.__p67InputClicks = 0;
      const origCreateUrl = URL.createObjectURL.bind(URL);
      URL.createObjectURL = (blob) => {
        const u = origCreateUrl(blob);
        window.__p67Blobs.set(u, blob);
        return u;
      };
      const origAnchorClick = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function () {
        if (this.hasAttribute('download')) {
          const blob = window.__p67Blobs.get(this.href);
          const rec = { download: this.download, type: blob ? blob.type : '', size: blob ? blob.size : 0, text: null };
          window.__p67Downloads.push(rec);
          if (blob) rec._p = blob.text().then((t) => { rec.text = t; });
          return;
        }
        return origAnchorClick.call(this);
      };
      const origInputClick = HTMLInputElement.prototype.click;
      HTMLInputElement.prototype.click = function () {
        if (this.type === 'file' && Array.isArray(window.__p67Files)) {
          window.__p67InputClicks += 1;
          const dt = new DataTransfer();
          for (const f of window.__p67Files) {
            const bytes = Uint8Array.from(atob(f.b64), (c) => c.charCodeAt(0));
            dt.items.add(new File([bytes], f.name, { type: f.type || 'text/plain' }));
          }
          this.files = dt.files;
          this.dispatchEvent(new Event('change'));
          return;
        }
        return origInputClick.call(this);
      };
    })()`;
    const nonFsaHook = await cdp.send('Page.addScriptToEvaluateOnNewDocument', { source: nonFsaScript });
    s = await load('P67-05 non-FSA');
    const apisGone = await evaluate('typeof window.showDirectoryPicker === "undefined" && typeof window.showOpenFilePicker === "undefined" && typeof window.showSaveFilePicker === "undefined"');
    if (!apisGone) throw new Error('FSA APIs still defined in non-FSA stub');
    const NON_FSA_SRC = 'scene Hall:\n  cast: Hero\n  marks: Door\n\nroutine Greet(Hero):\n  say Hero: "Before."\n';
    await evaluate(`window.__p67Files = [{ name: 'main.bespoke', type: 'text/plain', b64: ${JSON.stringify(b64(NON_FSA_SRC))} }]; true`);
    await click('[data-window="project"] [data-gadget="open-files"]');
    await waitFor('P67-05 non-FSA project opened', async () => {
      const cur = await state();
      return cur.project && cur.project.files.some((f) => f.path === 'main.bespoke') ? cur : null;
    });
    const inputClicks = await evaluate('window.__p67InputClicks');
    s = await state();
    if (inputClicks !== 1 || s.project.writable !== false || !s.result || !s.result.valid) {
      throw new Error(`non-FSA open state: clicks=${inputClicks} ${JSON.stringify(s.project)} ${JSON.stringify(s.result)}`);
    }
    await evaluate("window.bespokeStudio.openScript('main.bespoke', 1, 0, { edit: true })");
    await waitFor('non-FSA script window', async () => (((await evaluate("window.bespokeStudio.scriptState('main.bespoke')")) || {}).editing ? true : null));
    await evaluate(`window.bespokeStudio.scriptText('main.bespoke', ${JSON.stringify(NON_FSA_SRC.replace('Before.', 'After.'))})`);
    await evaluate("window.bespokeStudio.scriptGadget('main.bespoke', 'script-apply')");
    await waitFor('non-FSA script applied dirty', async () => ((await state()).project.files.find((f) => f.path === 'main.bespoke').dirty ? true : null));
    await evaluate('window.__p67Save = window.bespokeStudio.save(); true');
    await requester('Save');
    await click('.req-buttons .gad');
    await noRequester();
    await waitFor('non-FSA save cleared dirty', async () => (!(await state()).project.files.find((f) => f.path === 'main.bespoke').dirty ? true : null));
    await evaluate('Promise.all(window.__p67Downloads.map((d) => d._p || Promise.resolve()))');
    const saveRes = await evaluate('window.__p67Save');
    const saveDl = await evaluate('window.__p67Downloads.find((d) => d.download === "main.bespoke")');
    if (!saveRes || saveRes.downloaded !== 1 || !saveDl || !saveDl.text.includes('After.')) {
      throw new Error(`non-FSA save download: ${JSON.stringify(saveRes)} ${JSON.stringify(saveDl)}`);
    }
    await evaluate("window.bespokeStudio.exportPage({ kind: 'text' }); true");
    await requester('Export page');
    await click('.req-buttons .gad');
    await noRequester();
    const expDl = await evaluate(`Promise.all(window.__p67Downloads.map((d) => d._p || Promise.resolve())).then(() => {
      const d = window.__p67Downloads.find((x) => /\\.html$/i.test(x.download));
      return d ? { download: d.download, size: d.size, hasDoctype: Boolean(d.text && /<!doctype html>/i.test(d.text)), hasLicense: Boolean(d.text && d.text.includes('bespoke-license')), head: d.text ? d.text.slice(0, 80) : null } : null;
    })`);
    if (!expDl || !expDl.hasDoctype || !expDl.hasLicense) {
      throw new Error(`non-FSA html export: ${JSON.stringify(expDl)}`);
    }
    await cdp.send('Page.removeScriptToEvaluateOnNewDocument', { identifier: nonFsaHook.identifier });
    await evaluate('window.bespokeStudio.closeProject({ force: true })');
    await waitFor('P67-05 non-FSA project closed', async () => ((await state()).project === null ? true : null));
    console.log(`ok  P67-05 non-FSA pickers: <input type="file"> load, blob download save (${saveDl.size} B), and HTML export (${expDl.size} B)`);

    // P67-05b: Narrow-viewport (390x844) touch flows in Paint and Room editors.
    const atMost = (label, p, ms = 15000) => Promise.race([p, delay(ms).then(() => { throw new Error(`hung at ${label}`); })]);
    s = await load('P67-05 narrow touch');
    await atMost('write vault', evaluate(WRITE_FIXTURE(VAULT)));
    await delay(20);
    await atMost('open vault dir', evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`));
    await atMost('open art', evaluate('window.bespokeStudio.openArt().then(() => true)'));
    await waitFor('Vault open for touch test', async () => ((await state()).project && (await state()).paint.images.length ? true : null));
    await atMost('mobile viewport', cdp.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 2, mobile: true }));
    await atMost('touch emulation', cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 }));

    const touchSheet = (await state()).paint.images.find((i) => i.file);
    await atMost('open image', evaluate(`window.bespokeStudio.openImage(${JSON.stringify(touchSheet.name)}).then(() => true)`));
    const touchPaintWin = `[data-window="paint:${touchSheet.name}"]`;
    const touchPaintSel = `${touchPaintWin} .paint-canvas`;
    const paintPt = await waitFor('paint canvas at 390px', async () => evaluate(`(() => {
      const c = document.querySelector(${JSON.stringify(touchPaintSel)});
      const v = c && c.parentElement;
      if (!c || !v) return null;
      const r = c.getBoundingClientRect();
      const vr = v.getBoundingClientRect();
      const left = Math.max(r.left, vr.left, 0);
      const top = Math.max(r.top, vr.top, 0);
      const right = Math.min(r.right, vr.right, window.innerWidth);
      const bottom = Math.min(r.bottom, vr.bottom, window.innerHeight);
      if (right - left < 12 || bottom - top < 12) return null;
      const x = Math.round(left + Math.min(16, (right - left) / 2));
      const y = Math.round(top + Math.min(16, (bottom - top) / 2));
      if (document.elementFromPoint(x, y) !== c) return null;
      const ed = window.bespokeStudio.state().paint.editors.find((e) => e.name === ${JSON.stringify(touchSheet.name)});
      const px = Math.floor((x - r.left) * ed.size[0] / r.width);
      const py = Math.floor((y - r.top) * ed.size[1] / r.height);
      const cur = window.bespokeStudio.pixelAt(${JSON.stringify(touchSheet.name)}, px, py);
      const pal = ed.panelColours || [];
      const diffIdx = pal.findIndex((col) => !cur || col[0] !== cur[0] || col[1] !== cur[1] || col[2] !== cur[2]);
      return { x, y, diffIdx };
    })()`));
    if (paintPt.diffIdx >= 0) {
      await atMost('pick contrasting swatch', evaluate(`document.querySelector('${touchPaintWin} [data-gadget="colour:${paintPt.diffIdx}"]').click(); true`));
    }
    const paintOverflow = await atMost('paint overflow', evaluate('document.documentElement.scrollWidth > window.innerWidth + 1'));
    if (paintOverflow) throw new Error('horizontal overflow in Paint at 390px');
    await atMost('paint touchStart', cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: paintPt.x, y: paintPt.y, id: 1 }] }));
    await atMost('paint touchMove', cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: paintPt.x + 6, y: paintPt.y, id: 1 }] }));
    await atMost('paint touchEnd', cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }));
    await waitFor('Paint touch stroke undo increment', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === touchSheet.name);
      return ed && ed.undo >= 1 ? ed : null;
    });
    const undoPt = await waitFor('Paint undo gadget visible at 390px', async () => evaluate(`(() => {
      const b = document.querySelector('[data-window="paint:${touchSheet.name}"] [data-gadget="undo"]');
      if (!b) return null;
      b.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      const r = b.getBoundingClientRect();
      return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) };
    })()`));
    await atMost('undo touchStart', cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: undoPt.x, y: undoPt.y, id: 1 }] }));
    await atMost('undo touchEnd', cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }));
    await waitFor('Paint touch undo restored', async () => {
      const ed = (await state()).paint.editors.find((e) => e.name === touchSheet.name);
      return ed && ed.undo === 0 ? ed : null;
    });
    await atMost('close paint', evaluate(`document.querySelector('[data-window="paint:${touchSheet.name}"] .g-close').click(); true`));

    await atMost('open rooms', evaluate('window.bespokeStudio.openRooms()'));
    const touchScene = (await state()).rooms.scenes[0];
    await atMost('open scene', evaluate(`window.bespokeStudio.openScene(${JSON.stringify(touchScene)})`));
    const touchRoomSel = `[data-window="room:${touchScene}"] .room-canvas`;
    const roomBeforeTouch = await waitFor('room place coordinates at 390px', async () => evaluate(`(() => {
      const s = window.bespokeStudio.state();
      const ed = s.rooms.editors.find((e) => e.name === ${JSON.stringify(touchScene)});
      const c = document.querySelector(${JSON.stringify(touchRoomSel)});
      const v = c && c.parentElement;
      if (!ed || !ed.places.length || !c || !v) return null;
      const p = ed.places.find((x) => !x.prop) || ed.places[0];
      const r0 = c.getBoundingClientRect();
      const targetX = (p.drawn.x * r0.width) / ed.width;
      const targetY = (p.drawn.y * r0.height) / (ed.width * 9 / 16);
      v.scrollLeft = Math.max(0, Math.round(targetX - v.clientWidth / 2));
      v.scrollTop = Math.max(0, Math.round(targetY - v.clientHeight / 2));
      const r = c.getBoundingClientRect();
      const vr = v.getBoundingClientRect();
      const cx = Math.round(r.left + (p.drawn.x * r.width) / ed.width);
      const cy = Math.round(r.top + (p.drawn.y * r.height) / (ed.width * 9 / 16));
      const minX = Math.max(vr.left, 0);
      const maxX = Math.min(vr.right, window.innerWidth);
      const moveDx = cx + 20 < maxX ? 20 : -20;
      if (cx < minX || cx > maxX || document.elementFromPoint(cx, cy) !== c) return null;
      return { name: p.name, x: p.x, y: p.y, cx, cy, moveDx };
    })()`));
    await atMost('room touchStart', cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: roomBeforeTouch.cx, y: roomBeforeTouch.cy, id: 1 }] }));
    await atMost('room touchMove', cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: roomBeforeTouch.cx + roomBeforeTouch.moveDx, y: roomBeforeTouch.cy, id: 1 }] }));
    await atMost('room touchEnd', cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }));
    await waitFor('Room touch drag moved mark', async () => {
      const ed = (await state()).rooms.editors.find((e) => e.name === touchScene);
      const p = ed && ed.places.find((q) => q.name === roomBeforeTouch.name);
      return p && p.x !== roomBeforeTouch.x ? p : null;
    });
    await atMost('room undo', evaluate(`window.bespokeStudio.roomGadget(${JSON.stringify(touchScene)}, 'undo')`));
    await waitFor('Room touch undo restored mark', async () => {
      const ed = (await state()).rooms.editors.find((e) => e.name === touchScene);
      const p = ed && ed.places.find((q) => q.name === roomBeforeTouch.name);
      return p && p.x === roomBeforeTouch.x && p.y === roomBeforeTouch.y ? p : null;
    });
    await atMost('disable touch', cdp.send('Emulation.setTouchEmulationEnabled', { enabled: false }));
    await atMost('restore viewport', cdp.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 800, deviceScaleFactor: 1, mobile: false }));
    await atMost('close touch project', evaluate('window.bespokeStudio.closeProject({ force: true })'));
    await waitFor('P67-05 touch cleanup closed', async () => ((await state()).project === null ? true : null));
    console.log('ok  P67-05 narrow touch (390px): Paint stroke/undo without overflow and Room drag/undo via CDP touch events');

    // 4. The compiler module fails to load.
    const hook = await cdp.send('Page.addScriptToEvaluateOnNewDocument', {
      source: 'WebAssembly.instantiate = () => Promise.reject(new Error("test fault"));',
    });
    s = await load('compiler fault');
    if (s.compiler.state !== 'unavailable' || !/test fault/.test(s.compiler.error)) throw new Error(`fault: ${JSON.stringify(s.compiler)}`);
    await waitFor('fault panel', async () => ((await state()).fault ? true : null));
    await click('.fault');
    await waitFor('fault panel to close', async () => (!(await state()).fault ? true : null));
    await evaluate(WRITE_FIXTURE(VALID));
    await evaluate(`${PROJECT_DIR}.then((d) => window.bespokeStudio.openDirectory(d))`);
    s = await state();
    if (!s.project || s.project.files.length !== 4 || s.result !== null) throw new Error(`fault open: ${JSON.stringify(s)}`);
    await evaluate('window.bespokeStudio.check(); true');
    await requester('Check');
    await key('Escape', 'Escape', 27);
    await noRequester();
    await evaluate('window.bespokeStudio.play(); true');
    await requester('Play');
    await key('Escape', 'Escape', 27);
    await noRequester();
    await cdp.send('Page.removeScriptToEvaluateOnNewDocument', { identifier: hook.identifier });
    await evaluate('window.bespokeStudio.closeProject({ force: true })');
    console.log('ok  compiler fault: fault panel, then a working workspace that opens a project and explains Check and Play');

    // 5. A saved setting the page cannot use.
    await evaluate("localStorage.setItem('bespoke.studio.scale', 'banana'); true");
    s = await load('bad setting');
    await requester('Settings');
    if (s.scale !== 2) throw new Error(`bad setting: scale ${s.scale}`);
    await click('.req-buttons .gad');
    await noRequester();
    const stored = await evaluate("localStorage.getItem('bespoke.studio.scale')");
    if (stored !== '2') throw new Error(`Use 2x stored ${stored}`);
    await evaluate("localStorage.removeItem('bespoke.studio.scale'); true");
    console.log('ok  bad saved scale: reported, 2x used, replaced on request');

    const faults = (await state()).faults;
    if (faults.length) throw new Error(`unexpected faults: ${faults.join(' | ')}`);
    cdp.close();
  } finally {
    const exited = new Promise((resolve) => child.once('exit', resolve));
    if (child.exitCode === null) child.kill('SIGTERM');
    await Promise.race([exited, delay(5000)]);
    if (child.exitCode === null) child.kill('SIGKILL');
    try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 20, retryDelay: 100 }); } catch (error) {
      console.warn(`WARN could not remove Chrome profile ${profile}: ${error.message}`);
    }
  }
}

async function main() {
  const page = fs.readFileSync(path.join(root, 'site', 'studio.html'));
  const server = http.createServer((req, res) => {
    if (req.method === 'GET' && new URL(req.url, 'http://localhost').pathname === '/studio.html') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }).end(page);
    } else res.writeHead(404).end();
  });
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
  try {
    await run(`http://127.0.0.1:${server.address().port}/studio.html`);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
}

main().catch((error) => {
  console.error(`FAIL studio smoke: ${error.message}`);
  if (stderr.trim()) console.error(stderr.trim().split('\n').slice(-5).join('\n'));
  process.exit(1);
});
