// BeSpoke Studio, the play window (P47-06, D-195): the game the project builds, running in its
// own WebAssembly module beside the editors. The Studio module builds the package; this window
// hands it to the play module (bespoke-play.wasm, the engine's browser runtime) and draws the
// runtime's 1280x720 frame, with its own State drawer (I) and rewind (R).
//
// The play module is a second instance on purpose (D-195): a game that traps or runs out of
// memory ends only this instance. The window then says so, the fault panel reports it, and Run
// starts a fresh one; the project window, the compiler, and every open file are untouched
// (D-192 item 5).
//
// The Facts panel (P47-09, D-205) lists the game's live facts, read from the play module, and
// Show line finds the `remember` lines in the script that could have written one (the Studio
// module's lookup), or names the engine system that writes it.
'use strict';

// The page carries its two modules gzip-compressed in base64 (D-224), as it carries its
// examples; each is inflated once, on first use, with the browser's own DecompressionStream.
const studioModules = {};
// eslint-disable-next-line no-unused-vars
async function studioModule(key) {
  if (!studioModules[key]) {
    const packed = STUDIO_BUILD[key];
    if (!packed) throw new Error(`this page was built without its ${key === 'wasm' ? 'compiler' : 'play module'}`);
    const bytes = Uint8Array.from(atob(packed), (c) => c.charCodeAt(0));
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
    studioModules[key] = new Uint8Array(await new Response(stream).arrayBuffer());
  }
  return studioModules[key];
}

// eslint-disable-next-line no-unused-vars
function createPlay(desk, screen, hooks) {
  const W = 1280;
  const H = 720;
  const TICK_MS = 1000;
  // The runtime's own keys (src/wasm.zig): the gadgets press them, so a gadget and its key can
  // never disagree about what Pause, Step, Rewind, Hint, or State do.
  const KEY = { pause: 32, step: 110, rewind: 114, hint: 104, state: 105 };
  const NAMED = { ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Enter: 13, Backspace: 8, Escape: 27, Home: 36 };
  const EDIT = { Enter: 13, Backspace: 8, Escape: 27, Tab: 9, ArrowUp: 38, ArrowDown: 40 };

  const P = {
    status: 'idle', // idle, starting, running, failed, stopped
    failure: '',
    tick: 0,
    runs: 0,
    sound: false,
    muted: false,
    factsOpen: false,
    facts: [],
    filter: '',
    stageOpen: false,
    stage: null,
  };

  let compiled = null; // WebAssembly.Module, compiled once
  let x = null; // the live instance's exports
  let timer = null;
  let raf = 0;
  // Bumped whenever sound is turned off or a new run starts, so an `soundOn` still waiting on
  // the browser's audio permission abandons its context instead of attaching it to a later run.
  let audioSeq = 0;
  let win = null;
  let canvas = null;
  let ctx = null;
  let image = null;
  let statusRow = null;
  let started = 0;

  function errText(err) {
    return String((err && err.message) || err || 'unknown error').slice(0, 200);
  }

  // ------------------------------------------------------------ the module

  async function instance() {
    if (x) return x;
    if (typeof WebAssembly === 'undefined') throw new Error('this browser has no WebAssembly');
    if (!compiled) compiled = await WebAssembly.compile(await studioModule('play'));
    const made = await WebAssembly.instantiate(compiled, {});
    x = made.exports || made.instance.exports;
    return x;
  }

  // Every call into a running game goes through here. A trap ends the instance and leaves the
  // window showing why; nothing propagates into the Studio's own handlers.
  function guard(fn) {
    if (!x) return null;
    try { return fn(x); } catch (err) { stop(err); return null; }
  }

  function stop(err) {
    clearInterval(timer);
    timer = null;
    cancelAnimationFrame(raf);
    raf = 0;
    soundOff();
    x = null;
    P.status = 'stopped';
    P.failure = errText(err);
    render();
    hooks.reportFault([`The game stopped: ${P.failure}`, 'The Studio and your files are fine. Run starts the game again.']);
  }

  function readFailure(e) {
    const len = e.play_failure_len();
    if (!len) return '';
    return new TextDecoder().decode(new Uint8Array(e.memory.buffer, e.play_failure_ptr(), len));
  }

  // Hands `pkg` (a .bspk package) to the play module and starts it with a fresh seed. Returns
  // the window's state; a package the runtime refuses is reported in a requester.
  // `label` names what is running, the main script, in the window's title.
  async function run(pkg, label) {
    open();
    if (label) win.setTitle(`Play ${label}`);
    clearInterval(timer);
    timer = null;
    // One animation loop at a time: a second Run cancels the loop the first one left behind.
    cancelAnimationFrame(raf);
    raf = 0;
    P.status = 'starting';
    P.failure = '';
    P.tick = 0;
    render();
    let e;
    try {
      e = await instance();
    } catch (err) {
      x = null;
      P.status = 'failed';
      P.failure = `the play module did not start: ${errText(err)}`;
      render();
      await desk.requester(win, { title: 'Play', tone: 'fault', lines: ["The game can't run here.", P.failure, 'The Studio still checks and saves.'] });
      return state();
    }
    const failure = guard((m) => {
      const ptr = m.play_alloc(Math.max(1, pkg.length));
      if (!ptr) return 'OutOfMemory';
      new Uint8Array(m.memory.buffer, ptr, pkg.length).set(pkg);
      // A new run rolls from the clock; the seed stays with the run through rewinds (D-184).
      m.wasm_init(0, Date.now() >>> 0, (Math.random() * 0x100000000) >>> 0);
      return readFailure(m);
    });
    if (failure === null) return state(); // trapped; stop() has reported it
    if (failure) {
      P.status = 'failed';
      P.failure = failure;
      render();
      await desk.requester(win, { title: 'Play', tone: 'fault', lines: ["The game didn't start:", failure] });
      return state();
    }
    P.status = 'running';
    P.runs += 1;
    P.stage = null;
    started = performance.now();
    stepAt = started;
    if (P.stageOpen) readStage();
    timer = setInterval(() => { stepAt = performance.now(); guard((m) => m.wasm_step_tick()); draw(); }, TICK_MS);
    const anim = () => {
      if (!x) return;
      draw();
      raf = requestAnimationFrame(anim);
    };
    draw();
    raf = requestAnimationFrame(anim);
    if (!P.muted) {
      if (audio) { clearAudio(); wakeAudio(); fillAudio(); }
      else soundOn();
    }
    render();
    return state();
  }

  // ------------------------------------------------------------ drawing and input

  // People and the camera glide between ticks (D-312): the fraction of the tick since the draw
  // that first showed it, over the time left before the timer's next tick, so a tick a click
  // took finishes its glide too.
  let seenTick = -1;
  let tickAt = 0;
  let tickSpan = TICK_MS;
  let stepAt = 0;

  // The script's buttons as drawn, for draw() to disable a waiting one (D-373).
  let ownButtons = [];

  function draw() {
    guard((m) => {
      if (m.wasm_set_tick_progress) {
        const now = performance.now();
        const tick = m.wasm_get_tick();
        if (tick !== seenTick) { seenTick = tick; tickAt = now; tickSpan = Math.max(1, stepAt + TICK_MS - now); }
        m.wasm_set_tick_progress(Math.min(1000, Math.max(0, Math.floor((now - tickAt) * 1000 / tickSpan))));
      }
      m.wasm_set_animation_clock(Math.floor((performance.now() - started) * 60 / 1000));
      m.wasm_render_frame();
      image.data.set(new Uint8Array(m.memory.buffer, m.wasm_framebuffer_ptr(), m.wasm_framebuffer_len()));
      ctx.putImageData(image, 0, 0);
      P.tick = m.wasm_get_tick();
      // A button declared `waits` is disabled while a choice set is open (P74-26, D-373).
      if (m.wasm_button_waiting) ownButtons.forEach((g, i) => {
        const off = m.wasm_button_waiting(i) === 1;
        g.disabled = off;
        g.classList.toggle('disabled', off);
      });
    });
    updateStatus();
  }

  // The canvas keeps 16:9 inside the window (object-fit: contain), so a point is mapped
  // through the drawn frame, not the element's box.
  function toFrame(e) {
    const r = canvas.getBoundingClientRect();
    const scale = Math.min(r.width / W, r.height / H) || 1;
    const left = r.left + (r.width - W * scale) / 2;
    const top = r.top + (r.height - H * scale) / 2;
    return [Math.round((e.clientX - left) / scale), Math.round((e.clientY - top) / scale)];
  }

  function key(code) {
    guard((m) => m.wasm_on_key_down(code));
    draw();
  }

  // The script's `button` lines (P50-24, D-221): label and key, read from the running module.
  function scriptButtons() {
    if (!x || P.status === 'idle') return [];
    return guard((m) => {
      if (!m.wasm_button_count) return [];
      const out = [];
      for (let i = 0; i < m.wasm_button_count(); i++) {
        const len = m.wasm_button_label(i);
        const label = new TextDecoder().decode(new Uint8Array(m.memory.buffer, m.wasm_query_ptr(), len));
        const code = m.wasm_button_key(i);
        out.push({ label, key: code ? String.fromCharCode(code) : '' });
      }
      return out;
    }) || [];
  }

  function pressButton(i) {
    guard((m) => m.wasm_press_button(i));
    draw();
  }

  function onKey(e) {
    if (!win || desk.activeWindow !== win || !x || P.status !== 'running') return;
    if (e.ctrlKey || e.metaKey || e.altKey || document.querySelector('.veil')) return;
    wakeAudio();
    // F8 shows or hides the developer HUD (D-333).
    if (e.key === 'F8' && guard((m) => m.wasm_toggle_dev_hud)) {
      e.preventDefault();
      guard((m) => m.wasm_toggle_dev_hud());
      return;
    }
    // A typed-command bar, if the game has one, takes every key while it has the keyboard.
    if (guard((m) => m.wasm_command_bar_focused())) {
      e.preventDefault();
      const edit = EDIT[e.key];
      if (edit) guard((m) => m.wasm_on_key_down(edit));
      else if (e.key.length === 1) guard((m) => m.wasm_on_char(e.key.charCodeAt(0)));
      draw();
      return;
    }
    const own = e.key.length === 1 ? scriptButtons().findIndex((b) => b.key && b.key === e.key.toUpperCase()) : -1;
    if (own >= 0) {
      e.preventDefault();
      pressButton(own);
      return;
    }
    const code = NAMED[e.key] || (e.key.length === 1 ? e.key.charCodeAt(0) : 0);
    if (!code) return;
    e.preventDefault();
    key(code);
  }
  document.addEventListener('keydown', onKey);

  // ------------------------------------------------------------ sound

  // The engine's synthesizer, as the generated game page plays it: the module renders stereo
  // samples here and an AudioWorklet plays them a fifth of a second ahead.
  const PLAYER = `class P extends AudioWorkletProcessor {
    constructor() {
      super(); this.q = []; this.o = 0;
      this.port.onmessage = (e) => { if (e.data === 'clear') { this.q.length = 0; this.o = 0; return; } this.q.push(e.data); };
    }
    process(_, outs) {
      const l = outs[0][0], r = outs[0][1] || l; let i = 0;
      while (i < l.length) {
        const c = this.q[0]; if (!c) { l.fill(0, i); r.fill(0, i); break; }
        const n = Math.min(l.length - i, c.l.length - this.o);
        l.set(c.l.subarray(this.o, this.o + n), i); r.set(c.r.subarray(this.o, this.o + n), i);
        i += n; this.o += n; if (this.o >= c.l.length) { this.q.shift(); this.o = 0; }
      }
      return true;
    }
  }
  registerProcessor('bespoke-engine', P);`;
  let audio = null;
  let node = null;
  let pump = null;
  let audioT0 = 0;
  let queued = 0;

  function wakeAudio() {
    if (audio && audio.state === 'suspended' && !P.muted) audio.resume().catch(() => {});
  }

  function clearAudio() {
    if (node) node.port.postMessage('clear');
    queued = 0;
    audioT0 = audio ? audio.currentTime : 0;
  }

  function fillAudio() {
    if (!audio || !node) return;
    const played = (audio.currentTime - audioT0) * audio.sampleRate;
    if (queued < played) queued = played;
    while (x && queued - played < 0.2 * audio.sampleRate) {
      const chunk = guard((m) => {
        const pcm = new Int16Array(m.memory.buffer, m.wasm_audio_render(1024), 2048);
        const l = new Float32Array(1024);
        const r = new Float32Array(1024);
        for (let i = 0; i < 1024; i += 1) { l[i] = pcm[2 * i] / 32768; r[i] = pcm[2 * i + 1] / 32768; }
        return { l, r };
      });
      if (!chunk) return;
      node.port.postMessage(chunk, [chunk.l.buffer, chunk.r.buffer]);
      queued += 1024;
    }
  }

  function soundOff() {
    audioSeq += 1;
    clearInterval(pump);
    pump = null;
    node = null;
    if (audio) audio.close().catch(() => {});
    audio = null;
    P.sound = false;
  }

  async function soundOn() {
    if (!x || audio) return;
    const seq = ++audioSeq;
    const rate = guard((m) => m.wasm_audio_sample_rate());
    if (!rate) return;
    let ac = null;
    try {
      ac = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: rate });
      if (ac.state === 'suspended') await ac.resume().catch(() => {});
      // Closing the window, muting, or starting another run during either wait abandons this
      // context rather than attaching it to a window that is gone or a run that has moved on.
      if (seq !== audioSeq || !x || P.muted) { ac.close().catch(() => {}); return; }
      if (!ac.audioWorklet) throw new Error('this browser has no AudioWorklet');
      await ac.audioWorklet.addModule(`data:text/javascript;charset=utf-8,${encodeURIComponent(PLAYER)}`);
      if (seq !== audioSeq || !x || P.muted) { ac.close().catch(() => {}); return; }
      const worklet = new AudioWorkletNode(ac, 'bespoke-engine', { numberOfInputs: 0, outputChannelCount: [2] });
      worklet.connect(ac.destination);
      audio = ac;
      node = worklet;
      audioT0 = audio.currentTime;
      queued = 0;
      P.sound = true;
      fillAudio();
      pump = setInterval(fillAudio, 25);
      render();
    } catch {
      if (ac && ac !== audio) ac.close().catch(() => {});
      soundOff();
      render();
    }
  }

  // ------------------------------------------------------------ the window

  function updateStatus() {
    if (!statusRow) return;
    const text = {
      idle: 'Not running. Run builds the project and starts it.',
      starting: 'Starting...',
      running: `Tick ${P.tick}`,
      failed: `Not running: ${P.failure}`,
      stopped: `Stopped: ${P.failure}`,
    }[P.status];
    if (statusRow.dataset.text === text) return;
    statusRow.dataset.text = text;
    statusRow.className = `line ${P.status === 'failed' || P.status === 'stopped' ? 'err' : ''}`.trim();
    statusRow.replaceChildren(desk.label(text));
  }

  function render() {
    if (!win) return;
    const row = document.createElement('div');
    row.className = 'row';
    const live = P.status === 'running';
    const add = (id, text, on) => {
      const b = desk.button(win, id, text);
      if (!on) { b.disabled = true; b.classList.add('disabled'); }
      row.appendChild(b);
    };
    add('play-run', P.status === 'idle' ? 'Run' : 'Run again', true);
    add('play-pause', 'Pause', live);
    add('play-step', 'Step', live);
    add('play-rewind', 'Rewind', live);
    add('play-hint', 'Hint', live);
    add('play-verb', 'Verb', live);
    add('play-state', 'State', live);
    add('play-sound', P.sound ? 'Sound off' : 'Sound on', live);
    add('play-facts', P.factsOpen ? 'Hide facts' : 'Facts', live);
    add('play-stage', P.stageOpen ? 'Hide stage' : 'Stage', live);
    statusRow = document.createElement('div');
    statusRow.dataset.text = '';
    const parts = [row];
    // The script's own buttons (P50-24, D-221), as the game page shows them.
    const buttons = scriptButtons();
    ownButtons = [];
    if (buttons.length) {
      const own = document.createElement('div');
      own.className = 'row';
      buttons.forEach((b, i) => {
        const g = desk.button(win, `button:${i}`, b.key ? `${b.label} [${b.key}]` : b.label);
        if (!live) { g.disabled = true; g.classList.add('disabled'); } else ownButtons.push(g);
        own.appendChild(g);
      });
      parts.push(own);
    }
    parts.push(canvas, statusRow);
    if (P.stageOpen) parts.push(...stagePanel());
    if (P.factsOpen) parts.push(...factsPanel());
    win.body.replaceChildren(...parts);
    updateStatus();
  }

  // ------------------------------------------------------------ facts (P47-09, D-205)

  function readFacts() {
    const text = guard((m) => {
      const len = m.play_facts();
      return new TextDecoder().decode(new Uint8Array(m.memory.buffer, m.play_facts_ptr(), len));
    });
    P.facts = (text || '').split('\n').filter((l) => l).map((l) => {
      const [relation, subject, object] = l.split('\t');
      return { relation, subject, object: object || '' };
    });
  }

  function factText(f) {
    return f.object ? `${f.relation}(${f.subject}, ${f.object})` : `${f.relation}(${f.subject})`;
  }

  function readStage() {
    const text = guard((m) => {
      if (!m.play_stage) return '';
      const len = m.play_stage();
      if (!len) return '';
      return new TextDecoder().decode(new Uint8Array(m.memory.buffer, m.play_stage_ptr(), len));
    });
    try { P.stage = text ? JSON.parse(text) : null; } catch { P.stage = null; }
  }

  function stageToggle(kind, name) {
    const bytes = new TextEncoder().encode(name || '');
    const ok = guard((m) => {
      if (!m.play_stage_toggle || !m.play_toggle_ptr) return 0;
      const n = Math.min(bytes.length, m.play_toggle_cap());
      const ptr = m.play_toggle_ptr();
      new Uint8Array(m.memory.buffer, ptr, n).set(bytes.subarray(0, n));
      return m.play_stage_toggle(kind, ptr, n);
    });
    if (ok) {
      draw();
      readStage();
      if (P.factsOpen) readFacts();
      render();
    }
  }

  function stagePanel() {
    const s = P.stage;
    if (!s) return [desk.line('No stage state yet.')];
    const bar = s.active_verbset || (s.hud_hidden ? 'Hidden' : 'Stock');
    const summary = `Scene: ${s.scene || 'none'} · Player: ${s.player || 'none'} · Bar: ${bar}${s.selected_tool ? ` · Tool: ${s.selected_tool}` : ''}`;
    const out = [desk.line(summary)];

    const barRow = document.createElement('div');
    barRow.className = 'row';
    const hudBtn = desk.button(win, 'stage-hud', s.hud_hidden ? 'HUD: Hidden' : 'HUD: Shown', { cls: s.hud_hidden ? 'selected' : '' });
    hudBtn.setAttribute('aria-label', 'Toggle HudHidden for current scene');
    barRow.appendChild(hudBtn);
    const stockBtn = desk.button(win, 'stage-verbs:', 'Stock bar', { cls: (!s.active_verbset && !s.hud_hidden) ? 'selected' : '' });
    stockBtn.setAttribute('aria-label', 'Switch to stock verb bar');
    barRow.appendChild(stockBtn);
    s.verbsets.forEach((vs) => {
      const b = desk.button(win, `stage-verbs:${vs.name}`, `Verbs: ${vs.name}`, { cls: vs.active ? 'selected' : '' });
      b.setAttribute('aria-label', `Toggle Verbs(${vs.name})`);
      barRow.appendChild(b);
    });
    out.push(barRow);

    if (s.active_verbset) {
      const activeVs = s.verbsets.find((vs) => vs.name === s.active_verbset);
      if (activeVs && activeVs.verbs.length) {
        out.push(desk.line(`Slots: ${activeVs.verbs.map((v) => `${v.label} -> ${v.cue}${v.word ? ` (${v.word})` : ''}${v.at_range ? ' [range]' : ''}`).join(' · ')}`));
      }
    }

    const actorsList = document.createElement('div');
    actorsList.className = 'list cast-list';
    s.actors.forEach((a) => {
      const row = document.createElement('div');
      row.className = 'row';
      const tags = `${a.active ? ' [Active]' : ''}${a.in_party ? ' [Party]' : ''}${a.usable ? ' [Usable]' : ''}`;
      row.appendChild(desk.label(`${a.name}${a.scene ? ` (${a.scene})` : ''}${tags}`));
      const partyBtn = desk.button(win, `stage-party:${a.name}`, 'InParty', { cls: a.in_party ? 'selected' : '' });
      partyBtn.setAttribute('aria-label', `Toggle InParty(${a.name})`);
      row.appendChild(partyBtn);
      const playBtn = desk.button(win, `stage-play:${a.name}`, 'Play', { cls: a.active ? 'selected' : '' });
      playBtn.setAttribute('aria-label', `Switch control to ${a.name}`);
      if (!a.in_party) { playBtn.disabled = true; playBtn.classList.add('disabled'); }
      row.appendChild(playBtn);
      const usableBtn = desk.button(win, `stage-usable:${a.name}`, 'Usable', { cls: a.usable ? 'selected' : '' });
      usableBtn.setAttribute('aria-label', `Toggle Usable(${a.name})`);
      row.appendChild(usableBtn);
      const toolBtn = desk.button(win, `stage-tool:${a.name}`, 'Use tool', { cls: a.tool ? 'selected' : '' });
      toolBtn.setAttribute('aria-label', `Select ${a.name} as USE tool`);
      if (!a.usable || a.active) { toolBtn.disabled = true; toolBtn.classList.add('disabled'); }
      row.appendChild(toolBtn);
      actorsList.appendChild(row);
    });
    if (s.actors.length) out.push(actorsList);

    const ref = document.createElement('div');
    ref.className = 'row';
    ref.appendChild(desk.button(win, 'stage-refresh', 'Refresh stage'));
    out.push(ref);
    return out;
  }

  function factsPanel() {
    const wrap = document.createElement('label');
    wrap.className = 'line field';
    wrap.appendChild(desk.label('Relation'));
    const input = document.createElement('input');
    input.className = 'strgad';
    input.name = 'fact-filter';
    input.value = P.filter;
    input.setAttribute('aria-label', 'Filter facts by relation');
    input.onkeydown = (e) => e.stopPropagation();
    input.oninput = () => { P.filter = input.value; render(); const again = win.body.querySelector('input[name="fact-filter"]'); if (again) { again.focus(); again.setSelectionRange(again.value.length, again.value.length); } };
    wrap.appendChild(input);
    const list = document.createElement('div');
    list.className = 'list cast-list';
    const want = P.filter.trim().toLowerCase();
    P.facts.forEach((f, i) => {
      if (want && !f.relation.toLowerCase().includes(want)) return;
      const b = desk.button(win, `fact:${i}`, factText(f), { cls: 'item' });
      b.setAttribute('aria-label', `Show the line that wrote ${factText(f)}`);
      list.appendChild(b);
    });
    const refresh = document.createElement('div');
    refresh.className = 'row';
    refresh.appendChild(desk.button(win, 'facts-refresh', `Refresh (${P.facts.length} facts)`));
    return [wrap, list, refresh];
  }

  // Show line for one fact: one candidate opens the script there, several are offered, and an
  // engine fact names its system and the declaration that drove it (D-205).
  async function showWriter(f) {
    const r = hooks.writers(f);
    if (!r) return;
    const lines = [];
    const buttons = [];
    if (r.engine) lines.push(`Written by the engine (${r.engine}).`);
    if (r.declaration) buttons.push({ id: 'decl', label: `${r.declaration.kind} ${r.declaration.name}`, at: r.declaration });
    if (r.candidates.length === 1 && !r.engine) { hooks.openScript(r.candidates[0].script, r.candidates[0].line, 0); return; }
    if (r.candidates.length) {
      lines.push(r.candidates.length === 1 ? 'This script line can also write it:' : `${r.candidates.length} script lines could have written it; which one ran is not recorded:`);
      r.candidates.slice(0, 6).forEach((c, i) => buttons.push({ id: `c${i}`, label: `${c.script}:${c.line}`, at: c }));
    } else if (!r.engine) lines.push('No line in the script writes it.');
    buttons.push({ id: 'ok', label: 'OK' });
    const pick = await desk.requester(win, { title: factText(f), lines, buttons: buttons.map(({ id, label }) => ({ id, label })) });
    const chosen = buttons.find((b) => b.id === pick && b.at);
    if (chosen) hooks.openScript(chosen.at.script, chosen.at.line, 0);
  }

  function open() {
    if (win) { win.toFront(); win.activate(); return win; }
    canvas = document.createElement('canvas');
    canvas.width = W;
    canvas.height = H;
    canvas.className = 'stage';
    canvas.setAttribute('aria-label', 'The game');
    ctx = canvas.getContext('2d');
    image = new ImageData(W, H);
    ctx.fillStyle = '#1c2028';
    ctx.fillRect(0, 0, W, H);
    // The secondary button is the game's verb key on its frame; held menus still open from
    // anywhere else on the screen.
    canvas.addEventListener('pointerdown', (e) => {
      if (!x || P.status !== 'running') return;
      wakeAudio();
      if (e.button === 2) {
        e.stopPropagation();
        e.preventDefault();
        guard((m) => m.wasm_on_right_click(...toFrame(e)));
      } else if (e.button === 0) {
        guard((m) => m.wasm_on_pointer_down(...toFrame(e)));
      }
      draw();
    });
    canvas.addEventListener('pointermove', (e) => { if (x && P.status === 'running') guard((m) => m.wasm_on_pointer_move(...toFrame(e))); });
    const a = screen.area.getBoundingClientRect();
    const w = Math.min(Math.max(820, Math.round(a.width * 0.65)), a.width - 16);
    const h = Math.min(Math.max(580, Math.round(a.height * 0.82)), a.height - 24);
    win = desk.window(screen, {
      id: 'play', title: 'Play', x: Math.max(0, a.width - w - 8), y: 20, w, h, minW: 220, minH: 160,
      onMessage: async (msg) => {
        if (msg.kind === 'close') { close(); return; }
        if (msg.kind !== 'gadget') return;
        switch (msg.id) {
          case 'play-run': await hooks.build(); return;
          case 'play-pause': key(KEY.pause); return;
          case 'play-step': key(KEY.step); if (P.stageOpen) { readStage(); render(); } return;
          case 'play-rewind': key(KEY.rewind); if (P.stageOpen) { readStage(); render(); } return;
          case 'play-hint': key(KEY.hint); return;
          case 'play-state': key(KEY.state); return;
          case 'play-verb': guard((m) => m.wasm_on_right_click(0, 0)); draw(); return;
          case 'play-sound':
            if (P.sound) { P.muted = true; soundOff(); }
            else { P.muted = false; await soundOn(); }
            render();
            return;
          case 'play-facts': P.factsOpen = !P.factsOpen; if (P.factsOpen) readFacts(); render(); return;
          case 'facts-refresh': readFacts(); render(); return;
          case 'play-stage': P.stageOpen = !P.stageOpen; if (P.stageOpen) readStage(); render(); return;
          case 'stage-refresh': readStage(); render(); return;
          case 'stage-hud': stageToggle(1, ''); return;
          default:
            if (msg.id.startsWith('stage-verbs:')) { stageToggle(0, msg.id.slice(12)); return; }
            if (msg.id.startsWith('stage-party:')) { stageToggle(2, msg.id.slice(12)); return; }
            if (msg.id.startsWith('stage-play:')) { stageToggle(3, msg.id.slice(11)); return; }
            if (msg.id.startsWith('stage-usable:')) { stageToggle(4, msg.id.slice(13)); return; }
            if (msg.id.startsWith('stage-tool:')) { stageToggle(5, msg.id.slice(11)); return; }
            if (msg.id.startsWith('button:')) { pressButton(Number(msg.id.slice(7))); return; }
            if (msg.id.startsWith('fact:')) { const f = P.facts[Number(msg.id.slice(5))]; if (f) await showWriter(f); }
        }
      },
    });
    render();
    return win;
  }

  // Closing the window ends the game; the instance stays for the next Run.
  function close() {
    clearInterval(timer);
    timer = null;
    // The animation loop reads `x`, which stays live for the next Run, so it must be stopped
    // here or it keeps drawing into a canvas no window owns and stacks up on every Run.
    cancelAnimationFrame(raf);
    raf = 0;
    soundOff();
    if (win) win.close();
    win = null;
    canvas = null;
    statusRow = null;
    if (P.status === 'running' || P.status === 'starting') P.status = 'idle';
  }

  function state() {
    return { status: P.status, failure: P.failure, tick: P.tick, runs: P.runs, sound: P.sound, open: Boolean(win), title: win ? win.el.getAttribute('aria-label') : null, factsOpen: P.factsOpen, facts: P.facts.map(factText), stageOpen: P.stageOpen, stage: P.stage };
  }

  return { open, run, close, state, key, guard, gadget: (id) => { if (win) win.port.post({ kind: 'gadget', id }); return Boolean(win); } };
}
