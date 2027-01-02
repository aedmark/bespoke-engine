// BeSpoke Studio, P47-01 (D-151, D-192): the workspace screen, a project window that opens a
// folder or files, checks a script with the engine's compiler, and shows its diagnostics in
// place; the play window (P47-06, D-195, play.js), which runs the built game in a module of its
// own; the pixel editor (P47-02, D-196, paint.js), which paints the PNG sheets a script names;
// the room editor (P47-03, D-200, room.js), which lays out a scene as its room block; and the
// cast editor (P47-05, D-202, cast.js), which adds names to scenes and sets display names,
// axes, starting values, and red lines; the dilemma editor (P47-13, D-203, dilemma.js); and
// the read-only dialogue map (P47-04, D-204, talk.js). An edited file's new bytes stay in the page until Save writes them. The Studio keeps a recoverable workspace of its own in browser storage
// (the last project's handles and bytes, drafts, open tools, autosave, the last run's snapshot; D-151 item 6, D-237): files on disk stay the source of truth, and nothing is written back unless an
// editor changed it and the author saved.
//
// Failed modes fall back to a working screen (D-192 item 5): the workspace and its windows
// depend only on this page's script and the baked font table. The compiler module, a saved
// setting, a project file, and every handler can fail; each failure is shown, and the author is
// left at a workspace that still opens, checks, and saves what it can.
'use strict';

(function studio() {
  const SCALE_KEY = 'bespoke.studio.scale';
  const TOOLS_KEY = 'bespoke.studio.tools';
  const AUTOSAVE_KEY = 'bespoke.studio.autosave';
  const AUTOSAVE_NEEDS_SAVE = 'Autosave to disk waits for Save: the browser asks for permission on a click.';
  const SNAPSHOT_LS_KEY = 'bespoke.studio.lastSnapshot';
  const DRAFT_LS_KEY = 'bespoke.studio.draft';
  const DB_NAME = 'bespoke.studio';
  const DB_STORE = 'state';
  const SCALES = [1, 2, 3];
  const DEFAULT_SCALE = 2;
  // What a project folder contributes: scripts and the images they name. Everything else in
  // the folder is never read and never written, so it stays byte-identical by construction.
  const KEEP = /\.(bespoke|png)$/i;
  const SKIP_DIRS = new Set(['zig-out', '.zig-cache', 'zig-cache', 'node_modules']);
  // The compiler expands at most 256 files (includes.MAX_FILES) and 16 MiB of source; a PNG may
  // be 16 MiB (png.MAX_FILE). The total keeps one page's memory bounded.
  const MAX_FILES = 256;
  const MAX_FILE_BYTES = 16 * 1024 * 1024;
  const MAX_TOTAL_BYTES = 64 * 1024 * 1024;
  const MAX_DEPTH = 8;

  const S = {
    picked: null, // the script the Project list has picked (pickedScript)
    ready: false,
    scale: DEFAULT_SCALE,
    toolsDock: 'bar',
    autosave: false,
    autosaveNote: '', // why the last quiet write to disk did not happen
    draftSaved: false,
    pendingReopen: null,
    storage: true,
    compiler: { state: 'loading', error: '' },
    project: null,
    result: null,
    faults: [],
  };

  const isMac = /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent || '');
  const root = document.getElementById('studio');
  const desk = createDesk(root, STUDIO_FONT);
  desk.keyName = (item) => (item.alt ? `Alt ${item.alt}` : `${isMac ? 'Cmd' : 'Ctrl'} ${item.key}`);

  // ------------------------------------------------------------ faults

  let faultShowing = null;
  function reportFault(lines) {
    S.faults.push(lines.join(' '));
    // One panel at a time; a burst of failures adds up behind it instead of stacking panels.
    if (faultShowing) return faultShowing;
    faultShowing = desk.fault([...lines, 'The workspace is still running. Click to go on.']).then(() => { faultShowing = null; });
    return faultShowing;
  }
  desk.onHandlerError = (err) => reportFault(['A Studio window stopped on an error:', errText(err)]);
  window.addEventListener('error', (e) => reportFault(['The Studio hit an error:', e.message || 'unknown error']));
  window.addEventListener('unhandledrejection', (e) => reportFault(['The Studio hit an error:', errText(e.reason)]));

  function errText(err) {
    if (!err) return 'unknown error';
    return String(err.message || err).slice(0, 200);
  }

  // ------------------------------------------------------------ settings

  function applyScale(n) {
    S.scale = n;
    document.documentElement.style.setProperty('--px', `${n}px`);
  }

  // A saved setting the page cannot use is reported and replaced by the default for this visit;
  // the saved value is only overwritten when the author picks a scale.
  function loadSettings() {
    let raw = null;
    try { raw = window.localStorage.getItem(SCALE_KEY); } catch { S.storage = false; }
    if (raw === null) { applyScale(DEFAULT_SCALE); return null; }
    const n = Number(raw);
    if (SCALES.includes(n)) { applyScale(n); return null; }
    applyScale(DEFAULT_SCALE);
    return raw;
  }

  function saveScale(n) {
    applyScale(n);
    try { window.localStorage.setItem(SCALE_KEY, String(n)); } catch { S.storage = false; }
    screen.setMenus(menus());
    for (const w of screen.windows) w.port.post({ kind: 'resize', w: w.rect.w, h: w.rect.h });
  }

  function loadToolsDock() {
    let raw = null;
    try { raw = window.localStorage.getItem(TOOLS_KEY); } catch { S.storage = false; }
    S.toolsDock = raw === 'window' ? 'window' : 'bar';
  }

  function setToolsDock(mode) {
    S.toolsDock = mode === 'window' ? 'window' : 'bar';
    try { window.localStorage.setItem(TOOLS_KEY, S.toolsDock); } catch { S.storage = false; }
    if (S.toolsDock === 'window') toolsWindow();
    else if (toolsWin) { toolsWin.close(); toolsWin = null; }
    screen.setMenus(menus());
    renderTools();
  }

  function loadAutosave() {
    let raw = null;
    try { raw = window.localStorage.getItem(AUTOSAVE_KEY); } catch { S.storage = false; }
    S.autosave = raw === '1';
  }

  function toggleAutosave() {
    S.autosave = !S.autosave;
    S.autosaveNote = '';
    try { window.localStorage.setItem(AUTOSAVE_KEY, S.autosave ? '1' : '0'); } catch { S.storage = false; }
    screen.setMenus(menus());
    renderProject();
    if (S.autosave && dirtyFiles().length > 0) scheduleAutosave();
  }

  // ------------------------------------------------------------ persistence and autosave

  let dbPromise = null;
  function openDb() {
    if (dbPromise) return dbPromise;
    dbPromise = new Promise((resolve) => {
      if (typeof indexedDB === 'undefined') { resolve(null); return; }
      try {
        const req = indexedDB.open(DB_NAME, 1);
        req.onupgradeneeded = () => {
          const db = req.result;
          if (!db.objectStoreNames.contains(DB_STORE)) db.createObjectStore(DB_STORE);
        };
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => resolve(null);
      } catch { resolve(null); }
    });
    return dbPromise;
  }

  async function dbGet(key) {
    const db = await openDb();
    if (!db) return null;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(DB_STORE, 'readonly');
        const req = tx.objectStore(DB_STORE).get(key);
        req.onsuccess = () => resolve(req.result || null);
        req.onerror = () => resolve(null);
      } catch { resolve(null); }
    });
  }

  async function dbSet(key, value) {
    const db = await openDb();
    if (!db) return false;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(DB_STORE, 'readwrite');
        tx.objectStore(DB_STORE).put(value, key);
        tx.oncomplete = () => resolve(true);
        tx.onerror = () => resolve(false);
        tx.onabort = () => resolve(false);
      } catch { resolve(false); }
    });
  }

  async function dbDel(key) {
    const db = await openDb();
    if (!db) return false;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(DB_STORE, 'readwrite');
        tx.objectStore(DB_STORE).delete(key);
        tx.oncomplete = () => resolve(true);
        tx.onerror = () => resolve(false);
        tx.onabort = () => resolve(false);
      } catch { resolve(false); }
    });
  }

  function toB64(bytes) {
    if (!bytes) return null;
    let bin = '';
    for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(bin);
  }

  function fromB64(str) {
    if (!str) return null;
    return Uint8Array.from(atob(str), (c) => c.charCodeAt(0));
  }

  let layoutTimer = null;
  let restoringLayout = false;

  function captureWindowLayout() {
    return screen.windows.filter((w) => !w.closed)
      .sort((a, b) => (Number(a.el.style.zIndex) || 0) - (Number(b.el.style.zIndex) || 0))
      .map((w) => ({
        id: w.id,
        rect: { ...w.rect },
        tile: w.tile || null,
        floatRect: w.floatRect ? { ...w.floatRect } : null,
        active: desk.activeWindow === w,
      }));
  }

  function scheduleLayoutSave() {
    if (restoringLayout || !S.project || !S.project.files.length) return;
    clearTimeout(layoutTimer);
    layoutTimer = setTimeout(() => { persistProjectRecord().catch(() => {}); }, 150);
  }

  function serializeProject(p) {
    return {
      kind: 'snapshot',
      name: p.name,
      example: p.example || null,
      main: p.main || null,
      windows: captureWindowLayout(),
      files: p.files.map((f) => ({
        path: f.path,
        bytes: f.bytes,
        original: f.original || null,
        dirty: Boolean(f.dirty),
        isNew: Boolean(f.isNew),
      })),
    };
  }

  function serializeDraft(p) {
    return {
      name: p.name,
      main: p.main || null,
      files: dirtyFiles().map((f) => ({
        path: f.path,
        bytes: f.bytes,
        original: f.original || null,
        isNew: Boolean(f.isNew),
      })),
    };
  }

  function writeLsJson(key, rec) {
    try {
      const json = JSON.stringify({
        ...rec,
        kind: rec.kind || 'draft',
        files: (rec.files || []).map((f) => ({ ...f, bytes: toB64(f.bytes), original: toB64(f.original) })),
      });
      if (json.length > 2 * 1024 * 1024) return false;
      window.localStorage.setItem(key, json);
      return true;
    } catch { return false; }
  }

  function readLsJson(key) {
    try {
      const raw = window.localStorage.getItem(key);
      if (!raw) return null;
      const rec = JSON.parse(raw);
      return {
        ...rec,
        files: (rec.files || []).map((f) => ({ ...f, bytes: fromB64(f.bytes), original: fromB64(f.original) })),
      };
    } catch { return null; }
  }

  let persistChain = Promise.resolve();
  function runPersist(fn) {
    const next = persistChain.then(fn, fn);
    persistChain = next.catch(() => {});
    return next;
  }

  async function persistProjectRecord() {
    const epoch = projectEpoch;
    const p = S.project;
    if (!p || !p.files.length) return;
    const snap = (!p.handle || p.example) ? serializeProject(p) : null;
    const windows = p.handle && !p.example ? captureWindowLayout() : null;
    await runPersist(async () => {
      if (projectEpoch !== epoch || S.project !== p || !p.files.length) return;
      if (p.handle && !p.example) {
        const stored = await dbSet('lastProject', { kind: 'handle', name: p.name, main: p.main || null, windows, handle: p.handle });
        if (stored) {
          try { window.localStorage.removeItem(SNAPSHOT_LS_KEY); } catch {}
          return;
        }
      }
      const rec = snap || serializeProject(p);
      if (!await dbSet('lastProject', rec)) writeLsJson(SNAPSHOT_LS_KEY, rec);
      else { try { window.localStorage.removeItem(SNAPSHOT_LS_KEY); } catch {} }
    });
  }

  async function persistDraftNow() {
    const p = S.project;
    if (!p) return;
    const dirty = dirtyFiles();
    if (!dirty.length) {
      S.draftSaved = false;
      await dbDel('draft');
      try { window.localStorage.removeItem(DRAFT_LS_KEY); } catch {}
      if (!p.handle || p.example) await persistProjectRecord();
      renderProject();
      return;
    }
    if (!p.handle || p.example) {
      const snap = serializeProject(p);
      if (!await dbSet('lastProject', snap)) writeLsJson(SNAPSHOT_LS_KEY, snap);
      S.draftSaved = true;
    } else {
      const draft = serializeDraft(p);
      const ok = (await dbSet('draft', draft)) || writeLsJson(DRAFT_LS_KEY, draft);
      S.draftSaved = ok;
    }
    renderProject();
  }

  async function clearPersistedProject() {
    clearTimeout(draftTimer);
    clearTimeout(diskTimer);
    clearTimeout(layoutTimer);
    draftTimer = null;
    diskTimer = null;
    layoutTimer = null;
    await runPersist(async () => {
      await dbDel('lastProject');
      await dbDel('draft');
      try {
        window.localStorage.removeItem(SNAPSHOT_LS_KEY);
        window.localStorage.removeItem(DRAFT_LS_KEY);
      } catch {}
    });
  }

  async function loadLastProjectRecord() {
    return (await dbGet('lastProject')) || readLsJson(SNAPSHOT_LS_KEY);
  }

  async function loadDraftRecord() {
    return (await dbGet('draft')) || readLsJson(DRAFT_LS_KEY);
  }

  let projectEpoch = 0;
  let draftTimer = null;
  let diskTimer = null;
  function scheduleAutosave() {
    if (!S.project) return;
    S.draftSaved = false;
    clearTimeout(draftTimer);
    draftTimer = setTimeout(() => { persistDraftNow().catch(() => {}); }, 150);
    clearTimeout(diskTimer);
    if (S.autosave && S.project.writable && S.project.handle && !S.project.example && dirtyFiles().length > 0) {
      diskTimer = setTimeout(() => { autosaveToDisk().catch(desk.onHandlerError); }, 800);
    }
  }

  // A browser grants write permission only from a click, so this timer cannot ask. A folder
  // that is not writable yet says so in the Project window and waits for Save, rather than
  // trying, failing, and saying nothing.
  async function autosaveToDisk() {
    if (!S.autosave || !S.project || !S.project.handle || !S.project.writable || S.project.example) return;
    let perm = 'granted';
    try {
      perm = S.project.handle.queryPermission ? await S.project.handle.queryPermission({ mode: 'readwrite' }) : 'granted';
    } catch { perm = 'denied'; }
    if (perm !== 'granted') {
      if (S.autosaveNote !== AUTOSAVE_NEEDS_SAVE) { S.autosaveNote = AUTOSAVE_NEEDS_SAVE; renderProject(); }
      return;
    }
    const r = await save({ quiet: true });
    const missed = r.failed.length + r.changed.length;
    const note = missed ? `${missed} file(s) were not written; Save says why.` : '';
    if (S.autosaveNote !== note) { S.autosaveNote = note; renderProject(); }
  }

  // ------------------------------------------------------------ the compiler

  let wasm = null;

  async function startCompiler() {
    S.compiler = { state: 'loading', error: '' };
    renderProject();
    try {
      if (typeof WebAssembly === 'undefined') throw new Error('this browser has no WebAssembly');
      const { instance } = await WebAssembly.instantiate(await studioModule('wasm'), {});
      wasm = instance.exports;
      S.compiler = { state: 'ready', error: '' };
    } catch (err) {
      stopCompiler(err, 'did not start');
      return false;
    }
    renderProject();
    return true;
  }

  // A trap inside the module (out of memory, a bug) ends that instance; the Studio keeps going
  // without it, says so, and offers Retry, which starts a fresh instance.
  function stopCompiler(err, how) {
    wasm = null;
    S.compiler = { state: 'unavailable', error: errText(err) };
    renderProject();
    reportFault([`The compiler ${how}: ${errText(err)}`, 'You can still open projects and save. Retry is in the Project window.']);
  }

  function withCompiler(fn) {
    if (!wasm) return null;
    try { return fn(wasm); } catch (err) { stopCompiler(err, 'stopped'); return null; }
  }

  const enc = new TextEncoder();
  function put(x, bytes) {
    const len = Math.max(1, bytes.length);
    const ptr = x.studio_alloc(len);
    if (!ptr) throw new Error('the compiler ran out of memory');
    new Uint8Array(x.memory.buffer, ptr, bytes.length).set(bytes);
    return { ptr, len, used: bytes.length };
  }

  function loadIntoCompiler() {
    return withCompiler((x) => {
      x.studio_reset();
      for (const f of S.project.files) {
        const p = put(x, enc.encode(f.path));
        const d = put(x, f.bytes);
        const ok = x.studio_add_file(p.ptr, p.used, d.ptr, d.used);
        x.studio_free(p.ptr, p.len);
        x.studio_free(d.ptr, d.len);
        if (!ok) throw new Error(`the compiler refused ${f.path}`);
      }
      return true;
    });
  }

  // Builds `main` into a package for the play window (D-195). Returns { result, pkg }: the
  // check's JSON either way, and the package bytes, copied out of the module, when it built.
  function runBuild(main) {
    return withCompiler((x) => {
      const p = put(x, enc.encode(main));
      const status = x.studio_build(p.ptr, p.used);
      x.studio_free(p.ptr, p.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      const bytes = new Uint8Array(x.memory.buffer, x.studio_result_ptr(), x.studio_result_len());
      const result = JSON.parse(new TextDecoder().decode(bytes));
      const pkg = status === 1 ? new Uint8Array(x.memory.buffer, x.studio_package_ptr(), x.studio_package_len()).slice() : null;
      return { result, pkg };
    });
  }

  function runCheck(main) {
    return withCompiler((x) => {
      const p = put(x, enc.encode(main));
      const status = x.studio_check(p.ptr, p.used);
      x.studio_free(p.ptr, p.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      const bytes = new Uint8Array(x.memory.buffer, x.studio_result_ptr(), x.studio_result_len());
      return JSON.parse(new TextDecoder().decode(bytes));
    });
  }

  // ------------------------------------------------------------ opening projects

  function chooseMain(files) {
    const scripts = files.map((f) => f.path).filter((p) => /\.bespoke$/i.test(p)).sort();
    for (const want of ['scripts/main.bespoke', 'main.bespoke']) if (scripts.includes(want)) return want;
    const mains = scripts.filter((p) => p.endsWith('/main.bespoke')).sort((a, b) => a.split('/').length - b.split('/').length);
    return mains[0] || scripts[0] || null;
  }

  function addFile(acc, path, bytes, extra) {
    if (acc.files.length >= MAX_FILES) { acc.skipped.push({ path, why: `over the ${MAX_FILES}-file limit` }); return; }
    if (bytes.length > MAX_FILE_BYTES) { acc.skipped.push({ path, why: 'larger than 16 MiB' }); return; }
    if (acc.total + bytes.length > MAX_TOTAL_BYTES) { acc.skipped.push({ path, why: 'past the 64 MiB project limit' }); return; }
    if (acc.files.some((f) => f.path === path)) { acc.skipped.push({ path, why: 'a second file with this name' }); return; }
    acc.total += bytes.length;
    // `original` is what was read; Save compares the disk with it, and an edit is dirty while
    // its bytes differ from it.
    acc.files.push({ path, bytes, original: bytes, dirty: false, ...extra });
  }

  async function readHandleTree(dir) {
    const acc = { files: [], skipped: [], total: 0 };
    async function walk(d, prefix, depth) {
      const entries = [];
      for await (const entry of d.values()) entries.push(entry);
      entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
      for (const h of entries) {
        if (h.name.startsWith('.')) continue;
        const path = prefix ? `${prefix}/${h.name}` : h.name;
        if (h.kind === 'directory') {
          if (SKIP_DIRS.has(h.name)) continue;
          if (depth >= MAX_DEPTH) { acc.skipped.push({ path, why: 'folders nested too deep' }); continue; }
          await walk(h, path, depth + 1);
        } else if (KEEP.test(h.name)) {
          try {
            const file = await h.getFile();
            if (file.size > MAX_FILE_BYTES) { acc.skipped.push({ path, why: 'larger than 16 MiB' }); continue; }
            addFile(acc, path, new Uint8Array(await file.arrayBuffer()), { handle: h, lastModified: file.lastModified });
          } catch (err) {
            acc.skipped.push({ path, why: errText(err) });
          }
        }
      }
    }
    await walk(dir, '', 0);
    return acc;
  }

  async function openDirectory(handle, opts = {}) {
    if (opts.expectedEpoch === undefined) projectEpoch += 1;
    let acc;
    try {
      acc = await readHandleTree(handle);
    } catch (err) {
      await desk.requester(projectWindow(), { title: 'Open folder', tone: 'fault', lines: [`The folder "${handle.name}" could not be read.`, errText(err)] });
      return false;
    }
    return finishOpen({ name: handle.name, handle, writable: true, main: opts.main }, acc, opts);
  }

  async function openFileHandles(handles) {
    const acc = { files: [], skipped: [], total: 0 };
    for (const h of handles) {
      try {
        const file = await h.getFile();
        addFile(acc, h.name, new Uint8Array(await file.arrayBuffer()), { handle: h, lastModified: file.lastModified });
      } catch (err) {
        acc.skipped.push({ path: h.name, why: errText(err) });
      }
    }
    return finishOpen({ name: 'Opened files', handle: null, writable: true }, acc);
  }

  // The fallback for browsers without the file system access API: a file input. What it reads
  // cannot be written back, so the project is marked read-only and Save says so.
  async function openFileList(list, folder) {
    const acc = { files: [], skipped: [], total: 0 };
    const all = [...list].sort((a, b) => ((a.webkitRelativePath || a.name) < (b.webkitRelativePath || b.name) ? -1 : 1));
    let name = 'Opened files';
    for (const file of all) {
      let path = file.name;
      if (folder && file.webkitRelativePath) {
        const parts = file.webkitRelativePath.split('/');
        name = parts[0];
        path = parts.slice(1).join('/');
        if (parts.slice(1, -1).some((p) => p.startsWith('.') || SKIP_DIRS.has(p))) continue;
      }
      if (!KEEP.test(path) || path.split('/').pop().startsWith('.')) continue;
      try {
        addFile(acc, path, new Uint8Array(await file.arrayBuffer()), { handle: null, lastModified: file.lastModified });
      } catch (err) {
        acc.skipped.push({ path, why: errText(err) });
      }
    }
    return finishOpen({ name, handle: null, writable: false }, acc);
  }

  // Another main script: the art and room editors belonged to the old one, so they close, and
  // open listings are made again for the new one after its check.
  async function chooseScript(main) {
    if (S.project.main === main) return;
    S.project.main = main;
    S.result = null;
    painter.reset();
    roomer.reset();
    caster.reset();
    dilemmer.reset();
    talker.reset();
    tracker.reset();
    renderProject();
    persistProjectRecord().catch(() => {});
    if (dirtyFiles().length > 0) scheduleAutosave();
    await check();
    await painter.relist();
    await roomer.relist();
    await caster.relist();
    await dilemmer.relist();
    await talker.relist();
    await tracker.relist();
  }

  async function applySavedDraft(name) {
    const p = S.project;
    if (!p) return;
    const draft = await loadDraftRecord();
    if (!draft || draft.name !== name || !Array.isArray(draft.files)) return;
    let applied = false;
    for (const df of draft.files) {
      if (!df || !df.path || !df.bytes) continue;
      if (df.isNew) {
        if (!findFile(df.path)) {
          p.files.push({ path: df.path, bytes: df.bytes, original: null, base: df.bytes, dirty: true, handle: null, isNew: true });
          applied = true;
        }
        continue;
      }
      const cur = findFile(df.path);
      if (cur && df.original && sameBytes(cur.bytes, df.original)) {
        cur.bytes = df.bytes;
        cur.dirty = cur.original ? !sameBytes(cur.bytes, cur.original) : true;
        if (cur.dirty) applied = true;
      }
    }
    if (draft.main && findFile(draft.main)) p.main = draft.main;
    if (applied) {
      p.files.sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
      S.draftSaved = true;
    }
  }

  async function finishOpen(meta, acc, opts = {}) {
    if (opts.expectedEpoch !== undefined && opts.expectedEpoch !== projectEpoch) return false;
    // A folder the Studio cannot use replaces nothing: the open project stays open.
    if (!acc.files.length) {
      await desk.requester(projectWindow(), { title: 'Open', lines: [`"${meta.name}" holds no .bespoke scripts or .png images.`] });
      return false;
    }
    if (!await confirmUnapplied('Open', 'Opening another project loses it.')) return false;
    projectEpoch += 1;
    clearTimeout(draftTimer);
    clearTimeout(diskTimer);
    S.project = { ...meta, files: acc.files, skipped: acc.skipped, main: meta.main || chooseMain(acc.files) };
    S.picked = null;
    S.result = null;
    S.draftSaved = dirtyFiles().length > 0;
    S.pendingReopen = null;
    S.autosaveNote = '';
    // The play window runs the project that is being replaced.
    player.close();
    painter.reset();
    roomer.reset();
    caster.reset();
    dilemmer.reset();
    talker.reset();
    tracker.reset();
    for (const w of [...screen.windows]) if (w.id.startsWith('script:') || w.id === 'diagnostics') w.close();
    if (opts.restoreDraft && meta.handle) await applySavedDraft(meta.name);
    screen.setMenus(menus());
    renderProject();
    if (acc.skipped.length) {
      await desk.requester(projectWindow(), {
        title: 'Open',
        lines: [`${acc.skipped.length} file(s) were not opened:`, ...acc.skipped.slice(0, 6).map((s) => `${s.path}: ${s.why}`)],
      });
    }
    if (!opts.skipPersist) await persistProjectRecord();
    if (dirtyFiles().length > 0) persistDraftNow().catch(() => {});
    else { await dbDel('draft'); try { window.localStorage.removeItem(DRAFT_LS_KEY); } catch {} }
    if (loadIntoCompiler() === null) return true;
    await check();
    await painter.relist();
    await roomer.relist();
    await caster.relist();
    await dilemmer.relist();
    await talker.relist();
    await tracker.relist();
    return true;
  }

  // The script the Project window's list has picked: the main script until another is clicked.
  function pickedScript() {
    const p = S.project;
    if (!p) return null;
    if (S.picked && p.files.some((f) => f.path === S.picked)) return S.picked;
    return p.main || null;
  }

  function dirtyFiles() {
    return S.project ? S.project.files.filter((f) => f.dirty) : [];
  }

  // Closing or switching drops unsaved edits unless saved first; offer Save, Lose edits, or Cancel.
  async function confirmDiscard(title = 'Open', question = 'Open another project and lose them?') {
    const dirty = dirtyFiles();
    if (!dirty.length) return true;
    const pick = await desk.requester(projectWindow(), {
      title, lines: [`${dirty.length} edited file(s) are not saved:`, ...dirty.slice(0, 4).map((f) => f.path), question],
      buttons: [{ id: 'save', label: 'Save' }, { id: 'discard', label: 'Lose edits' }, { id: 'cancel', label: 'Cancel' }],
    });
    if (pick === 'save') {
      const res = await save({ quietIfSaved: true });
      return dirtyFiles().length === 0 && !res.failed.length && !res.changed.length;
    }
    return pick === 'discard';
  }

  // Text typed in a script window reaches the project only when Apply is pressed, so opening
  // or closing a project would drop it without a word; the author is asked first.
  function unappliedScripts() {
    return screen.windows.filter((w) => w.id.startsWith('script:') && w.scriptUnapplied && w.scriptUnapplied());
  }

  async function confirmUnapplied(title, question) {
    const wins = unappliedScripts();
    if (!wins.length) return true;
    const paths = wins.map((w) => w.id.slice('script:'.length));
    const pick = await desk.requester(projectWindow(), {
      title,
      lines: [`${paths.length} script window(s) have text that was not applied:`, ...paths.slice(0, 4), question],
      buttons: [{ id: 'lose', label: 'Lose it' }, { id: 'cancel', label: 'Cancel' }],
    });
    return pick === 'lose';
  }

  async function closeProject(opts = {}) {
    if (!S.project) return false;
    if (!opts.force && !await confirmUnapplied('Close project', 'Closing the project loses it.')) return false;
    if (!opts.force && !await confirmDiscard('Close project', 'Close this project and lose them?')) return false;
    projectEpoch += 1;
    clearTimeout(draftTimer);
    clearTimeout(diskTimer);
    clearTimeout(layoutTimer);
    draftTimer = null;
    diskTimer = null;
    layoutTimer = null;
    await clearPersistedProject();
    player.close();
    S.project = null;
    S.picked = null;
    S.result = null;
    S.draftSaved = false;
    S.pendingReopen = null;
    S.autosaveNote = '';
    painter.reset();
    roomer.reset();
    caster.reset();
    dilemmer.reset();
    talker.reset();
    tracker.reset();
    for (const w of [...screen.windows]) if (w.id.startsWith('script:') || w.id === 'diagnostics') w.close();
    screen.setMenus(menus());
    renderProject();
    return true;
  }

  async function reopenLast() {
    const rec = S.pendingReopen;
    if (!rec || rec.kind !== 'handle' || !rec.handle) return false;
    if (rec.handle.requestPermission) {
      const perm = await rec.handle.requestPermission({ mode: 'read' });
      if (perm !== 'granted') return false;
    }
    const ok = await openDirectory(rec.handle, { main: rec.main, restoreDraft: true, skipPersist: true });
    if (ok && rec.windows) await restoreWindowLayout(rec.windows);
    if (ok) await persistProjectRecord();
    return ok;
  }

  async function openWindowById(id) {
    switch (id) {
      case 'project': return projectWindow();
      case 'tools': { if (S.toolsDock !== 'window') setToolsDock('window'); return toolsWindow(); }
      case 'diagnostics': renderDiagnostics(true); return diagWin;
      case 'about': return about();
      case 'play': return player.open();
      case 'art': return painter.openArt();
      case 'rooms': return roomer.openRooms();
      case 'cast': return caster.open();
      case 'dilemmas': return dilemmer.open();
      case 'dialogue': return talker.open();
      case 'tracker': return tracker.open();
      default:
        if (id.startsWith('script:')) return openScript(id.slice(7), 1, 0);
        if (id.startsWith('paint:')) return painter.openImage(id.slice(6));
        if (id.startsWith('room:')) return roomer.openScene(id.slice(5));
        return null;
    }
  }

  async function restoreWindowLayout(windows) {
    if (!Array.isArray(windows) || !windows.length) return;
    restoringLayout = true;
    try {
      let activeWinId = null;
      const keep = new Set(windows.map((w) => w.id));
      for (const existing of [...screen.windows]) {
        if (!keep.has(existing.id) && existing.id !== 'project') existing.close();
      }
      for (const entry of windows) {
        if (!entry || !entry.id) continue;
        await openWindowById(entry.id);
        const w = screen.windows.find((x) => x.id === entry.id);
        if (!w || w.closed) continue;
        w.raise();
        if (entry.rect) w.place(entry.rect.x, entry.rect.y, entry.rect.w, entry.rect.h);
        if (entry.tile) {
          if (entry.floatRect) w.floatRect = { ...entry.floatRect };
          w.applyTile(entry.tile, { quiet: true });
        } else {
          w.clearTileState();
          w.port.post({ kind: 'resize', w: w.rect.w, h: w.rect.h });
        }
        if (entry.active) activeWinId = entry.id;
      }
      if (activeWinId) {
        const aw = screen.windows.find((x) => x.id === activeWinId);
        if (aw && !aw.closed) aw.raise();
      }
    } finally {
      restoringLayout = false;
    }
  }

  async function restoreLastProject() {
    if (S.project) return false;
    const epoch = projectEpoch;
    const rec = await loadLastProjectRecord();
    if (!rec || S.project || projectEpoch !== epoch) return false;
    if (rec.kind === 'handle' && rec.handle) {
      let perm = 'granted';
      if (rec.handle.queryPermission) {
        try { perm = await rec.handle.queryPermission({ mode: 'read' }); } catch { perm = 'prompt'; }
      }
      if (S.project || projectEpoch !== epoch) return false;
      if (perm === 'granted') {
        const ok = await openDirectory(rec.handle, { main: rec.main, restoreDraft: true, expectedEpoch: epoch, skipPersist: true });
        if (ok && rec.windows) await restoreWindowLayout(rec.windows);
        if (ok) await persistProjectRecord();
        return ok;
      }
      S.pendingReopen = rec;
      renderProject();
      return false;
    }
    if (rec.kind === 'snapshot' && Array.isArray(rec.files) && rec.files.length) {
      const acc = { files: [], skipped: [], total: 0 };
      for (const f of rec.files) {
        if (!f || !f.path || !f.bytes) continue;
        const orig = f.original ? new Uint8Array(f.original) : null;
        const bytes = new Uint8Array(f.bytes);
        acc.total += bytes.length;
        acc.files.push({
          path: f.path,
          bytes,
          original: orig,
          base: orig ? undefined : bytes,
          dirty: orig ? !sameBytes(bytes, orig) : Boolean(f.dirty),
          handle: null,
          isNew: Boolean(f.isNew),
        });
      }
      if (!acc.files.length || S.project || projectEpoch !== epoch) return false;
      const ok = await finishOpen({ name: rec.name || 'Restored project', handle: null, writable: false, example: rec.example || null, main: rec.main }, acc, { expectedEpoch: epoch, skipPersist: true });
      if (ok && rec.windows) await restoreWindowLayout(rec.windows);
      if (ok) await persistProjectRecord();
      return ok;
    }
    return false;
  }

  async function openFolder() {
    if (!await confirmDiscard()) return false;
    if (window.showDirectoryPicker) {
      let handle;
      try { handle = await window.showDirectoryPicker({ id: 'bespoke-project', mode: 'read' }); } catch (err) {
        if (err && err.name === 'AbortError') return false;
        throw err;
      }
      return openDirectory(handle);
    }
    return pickInput(true);
  }

  async function openFiles() {
    if (!await confirmDiscard()) return false;
    if (window.showOpenFilePicker) {
      let handles;
      try {
        handles = await window.showOpenFilePicker({
          id: 'bespoke-files', multiple: true,
          types: [{ description: 'BeSpoke scripts and images', accept: { 'text/plain': ['.bespoke'], 'image/png': ['.png'] } }],
        });
      } catch (err) {
        if (err && err.name === 'AbortError') return false;
        throw err;
      }
      return openFileHandles(handles);
    }
    return pickInput(false);
  }

  function pickInput(folder) {
    return new Promise((resolve) => {
      const input = document.createElement('input');
      input.type = 'file';
      input.multiple = true;
      if (folder) input.webkitdirectory = true; else input.accept = '.bespoke,.png';
      input.hidden = true;
      input.addEventListener('change', async () => { input.remove(); resolve(await openFileList(input.files, folder)); });
      input.addEventListener('cancel', () => { input.remove(); resolve(false); });
      document.body.appendChild(input);
      input.click();
    });
  }

  // One PNG to import (P47-10): the browser's picker, or a file input where it has none.
  async function pickPng() {
    let file = null;
    if (window.showOpenFilePicker) {
      try {
        const [h] = await window.showOpenFilePicker({ id: 'bespoke-import', types: [{ description: 'PNG images', accept: { 'image/png': ['.png'] } }] });
        file = await h.getFile();
      } catch (err) {
        if (err && err.name === 'AbortError') return null;
        throw err;
      }
    } else {
      file = await new Promise((resolve) => {
        const input = document.createElement('input');
        input.type = 'file';
        input.accept = '.png';
        input.hidden = true;
        input.addEventListener('change', () => { input.remove(); resolve(input.files[0] || null); });
        input.addEventListener('cancel', () => { input.remove(); resolve(null); });
        document.body.appendChild(input);
        input.click();
      });
    }
    if (!file) return null;
    if (file.size > MAX_FILE_BYTES) throw new Error(`${file.name} is larger than 16 MiB`);
    return { name: file.name, bytes: new Uint8Array(await file.arrayBuffer()) };
  }

  // ------------------------------------------------------------ check

  // What Check and Play both need before they can run: a project, a script, and a compiler.
  // Returns true when ready; otherwise it has told the author why, in `title`'s requester.
  async function readyToBuild(title, again) {
    const win = projectWindow();
    if (!S.project) { await desk.requester(win, { title, lines: ['Open a project first.'] }); return false; }
    if (!S.project.main) { await desk.requester(win, { title, lines: ['This project has no .bespoke script.'] }); return false; }
    if (S.compiler.state !== 'ready') {
      const pick = await desk.requester(win, {
        title, tone: 'fault',
        lines: ["The compiler isn't running, so scripts can't be checked or built.", S.compiler.error],
        buttons: [{ id: 'retry', label: 'Retry' }, { id: 'ok', label: 'OK' }],
      });
      if (pick === 'retry' && await startCompiler() && loadIntoCompiler() !== null) await again();
      return false;
    }
    return true;
  }

  async function check() {
    if (!await readyToBuild('Check', check)) return null;
    document.body.classList.add('busy');
    const r = runCheck(S.project.main);
    document.body.classList.remove('busy');
    if (!r) return null;
    await showResult(r);
    return r;
  }

  // Builds the project and runs it in the play window. A script that does not compile shows
  // the same diagnostic Check does, and the game keeps whatever it was running.
  async function play() {
    if (!await readyToBuild('Play', play)) return null;
    document.body.classList.add('busy');
    const built = runBuild(S.project.main);
    document.body.classList.remove('busy');
    if (!built) return null;
    await showResult(built.result);
    if (!built.pkg) return null;
    return player.run(built.pkg, S.project.main);
  }

  // ------------------------------------------------------------ export

  // The game's name for its page, in the form `bespoke init` and the packer take: a lower-case
  // letter, then up to 31 letters, digits, or underscores. From the folder, else the script.
  function gameName() {
    return nameFor(S.project.handle ? S.project.name : S.project.main.split('/').pop().replace(/\.bespoke$/i, ''));
  }

  function nameFor(from) {
    const n = from.toLowerCase().replace(/[^a-z0-9_]+/g, '_').replace(/^[^a-z]+/, '').slice(0, 32).replace(/_+$/, '');
    return n || 'game';
  }

  // As Python's html.escape, which the packer uses for the license.
  function escapeHtml(text) {
    return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#x27;');
  }

  // One page from init's shell (D-207): `{{name}}` filled as init fills it, the loader swapped
  // as tools/pack_game_page.py swaps it, and its license template added the same way. The new
  // loader instantiates the inlined play module, hands it the package, and resolves the
  // `{ instance }` the shell expects; its `wasm_init` names the play module's text or
  // stage page deck, which no number key reaches.
  function pageFor(kind, name, pkg, play) {
    const shell = STUDIO_BUILD.shells[kind].split('{{name}}').join(name);
    const loader = STUDIO_BUILD.shellLoader.split('{{name}}').join(name);
    const at = shell.indexOf(loader);
    if (at < 0 || shell.indexOf(loader, at + 1) >= 0) throw new Error(`the ${kind} shell does not hold one loader`);
    const deck = kind === 'text' ? 1 : 2; // Deck 0 is the Play window's, with the developer HUD.
    const bytes = (b) => `Uint8Array.from(atob('${b}'), c => c.charCodeAt(0))`;
    // The exported page inlines the play module as plain base64, inflated here (D-224).
    const swapped = `WebAssembly.instantiate(${bytes(toB64(play))}, {}).then(({ instance }) => { `
      + `const e = instance.exports; const pkg = ${bytes(toB64(pkg))}; `
      + 'const p = e.play_alloc(Math.max(1, pkg.length)); if (!p) throw new Error(\'the game does not fit in memory\'); '
      + 'new Uint8Array(e.memory.buffer, p, pkg.length).set(pkg); '
      + `return { instance: { exports: Object.assign({}, e, { wasm_init: (d, a, b) => e.wasm_init(${deck}, a, b) }) } }; })`;
    const page = shell.slice(0, at) + swapped + shell.slice(at + loader.length);
    const close = page.lastIndexOf('</body>');
    if (close < 0) throw new Error(`the ${kind} shell has no closing body tag`);
    return `${page.slice(0, close)}<template id="bespoke-license"><pre>${escapeHtml(STUDIO_BUILD.license)}</pre></template>\n${page.slice(close)}`;
  }

  // Builds the project and downloads it as one page, stage or text (D-207). Nothing is
  // written into the project. `opts.kind` skips the question, and `opts.download: false`
  // returns the page without saving it, for tests.
  async function exportPage(opts = {}) {
    if (!await readyToBuild('Export', () => exportPage(opts))) return null;
    let kind = opts.kind;
    if (!kind) {
      kind = await desk.requester(projectWindow(), {
        title: 'Export page',
        lines: ['One HTML file that plays the game.', 'Stage: the game drawn, played by pointer.', 'Text: typed commands, with the picture above.'],
        buttons: [{ id: 'stage', label: 'Stage' }, { id: 'text', label: 'Text' }, { id: 'cancel', label: 'Cancel' }],
      });
      if (kind !== 'stage' && kind !== 'text') return null;
    }
    if (!STUDIO_BUILD.shells || !STUDIO_BUILD.shells[kind]) throw new Error(`this page was built without the ${kind} shell`);
    document.body.classList.add('busy');
    const built = runBuild(S.project.main);
    document.body.classList.remove('busy');
    if (!built) return null;
    await showResult(built.result);
    if (!built.pkg) return null;
    const name = gameName();
    const page = pageFor(kind, name, built.pkg, await studioModule('play'));
    if (opts.download !== false) {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(new Blob([page], { type: 'text/html' }));
      a.download = `${name}.html`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 10000);
      await desk.requester(projectWindow(), { title: 'Export page', lines: [`${name}.html is downloading (${Math.ceil(page.length / 1024)} KB).`, 'It opens from disk in a browser; nothing in the project changed.'] });
    }
    return { name, kind, size: page.length, page: opts.download === false ? page : undefined };
  }

  async function showResult(r) {
    const win = projectWindow();
    S.result = r;
    renderProject();
    renderDiagnostics(!r.valid || r.warnings.length > 0);
    if (!r.valid) {
      const where = r.line ? `${r.file}, line ${r.line}, column ${r.column}` : r.file;
      const lines = [where, r.message];
      if (r.suggestion) lines.push(`Did you mean "${r.suggestion}"?`);
      const found = r.line && findFile(r.file);
      const pick = await desk.requester(win, {
        title: 'Script check', tone: 'fault', lines,
        buttons: found ? [{ id: 'show', label: 'Show line' }, { id: 'ok', label: 'OK' }] : [{ id: 'ok', label: 'OK' }],
      });
      if (pick === 'show') openScript(r.file, r.line, r.column);
    }
  }

  function findFile(path) {
    return S.project && S.project.files.find((f) => f.path === path);
  }

  // ------------------------------------------------------------ save

  // Writes only files an editor changed (D-196 item 5). First every opened file is compared
  // with the disk: if another program changed one since it was opened, nothing is written and
  // the author decides. Write permission is asked for only when an edited file needs it. A
  // folder opened read-only (a browser without the file system access API) offers each edited
  // file as a download instead.
  async function save(opts = {}) {
    const win = projectWindow();
    const p = S.project;
    const none = { written: 0, changed: [], downloaded: 0, failed: [] };
    if (!p) { if (!opts.quiet) await desk.requester(win, { title: 'Save', lines: ['No project is open.'] }); return none; }
    // An example lives in the page: its first Save writes every file into an empty folder, or,
    // where the browser has no folder access, offers every file as a download.
    if (p.example) {
      if (opts.quiet) return none;
      if (opts.handle || window.showDirectoryPicker) {
        const handle = await pickEmptyFolder('Save', opts.handle);
        if (!handle) return none;
        p.handle = handle;
        p.writable = true;
        p.name = handle.name;
      }
      p.example = null;
      for (const f of p.files) f.dirty = true;
    }
    const dirty = dirtyFiles();
    const changed = [];
    if (p.writable) {
      for (const f of p.files) {
        if (f.isNew) {
          // A file the Studio will create must still not exist on disk (D-197 item 2).
          if (p.handle && await diskHas(p.handle, f.path)) changed.push(`${f.path} (now exists on disk)`);
          continue;
        }
        if (!f.handle) continue;
        try {
          const disk = new Uint8Array(await (await f.handle.getFile()).arrayBuffer());
          if (!sameBytes(disk, f.original)) changed.push(f.path);
        } catch (err) {
          changed.push(`${f.path} (${errText(err)})`);
        }
      }
    }
    if (changed.length) {
      if (opts.quiet) return { ...none, changed };
      const pick = await desk.requester(win, {
        title: 'Save', lines: [`${changed.length} file(s) changed on disk since you opened them:`, ...changed.slice(0, 6), 'Nothing was written.'],
        buttons: [{ id: 'reload', label: 'Reload' }, { id: 'leave', label: 'Leave' }],
      });
      if (pick === 'reload' && p.handle && await confirmDiscard('Reload', 'Reload the folder and lose them?')) await openDirectory(p.handle);
      return { ...none, changed };
    }
    if (!dirty.length) {
      if (!opts.quiet) {
        const lines = [`Nothing to save: ${p.files.length} file(s) are unchanged.`];
        if (!p.writable) lines.push('This browser opened the folder read-only, so the Studio could not write to it anyway.');
        await desk.requester(win, { title: 'Save', lines });
      }
      return none;
    }
    const written = [];
    const failed = [];
    let downloaded = 0;
    // New files first, so a script is never written naming a PNG that is not there yet.
    dirty.sort((a, b) => Number(Boolean(b.isNew)) - Number(Boolean(a.isNew)));
    for (const f of dirty) {
      if (f.isNew && p.writable && p.handle) {
        try {
          if (p.handle.queryPermission && await p.handle.queryPermission({ mode: 'readwrite' }) !== 'granted') {
            if (await p.handle.requestPermission({ mode: 'readwrite' }) !== 'granted') throw new Error('the browser did not allow writing');
          }
          const parts = f.path.split('/');
          let d = p.handle;
          for (const part of parts.slice(0, -1)) d = await d.getDirectoryHandle(part, { create: true });
          const fh = await d.getFileHandle(parts[parts.length - 1], { create: true });
          const out = await fh.createWritable();
          await out.write(f.bytes);
          await out.close();
          f.handle = fh;
          f.original = f.bytes;
          f.isNew = false;
          f.dirty = false;
          f.lastModified = (await fh.getFile()).lastModified;
          painter.fileSaved(f.path);
          written.push(f.path);
        } catch (err) {
          failed.push(`${f.path} (${errText(err)})`);
          // A script naming a file that was not created is not written either.
          break;
        }
        continue;
      }
      if (p.writable && f.handle) {
        try {
          if (f.handle.queryPermission && await f.handle.queryPermission({ mode: 'readwrite' }) !== 'granted') {
            if (await f.handle.requestPermission({ mode: 'readwrite' }) !== 'granted') throw new Error('the browser did not allow writing');
          }
          const out = await f.handle.createWritable();
          await out.write(f.bytes);
          await out.close();
          f.original = f.bytes;
          f.dirty = false;
          f.lastModified = (await f.handle.getFile()).lastModified;
          painter.fileSaved(f.path);
          written.push(f.path);
        } catch (err) {
          failed.push(`${f.path} (${errText(err)})`);
        }
      } else {
        const a = document.createElement('a');
        a.href = URL.createObjectURL(new Blob([f.bytes], { type: /\.png$/i.test(f.path) ? 'image/png' : 'text/plain' }));
        a.download = f.path.split('/').pop();
        document.body.appendChild(a);
        a.click();
        a.remove();
        setTimeout(() => URL.revokeObjectURL(a.href), 10000);
        downloaded += 1;
        // The page cannot see where a download goes, so a file it offered counts as saved: the
        // edited marker clears and the close prompt stops asking for it (D-239).
        f.original = f.bytes;
        f.dirty = false;
        painter.fileSaved(f.path);
      }
    }
    if (!failed.length && !changed.length) S.autosaveNote = '';
    if (written.length || downloaded) {
      await persistProjectRecord();
      await persistDraftNow();
    }
    renderProject();
    if (!opts.quiet && !(opts.quietIfSaved && !failed.length && !downloaded)) {
      const lines = [];
      if (written.length) lines.push(`Saved ${written.length} file(s):`, ...written.slice(0, 4));
      if (downloaded) lines.push(`This browser opened the folder read-only, so ${downloaded} edited file(s) were offered as downloads.`);
      if (failed.length) lines.push(`${failed.length} file(s) were not written:`, ...failed.slice(0, 4));
      await desk.requester(win, { title: 'Save', tone: failed.length ? 'fault' : undefined, lines });
    }
    return { written: written.length, changed, downloaded, failed };
  }

  async function diskHas(dir, path) {
    const parts = path.split('/');
    try {
      let d = dir;
      for (const part of parts.slice(0, -1)) d = await d.getDirectoryHandle(part);
      await d.getFileHandle(parts[parts.length - 1]);
      return true;
    } catch {
      return false;
    }
  }

  // Whether two byte arrays are identical. A file the project has not saved to disk yet has no
  // `original`, and comparing against one means "every byte is an edit", never a crash.
  function sameBytes(a, b) {
    if (!a || !b) return a === b;
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i += 1) if (a[i] !== b[i]) return false;
    return true;
  }

  // ------------------------------------------------------------ windows

  const screen = desk.screen(`BeSpoke Studio ${STUDIO_BUILD.version}`);
  const TOOL_BUTTONS = [
    ['check', 'Check'], ['play', 'Play'], ['art', 'Art'], ['rooms', 'Rooms'],
    ['cast', 'Cast'], ['dilemmas', 'Dilemmas'], ['dialogue', 'Dialogue'], ['tracker', 'Tracker'],
    ['save', 'Save'], ['open-folder', 'Open folder'],
  ];

  let toolsWin = null;
  function toolsWindow() {
    if (toolsWin) return toolsWin;
    const a = screen.area.getBoundingClientRect();
    toolsWin = desk.window(screen, {
      id: 'tools', title: 'Tools', x: Math.max(16, Math.min(492, a.width - 460)), y: 16, w: Math.min(460, a.width), h: 120, minW: 200, minH: 90,
      onMessage: async (msg) => {
        if (msg.kind === 'close') { toolsWin.close(); toolsWin = null; return; }
        if (msg.kind !== 'gadget') return;
        if (msg.id === 'tool-dock') { setToolsDock('bar'); return; }
        await command(msg.id);
      },
    });
    renderTools();
    return toolsWin;
  }

  function renderTools() {
    const hasProject = Boolean(S.project);
    if (S.toolsDock === 'bar') {
      if (toolsWin) { toolsWin.close(); toolsWin = null; }
      const els = TOOL_BUTTONS.map(([id, text]) => {
        const b = desk.gadget(text, { id, onPick: () => command(id).catch(desk.onHandlerError) });
        if (id !== 'open-folder' && !hasProject) b.disabled = true;
        return b;
      });
      els.push(desk.gadget('Float', { id: 'tool-float', cls: 't-dock', title: 'Pop out into floating Tools window', onPick: () => setToolsDock('window') }));
      screen.toolbar.replaceChildren(...els);
      screen.toolbar.hidden = false;
      return;
    }
    screen.toolbar.hidden = true;
    screen.toolbar.replaceChildren();
    if (!toolsWin) return;
    const row = document.createElement('div');
    row.className = 'row';
    for (const [id, text] of TOOL_BUTTONS) {
      const b = desk.button(toolsWin, id, text);
      if (id !== 'open-folder' && !hasProject) b.disabled = true;
      row.appendChild(b);
    }
    row.appendChild(desk.button(toolsWin, 'tool-dock', 'Dock', { title: 'Dock tools to top bar' }));
    toolsWin.body.replaceChildren(row);
  }

  let projectWin = null;
  const player = createPlay(desk, screen, {
    build: () => play(),
    reportFault,
    openScript: (path, l, c) => openScript(path, l, c),
    // The lines that could have written a fact (P47-09, D-205), from the Studio module.
    writers: (f) => withCompiler((x) => {
      const m = put(x, enc.encode(S.project.main));
      const q = put(x, enc.encode(`${f.relation}\t${f.subject}\t${f.object}`));
      const status = x.studio_writers(m.ptr, m.used, q.ptr, q.used);
      x.studio_free(m.ptr, m.len);
      x.studio_free(q.ptr, q.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      return status === 1 ? decodeJson(x) : null;
    }),
  });

  // The pixel editor's view of the project and the Studio module (D-196).
  function decodeJson(x) {
    return JSON.parse(new TextDecoder().decode(new Uint8Array(x.memory.buffer, x.studio_result_ptr(), x.studio_result_len())));
  }
  function callMainJson(fnName, okOnly = false) {
    return withCompiler((x) => {
      const p = put(x, enc.encode(S.project.main));
      const status = x[fnName](p.ptr, p.used);
      x.studio_free(p.ptr, p.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      return okOnly ? (status === 1 ? decodeJson(x) : null) : decodeJson(x);
    });
  }
  function writeMainJson(fnName, payload) {
    return withCompiler((x) => {
      const m = put(x, enc.encode(S.project.main));
      const r = put(x, enc.encode(payload));
      const status = x[fnName](m.ptr, m.used, r.ptr, r.used);
      x.studio_free(m.ptr, m.len);
      x.studio_free(r.ptr, r.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      const j = decodeJson(x);
      if (status === 1) return j;
      return j.written === false ? { written: false, refused: j.refused } : { written: false, result: j };
    });
  }
  function listArt() { return callMainJson('studio_art'); }

  function readPixels(path) {
    return withCompiler((x) => {
      const p = put(x, enc.encode(path));
      const status = x.studio_pixels(p.ptr, p.used);
      x.studio_free(p.ptr, p.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      if (status === 0) return null;
      const rgba = new Uint8ClampedArray(x.memory.buffer, x.studio_blob_ptr(), x.studio_blob_len()).slice();
      return { width: x.studio_blob_width(), height: x.studio_blob_height(), rgba };
    });
  }

  // The bytes the module's table holds for `path` (a script it just wrote).
  function moduleFile(path) {
    return withCompiler((x) => {
      const p = put(x, enc.encode(path));
      const found = x.studio_file(p.ptr, p.used);
      x.studio_free(p.ptr, p.len);
      return found === 1 ? new Uint8Array(x.memory.buffer, x.studio_blob_ptr(), x.studio_blob_len()).slice() : null;
    });
  }

  // An edit becomes the file's bytes in the page and in the compiler's table, so Check and Play
  // use it before Save writes it.
  function projectFileChanged(path, bytes) {
    const f = findFile(path);
    if (!f) return;
    f.bytes = bytes;
    f.dirty = f.original ? !sameBytes(bytes, f.original) : true;
    withCompiler((x) => {
      const p = put(x, enc.encode(path));
      const d = put(x, bytes);
      const ok = x.studio_add_file(p.ptr, p.used, d.ptr, d.used);
      x.studio_free(p.ptr, p.len);
      x.studio_free(d.ptr, d.len);
      if (!ok) throw new Error(`the compiler refused ${path}`);
    });
    scheduleAutosave();
    renderProject();
  }

  function applyWrittenScripts(scripts) {
    for (const path of scripts || []) {
      const bytes = moduleFile(path);
      if (bytes) projectFileChanged(path, bytes);
    }
  }

  const painter = createPaint(desk, screen, {
    ready: (title) => readyToBuild(title, () => painter.openArt()),
    home: () => projectWindow(),
    showResult: (r) => showResult(r),
    openScript: (path, l, c) => openScript(path, l, c),
    isDirty: (path) => Boolean(findFile(path) && findFile(path).dirty),
    listArt: () => listArt(),
    readPixels: (path) => readPixels(path),
    font: STUDIO_FONT,
    encode: (w, h, pixels) => withCompiler((x) => {
      const d = put(x, pixels);
      const ok = x.studio_encode(w, h, d.ptr, d.used);
      x.studio_free(d.ptr, d.len);
      if (!ok) return { ok: false, error: new TextDecoder().decode(new Uint8Array(x.memory.buffer, x.studio_result_ptr(), x.studio_result_len())) };
      return { ok: true, bytes: new Uint8Array(x.memory.buffer, x.studio_blob_ptr(), x.studio_blob_len()).slice() };
    }) || { ok: false, error: 'the compiler is not running' },
    fileReverted: (path) => { const f = findFile(path); if (f) projectFileChanged(path, f.original || f.base); },
    mainScript: () => (S.project ? S.project.main : ''),
    scripts: () => S.project.files.map((f) => f.path).filter((p) => /\.bespoke$/i.test(p)).sort(),
    pickPng: () => pickPng(),
    // One new image (D-197): the module adds the PNG and the line and checks the project; the
    // page then takes the script's new bytes and the new file as edits waiting for Save.
    addImage: (req) => withCompiler((x) => {
      const m = put(x, enc.encode(S.project.main));
      const sc = put(x, enc.encode(req.script));
      const nm = put(x, enc.encode(req.name));
      const fl = put(x, enc.encode(req.file));
      const pn = put(x, req.png);
      const status = x.studio_add_image(m.ptr, m.used, sc.ptr, sc.used, nm.ptr, nm.used, fl.ptr, fl.used, req.fw, req.fh, pn.ptr, pn.used);
      for (const b of [m, sc, nm, fl, pn]) x.studio_free(b.ptr, b.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      const r = decodeJson(x);
      if (status === 0) return r.added === false ? { refused: r.refused } : { added: false, result: r };
      const p = put(x, enc.encode(r.script));
      x.studio_file(p.ptr, p.used);
      x.studio_free(p.ptr, p.len);
      const scriptBytes = new Uint8Array(x.memory.buffer, x.studio_blob_ptr(), x.studio_blob_len()).slice();
      const f = findFile(r.script);
      f.bytes = scriptBytes;
      f.dirty = !sameBytes(scriptBytes, f.original);
      S.project.files.push({ path: r.file, bytes: req.png, original: null, base: req.png, dirty: true, handle: null, isNew: true });
      S.project.files.sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
      S.result = null;
      scheduleAutosave();
      renderProject();
      return { added: true, script: r.script, file: r.file, line: r.line };
    }),
    setImageFrames: (req) => withCompiler((x) => {
      const m = put(x, enc.encode(S.project.main));
      const nm = put(x, enc.encode(req.name));
      const pn = put(x, req.png);
      const status = x.studio_set_image_frames(m.ptr, m.used, nm.ptr, nm.used, req.fw, req.fh, pn.ptr, pn.used);
      for (const b of [m, nm, pn]) x.studio_free(b.ptr, b.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      const r = decodeJson(x);
      if (status === 0) return r.written === false ? { written: false, refused: r.refused } : { written: false, result: r };
      const scriptBytes = moduleFile(r.script);
      const sf = findFile(r.script);
      if (sf && scriptBytes) {
        sf.bytes = scriptBytes;
        sf.dirty = sf.original ? !sameBytes(scriptBytes, sf.original) : true;
      }
      const pf = findFile(r.file);
      if (pf) {
        pf.bytes = req.png;
        pf.dirty = pf.original ? !sameBytes(req.png, pf.original) : true;
      }
      S.result = null;
      scheduleAutosave();
      renderProject();
      return { written: true, script: r.script, file: r.file, fw: r.frame_width, fh: r.frame_height };
    }),
    fileChanged: (path, bytes) => projectFileChanged(path, bytes),
  });
  const roomer = createRooms(desk, screen, {
    ready: (title) => readyToBuild(title, () => roomer.openRooms()),
    mainScript: () => (S.project ? S.project.main : ''),
    home: () => projectWindow(),
    showResult: (r) => showResult(r),
    listArt: () => listArt(),
    readPixels: (path) => readPixels(path),
    font: STUDIO_FONT,
    listRooms: () => callMainJson('studio_rooms'),
    // One room block written and checked by the module (D-200); the page then takes the
    // script's new bytes as an edit waiting for Save.
    writeRoom: (records) => writeMainJson('studio_write_room', records),
    fileBytes: (path) => { const f = findFile(path); return f ? f.bytes : null; },
    scriptBytes: () => Object.fromEntries(S.project.files.filter((f) => /\.bespoke$/i.test(f.path)).map((f) => [f.path, f.bytes])),
    scriptWritten: (path) => applyWrittenScripts([path]),
    setScript: (path, bytes) => projectFileChanged(path, bytes),
  });

  function writeDilemmaRecords(records) {
    return writeMainJson('studio_write_dilemma', records);
  }

  function listDilemmas() {
    return callMainJson('studio_dilemmas');
  }

  const caster = createCast(desk, screen, {
    ready: (title) => readyToBuild(title, () => caster.open()),
    showResult: (r) => showResult(r),
    openScript: (path, l, c) => openScript(path, l, c),
    listCast: () => callMainJson('studio_cast'),
    writeCast: (record) => writeMainJson('studio_write_cast', record),
    fileBytes: (path) => { const f = findFile(path); return f ? f.bytes : null; },
    scriptBytes: () => Object.fromEntries(S.project.files.filter((f) => /\.bespoke$/i.test(f.path)).map((f) => [f.path, f.bytes])),
    scriptWritten: (path) => applyWrittenScripts([path]),
    setScript: (path, bytes) => projectFileChanged(path, bytes),
    // A new mark or prop changes what the room editor shows, so its windows list again.
    castChanged: () => { roomer.reset(); roomer.relist(); dilemmer.relist(); },
    listDilemmas: () => listDilemmas(),
    writeRedLines: (record) => writeDilemmaRecords(record),
  });

  const dilemmer = createDilemmas(desk, screen, {
    ready: (title) => readyToBuild(title, () => dilemmer.open()),
    showResult: (r) => showResult(r),
    listDilemmas: () => listDilemmas(),
    listCast: () => callMainJson('studio_cast'),
    // A dilemma block written and checked by the module (D-203); the page takes the script's
    // new bytes as an edit waiting for Save, and the Cast window lists again.
    writeDilemma: (records) => {
      const r = writeDilemmaRecords(records);
      if (r && r.written) {
        applyWrittenScripts(r.scripts);
        caster.relist();
      }
      return r;
    },
    previewTier: (name, a, c, mask) => withCompiler((x) => {
      const m = put(x, enc.encode(S.project.main));
      const n = put(x, enc.encode(name));
      const status = x.studio_preview_tier(m.ptr, m.used, n.ptr, n.used, a, c, mask);
      x.studio_free(m.ptr, m.len);
      x.studio_free(n.ptr, n.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      return status === 1 ? decodeJson(x) : null;
    }),
  });

  function dialogueCall(fn, ...args) {
    if (fn === 'write') return writeMainJson('studio_write_dialogue', args[0]);
    return withCompiler((x) => {
      const r = put(x, enc.encode(args[0]));
      const status = x.studio_preview_dialogue(r.ptr, r.used);
      x.studio_free(r.ptr, r.len);
      if (status < 0) throw new Error('the compiler ran out of memory');
      return decodeJson(x);
    });
  }

  const talker = createTalk(desk, screen, {
    ready: (title) => readyToBuild(title, () => talker.open()),
    previewDialogue: (records) => dialogueCall('preview', records),
    // A dialogue block written and checked by the module (D-206); the page takes the script's
    // new bytes as an edit waiting for Save.
    writeDialogue: (records) => {
      const r = dialogueCall('write', records);
      if (r && r.written) applyWrittenScripts(r.scripts);
      return r;
    },
    firstCast: () => {
      const c = callMainJson('studio_cast', true);
      return c && c.scenes.flatMap((sc) => sc.cast)[0];
    },
    showResult: (r) => showResult(r),
    openScript: (path, l, c) => openScript(path, l, c),
    listDialogue: () => callMainJson('studio_dialogue'),
  });

  const tracker = createTracker(desk, screen, {
    ready: (title) => readyToBuild(title, () => tracker.open()),
    listScores: () => callMainJson('studio_scores'),
    listScenes: () => {
      const c = callMainJson('studio_cast', true);
      return c && Array.isArray(c.scenes) ? c.scenes.map((sc) => sc.name) : [];
    },
    writeScore: (jsonReq) => {
      const res = writeMainJson('studio_write_score', jsonReq);
      if (res && res.written) applyWrittenScripts(res.scripts);
      return res;
    },
    writeInstrument: (jsonReq) => {
      const res = writeMainJson('studio_write_instrument', jsonReq);
      if (res && res.written) applyWrittenScripts(res.scripts);
      return res;
    },
    showResult: (r) => showResult(r),
    openScript: (path, l, c) => openScript(path, l, c),
    audio: {
      sampleRate: () => withCompiler((x) => x.studio_audio_sample_rate()) || 44100,
      playScore: (jsonReq, muteMask) => withCompiler((x) => {
        const r = put(x, enc.encode(jsonReq));
        const st = x.studio_tracker_play(r.ptr, r.used, muteMask & 15);
        x.studio_free(r.ptr, r.len);
        return st === 1;
      }),
      stopScore: () => withCompiler((x) => { x.studio_tracker_stop(); }),
      setMuteMask: (mask) => withCompiler((x) => { x.studio_tracker_set_mute(mask & 15); }),
      auditionNote: (ch, midiOrDrum, vol, preset) => withCompiler((x) => {
        const p = put(x, enc.encode(preset || ''));
        const st = x.studio_tracker_audition(ch, midiOrDrum, vol, p.ptr, p.len ? p.used : 0);
        x.studio_free(p.ptr, p.len);
        return st === 1;
      }),
      auditionPatch: (jsonReq, midi, vol) => withCompiler((x) => {
        const r = put(x, enc.encode(jsonReq));
        const st = x.studio_tracker_audition_patch(r.ptr, r.used, midi, vol);
        x.studio_free(r.ptr, r.len);
        return st === 1;
      }),
      renderAudio: (frames) => withCompiler((x) => {
        const ptr = x.studio_tracker_render(frames);
        return new Int16Array(x.memory.buffer, ptr, frames * 2).slice();
      }),
      playRow: () => withCompiler((x) => x.studio_tracker_row()),
      isPlaying: () => Boolean(withCompiler((x) => x.studio_tracker_playing())),
    },
  });

  function line(text, cls) {
    const row = document.createElement('div');
    row.className = `line ${cls || ''}`.trim();
    row.appendChild(desk.label(text));
    return row;
  }

  function buttons(win, list) {
    const row = document.createElement('div');
    row.className = 'row';
    for (const [id, text] of list) row.appendChild(desk.button(win, id, text));
    return row;
  }

  function projectWindow() {
    if (projectWin) return projectWin;
    const a = screen.area.getBoundingClientRect();
    projectWin = desk.window(screen, {
      id: 'project', title: 'Project', x: 16, y: 16, w: Math.min(Math.max(540, Math.round(a.width * 0.42)), a.width - 24), h: Math.min(Math.max(440, Math.round(a.height * 0.62)), a.height - 24), minW: 220, minH: 140,
      onMessage: async (msg) => {
        if (msg.kind === 'close') { projectWin.close(); projectWin = null; return; }
        if (msg.kind === 'resize') { renderProject(); return; }
        if (msg.kind !== 'gadget') return;
        // A click picks a script; Edit opens it, Make main checks and plays it (D-211).
        if (msg.id.startsWith('pick:')) { S.picked = msg.id.slice(5); renderProject(); return; }
        await command(msg.id);
      },
    });
    renderProject();
    return projectWin;
  }

  function cols(win) {
    return Math.max(12, Math.floor((win.rect.w - 16 * desk.px()) / (desk.advance * desk.px())));
  }

  function fit(text, n) {
    const chars = [...text];
    return chars.length <= n ? text : `${chars.slice(0, Math.max(1, n - 3)).join('')}...`;
  }

  function syncStatus() {
    const comp = S.compiler.state === 'ready' ? 'Ready' : S.compiler.state === 'loading' ? 'Starting' : 'No compiler';
    if (!S.project) {
      screen.setStatus(`No project | ${comp}`);
      return;
    }
    const dirty = dirtyFiles().length;
    let checkPart = comp;
    if (S.result) {
      checkPart = S.result.valid ? 'OK' : `Error line ${S.result.line || 1}`;
    }
    const parts = [S.project.name, checkPart];
    if (dirty > 0) parts.push(`${dirty} edited`);
    screen.setStatus(parts.join(' | '));
  }

  function renderProject() {
    syncStatus();
    const win = projectWin;
    if (!win) return;
    const n = cols(win);
    const out = [];
    const p = S.project;
    if (S.compiler.state === 'unavailable') {
      out.push(line(fit(`Compiler: not running (${S.compiler.error})`, n), 'err'));
      out.push(buttons(win, [['retry', 'Retry']]));
    } else if (S.compiler.state === 'loading') {
      out.push(line('Compiler: starting...'));
    }
    if (!p) {
      out.push(line('No project is open.'));
      const openBtns = [['new-project', 'New project'], ['open-example', 'Open example'], ['open-folder', 'Open folder'], ['open-files', 'Open files']];
      if (S.pendingReopen) openBtns.unshift(['reopen-last', fit(`Reopen ${S.pendingReopen.name}`, 24)]);
      out.push(buttons(win, openBtns));
    } else {
      out.push(line(fit(p.example ? `Example: ${p.name} (Save puts it in a folder)` : `Folder: ${p.name}${p.writable ? '' : ' (read-only)'}`, n)));
      out.push(line(fit(`Script: ${p.main || 'none'}`, n)));
      const list = document.createElement('div');
      list.className = 'list';
      const picked = pickedScript();
      for (const f of p.files.filter((x) => /\.bespoke$/i.test(x.path))) {
        const b = desk.button(win, `pick:${f.path}`, fit(`${f.path === p.main ? '> ' : '  '}${f.path}${f.dirty ? ' *' : ''}`, n - 2), { cls: 'item' });
        if (f.path === picked) b.classList.add('selected');
        b.setAttribute('aria-pressed', String(f.path === picked));
        list.appendChild(b);
      }
      out.push(list);
      if (picked) {
        const name = picked.split('/').pop();
        const acts = [['edit-script', `Edit ${name}`]];
        if (picked !== p.main) acts.push(['make-main', 'Make main']);
        acts.push(['new-script', 'New script'], ['close-project', 'Close project']);
        out.push(buttons(win, acts));
      } else {
        out.push(buttons(win, [['close-project', 'Close project']]));
      }
      const r = S.result;
      if (r) {
        const counts = `${r.scenes} scene(s), ${r.routines} routine(s), ${r.rules} rule(s)`;
        const warn = r.warnings.length ? `, ${r.warnings.length} warning(s)` : '';
        out.push(line(fit(r.valid ? `Valid: ${counts}${warn}` : `1 error${warn}`, n), r.valid ? '' : 'err'));
      }
      const edited = dirtyFiles().length;
      if (edited) out.push(line(fit(`${edited} not saved${S.draftSaved ? ' (draft saved)' : ''}`, n), 'err'));
      if (S.autosave) out.push(line(fit(S.autosaveNote || 'Autosave to disk: on', n), S.autosaveNote ? 'err' : ''));
    }
    win.body.replaceChildren(...out);
    renderTools();
  }

  let diagWin = null;
  function renderDiagnostics(open) {
    const r = S.result;
    if (!diagWin && !open) return;
    if (!diagWin) {
      const a = screen.area.getBoundingClientRect();
      diagWin = desk.window(screen, {
        id: 'diagnostics', title: 'Diagnostics', x: Math.min(500, a.width * 0.4), y: 40, w: Math.min(Math.max(600, Math.round(a.width * 0.48)), a.width - 24), h: Math.min(Math.max(300, Math.round(a.height * 0.4)), a.height - 32), minW: 200, minH: 100,
        onMessage: (msg) => {
          if (msg.kind === 'close') { diagWin.close(); diagWin = null; return; }
          if (msg.kind === 'resize') { renderDiagnostics(false); return; }
          if (msg.kind === 'gadget' && msg.id.startsWith('at:')) {
            const [, file, l, c] = msg.id.split('\u0000');
            openScript(file, Number(l), Number(c));
          }
        },
      });
    }
    const n = cols(diagWin);
    const out = [];
    if (!r) out.push(line('No check has run yet.'));
    else {
      const items = [];
      if (!r.valid) items.push({ ...r, tag: 'error' });
      for (const w of r.warnings) items.push({ ...w, tag: 'warning' });
      if (!items.length) out.push(line(fit(`No problems in ${r.main}.`, n)));
      if (r.dropped > 0) out.push(line(fit(`${r.dropped} more not shown; fix these first.`, n)));
      const list = document.createElement('div');
      list.className = 'list';
      for (const it of items) {
        const text = it.line ? `${it.file}:${it.line}:${it.column} ${it.tag}: ${it.message}` : `${it.file} ${it.tag}: ${it.message}`;
        const b = desk.button(diagWin, `at:\u0000${it.file}\u0000${it.line}\u0000${it.column}`, fit(text, n - 2), { cls: `item ${it.tag === 'error' ? 'err' : ''}` });
        b.setAttribute('aria-label', text);
        list.appendChild(b);
      }
      out.push(list);
    }
    diagWin.body.replaceChildren(...out);
  }

  // A read-only view of one project file with the diagnostic's line marked and a caret under
  // its column. The text is decoded for display only; the bytes the project holds never change.
  // ------------------------------------------------------------ scripts as text (P47-17, D-211)

  function textOf(bytes) {
    const t = new TextDecoder('utf-8').decode(bytes);
    return t.charCodeAt(0) === 0xfeff ? t.slice(1) : t;
  }

  // Text from the editor back to bytes in the file's own form: its byte-order mark and its
  // line endings (CRLF when it used them), so an edit changes only the lines it touched.
  function bytesLike(old, text) {
    const bom = old.length >= 3 && old[0] === 0xef && old[1] === 0xbb && old[2] === 0xbf;
    let t = text.replace(/\r\n|\r/g, '\n');
    if (/\r\n/.test(textOf(old))) t = t.replace(/\n/g, '\r\n');
    const body = enc.encode(t);
    if (!bom) return body;
    const out = new Uint8Array(body.length + 3);
    out.set([0xef, 0xbb, 0xbf]);
    out.set(body, 3);
    return out;
  }

  // The other editors list what the module holds; after a text edit they list it again.
  async function relistEditors() {
    await painter.relist();
    await roomer.relist();
    await caster.relist();
    await dilemmer.relist();
    await talker.relist();
    await tracker.relist();
  }

  // Keeps `text` as the file at `path` only if the project still compiles with it (D-211):
  // the module checks the main script with the new bytes, and a refusal puts the old bytes
  // back. Returns { written } or { written: false, result } with the compiler's report.
  async function applyText(path, text) {
    const f = findFile(path);
    if (!f) return { written: false, refused: `${path} is not in the opened project.` };
    const old = f.bytes;
    const bytes = bytesLike(old, text);
    if (sameBytes(bytes, old)) return { written: true, same: true };
    projectFileChanged(path, bytes);
    const r = runCheck(S.project.main);
    if (!r || !r.valid) {
      projectFileChanged(path, old);
      return { written: false, result: r };
    }
    S.result = r;
    renderProject();
    renderDiagnostics(r.warnings.length > 0);
    await relistEditors();
    return { written: true, result: r };
  }

  // A script in a window: read-only lines with a marked line, or, after Edit, a text area.
  // `opts.edit` opens straight into the text area.
  function openScript(path, lineNo, column, opts = {}) {
    const f = findFile(path);
    if (!f) { desk.requester(projectWindow(), { title: 'Show line', lines: [`${path} is not in the opened project.`] }); return null; }
    const id = `script:${path}`;
    let win = screen.windows.find((w) => w.id === id);
    if (!win) {
      const a = screen.area.getBoundingClientRect();
      const state = { bytes: null, lines: [], mark: lineNo, column, top: 0, editing: false, error: '' };
      const bar = document.createElement('div');
      bar.className = 'row';
      const view = document.createElement('div');
      view.className = 'view';
      const rows = document.createElement('div');
      rows.className = 'rows';
      const prop = desk.propGadget((top) => { state.top = top; draw(); });
      view.append(rows, prop.el);
      const area = document.createElement('textarea');
      area.className = 'strgad script-text';
      area.spellcheck = false;
      area.autocomplete = 'off';
      area.setAttribute('aria-label', `Text of ${path}`);
      area.onkeydown = (e) => e.stopPropagation();
      const note = document.createElement('div');
      function current() {
        const file = findFile(path);
        if (file && file.bytes !== state.bytes) {
          state.bytes = file.bytes;
          state.lines = textOf(file.bytes).split(/\r\n|\n|\r/).map((l) => l.replace(/\t/g, '  '));
        }
        return file;
      }
      function visible() {
        return Math.max(1, Math.floor(rows.getBoundingClientRect().height / (9 * desk.px())));
      }
      function draw() {
        current();
        const vis = visible();
        const width = String(state.lines.length).length;
        const out = [];
        const n = Math.max(8, Math.floor(rows.getBoundingClientRect().width / (desk.advance * desk.px())));
        for (let i = state.top; i < state.lines.length && out.length < vis; i += 1) {
          const no = i + 1;
          out.push(line(fit(`${String(no).padStart(width)} ${state.lines[i]}`, n), no === state.mark ? 'mark' : ''));
          if (no === state.mark && state.column > 0 && out.length < vis) {
            out.push(line(`${' '.repeat(width + state.column)}^`, 'err'));
          }
        }
        rows.replaceChildren(...out);
        prop.set(state.lines.length + (state.mark ? 1 : 0), vis, state.top);
      }
      function layout() {
        const pairs = state.editing ? [['script-apply', 'Apply'], ['script-cancel', 'Cancel']] : [['script-edit', 'Edit']];
        bar.replaceChildren(...pairs.map(([gid, text]) => desk.button(win, gid, text)));
        note.replaceChildren(...(state.error ? [line(fit(state.error, 80), 'err')] : []));
        win.body.replaceChildren(bar, note, state.editing ? area : view);
        if (!state.editing) draw();
      }
      // Puts the caret at the start of a line in the text area.
      function caretTo(no) {
        const text = area.value;
        let at = 0;
        for (let k = 1; k < no && at >= 0; k += 1) at = text.indexOf('\n', at) + (at === -1 ? 0 : 1);
        area.focus();
        area.setSelectionRange(Math.max(0, at), Math.max(0, at));
      }
      function edit() {
        const file = current();
        if (!file) return;
        area.value = textOf(file.bytes);
        state.editing = true;
        state.error = '';
        layout();
        caretTo(state.mark || 1);
      }
      async function apply() {
        const r = await applyText(path, area.value);
        if (r.written) {
          state.editing = false;
          state.error = '';
          layout();
          return;
        }
        const res = r.result;
        state.error = r.refused || (res ? (res.line ? `Not kept: ${res.file}, line ${res.line}: ${res.message}` : `Not kept: ${res.message}`) : 'Not kept: the compiler is not running.');
        layout();
        if (res && res.line && res.file === path) caretTo(res.line);
      }
      rows.addEventListener('wheel', (e) => { e.preventDefault(); prop.moveTo(state.top + Math.sign(e.deltaY) * 3); }, { passive: false });
      win = desk.window(screen, {
        id, title: path, x: Math.min(120, a.width * 0.1), y: 28, w: Math.min(Math.max(760, Math.round(a.width * 0.58)), a.width - 24), h: Math.min(Math.max(540, Math.round(a.height * 0.78)), a.height - 36), minW: 160, minH: 110,
        onMessage: async (msg) => {
          if (msg.kind === 'close') {
            if (state.editing && area.value !== textOf(current().bytes)) {
              const pick = await desk.requester(win, { title: path, lines: ['The text has changes that were not applied.', 'Close and lose them?'], buttons: [{ id: 'lose', label: 'Lose them' }, { id: 'cancel', label: 'Cancel' }] });
              if (pick !== 'lose') return;
            }
            win.close();
          }
          if (msg.kind === 'resize' && !state.editing) draw();
          if (msg.kind === 'goto') {
            state.mark = msg.line;
            state.column = msg.column;
            state.top = Math.max(0, msg.line - 1 - Math.floor(visible() / 2));
            if (state.editing) caretTo(msg.line); else draw();
          }
          if (msg.kind === 'gadget') {
            if (msg.id === 'script-edit') edit();
            if (msg.id === 'script-cancel') { state.editing = false; state.error = ''; layout(); }
            if (msg.id === 'script-apply') await apply();
          }
        },
      });
      win.scriptText = (text) => { area.value = text; return true; };
      win.scriptState = () => ({ editing: state.editing, error: state.error, text: state.editing ? area.value : null });
      win.scriptUnapplied = () => { const f = current(); return state.editing && Boolean(f) && area.value !== textOf(f.bytes); };
      layout();
    }
    win.toFront();
    win.activate();
    win.port.post({ kind: 'goto', line: lineNo || 1, column: column || 0 });
    if (opts.edit) win.port.post({ kind: 'gadget', id: 'script-edit' });
    return win;
  }

  // ------------------------------------------------------------ new projects and scripts (P47-16, D-211)

  // A one-line question in its own small window; resolves to the text, or null on Cancel.
  function askText(title, label, value) {
    return new Promise((resolve) => {
      const a = screen.area.getBoundingClientRect();
      let done = false;
      const input = document.createElement('input');
      const w = desk.window(screen, {
        id: `ask:${title}`, title, x: Math.max(0, (a.width - 340) / 2), y: 120, w: Math.min(340, a.width), h: 130, minW: 200, minH: 100,
        onMessage: (msg) => {
          if (msg.kind === 'close') finish(null);
          if (msg.kind === 'gadget') finish(msg.id === 'ask-ok' ? input.value : null);
        },
      });
      function finish(v) {
        if (done) return;
        done = true;
        w.close();
        resolve(v);
      }
      input.className = 'strgad';
      input.value = value;
      input.autocomplete = 'off';
      input.spellcheck = false;
      input.setAttribute('aria-label', label);
      input.onkeydown = (e) => {
        e.stopPropagation();
        if (e.key === 'Enter') finish(input.value);
        if (e.key === 'Escape') finish(null);
      };
      const row = document.createElement('label');
      row.className = 'line field';
      row.append(desk.label(label), input);
      w.body.append(row, buttons(w, [['ask-ok', 'OK'], ['ask-cancel', 'Cancel']]));
      w.toFront();
      w.activate();
      input.focus();
      input.select();
    });
  }

  // A new project (D-211): `bespoke init`'s starter script, stage or text, written as
  // scripts/main.bespoke into an empty folder the author picks, then opened. Without folder
  // access the project lives in the page and Save offers the script as a download.
  // `opts.kind` and `opts.handle` skip the questions, for tests.
  async function newProject(opts = {}) {
    if (!await confirmDiscard('New project', 'Start a new project and lose them?')) return false;
    projectEpoch += 1;
    const win = projectWindow();
    let kind = opts.kind;
    if (!kind) {
      kind = await desk.requester(win, {
        title: 'New project',
        lines: ['A starter game to build on, in a folder of its own.', 'Stage: drawn, and played by pointer.', 'Text: typed commands, with a picture.'],
        buttons: [{ id: 'stage', label: 'Stage' }, { id: 'text', label: 'Text' }, { id: 'cancel', label: 'Cancel' }],
      });
      if (kind !== 'stage' && kind !== 'text') return false;
    }
    let handle = null;
    if (opts.handle || (window.showDirectoryPicker && !opts.inPage)) {
      handle = await pickEmptyFolder('New project', opts.handle);
      if (!handle) return false;
    }
    const name = nameFor(handle ? handle.name : 'new_game');
    // The name as a player reads it, as `bespoke init` writes it (`src/scaffold.zig`).
    const title = name.split('_').join(' ').replace(/(^| )[a-z]/g, (c) => c.toUpperCase());
    const bytes = enc.encode(STUDIO_BUILD.starters[kind].split('{{name}}').join(name).split('{{title}}').join(title));
    const file = { path: 'scripts/main.bespoke', bytes, original: null, base: bytes, dirty: true, handle: null, isNew: true };
    const opened = await finishOpen({ name: handle ? handle.name : name, handle, writable: Boolean(handle) }, { files: [file], skipped: [], total: bytes.length });
    if (!opened) return false;
    // The starter is written at once, so the folder is a project from the first moment.
    if (handle) await save();
    return true;
  }

  // An empty folder to write into, picked with read and write access; null when the author
  // cancels or picks one that holds anything but hidden entries. `given` skips the picker.
  async function pickEmptyFolder(title, given) {
    let handle = given || null;
    if (!handle) {
      try { handle = await window.showDirectoryPicker({ id: 'bespoke-new', mode: 'readwrite' }); } catch (err) {
        if (err && err.name === 'AbortError') return null;
        throw err;
      }
    }
    for await (const entry of handle.values()) {
      if (entry.name.startsWith('.')) continue;
      await desk.requester(projectWindow(), { title, lines: [`"${handle.name}" is not empty.`, 'Choose an empty folder, or make a new one in the folder picker.'] });
      return null;
    }
    return handle;
  }

  // ------------------------------------------------------------ examples (P50-03, D-213)

  // What a showcase deck's Zig hooks do, for the note an example opens with.
  const HOST_WORDS = {
    setup: 'stages its scenes', after_tick: 'runs rules every tick', on_act: 'handles verbs on things',
    on_action: 'adds page buttons', on_typed: 'reads typed commands', on_choice: 'resolves dialogue choices',
    exits: 'adds doorways', 'host program': 'runs its own host program',
  };
  let examplesCache = null;

  // The demo games built into the page, unpacked once (gzip-compressed JSON).
  async function examples() {
    if (examplesCache) return examplesCache;
    if (!STUDIO_BUILD.examples) { examplesCache = []; return examplesCache; }
    const bytes = fromB64(STUDIO_BUILD.examples);
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
    examplesCache = JSON.parse(await new Response(stream).text());
    return examplesCache;
  }

  // Opens a demo as a project that lives in the page until Save puts it in a folder.
  async function openExample(id) {
    if (!await confirmDiscard('Open example', 'Open an example and lose them?')) return false;
    projectEpoch += 1;
    const ex = (await examples()).find((e) => e.id === id);
    if (!ex) { await desk.requester(projectWindow(), { title: 'Open example', lines: [`There is no example "${id}".`] }); return false; }
    const files = ex.files.map((f) => {
      const bytes = f.text !== undefined ? enc.encode(f.text) : fromB64(f.b64);
      return { path: f.path, bytes, original: bytes, dirty: false, handle: null, isNew: true };
    }).sort((x, y) => (x.path < y.path ? -1 : x.path > y.path ? 1 : 0));
    const total = files.reduce((n, f) => n + f.bytes.length, 0);
    const opened = await finishOpen({ name: ex.title, handle: null, writable: false, example: ex.id, main: ex.main }, { files, skipped: [], total });
    if (opened && ex.host.length) {
      const does = ex.host.map((h) => HOST_WORDS[h] || h);
      await desk.requester(projectWindow(), {
        title: ex.title,
        lines: [`In the showcase, this game's Zig code also ${does.join(', ')}.`, 'Here it plays from its script alone, so some of it may not work the same until that moves into the script.'],
      });
    }
    return opened;
  }

  let examplesWin = null;
  function renderExamples() {
    if (!examplesWin) return;
    const list = examplesCache || [];
    const n = cols(examplesWin);
    const box = document.createElement('div');
    box.className = 'list';
    for (const ex of list) box.appendChild(desk.button(examplesWin, `ex:${ex.id}`, fit(ex.title, n - 2), { cls: 'item' }));
    examplesWin.body.replaceChildren(line(fit('The demo games, to open and change. Save puts your copy in a folder.', n)), box);
  }
  async function openExamples() {
    await examples();
    if (!examplesWin) {
      const a = screen.area.getBoundingClientRect();
      examplesWin = desk.window(screen, {
        id: 'examples', title: 'Examples', x: Math.max(0, Math.min(200, a.width - 480)), y: 40, w: Math.min(Math.max(480, Math.round(a.width * 0.38)), a.width - 24), h: Math.min(Math.max(560, Math.round(a.height * 0.78)), a.height - 36), minW: 200, minH: 140,
        onMessage: async (msg) => {
          if (msg.kind === 'close') { examplesWin.close(); examplesWin = null; return; }
          if (msg.kind === 'resize') { renderExamples(); return; }
          if (msg.kind === 'gadget' && msg.id.startsWith('ex:')) {
            if (await openExample(msg.id.slice(3)) && examplesWin) { examplesWin.close(); examplesWin = null; }
          }
        },
      });
    }
    renderExamples();
    examplesWin.toFront();
    examplesWin.activate();
    return examplesWin;
  }

  // A new script beside the main script, with its `include` line in the main script (D-211),
  // both checked together; refused, neither is kept. Opens the new script for editing.
  async function newScript(opts = {}) {
    if (!await readyToBuild('New script', () => newScript(opts))) return null;
    const win = projectWindow();
    const asked = opts.name !== undefined ? opts.name : await askText('New script', 'Name', 'more');
    if (asked === null) return null;
    const name = asked.trim().replace(/\.bespoke$/i, '');
    if (!/^[A-Za-z][A-Za-z0-9_-]{0,31}$/.test(name)) {
      await desk.requester(win, { title: 'New script', lines: [`"${name}" can't name a script.`, 'Use a letter, then up to 31 letters, digits, hyphens, or underscores.'] });
      return null;
    }
    const main = S.project.main;
    const dir = main.includes('/') ? main.slice(0, main.lastIndexOf('/') + 1) : '';
    const path = `${dir}${name}.bespoke`;
    if (findFile(path)) {
      await desk.requester(win, { title: 'New script', lines: [`${path} is already in the project.`] });
      return null;
    }
    const mf = findFile(main);
    const oldMain = mf.bytes;
    const lines = textOf(oldMain).split(/\r\n|\n|\r/);
    // After the last include; with none, after the comment lines that open the script.
    let at = -1;
    lines.forEach((l, i) => { if (/^include\s/.test(l)) at = i + 1; });
    const fresh = at < 0;
    if (fresh) {
      at = 0;
      while (at < lines.length && lines[at].startsWith('#')) at += 1;
    }
    const insert = [`include "${name}.bespoke"`];
    if (fresh && at < lines.length && lines[at].trim() !== '') insert.push('');
    lines.splice(at, 0, ...insert);
    const newMain = bytesLike(oldMain, lines.join('\n'));
    const body = enc.encode(`# ${name}: included by ${main.split('/').pop()}.\n`);
    S.project.files.push({ path, bytes: body, original: null, base: body, dirty: true, handle: null, isNew: true });
    S.project.files.sort((x, y) => (x.path < y.path ? -1 : x.path > y.path ? 1 : 0));
    mf.bytes = newMain;
    mf.dirty = !sameBytes(newMain, mf.original);
    // A compiler that does not take the new include leaves the project as it was, so a refused
    // New script never half-adds a file the module has not seen (D-211).
    if (loadIntoCompiler() === null) {
      S.project.files = S.project.files.filter((f) => f.path !== path);
      mf.bytes = oldMain;
      mf.dirty = !sameBytes(oldMain, mf.original);
      loadIntoCompiler();
      renderProject();
      return null;
    }
    const r = runCheck(main);
    if (!r || !r.valid) {
      S.project.files = S.project.files.filter((f) => f.path !== path);
      mf.bytes = oldMain;
      mf.dirty = !sameBytes(oldMain, mf.original);
      loadIntoCompiler();
      renderProject();
      if (r) await showResult(r);
      return null;
    }
    S.result = r;
    S.picked = path;
    scheduleAutosave();
    renderProject();
    await relistEditors();
    openScript(path, 1, 0, { edit: true });
    return { path, line: at + 1 };
  }

  // Held menus need a secondary mouse button; where the Menus gadget shows instead (touch, or a
  // narrow window), the hint names that.
  function menuHint() {
    return window.matchMedia('(max-width: 700px), (pointer: coarse)').matches
      ? 'Tap Menus for the menus.' : 'Hold the right mouse button for menus.';
  }

  let aboutWin = null;
  function about() {
    if (aboutWin) { aboutWin.toFront(); aboutWin.activate(); return aboutWin; }
    const a = screen.area.getBoundingClientRect();
    const lines = [
      `BeSpoke Studio ${STUDIO_BUILD.version}`,
      'Start a New project, open one of the demo games from Open example, or open a project folder to check its scripts, Play to run the game, Art to paint its PNGs, Rooms to lay out its scenes, and Cast to name its people and values. A script window edits its text.',
      menuHint(),
      'Drag the screen down by its title bar.',
    ];
    if (!S.storage) lines.push('This browser will not keep settings.');
    function renderAbout() {
      if (!aboutWin) return;
      const n = cols(aboutWin);
      const out = [];
      for (const l of lines) for (const part of desk.wrapText(l, n)) out.push(line(part));
      out.push(buttons(aboutWin, [['open-folder', 'Open folder'], ['about-ok', 'OK']]));
      aboutWin.body.replaceChildren(...out);
    }
    aboutWin = desk.window(screen, {
      id: 'about', title: 'About the Studio', x: Math.max(0, a.width - 420), y: Math.max(0, a.height - 230), w: 400, h: 210, minW: 200, minH: 100,
      onMessage: async (msg) => {
        if (msg.kind === 'close' || (msg.kind === 'gadget' && msg.id === 'about-ok')) { aboutWin.close(); aboutWin = null; return; }
        if (msg.kind === 'resize') { renderAbout(); return; }
        if (msg.kind === 'gadget') await command(msg.id);
      },
    });
    renderAbout();
    // The window grows (upward, so it stays in its corner) until every line shows; the text
    // grew with Play and Art, and a fixed height cut its last line off.
    const short = aboutWin.body.scrollHeight - aboutWin.body.clientHeight;
    if (short > 0) {
      const r = aboutWin.rect;
      aboutWin.place(r.x, r.y - short, r.w, r.h + short);
    }
    aboutWin.toFront();
    aboutWin.activate();
    return aboutWin;
  }

  // ------------------------------------------------------------ menus and keys

  function menus() {
    const scale = (n) => ({ id: `scale-${n}`, label: `${S.scale === n ? '* ' : '  '}${n}x`, checked: S.scale === n });
    return [
      {
        title: 'Project',
        items: [
          { id: 'new-project', label: 'New project...' },
          { id: 'open-folder', label: 'Open folder...', key: 'O' },
          { id: 'open-example', label: 'Open example...' },
          { id: 'open-files', label: 'Open files...' },
          { id: 'new-script', label: 'New script...' },
          { id: 'edit-script', label: 'Edit script' },
          { id: 'check', label: 'Check script', key: 'K' },
          { id: 'play', label: 'Play game', key: 'G' },
          { id: 'export', label: 'Export page...', key: 'E' },
          { id: 'art', label: 'Art...' },
          { id: 'rooms', label: 'Rooms...' },
          { id: 'cast', label: 'Cast...' },
          { id: 'dilemmas', label: 'Dilemmas...' },
          { id: 'dialogue', label: 'Dialogue...' },
          { id: 'tracker', label: 'Tracker...' },
          { id: 'save', label: 'Save', key: 'S' },
          { id: 'close-project', label: 'Close project', disabled: !S.project },
          { id: 'about', label: 'About the Studio' },
        ],
      },
      {
        title: 'Window',
        items: [
          { id: 'win-project', label: 'Project' },
          { id: 'win-tools', label: 'Tools' },
          { id: 'tools-dock', label: S.toolsDock === 'bar' ? 'Float tools' : 'Dock tools' },
          { id: 'win-diagnostics', label: 'Diagnostics' },
          { id: 'win-play', label: 'Play' },
          { id: 'win-art', label: 'Art' },
          { id: 'win-rooms', label: 'Rooms' },
          { id: 'win-cast', label: 'Cast' },
          { id: 'win-dilemmas', label: 'Dilemmas' },
          { id: 'win-dialogue', label: 'Dialogue' },
          { id: 'win-tracker', label: 'Tracker' },
          { id: 'tile-left', label: 'Tile left', alt: 'Left' },
          { id: 'tile-right', label: 'Tile right', alt: 'Right' },
          { id: 'tile-grid', label: 'Tile 2x2 grid', alt: 'G' },
          { id: 'tile-float', label: 'Float window', alt: 'F' },
        ],
      },
      {
        title: 'Settings',
        items: [
          scale(1), scale(2), scale(3),
          { id: 'autosave-toggle', label: `${S.autosave ? '* ' : '  '}Autosave to disk`, checked: S.autosave },
        ],
      },
    ];
  }

  async function command(id) {
    switch (id) {
      case 'new-project': return newProject();
      case 'open-example': return openExamples();
      case 'new-script': return newScript();
      case 'edit-script': {
        const path = pickedScript();
        if (!path) { await desk.requester(projectWindow(), { title: 'Edit script', lines: ['Open a project first.'] }); return null; }
        return openScript(path, 1, 0, { edit: true });
      }
      case 'make-main': { const path = pickedScript(); if (path) await chooseScript(path); return null; }
      case 'open-folder': return openFolder();
      case 'open-files': return openFiles();
      case 'check': return check();
      case 'play': return play();
      case 'export': return exportPage();
      case 'win-play': return player.open();
      case 'art':
      case 'win-art': return painter.openArt();
      case 'rooms':
      case 'win-rooms': return roomer.openRooms();
      case 'cast':
      case 'win-cast': return caster.open();
      case 'dilemmas':
      case 'win-dilemmas': return dilemmer.open();
      case 'dialogue':
      case 'win-dialogue': return talker.open();
      case 'tracker':
      case 'win-tracker': return tracker.open();
      case 'save': return save();
      case 'close-project': return closeProject();
      case 'reopen-last': return reopenLast();
      case 'autosave-toggle': toggleAutosave(); return null;
      case 'retry': if (await startCompiler() && S.project && loadIntoCompiler() !== null) await check(); return null;
      case 'about': return about();
      case 'win-project': { const w = projectWindow(); w.toFront(); w.activate(); return w; }
      case 'win-tools': { if (S.toolsDock !== 'window') setToolsDock('window'); const w = toolsWindow(); w.toFront(); w.activate(); return w; }
      case 'tools-dock': setToolsDock(S.toolsDock === 'bar' ? 'window' : 'bar'); return null;
      case 'win-diagnostics': renderDiagnostics(true); diagWin.toFront(); return diagWin;
      case 'tile-left': screen.tileHalf(desk.activeWindow, 'left'); return null;
      case 'tile-right': screen.tileHalf(desk.activeWindow, 'right'); return null;
      case 'tile-grid': screen.tileGrid(); return null;
      case 'tile-float': screen.untileActive(); return null;
      default:
        if (id.startsWith('scale-')) { saveScale(Number(id.slice(6))); return null; }
        return null;
    }
  }

  desk.pickMenu = (item) => { command(item.id).catch(desk.onHandlerError); };

  document.addEventListener('keydown', (e) => {
    if (document.querySelector('.veil')) return;
    if (e.altKey && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
      let id = null;
      if (e.key === 'ArrowLeft') id = 'tile-left';
      else if (e.key === 'ArrowRight') id = 'tile-right';
      else if (e.key.toUpperCase() === 'G') id = 'tile-grid';
      else if (e.key.toUpperCase() === 'F') id = 'tile-float';
      if (id) { e.preventDefault(); e.stopPropagation(); command(id).catch(desk.onHandlerError); return; }
    }
    if (!(isMac ? e.metaKey : e.ctrlKey) || e.altKey || e.shiftKey) return;
    const key = e.key.toUpperCase();
    for (const menu of menus()) {
      for (const item of menu.items) {
        if (item.key === key) { e.preventDefault(); command(item.id).catch(desk.onHandlerError); return; }
      }
    }
  });

  // ------------------------------------------------------------ boot

  // The workspace comes up first and owes nothing to the compiler, a project, or a setting;
  // each of those is tried after it and reports through a requester or the fault panel.
  const badSetting = loadSettings();
  loadToolsDock();
  loadAutosave();
  screen.setMenus(menus());
  screen.onLayoutChange = scheduleLayoutSave;
  projectWindow();
  if (S.toolsDock === 'window') toolsWindow();
  S.ready = true;
  const settingsDone = badSetting !== null
    ? desk.requester(projectWindow(), {
      title: 'Settings',
      lines: [`Your saved scale "${String(badSetting).slice(0, 40)}" can't be used.`, `The Studio is using ${DEFAULT_SCALE}x.`],
      buttons: [{ id: 'use', label: `Use ${DEFAULT_SCALE}x` }, { id: 'ok', label: 'OK' }],
    }).then((pick) => { if (pick === 'use') saveScale(DEFAULT_SCALE); })
    : Promise.resolve();
  startCompiler().then(() => settingsDone).then(() => restoreLastProject()).catch(() => {});
  window.addEventListener('beforeunload', (e) => {
    if (dirtyFiles().length > 0) {
      e.preventDefault();
      e.returnValue = '';
    }
  });

  // For tests and embedding hosts: the page's own state and the actions behind its gadgets.
  window.bespokePageState = () => ({ ready: S.ready });
  window.bespokeStudio = {
    version: STUDIO_BUILD.version,
    openDirectory,
    chooseScript,
    check,
    play,
    exportPage,
    newProject,
    openExamples: () => openExamples().then(() => true),
    openExample,
    examples: () => examples().then((l) => l.map((e) => ({ id: e.id, title: e.title, main: e.main, host: e.host, files: e.files.map((f) => f.path) }))),
    newScript,
    openScript: (path, l, c, opts) => Boolean(openScript(path, l || 1, c || 0, opts)),
    // For tests: the script window's text area and gadgets.
    scriptText: (path, text) => { const w = screen.windows.find((x) => x.id === `script:${path}`); return w ? w.scriptText(text) : false; },
    fileText: (path) => { const f = findFile(path); return f ? new TextDecoder().decode(f.bytes) : null; },
    scriptGadget: (path, gid) => { const w = screen.windows.find((x) => x.id === `script:${path}`); if (!w) return false; w.port.post({ kind: 'gadget', id: gid }); return true; },
    scriptState: (path) => { const w = screen.windows.find((x) => x.id === `script:${path}`); return w ? w.scriptState() : null; },
    // Hands raw bytes to the play window as if they were a built package, so a test can show
    // that a package the runtime refuses leaves a working Studio.
    playBytes: (bytes) => player.run(Uint8Array.from(bytes)),
    playKey: (code) => player.key(code),
    playGadget: (id) => player.gadget(id),
    // Raises a trap inside the play window's guard, as a game that fails mid-run would, so a
    // test can show the Studio outlives it and Run starts a fresh module.
    playTrap: (msg) => player.guard(() => { throw new WebAssembly.RuntimeError(msg); }),
    openArt: () => painter.openArt(),
    openAbout: () => { about(); return true; },
    openImage: (name) => painter.openImage(name),
    exportPng: (name, opts) => { const e = painter.editor(name); return e ? e.exportPng(opts) : null; },
    fontGlyph: (kind, ch) => painter.fontGlyph(kind, ch),
    // For tests: the New image and Import forms without the browser's file picker.
    newImageForm: () => { painter.openForm(null); return true; },
    openRooms: () => roomer.openRooms().then(() => true),
    openScene: (name) => roomer.openScene(name).then(() => true),
    // For tests: a pointer gesture at art pixels on a scene's room canvas, and its tool.
    roomGesture: (name, points, tool) => { const e = roomer.editor(name); if (!e) return false; if (tool) e.win.port.post({ kind: 'gadget', id: `tool:${tool}` }); setTimeout(() => e.gesture(points), 0); return true; },
    roomGadget: (name, id) => { const e = roomer.editor(name); if (!e) return false; e.win.port.post({ kind: 'gadget', id }); return true; },
    roomPixel: (name, x, y) => { const e = roomer.editor(name); return e ? e.previewPixel(x, y) : null; },
    roomSnap: (x, y) => roomer.snap(x, y),
    openCast: () => caster.open().then(() => true),
    castGadget: (id) => caster.gadget(id),
    castField: (id, value) => caster.field(id, value),
    openDilemmas: () => dilemmer.open().then(() => true),
    dilemmaGadget: (id) => dilemmer.gadget(id),
    dilemmaField: (id, value) => dilemmer.field(id, value),
    openDialogue: () => talker.open().then(() => true),
    dialogueClick: (what) => talker.clickRegion(what),
    dialogueGadget: (id) => talker.gadget(id),
    dialogueField: (id, value) => talker.field(id, value),
    openTracker: () => tracker.open().then(() => true),
    trackerNew: (name) => tracker.newScore(name),
    trackerState: () => tracker.state(),
    trackerGadget: (id) => tracker.gadget(id),
    trackerSelect: (r, c) => tracker.selectCell(r, c),
    trackerKey: (k, opts) => tracker.pressKey(k, opts),
    trackerPreset: (p) => tracker.setPreset(p),
    trackerPump: (chunks) => tracker.pumpNow(chunks),
    importForm: (name, bytes) => { painter.openForm({ name, bytes: Uint8Array.from(bytes) }); return true; },
    // For tests: one click of a tool on a sheet pixel, through the editor's own stroke path.
    paintAt: (name, x, y, tool, button) => { const e = painter.editor(name); if (!e) return false; e.paintAt(x, y, tool, button); return true; },
    pixelAt: (name, x, y) => { const e = painter.editor(name); return e ? e.pixel(x, y) : null; },
    pixelsAt: (name, x, y, w, h) => { const e = painter.editor(name); return e ? e.patch(x, y, w, h) : null; },
    shownAt: (name, x, y) => { const e = painter.editor(name); return e ? e.shown(x, y) : null; },
    sheetColours: (name) => { const e = painter.editor(name); return e ? e.distinct() : null; },
    save,
    closeProject,
    restoreLastProject,
    flushLayout: () => persistProjectRecord(),
    windowRects: () => screen.orderedWindows().map((w) => ({
      id: w.id,
      rect: { ...w.rect },
      tile: w.tile,
      floatRect: w.floatRect ? { ...w.floatRect } : null,
      active: desk.activeWindow === w,
    })),
    command,
    compilerReady: () => S.compiler.state !== 'loading',
    state: () => ({
      ready: S.ready,
      scale: S.scale,
      autosave: S.autosave,
      autosaveNote: S.autosaveNote,
      draftSaved: S.draftSaved,
      pendingReopen: S.pendingReopen ? S.pendingReopen.name : null,
      compiler: { ...S.compiler },
      project: S.project && {
        name: S.project.name,
        writable: S.project.writable,
        main: S.project.main,
        files: S.project.files.map((f) => ({ path: f.path, size: f.bytes.length, dirty: f.dirty, isNew: Boolean(f.isNew) })),
        skipped: S.project.skipped.slice(),
      },
      result: S.result,
      play: player.state(),
      paint: painter.state(),
      rooms: roomer.state(),
      cast: caster.state(),
      dilemmas: dilemmer.state(),
      dialogue: talker.state(),
      tracker: tracker.state(),
      faults: S.faults.slice(),
      windows: screen.windows.map((w) => w.id),
      requester: (document.querySelector('.req') || { getAttribute: () => null }).getAttribute('aria-label'),
      fault: Boolean(document.querySelector('.fault')),
    }),
  };
}());
