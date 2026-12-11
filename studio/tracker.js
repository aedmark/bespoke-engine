// BeSpoke Studio Music Tracker (P55-02, D-255): ProTracker-style 4-channel pattern grid
// (`Lead`, `Bass`, `Chords`, `Drums`) editing `score Name:` blocks in `.bespoke` scripts.
'use strict';

function createTracker(desk, screen, hooks) {
  const PARTS = ['Lead', 'Bass', 'Chords', 'Drums'];
  const NOTE_NAMES = ['C-', 'C#', 'D-', 'D#', 'E-', 'F-', 'F#', 'G-', 'G#', 'A-', 'A#', 'B-'];
  const LOWER_KEYS = { z: 0, s: 1, x: 2, d: 3, c: 4, v: 5, g: 6, b: 7, h: 8, n: 9, j: 10, m: 11 };
  const UPPER_KEYS = { q: 12, '2': 13, w: 14, '3': 15, e: 16, r: 17, '5': 18, t: 19, '6': 20, y: 21, '7': 22, u: 23 };
  const DRUM_KEYS = { k: 'kick', s: 'snare', h: 'hat' };
  const DRUM_LABELS = { kick: 'KCK', snare: 'SNR', hat: 'HAT' };
  const PRESETS = [
    ['@0', '@0 Grid'], ['@1', '@1 Organ'], ['@2', '@2 Pluck'], ['@3', '@3 Fade'],
    ['@4', '@4 Swell'], ['@5', '@5 Stacc'], ['@6', '@6 Trem'], ['@7', '@7 Pad'],
    ['@f0', '@f0 Brass'], ['@f1', '@f1 Organ'], ['@f2', '@f2 Harpsi'], ['@f3', '@f3 Bell'],
    ['@f4', '@f4 FMBass'], ['@f5', '@f5 Strings'], ['@f6', '@f6 Flute'], ['@f7', '@f7 Clav'],
    ['@s0', '@s0 PWM'], ['@s1', '@s1 ResBass'], ['@s2', '@s2 Arp'], ['@s3', '@s3 Sync'],
    ['@s4', '@s4 Ring'], ['@s5', '@s5 Pad'], ['@s6', '@s6 Acid'], ['@s7', '@s7 Snappy'],
  ];

  let win = null;
  let scores = [];
  let instruments = [];
  let selectedName = null;
  let doc = null; // { name, scenes, rows, tempo, loop_row, parts: [Map<row, cell>, ...], editable, reason, block }
  let instDrawerOpen = false;
  let intDrawerOpen = false;
  let instDraft = null; // { name, kind: 'fm'|'sid', create: bool, fm?: {...}, sid?: {...} }
  let intDrafts = {
    mark: '',
    jumpFrom: '',
    jumpScore: '',
    jumpTo: '',
    jumpGuard: '',
    fadeParam: 'tempo',
    fadeTarget: '100',
    fadeBeats: '1',
    fadeGuard: '',
    layers: ['', '', '', ''],
    layerFades: ['1', '1', '1', '1'],
  };
  let cursor = { row: 0, ch: 0 };
  let markAnchor = null; // { row, ch } or null
  let blockSel = null; // { r0, r1, c0, c1 }
  let clipboard = null; // { rows, cols, data }
  let octave = 4;
  let editStep = 1;
  let activePreset = '@0';
  let activeVol = 12;
  let undoStack = [];
  let redoStack = [];
  let dirty = false;
  let statusLine = '';
  let gridHost = null;
  let lcdEl = null;
  let muted = [false, false, false, false];
  let solo = null; // 0..3 or null
  let creatingScore = false;
  let newNameDraft = 'Theme';

  // Live transport and Web Audio AudioWorklet state (P55-04).
  const WORKLET_CODE = `class T extends AudioWorkletProcessor {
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
  registerProcessor('bespoke-tracker', T);`;
  const DRUM_CODES = { kick: 0, snare: 1, hat: 2 };
  let audioCtx = null;
  let workletNode = null;
  let audioSeq = 0;
  let audioT0 = 0;
  let queued = 0;
  let pumpTimer = null;
  let playing = false;
  let playMode = null; // 'song' | 'pat' | null
  let playRow = -1;
  let playOrder = -1;
  let follow = true;
  let audioPeak = 0;
  let auditionChunksLeft = 0;

  function isChannelMuted(ch) {
    return solo !== null ? solo !== ch : muted[ch];
  }

  function muteMask() {
    let m = 0;
    for (let c = 0; c < 4; c++) if (isChannelMuted(c)) m |= (1 << c);
    return m;
  }

  function ensureWorklet() {
    if (!hooks.audio || audioCtx || typeof window === 'undefined') return;
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    const seq = ++audioSeq;
    const rate = hooks.audio.sampleRate();
    let ac = null;
    try {
      ac = new AC({ sampleRate: rate });
      if (ac.state === 'suspended') ac.resume().catch(() => {});
      if (!ac.audioWorklet) { ac.close().catch(() => {}); return; }
      ac.audioWorklet.addModule(`data:text/javascript;charset=utf-8,${encodeURIComponent(WORKLET_CODE)}`).then(() => {
        if (seq !== audioSeq || (!playing && auditionChunksLeft <= 0 && !win)) { ac.close().catch(() => {}); return; }
        const node = new AudioWorkletNode(ac, 'bespoke-tracker', { numberOfInputs: 0, outputChannelCount: [2] });
        node.connect(ac.destination);
        audioCtx = ac;
        workletNode = node;
        audioT0 = ac.currentTime;
        queued = 0;
      }).catch(() => { if (ac) ac.close().catch(() => {}); });
    } catch {
      if (ac) ac.close().catch(() => {});
    }
  }

  function closeAudioContext() {
    audioSeq += 1;
    if (pumpTimer) { clearInterval(pumpTimer); pumpTimer = null; }
    if (workletNode) { try { workletNode.port.postMessage('clear'); } catch {} workletNode = null; }
    if (audioCtx) { audioCtx.close().catch(() => {}); audioCtx = null; }
    queued = 0;
    audioT0 = 0;
  }

  function pumpOneChunk() {
    if (!hooks.audio) return -1;
    const pcm = hooks.audio.renderAudio(1024);
    if (!pcm) return -1;
    let peak = 0;
    for (let i = 0; i < pcm.length; i++) {
      const v = Math.abs(pcm[i]);
      if (v > peak) peak = v;
    }
    if (auditionChunksLeft > 0) auditionChunksLeft -= 1;
    if (audioCtx && workletNode && audioCtx.state === 'running') {
      const l = new Float32Array(1024);
      const r = new Float32Array(1024);
      for (let i = 0; i < 1024; i++) { l[i] = pcm[2 * i] / 32768; r[i] = pcm[2 * i + 1] / 32768; }
      workletNode.port.postMessage({ l, r }, [l.buffer, r.buffer]);
      queued += 1024;
    }
    return peak;
  }

  function pumpAudio(forcedChunks = 0) {
    if (!hooks.audio) return;
    let batchPeak = -1;
    if (forcedChunks > 0) {
      for (let i = 0; i < forcedChunks; i++) {
        const pk = pumpOneChunk();
        if (pk > batchPeak) batchPeak = pk;
      }
    } else if (audioCtx && workletNode && audioCtx.state === 'running') {
      const played = (audioCtx.currentTime - audioT0) * audioCtx.sampleRate;
      if (queued < played) queued = played;
      while (queued - played < 0.2 * audioCtx.sampleRate && (hooks.audio.isPlaying() || auditionChunksLeft > 0)) {
        const pk = pumpOneChunk();
        if (pk < 0) break;
        if (pk > batchPeak) batchPeak = pk;
      }
    } else if (hooks.audio.isPlaying() || auditionChunksLeft > 0) {
      const pk = pumpOneChunk();
      if (pk > batchPeak) batchPeak = pk;
    }
    if (batchPeak >= 0) audioPeak = batchPeak;

    const nowPlaying = hooks.audio.isPlaying();
    const absRow = nowPlaying ? hooks.audio.playRow() : -1;
    if (!nowPlaying) {
      if (playing) {
        playing = false;
        playMode = null;
        playRow = -1;
        playOrder = -1;
        render();
      }
    } else if (absRow >= 0 && doc) {
      const nextOrder = playMode === 'pat' ? doc.curOrder : Math.min(doc.order.length - 1, Math.floor(absRow / doc.patRows));
      const nextRow = absRow % doc.patRows;
      const orderChanged = follow && playMode === 'song' && nextOrder >= 0 && nextOrder !== doc.curOrder;
      if (orderChanged) {
        doc.curOrder = nextOrder;
        syncDocParts();
      }
      if (nextRow !== playRow || nextOrder !== playOrder || orderChanged) {
        playRow = nextRow;
        playOrder = nextOrder;
        if (orderChanged) render();
        else renderGrid();
      }
    }
    if (!nowPlaying && auditionChunksLeft <= 0 && !playing && pumpTimer) {
      clearInterval(pumpTimer);
      pumpTimer = null;
    }
    return batchPeak >= 0 ? batchPeak : 0;
  }

  function startPump() {
    ensureWorklet();
    if (!pumpTimer) pumpTimer = setInterval(() => pumpAudio(0), 25);
  }

  function auditionNote(ch, midiOrDrum, vol, preset) {
    if (!hooks.audio) return;
    if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
    if (hooks.audio.auditionNote(ch, midiOrDrum, vol, preset)) {
      auditionChunksLeft = 20;
      startPump();
    }
  }

  function defaultFmPatch() {
    return {
      algorithm: 'fm',
      feedback: 3,
      modulator: { mult: 2, detune: 0, wave: 'sine', level: 120, attack: 0, decay: 8, sustain: 120, release: 35 },
      carrier: { mult: 2, detune: 0, wave: 'sine', level: 230, attack: 0, decay: 3, sustain: 200, release: 40 },
    };
  }

  function defaultSidPatch() {
    return {
      wave: { triangle: false, saw: false, pulse: true, noise: false },
      duty: 0x6000,
      pwm_rate: 70000,
      pwm_depth: 5000,
      hard_sync: false,
      ring_mod: false,
      sync_semitones: 0,
      sync_detune: 0,
      filter_mode: 'low_pass',
      cutoff: 6400,
      cutoff_sweep: 0,
      resonance: 80,
      attack: 0,
      decay: 4,
      sustain: 195,
      release: 45,
      arp_len: 1,
      arp_offsets: [0, 4, 7],
      arp_samples: 882,
    };
  }

  function cloneInstToDraft(inst) {
    if (!inst) return null;
    if (inst.kind === 'fm') {
      const f = inst.fm || defaultFmPatch();
      return {
        name: inst.name,
        kind: 'fm',
        create: false,
        fm: {
          algorithm: f.algorithm,
          feedback: f.feedback,
          modulator: { ...f.modulator },
          carrier: { ...f.carrier },
        },
      };
    }
    const s = inst.sid || defaultSidPatch();
    return {
      name: inst.name,
      kind: 'sid',
      create: false,
      sid: {
        ...s,
        wave: { ...s.wave },
        arp_offsets: (s.arp_offsets || [0, 0, 0]).slice(),
      },
    };
  }

  function allPresets() {
    const out = PRESETS.slice();
    for (const inst of instruments) {
      out.push([`@(${inst.name})`, `@(${inst.name}) ${inst.kind.toUpperCase()}`]);
    }
    return out;
  }

  function auditionCustomPatch(draft) {
    if (!hooks.audio || !hooks.audio.auditionPatch || !draft) return false;
    if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
    const midi = Math.max(12, Math.min(108, (octave + 1) * 12));
    const req = JSON.stringify(draft.kind === 'fm'
      ? { kind: 'fm', fm: draft.fm }
      : { kind: 'sid', sid: draft.sid });
    if (hooks.audio.auditionPatch(req, midi, activeVol)) {
      auditionChunksLeft = 24;
      startPump();
      return true;
    }
    return false;
  }

  function cloneParts(parts) {
    return parts.map((arr) => arr.map((c) => (c ? { ...c, arp: c.arp ? c.arp.slice() : null } : undefined)));
  }

  function parseGuardText(raw) {
    let s = String(raw || '').trim();
    if (!s) return { error: 'Enter a fact guard such as Danger(Harbour) or !Calm(Harbour).' };
    let negated = false;
    if (s.startsWith('!')) { negated = true; s = s.slice(1).trim(); }
    else if (/^not\s+/i.test(s)) { negated = true; s = s.slice(3).trim(); }
    const m = /^([A-Z][A-Za-z0-9_]*)\(\s*([^)]+)\s*\)$/.exec(s);
    if (!m) return { error: 'Guard must look like Relation(Arg) or !Relation(Arg, Arg2).' };
    const args = m[2].split(',').map((a) => a.trim()).filter(Boolean);
    if (args.length < 1 || args.length > 2) return { error: 'Guard takes 1 or 2 arguments.' };
    for (const arg of args) {
      if (!/^([A-Z][A-Za-z0-9_]*|[0-9]+)$/.test(arg)) return { error: `Guard argument "${arg}" must start with a capital letter or be a whole number.` };
    }
    return { negated, relation: m[1], args };
  }

  function formatGuard(g) {
    if (!g) return '';
    return `${g.negated ? '!' : ''}${g.relation}(${(g.args || []).join(', ')})`;
  }

  function syncIntDraftsFromDoc(d) {
    for (let i = 0; i < 4; i++) {
      const l = d && d.layers ? d.layers[i] : null;
      intDrafts.layers[i] = l ? formatGuard(l) : '';
      intDrafts.layerFades[i] = String(l ? l.fade : 1);
    }
  }

  function hasInteractiveConfig(d) {
    if (!d) return false;
    return Boolean((d.marks && d.marks.length) || d.leaveAtMark || (d.jumps && d.jumps.length) || (d.fades && d.fades.length) || (d.layers && d.layers.some(Boolean)));
  }

  function cloneDoc(d) {
    if (!d) return null;
    const patterns = d.patterns.map((p) => ({ parts: cloneParts(p.parts) }));
    const order = d.order.slice();
    const curOrder = Math.max(0, Math.min(order.length - 1, d.curOrder));
    return {
      name: d.name,
      scenes: d.scenes.slice(),
      patRows: d.patRows,
      rows: d.patRows,
      tempo: d.tempo,
      loop_row: d.loop_row,
      loopOrder: d.loopOrder,
      curOrder,
      order,
      patterns,
      marks: (d.marks || []).map((m) => ({ row: m.row, name: m.name })),
      leaveAtMark: Boolean(d.leaveAtMark),
      layers: (d.layers || [null, null, null, null]).slice(0, 4).map((l) => (l ? { ...l, args: l.args.slice() } : null)),
      jumps: (d.jumps || []).map((j) => ({ ...j, args: j.args.slice() })),
      fades: (d.fades || []).map((f) => ({ ...f, args: f.args.slice() })),
      editable: d.editable,
      reason: d.reason,
      block: d.block ? { ...d.block } : null,
      parts: patterns[order[curOrder]].parts,
    };
  }

  function syncDocParts() {
    if (!doc) return;
    doc.curOrder = Math.max(0, Math.min(doc.order.length - 1, doc.curOrder));
    doc.rows = doc.patRows;
    doc.parts = doc.patterns[doc.order[doc.curOrder]].parts;
  }

  function pushUndo() {
    if (!doc) return;
    undoStack.push(cloneDoc(doc));
    if (undoStack.length > 64) undoStack.shift();
    redoStack = [];
    dirty = true;
  }

  function sliceKey(parts, patRows) {
    const out = [];
    for (let c = 0; c < 4; c++) {
      for (let r = 0; r < patRows; r++) {
        const cell = parts[c][r];
        if (!cell) continue;
        out.push(`${c}:${r}:${cell.kind}:${cell.midi ?? ''}:${cell.drum ?? ''}:${cell.vol ?? ''}:${cell.voice ?? ''}:${cell.arp ? cell.arp.join(',') : ''}:${cell.tempo ?? ''}`);
      }
    }
    return out.join('|');
  }

  function makeGridDoc(raw) {
    const totalRows = Math.max(16, raw.rows || 16);
    const patRows = (totalRows >= 16 && totalRows % 16 === 0) ? 16 : (totalRows >= 8 && totalRows % 8 === 0 ? 8 : totalRows);
    const numSlices = Math.max(1, Math.ceil(totalRows / patRows));
    const fullParts = [[], [], [], []];
    for (let ch = 0; ch < 4; ch++) {
      for (const cell of (raw.parts && raw.parts[ch]) || []) {
        if (cell.row >= 0 && cell.row < totalRows) {
          fullParts[ch][cell.row] = { ...cell, arp: cell.arp ? cell.arp.slice() : null };
        }
      }
    }
    const patterns = [];
    const order = [];
    const seen = new Map();
    for (let s = 0; s < numSlices; s++) {
      const start = s * patRows;
      const pParts = [[], [], [], []];
      for (let ch = 0; ch < 4; ch++) {
        for (let r = 0; r < patRows; r++) {
          const cell = fullParts[ch][start + r];
          if (cell) pParts[ch][r] = { ...cell, row: r, arp: cell.arp ? cell.arp.slice() : null };
        }
      }
      const key = sliceKey(pParts, patRows);
      let idx = seen.get(key);
      if (idx === undefined) {
        idx = patterns.length;
        seen.set(key, idx);
        patterns.push({ parts: pParts });
      }
      order.push(idx);
    }
    const rawLoop = raw.loop_row ?? null;
    const loopOrder = rawLoop != null ? Math.floor(rawLoop / patRows) : null;
    const d = {
      name: raw.name,
      scenes: (raw.scenes || []).slice(),
      patRows,
      rows: patRows,
      tempo: raw.tempo || 120,
      loop_row: rawLoop != null ? (rawLoop % patRows) : null,
      loopOrder: (loopOrder != null && loopOrder < order.length) ? loopOrder : null,
      curOrder: 0,
      order,
      patterns,
      marks: (raw.marks || []).map((m) => ({ row: m.row, name: m.name })),
      leaveAtMark: Boolean(raw.leave_at_mark),
      layers: (raw.layers || [null, null, null, null]).slice(0, 4).map((l) => (l ? { negated: !!l.negated, relation: l.relation, args: (l.args || []).slice(), fade: l.fade ?? 1 } : null)),
      jumps: (raw.jumps || []).map((j) => ({ from: j.from, to: j.to, score: j.score || null, negated: !!j.negated, relation: j.relation, args: (j.args || []).slice() })),
      fades: (raw.fades || []).map((f) => ({ param: f.param, target: f.target, beats: f.beats ?? 1, negated: !!f.negated, relation: f.relation, args: (f.args || []).slice() })),
      editable: !!raw.editable,
      reason: raw.reason || '',
      block: raw.block ? { ...raw.block } : null,
      parts: patterns[order[0]].parts,
    };
    return d;
  }

  function loadListing(listing) {
    scores = (listing && listing.scores) || [];
    instruments = (listing && listing.instruments) || [];
    if (instDraft && !instDraft.create) {
      const updated = instruments.find((i) => i.name === instDraft.name);
      instDraft = updated ? cloneInstToDraft(updated) : (instruments[0] ? cloneInstToDraft(instruments[0]) : null);
    } else if (!instDraft && instruments.length) {
      instDraft = cloneInstToDraft(instruments[0]);
    }
    if (!allPresets().some(([p]) => p === activePreset)) activePreset = '@0';
    if (!scores.length) {
      selectedName = null;
      doc = null;
      undoStack = [];
      redoStack = [];
      dirty = false;
      syncIntDraftsFromDoc(null);
      return;
    }
    const picked = scores.find((s) => s.name === selectedName) || scores[0];
    selectedName = picked.name;
    doc = makeGridDoc(picked);
    syncIntDraftsFromDoc(doc);
    cursor = { row: Math.min(cursor.row, doc.rows - 1), ch: cursor.ch };
    markAnchor = null;
    blockSel = null;
    undoStack = [];
    redoStack = [];
    dirty = false;
  }

  function fmtMidi(midi) {
    const oct = Math.floor(midi / 12) - 1;
    const semi = ((midi % 12) + 12) % 12;
    return `${NOTE_NAMES[semi]}${oct}`;
  }

  function tokSpan(cls, text) {
    const s = document.createElement('span');
    s.className = cls;
    s.textContent = text;
    return s;
  }

  function fillCell(el, cell, ch) {
    el.textContent = '';
    if (!cell || cell.kind === 'rest') {
      el.appendChild(tokSpan('trk-tok-empty', ch === 3 ? '··· ··' : '··· ·· ···'));
      return;
    }
    if (cell.kind === 'hold') {
      el.appendChild(tokSpan('trk-tok-hold', ch === 3 ? ' │  ··' : ' │  ·· ···'));
      return;
    }
    const hasVol = cell.vol != null;
    const v = hasVol ? String(cell.vol).padStart(2, '0') : '··';
    if (ch === 3) {
      el.appendChild(tokSpan('trk-tok-drum', DRUM_LABELS[cell.drum] || 'KCK'));
      el.appendChild(document.createTextNode(' '));
      el.appendChild(tokSpan(hasVol ? 'trk-tok-vol' : 'trk-tok-empty', v));
      return;
    }
    const p = cell.voice
      ? (cell.voice.length > 10 ? `${cell.voice.slice(0, 9)}~` : cell.voice.padEnd(3, ' '))
      : '···';
    if (cell.voice && cell.voice.length > 10) el.title = cell.voice;
    else el.removeAttribute('title');
    el.appendChild(tokSpan('trk-tok-note', fmtMidi(cell.midi)));
    el.appendChild(document.createTextNode(' '));
    el.appendChild(tokSpan(hasVol ? 'trk-tok-vol' : 'trk-tok-empty', v));
    el.appendChild(document.createTextNode(' '));
    el.appendChild(tokSpan(cell.voice ? 'trk-tok-voice' : 'trk-tok-empty', p));
  }

  function updateLcd() {
    if (!lcdEl || !doc) return;
    const ord = String(doc.curOrder + 1).padStart(2, '0');
    const tot = String(doc.order.length).padStart(2, '0');
    const row = String(playing && playRow >= 0 ? playRow : cursor.row).padStart(2, '0');
    lcdEl.textContent = `O${ord}/${tot} R${row} ${doc.tempo}BPM`;
  }

  function selBounds() {
    if (blockSel) return blockSel;
    return { r0: cursor.row, r1: cursor.row, c0: cursor.ch, c1: cursor.ch };
  }

  function inSelection(r, c) {
    if (!blockSel) return false;
    return r >= blockSel.r0 && r <= blockSel.r1 && c >= blockSel.c0 && c <= blockSel.c1;
  }

  function updateBlockFromAnchor() {
    if (!markAnchor) { blockSel = null; return; }
    blockSel = {
      r0: Math.min(markAnchor.row, cursor.row),
      r1: Math.max(markAnchor.row, cursor.row),
      c0: Math.min(markAnchor.ch, cursor.ch),
      c1: Math.max(markAnchor.ch, cursor.ch),
    };
  }

  function onDocKey(e) {
    if (!win || !win.el.classList.contains('active')) return;
    const ae = document.activeElement;
    if (ae && (ae.tagName === 'INPUT' || ae.tagName === 'TEXTAREA' || ae.tagName === 'SELECT')) return;
    if (document.querySelector('.req')) return;
    if (handleKey(e.key, e)) { e.preventDefault(); e.stopPropagation(); }
  }

  function moveCursor(dr, dc, extend) {
    if (!doc) return;
    const wasDrums = cursor.ch === 3;
    if (extend && !markAnchor) markAnchor = { ...cursor };
    if (!extend && markAnchor) { markAnchor = null; blockSel = null; }
    cursor.row = (cursor.row + dr + doc.rows) % doc.rows;
    cursor.ch = (cursor.ch + dc + 4) % 4;
    if (extend) updateBlockFromAnchor();
    if (wasDrums !== (cursor.ch === 3)) render();
    else renderGrid();
  }

  function enterNote(midi) {
    if (!doc || !doc.editable) return;
    if (cursor.ch === 3) return;
    pushUndo();
    doc.parts[cursor.ch][cursor.row] = {
      row: cursor.row,
      kind: 'note',
      midi,
      vol: activeVol,
      voice: activePreset,
    };
    cursor.row = Math.min(doc.rows - 1, cursor.row + editStep);
    auditionNote(cursor.ch, midi, activeVol, activePreset);
    render();
  }

  function enterDrum(drum) {
    if (!doc || !doc.editable) return;
    if (cursor.ch !== 3) return;
    pushUndo();
    doc.parts[3][cursor.row] = {
      row: cursor.row,
      kind: 'drum',
      drum,
      vol: activeVol,
    };
    cursor.row = Math.min(doc.rows - 1, cursor.row + editStep);
    auditionNote(3, DRUM_CODES[drum] ?? 0, activeVol, '');
    render();
  }

  function enterHold() {
    if (!doc || !doc.editable) return;
    pushUndo();
    doc.parts[cursor.ch][cursor.row] = { row: cursor.row, kind: 'hold' };
    cursor.row = Math.min(doc.rows - 1, cursor.row + editStep);
    render();
  }

  function clearCell() {
    if (!doc || !doc.editable) return;
    pushUndo();
    const b = selBounds();
    for (let c = b.c0; c <= b.c1; c++) {
      for (let r = b.r0; r <= b.r1; r++) {
        delete doc.parts[c][r];
      }
    }
    render();
  }

  function copyBlock() {
    if (!doc || !doc.editable) return;
    const b = selBounds();
    const rows = b.r1 - b.r0 + 1;
    const cols = b.c1 - b.c0 + 1;
    const data = [];
    for (let c = 0; c < cols; c++) {
      const col = [];
      for (let r = 0; r < rows; r++) {
        const cell = doc.parts[b.c0 + c][b.r0 + r];
        col.push(cell ? { ...cell, arp: cell.arp ? cell.arp.slice() : null } : null);
      }
      data.push(col);
    }
    clipboard = { rows, cols, data };
    statusLine = `Copied ${rows}x${cols} block.`;
    render();
  }

  function pasteBlock() {
    if (!doc || !doc.editable || !clipboard) return;
    pushUndo();
    for (let c = 0; c < clipboard.cols; c++) {
      const tc = cursor.ch + c;
      if (tc >= 4) break;
      for (let r = 0; r < clipboard.rows; r++) {
        const tr = cursor.row + r;
        if (tr >= doc.rows) break;
        const src = clipboard.data[c][r];
        if (!src) { delete doc.parts[tc][tr]; continue; }
        if (tc === 3 && src.kind === 'note') continue;
        if (tc < 3 && src.kind === 'drum') continue;
        doc.parts[tc][tr] = { ...src, row: tr, arp: src.arp ? src.arp.slice() : null };
      }
    }
    statusLine = `Pasted ${clipboard.rows}x${clipboard.cols} block at row ${cursor.row}.`;
    render();
  }

  function transposeBlock(delta) {
    if (!doc || !doc.editable) return;
    const b = selBounds();
    let changed = false;
    for (let c = b.c0; c <= Math.min(2, b.c1); c++) {
      for (let r = b.r0; r <= b.r1; r++) {
        const cell = doc.parts[c][r];
        if (cell && cell.kind === 'note') {
          if (!changed) { pushUndo(); changed = true; }
          cell.midi = Math.max(12, Math.min(108, cell.midi + delta));
        }
      }
    }
    if (changed) render();
  }

  function clampDocMarks() {
    if (!doc) return;
    const total = doc.order.length * doc.patRows;
    doc.marks = (doc.marks || []).filter((m) => m.row >= 0 && m.row < total);
  }

  function stepUndo() {
    if (!undoStack.length) return;
    redoStack.push(cloneDoc(doc));
    doc = undoStack.pop();
    cursor.row = Math.min(cursor.row, doc.rows - 1);
    syncIntDraftsFromDoc(doc);
    render();
  }

  function stepRedo() {
    if (!redoStack.length) return;
    undoStack.push(cloneDoc(doc));
    doc = redoStack.pop();
    cursor.row = Math.min(cursor.row, doc.rows - 1);
    syncIntDraftsFromDoc(doc);
    render();
  }

  function setPatRows(nextPatRows) {
    if (!doc || !doc.editable) return;
    pushUndo();
    doc.patRows = nextPatRows;
    doc.rows = nextPatRows;
    if (doc.loop_row != null && doc.loop_row >= nextPatRows) doc.loop_row = null;
    for (const pat of doc.patterns) {
      for (let c = 0; c < 4; c++) {
        for (let r = nextPatRows; r < pat.parts[c].length; r++) delete pat.parts[c][r];
        pat.parts[c].length = Math.min(pat.parts[c].length, nextPatRows);
      }
    }
    clampDocMarks();
    cursor.row = Math.min(cursor.row, doc.rows - 1);
    render();
  }

  function serializeRequest() {
    const totalRows = doc.order.length * doc.patRows;
    const parts = [[], [], [], []];
    for (let oi = 0; oi < doc.order.length; oi++) {
      const pat = doc.patterns[doc.order[oi]];
      const base = oi * doc.patRows;
      for (let c = 0; c < 4; c++) {
        for (let r = 0; r < doc.patRows; r++) {
          const cell = pat.parts[c][r];
          if (!cell) continue;
          parts[c].push({ ...cell, row: base + r });
        }
      }
    }
    const loopRow = doc.loopOrder != null
      ? (doc.loopOrder * doc.patRows + (doc.loop_row ?? 0))
      : null;
    return JSON.stringify({
      name: doc.name,
      scenes: doc.scenes,
      rows: totalRows,
      pat_rows: doc.patRows,
      tempo: doc.tempo,
      loop_row: loopRow != null && loopRow < totalRows ? loopRow : null,
      parts,
      marks: (doc.marks || []).filter((m) => m.row >= 0 && m.row < totalRows),
      layers: (doc.layers || [null, null, null, null]).slice(0, 4),
      jumps: doc.jumps || [],
      fades: doc.fades || [],
      leave_at_mark: Boolean(doc.leaveAtMark),
    });
  }

  function serializePatternRequest() {
    const parts = [[], [], [], []];
    const pat = doc.patterns[doc.order[doc.curOrder]];
    for (let c = 0; c < 4; c++) {
      for (let r = 0; r < doc.patRows; r++) {
        const cell = pat.parts[c][r];
        if (!cell) continue;
        parts[c].push({ ...cell, row: r });
      }
    }
    return JSON.stringify({
      name: doc.name,
      rows: doc.patRows,
      pat_rows: doc.patRows,
      tempo: doc.tempo,
      loop_row: 0,
      parts,
    });
  }

  function stopTransport() {
    if (hooks.audio) hooks.audio.stopScore();
    if (workletNode) { try { workletNode.port.postMessage('clear'); } catch {} queued = 0; audioT0 = audioCtx ? audioCtx.currentTime : 0; }
    playing = false;
    playMode = null;
    playRow = -1;
    playOrder = -1;
    audioPeak = 0;
    if (auditionChunksLeft <= 0 && pumpTimer) { clearInterval(pumpTimer); pumpTimer = null; }
    render();
  }

  function startTransport(mode) {
    if (!doc || !doc.editable || !hooks.audio) return false;
    if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
    if (workletNode) { try { workletNode.port.postMessage('clear'); } catch {} queued = 0; audioT0 = audioCtx ? audioCtx.currentTime : 0; }
    const req = mode === 'pat' ? serializePatternRequest() : serializeRequest();
    if (!hooks.audio.playScore(req, muteMask())) {
      statusLine = 'Could not start score playback.';
      render();
      return false;
    }
    audioPeak = 0;
    playing = true;
    playMode = mode;
    playOrder = doc.curOrder;
    playRow = 0;
    startPump();
    render();
    return true;
  }

  function setPreset(val) {
    if (!allPresets().some(([p]) => p === val)) return false;
    activePreset = val;
    if (doc && doc.editable && cursor.ch < 3) {
      auditionNote(cursor.ch, Math.max(12, Math.min(108, (octave + 1) * 12)), activeVol, activePreset);
    }
    render();
    return true;
  }

  async function newScore(nameArg) {
    const rawName = (nameArg != null ? String(nameArg) : newNameDraft).trim();
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(rawName)) {
      statusLine = 'Score name must start with a letter or _ and use letters, digits, or _.';
      render();
      return false;
    }
    const req = JSON.stringify({
      name: rawName,
      create: true,
      scenes: [],
      rows: 16,
      pat_rows: 16,
      tempo: 120,
      loop_row: null,
      parts: [[], [], [], []],
    });
    const res = hooks.writeScore(req);
    if (res && res.written) {
      creatingScore = false;
      selectedName = rawName;
      dirty = false;
      undoStack = [];
      redoStack = [];
      statusLine = `Created score ${rawName} in ${res.script}.`;
      await relist();
      return true;
    }
    if (res && res.valid === false) hooks.showResult(res);
    statusLine = (res && (res.refused || res.message)) || 'Could not create score.';
    render();
    return false;
  }

  async function applyScore() {
    if (!doc || !doc.editable) return;
    const res = hooks.writeScore(serializeRequest());
    if (res && res.written) {
      dirty = false;
      statusLine = `Saved score ${doc.name} to ${res.script}.`;
      await relist();
    } else {
      if (res && res.valid === false) hooks.showResult(res);
      statusLine = (res && (res.refused || res.message)) || 'Score write refused.';
      render();
    }
  }

  function handleKey(key, opts = {}) {
    if (!doc || !doc.editable) return false;
    const ctrl = !!(opts.ctrlKey || opts.metaKey);
    const shift = !!opts.shiftKey;
    const lower = key.length === 1 ? key.toLowerCase() : key;

    if (ctrl && lower === 'z') { if (shift) stepRedo(); else stepUndo(); return true; }
    if (ctrl && lower === 'y') { stepRedo(); return true; }
    if (ctrl && lower === 'c') { copyBlock(); return true; }
    if (ctrl && lower === 'v') { pasteBlock(); return true; }
    if (ctrl) return false;

    if (key === 'ArrowUp') { moveCursor(-1, 0, shift); return true; }
    if (key === 'ArrowDown') { moveCursor(1, 0, shift); return true; }
    if (key === 'ArrowLeft') { moveCursor(0, -1, shift); return true; }
    if (key === 'ArrowRight') { moveCursor(0, 1, shift); return true; }
    if (key === 'Tab') { moveCursor(0, shift ? -1 : 1, false); return true; }
    if (key === 'Backspace' || key === 'Delete') { clearCell(); return true; }
    if (key === ' ') { if (playing) stopTransport(); else startTransport('song'); return true; }
    if (key === '-' || key === '.') { enterHold(); return true; }

    if (cursor.ch === 3) {
      if (DRUM_KEYS[lower]) { enterDrum(DRUM_KEYS[lower]); return true; }
      return false;
    }
    if (Object.prototype.hasOwnProperty.call(LOWER_KEYS, lower)) {
      const midi = Math.max(12, Math.min(108, (octave + 1) * 12 + LOWER_KEYS[lower]));
      enterNote(midi);
      return true;
    }
    if (Object.prototype.hasOwnProperty.call(UPPER_KEYS, lower)) {
      const midi = Math.max(12, Math.min(108, (octave + 2) * 12 + UPPER_KEYS[lower]));
      enterNote(midi);
      return true;
    }
    return false;
  }

  function toggleBtn(id, text, active, title) {
    const b = desk.button(win, id, text);
    if (active) b.classList.add('is-on');
    if (title) b.title = title;
    return b;
  }

  function sepEl() {
    const s = document.createElement('span');
    s.className = 'trk-sep';
    return s;
  }

  function renderGrid() {
    if (!gridHost || !doc || !doc.editable) return;
    gridHost.textContent = '';
    const table = document.createElement('div');
    table.className = 'trk-grid';
    table.tabIndex = 0;

    const hdr = document.createElement('div');
    hdr.className = 'trk-row trk-hdr';
    const r0 = document.createElement('span');
    r0.className = 'trk-rnum';
    r0.textContent = 'Row';
    hdr.appendChild(r0);
    for (let ch = 0; ch < PARTS.length; ch++) {
      const sp = document.createElement('div');
      sp.className = 'trk-ch trk-ch-hdr';
      sp.dataset.ch = String(ch);
      const lbl = document.createElement('span');
      lbl.textContent = PARTS[ch];
      sp.appendChild(lbl);
      const ctrls = document.createElement('span');
      ctrls.className = 'trk-ch-ctrl';
      const mb = toggleBtn(`mute:${ch}`, muted[ch] ? 'M*' : 'M', false, `Mute ${PARTS[ch]}`);
      if (muted[ch]) mb.classList.add('is-mute-on');
      const sb = toggleBtn(`solo:${ch}`, solo === ch ? 'S*' : 'S', false, `Solo ${PARTS[ch]}`);
      if (solo === ch) sb.classList.add('is-solo-on');
      ctrls.appendChild(mb);
      ctrls.appendChild(sb);
      sp.appendChild(ctrls);
      hdr.appendChild(sp);
    }
    table.appendChild(hdr);

    const sub = document.createElement('div');
    sub.className = 'trk-row trk-subhdr';
    const sr0 = document.createElement('span');
    sr0.className = 'trk-rnum';
    sr0.textContent = ' # ';
    sub.appendChild(sr0);
    for (let ch = 0; ch < PARTS.length; ch++) {
      const s = document.createElement('span');
      s.className = 'trk-ch';
      s.textContent = ch === 3 ? 'Drm Vol' : 'Not Vl Vc';
      sub.appendChild(s);
    }
    table.appendChild(sub);

    let scrollTarget = null;
    for (let r = 0; r < doc.rows; r++) {
      const rowEl = document.createElement('div');
      rowEl.className = 'trk-row';
      if (r % 16 === 0) rowEl.classList.add('trk-bar');
      else if (r % 4 === 0) rowEl.classList.add('trk-beat');
      const isLoopRow = doc.loopOrder === doc.curOrder && (doc.loop_row ?? 0) === r;
      if (isLoopRow) rowEl.classList.add('trk-loop');
      const globalRow = doc.curOrder * doc.patRows + r;
      const rowMarks = (doc.marks || []).filter((m) => m.row === globalRow);
      if (rowMarks.length) rowEl.classList.add('trk-marked');
      const isPlayRow = playing && playOrder === doc.curOrder && playRow === r;
      if (isPlayRow) { rowEl.classList.add('is-playing'); if (follow) scrollTarget = rowEl; }

      const num = document.createElement('span');
      num.className = 'trk-rnum';
      num.textContent = `${isLoopRow ? 'L' : rowMarks.length ? '!' : ' '}${String(r).padStart(2, '0')}`;
      if (rowMarks.length) {
        num.title = rowMarks.map((m) => `!${m.name}`).join(', ');
        const tag = document.createElement('span');
        tag.className = 'trk-rmark';
        tag.textContent = rowMarks[0].name.slice(0, 4);
        num.appendChild(tag);
      }
      rowEl.appendChild(num);

      for (let c = 0; c < 4; c++) {
        const cellEl = document.createElement('span');
        cellEl.className = 'trk-cell';
        if (isChannelMuted(c)) cellEl.classList.add('is-muted');
        if (cursor.row === r && cursor.ch === c) {
          cellEl.classList.add('is-cursor');
          if (!scrollTarget) scrollTarget = rowEl;
        }
        if (inSelection(r, c)) cellEl.classList.add('is-sel');
        cellEl.dataset.row = String(r);
        cellEl.dataset.ch = String(c);
        fillCell(cellEl, doc.parts[c][r], c);
        cellEl.addEventListener('click', () => {
          const wasDrums = cursor.ch === 3;
          cursor = { row: r, ch: c };
          if (markAnchor) updateBlockFromAnchor();
          if (wasDrums !== (c === 3)) render();
          else renderGrid();
          const curTable = gridHost && gridHost.querySelector('.trk-grid');
          if (curTable) curTable.focus();
        });
        rowEl.appendChild(cellEl);
      }
      table.appendChild(rowEl);
    }
    gridHost.appendChild(table);
    updateLcd();
    if (scrollTarget && scrollTarget.scrollIntoView) scrollTarget.scrollIntoView({ block: 'nearest' });
  }

  function renderNewScoreBar() {
    if (!creatingScore) return;
    const row = document.createElement('div');
    row.className = 'row trk-bar-ctrl';
    row.appendChild(desk.label('Name:'));
    const inp = document.createElement('input');
    inp.type = 'text';
    inp.className = 'trk-select';
    inp.value = newNameDraft;
    inp.setAttribute('aria-label', 'New score name');
    inp.addEventListener('input', () => { newNameDraft = inp.value; });
    inp.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') { e.preventDefault(); newScore(inp.value); }
      else if (e.key === 'Escape') { e.preventDefault(); creatingScore = false; render(); }
    });
    row.appendChild(inp);
    row.appendChild(desk.button(win, 'create-confirm', 'Create'));
    row.appendChild(desk.button(win, 'create-cancel', 'Cancel'));
    win.body.appendChild(row);
  }

  async function applyInstrument(deleteInst = false) {
    if (!hooks.writeInstrument || !instDraft) return false;
    const rawName = String(instDraft.name || '').trim();
    if (!/^[A-Za-z0-9_]{1,64}$/.test(rawName)) {
      statusLine = 'Instrument name must be 1 to 64 letters, digits, or _.';
      render();
      return false;
    }
    const payload = {
      name: rawName,
      kind: instDraft.kind,
      create: !!instDraft.create,
      delete: !!deleteInst,
      fm: instDraft.kind === 'fm' ? instDraft.fm : undefined,
      sid: instDraft.kind === 'sid' ? instDraft.sid : undefined,
    };
    const res = hooks.writeInstrument(JSON.stringify(payload));
    if (res && res.written) {
      if (deleteInst) {
        instDraft = null;
        if (activePreset === `@(${rawName})`) activePreset = '@0';
        statusLine = `Removed instrument ${rawName}.`;
      } else {
        instDraft = { ...instDraft, name: rawName, create: false };
        activePreset = `@(${rawName})`;
        statusLine = `Saved instrument ${rawName} to ${res.script}.`;
      }
      await relist();
      return true;
    }
    if (res && res.valid === false) hooks.showResult(res);
    statusLine = (res && (res.refused || res.message)) || 'Instrument write refused.';
    render();
    return false;
  }

  function startNewInstrument(kind) {
    let idx = 1;
    let candidate = kind === 'fm' ? 'CustomFM' : 'CustomSID';
    while (instruments.some((i) => i.name === candidate)) {
      idx += 1;
      candidate = `${kind === 'fm' ? 'CustomFM' : 'CustomSID'}${idx}`;
    }
    instDrawerOpen = true;
    instDraft = kind === 'fm'
      ? { name: candidate, kind: 'fm', create: true, fm: defaultFmPatch() }
      : { name: candidate, kind: 'sid', create: true, sid: defaultSidPatch() };
    render();
  }

  function numField(labelText, ariaLabel, val, min, max, onChange) {
    const wrap = document.createElement('label');
    wrap.className = 'trk-fld';
    wrap.appendChild(document.createTextNode(labelText));
    const inp = document.createElement('input');
    inp.type = 'number';
    inp.className = 'trk-num';
    inp.min = String(min);
    inp.max = String(max);
    inp.value = String(val);
    inp.setAttribute('aria-label', ariaLabel);
    inp.addEventListener('input', () => {
      const n = Number(inp.value);
      if (Number.isFinite(n)) onChange(Math.trunc(n));
    });
    wrap.appendChild(inp);
    return wrap;
  }

  function selField(labelText, ariaLabel, val, options, onChange) {
    const wrap = document.createElement('label');
    wrap.className = 'trk-fld';
    wrap.appendChild(document.createTextNode(labelText));
    const sel = document.createElement('select');
    sel.className = 'trk-select';
    sel.setAttribute('aria-label', ariaLabel);
    for (const optVal of options) {
      const o = document.createElement('option');
      o.value = optVal;
      o.textContent = optVal;
      o.selected = optVal === val;
      sel.appendChild(o);
    }
    sel.addEventListener('change', () => onChange(sel.value));
    wrap.appendChild(sel);
    return wrap;
  }

  function chkField(labelText, ariaLabel, checked, onChange) {
    const wrap = document.createElement('label');
    wrap.className = 'trk-fld';
    wrap.appendChild(document.createTextNode(labelText));
    const inp = document.createElement('input');
    inp.type = 'checkbox';
    inp.checked = !!checked;
    inp.setAttribute('aria-label', ariaLabel);
    inp.addEventListener('change', () => onChange(inp.checked));
    wrap.appendChild(inp);
    return wrap;
  }

  function renderInstDrawer() {
    if (!instDrawerOpen) return;
    const box = document.createElement('div');
    box.className = 'trk-inst-drawer';

    const top = document.createElement('div');
    top.className = 'trk-inst-row';
    top.appendChild(desk.label('Instrument:'));
    const sel = document.createElement('select');
    sel.className = 'trk-select';
    sel.setAttribute('aria-label', 'Declared Instrument');
    if (instDraft && instDraft.create) {
      const nOpt = document.createElement('option');
      nOpt.value = '__new__';
      nOpt.textContent = `+ ${instDraft.name} (${instDraft.kind.toUpperCase()})`;
      nOpt.selected = true;
      sel.appendChild(nOpt);
    } else if (!instruments.length) {
      const eOpt = document.createElement('option');
      eOpt.value = '';
      eOpt.textContent = '(none declared)';
      sel.appendChild(eOpt);
    }
    for (const inst of instruments) {
      const o = document.createElement('option');
      o.value = inst.name;
      o.textContent = `@(${inst.name}) [${inst.kind.toUpperCase()}]`;
      o.selected = Boolean(instDraft && !instDraft.create && instDraft.name === inst.name);
      sel.appendChild(o);
    }
    sel.addEventListener('change', () => {
      const hit = instruments.find((i) => i.name === sel.value);
      if (hit) {
        instDraft = cloneInstToDraft(hit);
        activePreset = `@(${hit.name})`;
        render();
      }
    });
    top.appendChild(sel);
    top.appendChild(desk.button(win, 'inst-new-fm', '+ FM'));
    top.appendChild(desk.button(win, 'inst-new-sid', '+ SID'));

    if (instDraft) {
      const nameWrap = document.createElement('label');
      nameWrap.className = 'trk-fld';
      nameWrap.appendChild(document.createTextNode('Name'));
      const nInp = document.createElement('input');
      nInp.type = 'text';
      nInp.className = 'trk-txt';
      nInp.value = instDraft.name;
      nInp.readOnly = !instDraft.create;
      nInp.setAttribute('aria-label', 'Instrument Name');
      nInp.addEventListener('input', () => { instDraft.name = nInp.value; });
      nameWrap.appendChild(nInp);
      top.appendChild(nameWrap);
      top.appendChild(desk.button(win, 'inst-audition', 'Test'));
      top.appendChild(desk.button(win, 'inst-apply', 'Apply Inst'));
      if (!instDraft.create) top.appendChild(desk.button(win, 'inst-del', 'Delete'));
    }
    top.appendChild(desk.button(win, 'inst-drawer', 'Close'));
    box.appendChild(top);

    if (instDraft && instDraft.kind === 'fm') {
      const fm = instDraft.fm;
      const g0 = document.createElement('div');
      g0.className = 'trk-inst-grid';
      g0.appendChild(selField('Algorithm', 'FM Algorithm', fm.algorithm, ['fm', 'additive'], (v) => { fm.algorithm = v; }));
      g0.appendChild(numField('Feedback', 'FM Feedback', fm.feedback, 0, 7, (v) => { fm.feedback = Math.max(0, Math.min(7, v)); }));
      box.appendChild(g0);

      for (const [role, op] of [['Modulator', fm.modulator], ['Carrier', fm.carrier]]) {
        const g = document.createElement('div');
        g.className = 'trk-inst-grid';
        g.appendChild(desk.label(role));
        g.appendChild(numField('Mult', `${role} Mult`, op.mult, 1, 255, (v) => { op.mult = Math.max(1, Math.min(255, v)); }));
        g.appendChild(numField('Detune', `${role} Detune`, op.detune, -200000, 200000, (v) => { op.detune = v; }));
        g.appendChild(selField('Wave', `${role} Wave`, op.wave, ['sine', 'half_sine', 'abs_sine', 'quarter_sine'], (v) => { op.wave = v; }));
        g.appendChild(numField('Level', `${role} Level`, op.level, 0, 255, (v) => { op.level = Math.max(0, Math.min(255, v)); }));
        g.appendChild(numField('Atk', `${role} Attack`, op.attack, 0, 65535, (v) => { op.attack = Math.max(0, Math.min(65535, v)); }));
        g.appendChild(numField('Dec', `${role} Decay`, op.decay, 0, 65535, (v) => { op.decay = Math.max(0, Math.min(65535, v)); }));
        g.appendChild(numField('Sus', `${role} Sustain`, op.sustain, 0, 256, (v) => { op.sustain = Math.max(0, Math.min(256, v)); }));
        g.appendChild(numField('Rel', `${role} Release`, op.release, 0, 65535, (v) => { op.release = Math.max(0, Math.min(65535, v)); }));
        box.appendChild(g);
      }
    } else if (instDraft && instDraft.kind === 'sid') {
      const s = instDraft.sid;
      const g1 = document.createElement('div');
      g1.className = 'trk-inst-grid';
      g1.appendChild(chkField('Tri', 'SID Wave Triangle', s.wave.triangle, (v) => { s.wave.triangle = v; }));
      g1.appendChild(chkField('Saw', 'SID Wave Saw', s.wave.saw, (v) => { s.wave.saw = v; }));
      g1.appendChild(chkField('Pulse', 'SID Wave Pulse', s.wave.pulse, (v) => { s.wave.pulse = v; }));
      g1.appendChild(chkField('Noise', 'SID Wave Noise', s.wave.noise, (v) => { s.wave.noise = v; }));
      g1.appendChild(numField('Duty', 'SID Duty', s.duty, 2048, 63488, (v) => { s.duty = Math.max(2048, Math.min(63488, v)); }));
      g1.appendChild(numField('PWM Rate', 'SID PWM Rate', s.pwm_rate, 0, 10000000, (v) => { s.pwm_rate = Math.max(0, v); }));
      g1.appendChild(numField('PWM Depth', 'SID PWM Depth', s.pwm_depth, 0, 65535, (v) => { s.pwm_depth = Math.max(0, Math.min(65535, v)); }));
      box.appendChild(g1);

      const g2 = document.createElement('div');
      g2.className = 'trk-inst-grid';
      g2.appendChild(chkField('Hard Sync', 'SID Hard Sync', s.hard_sync, (v) => { s.hard_sync = v; }));
      g2.appendChild(chkField('Ring Mod', 'SID Ring Mod', s.ring_mod, (v) => { s.ring_mod = v; }));
      g2.appendChild(numField('Sync Semi', 'SID Sync Semitones', s.sync_semitones, -24, 24, (v) => { s.sync_semitones = Math.max(-24, Math.min(24, v)); }));
      g2.appendChild(numField('Sync Detune', 'SID Sync Detune', s.sync_detune, -200000, 200000, (v) => { s.sync_detune = v; }));
      g2.appendChild(selField('Filter', 'SID Filter Mode', s.filter_mode, ['off', 'low_pass', 'band_pass', 'high_pass'], (v) => { s.filter_mode = v; }));
      g2.appendChild(numField('Cutoff', 'SID Filter Cutoff', s.cutoff, 128, 16384, (v) => { s.cutoff = Math.max(128, Math.min(16384, v)); }));
      g2.appendChild(numField('Sweep', 'SID Filter Sweep', s.cutoff_sweep, -32768, 32767, (v) => { s.cutoff_sweep = Math.max(-32768, Math.min(32767, v)); }));
      g2.appendChild(numField('Reso', 'SID Filter Resonance', s.resonance, 0, 255, (v) => { s.resonance = Math.max(0, Math.min(255, v)); }));
      box.appendChild(g2);

      const g3 = document.createElement('div');
      g3.className = 'trk-inst-grid';
      g3.appendChild(numField('Atk', 'SID Attack', s.attack, 0, 65535, (v) => { s.attack = Math.max(0, Math.min(65535, v)); }));
      g3.appendChild(numField('Dec', 'SID Decay', s.decay, 0, 65535, (v) => { s.decay = Math.max(0, Math.min(65535, v)); }));
      g3.appendChild(numField('Sus', 'SID Sustain', s.sustain, 0, 256, (v) => { s.sustain = Math.max(0, Math.min(256, v)); }));
      g3.appendChild(numField('Rel', 'SID Release', s.release, 0, 65535, (v) => { s.release = Math.max(0, Math.min(65535, v)); }));
      g3.appendChild(chkField('Arp On', 'SID Arp Enabled', s.arp_len > 1, (v) => { s.arp_len = v ? 3 : 1; }));
      g3.appendChild(numField('Arp O1', 'SID Arp Offset 1', s.arp_offsets[1], -24, 24, (v) => { s.arp_offsets[1] = Math.max(-24, Math.min(24, v)); }));
      g3.appendChild(numField('Arp O2', 'SID Arp Offset 2', s.arp_offsets[2], -24, 24, (v) => { s.arp_offsets[2] = Math.max(-24, Math.min(24, v)); }));
      g3.appendChild(numField('Arp Samp', 'SID Arp Samples', s.arp_samples, 1, 65535, (v) => { s.arp_samples = Math.max(1, Math.min(65535, v)); }));
      box.appendChild(g3);
    }

    win.body.appendChild(box);
  }

  function renderIntDrawer() {
    if (!intDrawerOpen || !doc || !doc.editable) return;
    const box = document.createElement('div');
    box.className = 'trk-inst-drawer';
    const curGlobalRow = doc.curOrder * doc.patRows + cursor.row;

    const mRow = document.createElement('div');
    mRow.className = 'trk-inst-row';
    mRow.appendChild(desk.label(`Mark O${String(doc.curOrder).padStart(2, '0')}:R${String(cursor.row).padStart(2, '0')}:`));
    const mInp = document.createElement('input');
    mInp.type = 'text';
    mInp.className = 'trk-txt';
    mInp.placeholder = 'Top';
    mInp.value = intDrafts.mark;
    mInp.setAttribute('aria-label', 'Mark Name');
    mInp.addEventListener('input', () => { intDrafts.mark = mInp.value; });
    mInp.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') onMessage({ kind: 'gadget', id: 'mark-add' }); });
    mRow.appendChild(mInp);
    mRow.appendChild(desk.button(win, 'mark-add', '+!Mark'));
    mRow.appendChild(toggleBtn('leave-at-mark', 'Leave at mark', Boolean(doc.leaveAtMark), 'Switch score only on a mark (D-304)'));
    mRow.appendChild(desk.button(win, 'int-drawer', 'Close'));
    box.appendChild(mRow);

    if (doc.marks && doc.marks.length) {
      const pills = document.createElement('div');
      pills.className = 'trk-inst-row';
      pills.appendChild(desk.label('Marks:'));
      doc.marks.forEach((mk, mi) => {
        const oi = Math.floor(mk.row / doc.patRows);
        const rr = mk.row % doc.patRows;
        pills.appendChild(desk.button(win, `mark-go:${mi}`, `!${mk.name}@${oi}:${String(rr).padStart(2, '0')}`));
        pills.appendChild(desk.button(win, `mark-del:${mi}`, `x!${mk.name}`));
      });
      box.appendChild(pills);
    }

    const lGrid = document.createElement('div');
    lGrid.className = 'trk-inst-grid';
    for (let pi = 0; pi < 4; pi++) {
      const partName = PARTS[pi].toLowerCase();
      const row = document.createElement('div');
      row.className = 'trk-inst-row';
      row.appendChild(desk.label(`${PARTS[pi]}:`));
      const gInp = document.createElement('input');
      gInp.type = 'text';
      gInp.className = 'trk-txt';
      gInp.placeholder = 'Always on';
      gInp.value = intDrafts.layers[pi] ?? '';
      gInp.setAttribute('aria-label', `Layer Guard ${partName}`);
      gInp.addEventListener('input', () => { intDrafts.layers[pi] = gInp.value; });
      const fInp = document.createElement('input');
      fInp.type = 'number';
      fInp.className = 'trk-num';
      fInp.min = '0';
      fInp.max = '64';
      fInp.value = intDrafts.layerFades[pi] ?? '1';
      fInp.setAttribute('aria-label', `Layer Fade ${partName}`);
      fInp.addEventListener('input', () => { intDrafts.layerFades[pi] = fInp.value; });
      row.appendChild(gInp);
      row.appendChild(desk.label('fade'));
      row.appendChild(fInp);
      row.appendChild(desk.button(win, `layer-set:${pi}`, 'Set'));
      if (doc.layers[pi]) row.appendChild(desk.button(win, `layer-clear:${pi}`, 'Clear'));
      lGrid.appendChild(row);
    }
    box.appendChild(lGrid);

    const jRow = document.createElement('div');
    jRow.className = 'trk-inst-row';
    jRow.appendChild(desk.label('Jump:'));
    const jFrom = document.createElement('input');
    jFrom.type = 'text';
    jFrom.className = 'trk-txt';
    jFrom.placeholder = 'FromMark';
    jFrom.value = intDrafts.jumpFrom || ((doc.marks.find((m) => m.row === curGlobalRow) || doc.marks[0] || {}).name || '');
    jFrom.setAttribute('aria-label', 'Jump From');
    jFrom.addEventListener('input', () => { intDrafts.jumpFrom = jFrom.value; });
    const jSc = document.createElement('select');
    jSc.className = 'trk-select';
    jSc.setAttribute('aria-label', 'Jump Score');
    const sameOpt = document.createElement('option');
    sameOpt.value = '';
    sameOpt.textContent = '(this score)';
    sameOpt.selected = !intDrafts.jumpScore;
    jSc.appendChild(sameOpt);
    for (const sc of scores) {
      if (sc.name === doc.name) continue;
      const o = document.createElement('option');
      o.value = sc.name;
      o.textContent = sc.name;
      o.selected = intDrafts.jumpScore === sc.name;
      jSc.appendChild(o);
    }
    jSc.addEventListener('change', () => { intDrafts.jumpScore = jSc.value; });
    const jTo = document.createElement('input');
    jTo.type = 'text';
    jTo.className = 'trk-txt';
    jTo.placeholder = 'ToMark';
    jTo.value = intDrafts.jumpTo;
    jTo.setAttribute('aria-label', 'Jump To');
    jTo.addEventListener('input', () => { intDrafts.jumpTo = jTo.value; });
    const jG = document.createElement('input');
    jG.type = 'text';
    jG.className = 'trk-txt';
    jG.placeholder = '!Calm(Harbour)';
    jG.value = intDrafts.jumpGuard;
    jG.setAttribute('aria-label', 'Jump Guard');
    jG.addEventListener('input', () => { intDrafts.jumpGuard = jG.value; });
    jRow.append(jFrom, jSc, jTo, jG, desk.button(win, 'jump-add', '+Jump'));
    box.appendChild(jRow);

    if (doc.jumps && doc.jumps.length) {
      const jList = document.createElement('div');
      jList.className = 'trk-inst-row';
      doc.jumps.forEach((jp, ji) => {
        const dest = jp.score ? `${jp.score} ${jp.to}` : jp.to;
        jList.appendChild(desk.button(win, `jump-del:${ji}`, `x jump ${jp.from} -> ${dest} while ${formatGuard(jp)}`));
      });
      box.appendChild(jList);
    }

    const fRow = document.createElement('div');
    fRow.className = 'trk-inst-row';
    fRow.appendChild(desk.label('Fade:'));
    const fPar = document.createElement('select');
    fPar.className = 'trk-select';
    fPar.setAttribute('aria-label', 'Fade Param');
    for (const pName of ['lead', 'bass', 'chords', 'drums', 'tempo', 'transpose']) {
      const o = document.createElement('option');
      o.value = pName;
      o.textContent = pName;
      o.selected = intDrafts.fadeParam === pName;
      fPar.appendChild(o);
    }
    fPar.addEventListener('change', () => { intDrafts.fadeParam = fPar.value; });
    const fTgt = document.createElement('input');
    fTgt.type = 'number';
    fTgt.className = 'trk-num';
    fTgt.value = intDrafts.fadeTarget;
    fTgt.setAttribute('aria-label', 'Fade Target');
    fTgt.addEventListener('input', () => { intDrafts.fadeTarget = fTgt.value; });
    const fBts = document.createElement('input');
    fBts.type = 'number';
    fBts.className = 'trk-num';
    fBts.min = '0';
    fBts.max = '64';
    fBts.value = intDrafts.fadeBeats;
    fBts.setAttribute('aria-label', 'Fade Beats');
    fBts.addEventListener('input', () => { intDrafts.fadeBeats = fBts.value; });
    const fG = document.createElement('input');
    fG.type = 'text';
    fG.className = 'trk-txt';
    fG.placeholder = 'Urgent(Harbour)';
    fG.value = intDrafts.fadeGuard;
    fG.setAttribute('aria-label', 'Fade Guard');
    fG.addEventListener('input', () => { intDrafts.fadeGuard = fG.value; });
    fRow.append(fPar, desk.label('to'), fTgt, desk.label('over'), fBts, fG, desk.button(win, 'fade-add', '+Fade'));
    box.appendChild(fRow);

    if (doc.fades && doc.fades.length) {
      const fList = document.createElement('div');
      fList.className = 'trk-inst-row';
      doc.fades.forEach((fd, fi) => {
        fList.appendChild(desk.button(win, `fade-del:${fi}`, `x fade ${fd.param} to ${fd.target} over ${fd.beats} while ${formatGuard(fd)}`));
      });
      box.appendChild(fList);
    }

    win.body.appendChild(box);
  }

  function sideBox(titleText, extraCls) {
    const box = document.createElement('div');
    box.className = extraCls ? `trk-side-box ${extraCls}` : 'trk-side-box';
    const t = document.createElement('div');
    t.className = 'trk-side-title';
    t.textContent = titleText;
    box.appendChild(t);
    return box;
  }

  function renderPianoDeck(deck) {
    const WHITE_OFFS = [0, 2, 4, 5, 7, 9, 11];
    const WHITE_NAMES = ['C', 'D', 'E', 'F', 'G', 'A', 'B'];
    const WHITE_KEYS_LO = ['Z', 'X', 'C', 'V', 'B', 'N', 'M'];
    const WHITE_KEYS_HI = ['Q', 'W', 'E', 'R', 'T', 'Y', 'U'];
    const BLACK_SPECS = [
      { semi: 1, wi: 0, name: 'C#', keyLo: 'S', keyHi: '2' },
      { semi: 3, wi: 1, name: 'D#', keyLo: 'D', keyHi: '3' },
      { semi: 6, wi: 3, name: 'F#', keyLo: 'G', keyHi: '5' },
      { semi: 8, wi: 4, name: 'G#', keyLo: 'H', keyHi: '6' },
      { semi: 10, wi: 5, name: 'A#', keyLo: 'J', keyHi: '7' },
    ];
    const piano = document.createElement('div');
    piano.className = 'trk-piano';
    for (let oct = 0; oct < 2; oct++) {
      for (let i = 0; i < 7; i++) {
        const semi = oct * 12 + WHITE_OFFS[i];
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'trk-wkey';
        btn.title = `${WHITE_NAMES[i]}${octave + oct}`;
        const nSpan = document.createElement('span');
        nSpan.textContent = `${WHITE_NAMES[i]}${octave + oct}`;
        const kSpan = document.createElement('span');
        kSpan.className = 'trk-kcap';
        kSpan.textContent = oct === 0 ? WHITE_KEYS_LO[i] : WHITE_KEYS_HI[i];
        btn.appendChild(nSpan);
        btn.appendChild(kSpan);
        btn.addEventListener('click', () => onMessage({ kind: 'gadget', id: `note:${semi}` }));
        piano.appendChild(btn);
      }
    }
    for (let oct = 0; oct < 2; oct++) {
      for (const b of BLACK_SPECS) {
        const semi = oct * 12 + b.semi;
        const wi = oct * 7 + b.wi;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'trk-bkey';
        btn.style.left = `calc(${wi + 0.67} * (100% / 14))`;
        btn.title = `${b.name}${octave + oct}`;
        const nSpan = document.createElement('span');
        nSpan.textContent = b.name;
        const kSpan = document.createElement('span');
        kSpan.className = 'trk-kcap';
        kSpan.textContent = oct === 0 ? b.keyLo : b.keyHi;
        btn.appendChild(nSpan);
        btn.appendChild(kSpan);
        btn.addEventListener('click', () => onMessage({ kind: 'gadget', id: `note:${semi}` }));
        piano.appendChild(btn);
      }
    }
    deck.appendChild(piano);
  }

  function render() {
    if (!win) return;
    win.body.textContent = '';
    gridHost = null;
    lcdEl = null;

    if (!scores.length || !doc) {
      const bar = document.createElement('div');
      bar.className = 'row trk-top';
      bar.appendChild(desk.button(win, 'new-score', 'New Score'));
      win.body.appendChild(bar);
      renderNewScoreBar();
      const empty = document.createElement('div');
      empty.className = 'line';
      empty.appendChild(desk.label('No score blocks in this project yet. Click New Score to create one.'));
      win.body.appendChild(empty);
      if (statusLine) {
        const st = document.createElement('div');
        st.className = 'line trk-status';
        st.appendChild(desk.label(statusLine));
        win.body.appendChild(st);
      }
      return;
    }

    const bar = document.createElement('div');
    bar.className = 'row trk-top';
    const sel = document.createElement('select');
    sel.className = 'trk-select';
    sel.setAttribute('aria-label', 'Score');
    for (const sc of scores) {
      const opt = document.createElement('option');
      opt.value = sc.name;
      opt.textContent = sc.editable ? sc.name : `${sc.name} (free-form)`;
      opt.selected = sc.name === doc.name;
      sel.appendChild(opt);
    }
    sel.addEventListener('change', () => {
      selectedName = sel.value;
      const picked = scores.find((s) => s.name === selectedName);
      if (picked) { doc = makeGridDoc(picked); undoStack = []; redoStack = []; dirty = false; syncIntDraftsFromDoc(doc); }
      render();
    });
    bar.appendChild(sel);
    bar.appendChild(desk.button(win, 'new-score', 'New'));
    bar.appendChild(toggleBtn('inst-drawer', 'Inst', instDrawerOpen, 'Open custom FM/SID instrument drawer'));
    if (doc.editable) {
      bar.appendChild(toggleBtn('int-drawer', hasInteractiveConfig(doc) ? 'Int*' : 'Int', intDrawerOpen, 'Open interactive music drawer (marks, jumps, layers, fades)'));
      bar.appendChild(sepEl());
      bar.appendChild(toggleBtn('play-song', playing && playMode === 'song' ? 'Playing' : 'Play', playing && playMode === 'song', 'Play whole song (Space)'));
      bar.appendChild(toggleBtn('play-pat', playing && playMode === 'pat' ? 'Looping' : 'Loop Pat', playing && playMode === 'pat', 'Loop current pattern'));
      bar.appendChild(desk.button(win, 'stop', 'Stop'));
      bar.appendChild(toggleBtn('follow', follow ? 'Follow' : 'Free', follow, 'Follow playhead across patterns'));
      lcdEl = document.createElement('span');
      lcdEl.className = 'trk-lcd';
      bar.appendChild(lcdEl);
      updateLcd();
      bar.appendChild(sepEl());
      bar.appendChild(toggleBtn('apply', dirty ? 'Apply*' : 'Apply', dirty, 'Write changes back to script'));
      bar.appendChild(desk.button(win, 'undo', 'Undo'));
      bar.appendChild(desk.button(win, 'redo', 'Redo'));
    }
    win.body.appendChild(bar);
    renderNewScoreBar();
    renderInstDrawer();
    renderIntDrawer();

    if (!doc.editable) {
      const msg = document.createElement('div');
      msg.className = 'line';
      msg.appendChild(desk.label(`Cannot open ${doc.name} in grid: ${doc.reason}`));
      win.body.appendChild(msg);
      if (doc.block) {
        const row = document.createElement('div');
        row.className = 'row';
        row.appendChild(desk.button(win, 'open-script', 'Open script'));
        win.body.appendChild(row);
      }
      return;
    }

    const main = document.createElement('div');
    main.className = 'trk-main';

    // Left DAW sidebar: vertical Order list, Song/Grid settings, Block edit, and Scenes.
    const side = document.createElement('div');
    side.className = 'trk-side';

    const ordBox = sideBox(`Order (${doc.order.length})`, 'trk-side-order');
    const ordBtns = document.createElement('div');
    ordBtns.className = 'trk-side-row';
    ordBtns.appendChild(desk.button(win, 'ord-add', '+Dup'));
    ordBtns.appendChild(desk.button(win, 'pat-new', '+New'));
    ordBtns.appendChild(desk.button(win, 'ord-del', '-Del'));
    ordBtns.appendChild(toggleBtn('loop-ord', doc.loopOrder != null ? `L:${doc.loopOrder}` : 'Set L', doc.loopOrder === doc.curOrder, 'Set song loop point on active order slot'));
    ordBtns.appendChild(desk.button(win, 'ord-left', '<'));
    ordBtns.appendChild(desk.button(win, 'ord-right', '>'));
    ordBox.appendChild(ordBtns);

    const ordList = document.createElement('div');
    ordList.className = 'trk-ord-list';
    let activeOrdEl = null;
    for (let oi = 0; oi < doc.order.length; oi++) {
      const slot = document.createElement('button');
      slot.type = 'button';
      slot.className = 'trk-ord-item';
      if (oi === doc.curOrder) { slot.classList.add('is-active'); activeOrdEl = slot; }
      const left = document.createElement('span');
      left.textContent = `${String(oi).padStart(2, '0')}  Pat ${String(doc.order[oi]).padStart(2, '0')}`;
      slot.appendChild(left);
      if (doc.loopOrder === oi) {
        const badge = document.createElement('span');
        badge.className = 'trk-ord-badge';
        badge.textContent = 'L';
        slot.appendChild(badge);
      }
      slot.addEventListener('click', () => onMessage({ kind: 'gadget', id: `ord:${oi}` }));
      ordList.appendChild(slot);
    }
    ordBox.appendChild(ordList);
    side.appendChild(ordBox);

    const cfgBox = sideBox('Timing & Grid');
    const bpmRow = document.createElement('div');
    bpmRow.className = 'trk-side-row';
    bpmRow.appendChild(desk.label('BPM'));
    const bpm = document.createElement('input');
    bpm.type = 'number';
    bpm.min = '32';
    bpm.max = '255';
    bpm.value = String(doc.tempo);
    bpm.className = 'trk-bpm';
    bpm.setAttribute('aria-label', 'BPM');
    bpm.addEventListener('change', () => {
      const v = Math.max(32, Math.min(255, Number(bpm.value) || 120));
      pushUndo();
      doc.tempo = v;
      render();
    });
    bpmRow.appendChild(bpm);
    cfgBox.appendChild(bpmRow);

    const patRow = document.createElement('div');
    patRow.className = 'trk-side-row';
    patRow.appendChild(desk.label('Pat'));
    patRow.appendChild(desk.button(win, 'pat-dn', '-'));
    patRow.appendChild(desk.label(String(doc.patRows)));
    patRow.appendChild(desk.button(win, 'pat-up', '+'));
    cfgBox.appendChild(patRow);

    const stpRow = document.createElement('div');
    stpRow.className = 'trk-side-row';
    stpRow.appendChild(desk.label('Step'));
    stpRow.appendChild(desk.button(win, 'step-dn', '-'));
    stpRow.appendChild(desk.label(String(editStep)));
    stpRow.appendChild(desk.button(win, 'step-up', '+'));
    cfgBox.appendChild(stpRow);
    side.appendChild(cfgBox);

    const blkBox = sideBox('Block');
    const blkRow = document.createElement('div');
    blkRow.className = 'trk-side-row';
    blkRow.appendChild(toggleBtn('mark', markAnchor ? 'Unmark' : 'Mark', Boolean(markAnchor), 'Mark block selection'));
    blkRow.appendChild(desk.button(win, 'copy', 'Copy'));
    blkRow.appendChild(desk.button(win, 'paste', 'Paste'));
    blkRow.appendChild(desk.button(win, 'tr-dn', 'Tr-1'));
    blkRow.appendChild(desk.button(win, 'tr-up', 'Tr+1'));
    blkBox.appendChild(blkRow);
    side.appendChild(blkBox);

    const knownScenes = (hooks.listScenes && hooks.listScenes()) || [];
    const sceneList = [...new Set([...knownScenes, ...doc.scenes])];
    if (sceneList.length) {
      const scBox = sideBox('Scenes');
      const scRow = document.createElement('div');
      scRow.className = 'trk-side-row';
      for (const sc of sceneList) {
        const bound = doc.scenes.includes(sc);
        scRow.appendChild(toggleBtn(`scene:${sc}`, `${bound ? '[x]' : '[ ]'} ${sc}`, bound));
      }
      scBox.appendChild(scRow);
      side.appendChild(scBox);
    }
    main.appendChild(side);

    // Right column: Status (if any), full-height pattern grid, and bottom instrument/piano deck.
    const editor = document.createElement('div');
    editor.className = 'trk-editor';

    if (statusLine) {
      const st = document.createElement('div');
      st.className = 'line trk-status';
      st.appendChild(desk.label(statusLine));
      editor.appendChild(st);
    }

    gridHost = document.createElement('div');
    gridHost.className = 'trk-scroll';
    editor.appendChild(gridHost);

    const deck = document.createElement('div');
    deck.className = 'trk-deck';
    const deckBar = document.createElement('div');
    deckBar.className = 'trk-deck-bar';
    const chBadge = document.createElement('span');
    chBadge.className = 'trk-ch-badge';
    chBadge.textContent = PARTS[cursor.ch];
    deckBar.appendChild(chBadge);

    const pSel = document.createElement('select');
    pSel.className = 'trk-select';
    pSel.setAttribute('aria-label', 'Preset');
    for (const [val, label] of allPresets()) {
      const o = document.createElement('option');
      o.value = val;
      o.textContent = label;
      o.selected = val === activePreset;
      pSel.appendChild(o);
    }
    pSel.addEventListener('change', () => { setPreset(pSel.value); });
    deckBar.appendChild(pSel);
    deckBar.appendChild(desk.button(win, 'audition', 'Audition'));

    const vSel = document.createElement('select');
    vSel.className = 'trk-select';
    vSel.setAttribute('aria-label', 'Volume');
    for (let v = 0; v <= 15; v++) {
      const o = document.createElement('option');
      o.value = String(v);
      o.textContent = `v${v}`;
      o.selected = v === activeVol;
      vSel.appendChild(o);
    }
    vSel.addEventListener('change', () => { activeVol = Number(vSel.value); });
    deckBar.appendChild(vSel);
    deckBar.appendChild(sepEl());
    deckBar.appendChild(desk.button(win, 'oct-dn', 'Oct-'));
    deckBar.appendChild(desk.label(`O${octave}`));
    deckBar.appendChild(desk.button(win, 'oct-up', 'Oct+'));
    deckBar.appendChild(sepEl());
    deckBar.appendChild(desk.button(win, 'hold', 'Hold'));
    deckBar.appendChild(desk.button(win, 'clear', 'Del'));
    deck.appendChild(deckBar);

    if (cursor.ch === 3) {
      const drums = document.createElement('div');
      drums.className = 'trk-drums';
      for (const [d, lbl] of [['kick', 'Kick (K)'], ['snare', 'Snare (S)'], ['hat', 'Hat (H)']]) {
        drums.appendChild(desk.button(win, `drum:${d}`, lbl));
      }
      deck.appendChild(drums);
    } else {
      renderPianoDeck(deck);
    }

    editor.appendChild(deck);
    main.appendChild(editor);
    win.body.appendChild(main);

    if (activeOrdEl && activeOrdEl.scrollIntoView) activeOrdEl.scrollIntoView({ block: 'nearest' });
    renderGrid();
  }

  async function onMessage(msg) {
    if (msg.kind === 'close') { document.removeEventListener('keydown', onDocKey); stopTransport(); closeAudioContext(); win.close(); win = null; gridHost = null; return; }
    if (msg.kind === 'resize') { render(); return; }
    if (msg.kind !== 'gadget') return;
    if (msg.id.startsWith('note:')) {
      const semi = Number(msg.id.slice(5));
      if (semi >= 0 && semi < 24) {
        const midi = Math.max(12, Math.min(108, (octave + 1) * 12 + semi));
        enterNote(midi);
      }
      return;
    }
    if (msg.id.startsWith('drum:')) {
      const d = msg.id.slice(5);
      if (DRUM_LABELS[d]) enterDrum(d);
      return;
    }
    if (msg.id.startsWith('mute:')) {
      const ch = Number(msg.id.slice(5));
      if (ch >= 0 && ch < 4) {
        muted[ch] = !muted[ch];
        if (hooks.audio) hooks.audio.setMuteMask(muteMask());
        renderGrid();
      }
      return;
    }
    if (msg.id.startsWith('solo:')) {
      const ch = Number(msg.id.slice(5));
      if (ch >= 0 && ch < 4) {
        solo = solo === ch ? null : ch;
        if (hooks.audio) hooks.audio.setMuteMask(muteMask());
        renderGrid();
      }
      return;
    }
    if (msg.id.startsWith('ord:')) {
      const oi = Number(msg.id.slice(4));
      if (doc && oi >= 0 && oi < doc.order.length) {
        doc.curOrder = oi;
        syncDocParts();
        render();
      }
      return;
    }
    if (msg.id.startsWith('scene:')) {
      if (!doc || !doc.editable) return;
      const sc = msg.id.slice(6);
      pushUndo();
      const idx = doc.scenes.indexOf(sc);
      if (idx >= 0) doc.scenes.splice(idx, 1);
      else doc.scenes.push(sc);
      render();
      return;
    }
    if (msg.id.startsWith('mark-go:')) {
      if (!doc || !doc.editable) return;
      const mi = Number(msg.id.slice(8));
      const mk = doc.marks && doc.marks[mi];
      if (!mk) return;
      doc.curOrder = Math.max(0, Math.min(doc.order.length - 1, Math.floor(mk.row / doc.patRows)));
      syncDocParts();
      cursor.row = mk.row % doc.patRows;
      render();
      return;
    }
    if (msg.id.startsWith('mark-del:')) {
      if (!doc || !doc.editable) return;
      const mi = Number(msg.id.slice(9));
      if (!doc.marks || mi < 0 || mi >= doc.marks.length) return;
      pushUndo();
      doc.marks.splice(mi, 1);
      render();
      return;
    }
    if (msg.id.startsWith('layer-set:')) {
      if (!doc || !doc.editable) return;
      const pi = Number(msg.id.slice(10));
      const rawGuard = (win.body.querySelector(`input[aria-label="Layer Guard ${PARTS[pi].toLowerCase()}"]`) || {}).value ?? intDrafts.layers[pi];
      const rawFade = (win.body.querySelector(`input[aria-label="Layer Fade ${PARTS[pi].toLowerCase()}"]`) || {}).value ?? intDrafts.layerFades[pi];
      intDrafts.layers[pi] = rawGuard;
      intDrafts.layerFades[pi] = String(rawFade);
      const trimmed = String(rawGuard || '').trim();
      if (!trimmed) {
        if (doc.layers[pi]) { pushUndo(); doc.layers[pi] = null; }
        statusLine = `Cleared layer guard on ${PARTS[pi]}.`;
        render();
        return;
      }
      const g = parseGuardText(trimmed);
      if (g.error) { statusLine = g.error; render(); return; }
      const fade = Number(String(rawFade || '1').trim());
      if (!Number.isInteger(fade) || fade < 0 || fade > 64) { statusLine = 'Layer fade must be 0 to 64 beats.'; render(); return; }
      pushUndo();
      doc.layers[pi] = { ...g, fade };
      statusLine = `Set ${PARTS[pi]} layer: while ${formatGuard(g)}${fade !== 1 ? ` fade ${fade}` : ''}.`;
      render();
      return;
    }
    if (msg.id.startsWith('layer-clear:')) {
      if (!doc || !doc.editable) return;
      const pi = Number(msg.id.slice(12));
      if (doc.layers[pi]) { pushUndo(); doc.layers[pi] = null; }
      intDrafts.layers[pi] = '';
      intDrafts.layerFades[pi] = '1';
      render();
      return;
    }
    if (msg.id.startsWith('jump-del:')) {
      if (!doc || !doc.editable) return;
      const ji = Number(msg.id.slice(9));
      if (!doc.jumps || ji < 0 || ji >= doc.jumps.length) return;
      pushUndo();
      doc.jumps.splice(ji, 1);
      render();
      return;
    }
    if (msg.id.startsWith('fade-del:')) {
      if (!doc || !doc.editable) return;
      const fi = Number(msg.id.slice(9));
      if (!doc.fades || fi < 0 || fi >= doc.fades.length) return;
      pushUndo();
      doc.fades.splice(fi, 1);
      render();
      return;
    }
    switch (msg.id) {
      case 'new-score': creatingScore = !creatingScore; render(); break;
      case 'create-confirm': await newScore(); break;
      case 'create-cancel': creatingScore = false; render(); break;
      case 'inst-drawer':
        instDrawerOpen = !instDrawerOpen;
        if (instDrawerOpen) {
          intDrawerOpen = false;
          if (!instDraft && instruments.length) instDraft = cloneInstToDraft(instruments[0]);
        }
        render();
        break;
      case 'int-drawer':
        intDrawerOpen = !intDrawerOpen;
        if (intDrawerOpen) { instDrawerOpen = false; syncIntDraftsFromDoc(doc); }
        render();
        break;
      case 'leave-at-mark':
        if (doc && doc.editable) {
          pushUndo();
          doc.leaveAtMark = !doc.leaveAtMark;
          render();
        }
        break;
      case 'mark-add': {
        if (!doc || !doc.editable) break;
        const name = String((win.body.querySelector('input[aria-label="Mark Name"]') || {}).value ?? intDrafts.mark).trim().replace(/^!/, '');
        if (!/^[A-Z][A-Za-z0-9_]{0,63}$/.test(name)) {
          statusLine = 'A mark name must start with a capital letter (e.g. Top).';
          render();
          break;
        }
        if (doc.marks.some((m) => m.name === name)) {
          statusLine = `Score already defines mark !${name}.`;
          render();
          break;
        }
        const row = doc.curOrder * doc.patRows + cursor.row;
        pushUndo();
        doc.marks.push({ row, name });
        doc.marks.sort((a, b) => a.row - b.row || a.name.localeCompare(b.name));
        intDrafts.mark = '';
        statusLine = `Added mark !${name} at O${String(doc.curOrder).padStart(2, '0')}:R${String(cursor.row).padStart(2, '0')}.`;
        render();
        break;
      }
      case 'jump-add': {
        if (!doc || !doc.editable) break;
        const from = String((win.body.querySelector('input[aria-label="Jump From"]') || {}).value ?? intDrafts.jumpFrom).trim().replace(/^!/, '');
        const scoreName = String((win.body.querySelector('select[aria-label="Jump Score"]') || {}).value ?? intDrafts.jumpScore).trim();
        const to = String((win.body.querySelector('input[aria-label="Jump To"]') || {}).value ?? intDrafts.jumpTo).trim().replace(/^!/, '');
        const gRaw = (win.body.querySelector('input[aria-label="Jump Guard"]') || {}).value ?? intDrafts.jumpGuard;
        if (!/^[A-Z][A-Za-z0-9_]{0,63}$/.test(from) || !/^[A-Z][A-Za-z0-9_]{0,63}$/.test(to)) {
          statusLine = 'Jump From and To mark names must start with a capital letter.';
          render();
          break;
        }
        const g = parseGuardText(gRaw);
        if (g.error) { statusLine = g.error; render(); break; }
        pushUndo();
        doc.jumps.push({ from, to, score: scoreName || null, ...g });
        intDrafts.jumpTo = '';
        intDrafts.jumpGuard = '';
        statusLine = `Added jump ${from} -> ${scoreName ? `${scoreName} ` : ''}${to}.`;
        render();
        break;
      }
      case 'fade-add': {
        if (!doc || !doc.editable) break;
        const param = String((win.body.querySelector('select[aria-label="Fade Param"]') || {}).value ?? intDrafts.fadeParam);
        const target = Number(String((win.body.querySelector('input[aria-label="Fade Target"]') || {}).value ?? intDrafts.fadeTarget).trim());
        const beats = Number(String((win.body.querySelector('input[aria-label="Fade Beats"]') || {}).value ?? intDrafts.fadeBeats).trim());
        const gRaw = (win.body.querySelector('input[aria-label="Fade Guard"]') || {}).value ?? intDrafts.fadeGuard;
        const bounds = param === 'tempo' ? [25, 400] : param === 'transpose' ? [-24, 24] : [0, 100];
        if (!Number.isInteger(target) || target < bounds[0] || target > bounds[1]) {
          statusLine = `fade ${param} target must be ${bounds[0]} to ${bounds[1]}.`;
          render();
          break;
        }
        if (!Number.isInteger(beats) || beats < 0 || beats > 64) {
          statusLine = 'Fade duration must be 0 to 64 beats.';
          render();
          break;
        }
        const g = parseGuardText(gRaw);
        if (g.error) { statusLine = g.error; render(); break; }
        pushUndo();
        doc.fades.push({ param, target, beats, ...g });
        intDrafts.fadeGuard = '';
        statusLine = `Added fade ${param} to ${target} over ${beats}.`;
        render();
        break;
      }
      case 'inst-new-fm': startNewInstrument('fm'); break;
      case 'inst-new-sid': startNewInstrument('sid'); break;
      case 'inst-audition': auditionCustomPatch(instDraft); break;
      case 'inst-apply': await applyInstrument(false); break;
      case 'inst-del': await applyInstrument(true); break;
      case 'play-song': startTransport('song'); break;
      case 'play-pat': startTransport('pat'); break;
      case 'stop': stopTransport(); break;
      case 'follow': follow = !follow; render(); break;
      case 'audition': {
        if (!doc || !doc.editable) break;
        const cell = doc.parts[cursor.ch][cursor.row];
        if (cursor.ch === 3) {
          const d = cell && cell.kind === 'drum' ? (DRUM_CODES[cell.drum] ?? 0) : 0;
          auditionNote(3, d, activeVol, '');
        } else {
          const midi = cell && cell.kind === 'note' ? cell.midi : Math.max(12, Math.min(108, (octave + 1) * 12));
          const preset = (cell && cell.voice) || activePreset;
          auditionNote(cursor.ch, midi, activeVol, preset);
        }
        break;
      }
      case 'apply': await applyScore(); break;
      case 'undo': stepUndo(); break;
      case 'redo': stepRedo(); break;
      case 'open-script': if (doc && doc.block) hooks.openScript(doc.block.script, doc.block.line, 1); break;
      case 'oct-dn': octave = Math.max(0, octave - 1); render(); break;
      case 'oct-up': octave = Math.min(8, octave + 1); render(); break;
      case 'step-dn': editStep = Math.max(0, editStep - 1); render(); break;
      case 'step-up': editStep = Math.min(8, editStep + 1); render(); break;
      case 'pat-dn': {
        const sizes = [8, 16, 32, 64];
        const i = sizes.indexOf(doc.patRows);
        setPatRows(sizes[Math.max(0, (i >= 0 ? i : 1) - 1)]);
        break;
      }
      case 'pat-up': {
        const sizes = [8, 16, 32, 64];
        const i = sizes.indexOf(doc.patRows);
        setPatRows(sizes[Math.min(sizes.length - 1, (i >= 0 ? i : 1) + 1)]);
        break;
      }
      case 'ord-left':
        if (doc && doc.curOrder > 0) { doc.curOrder--; syncDocParts(); render(); }
        break;
      case 'ord-right':
        if (doc && doc.curOrder + 1 < doc.order.length) { doc.curOrder++; syncDocParts(); render(); }
        break;
      case 'ord-add':
        if (doc && doc.editable) {
          pushUndo();
          const insAt = (doc.curOrder + 1) * doc.patRows;
          for (const m of doc.marks) if (m.row >= insAt) m.row += doc.patRows;
          doc.order.splice(doc.curOrder + 1, 0, doc.order[doc.curOrder]);
          doc.curOrder++;
          syncDocParts();
          render();
        }
        break;
      case 'pat-new':
        if (doc && doc.editable) {
          pushUndo();
          const insAt = (doc.curOrder + 1) * doc.patRows;
          for (const m of doc.marks) if (m.row >= insAt) m.row += doc.patRows;
          const patIdx = doc.patterns.length;
          doc.patterns.push({ parts: [[], [], [], []] });
          doc.order.splice(doc.curOrder + 1, 0, patIdx);
          doc.curOrder++;
          syncDocParts();
          render();
        }
        break;
      case 'ord-del':
        if (doc && doc.editable && doc.order.length > 1) {
          pushUndo();
          const remStart = doc.curOrder * doc.patRows;
          const remEnd = remStart + doc.patRows;
          doc.marks = doc.marks
            .filter((m) => m.row < remStart || m.row >= remEnd)
            .map((m) => (m.row >= remEnd ? { ...m, row: m.row - doc.patRows } : m));
          doc.order.splice(doc.curOrder, 1);
          if (doc.loopOrder === doc.curOrder) doc.loopOrder = null;
          else if (doc.loopOrder != null && doc.loopOrder > doc.curOrder) doc.loopOrder--;
          syncDocParts();
          render();
        }
        break;
      case 'loop-ord':
        if (doc && doc.editable) {
          pushUndo();
          if (doc.loopOrder === doc.curOrder) { doc.loopOrder = null; doc.loop_row = null; }
          else { doc.loopOrder = doc.curOrder; doc.loop_row = 0; }
          render();
        }
        break;
      case 'mark':
        if (markAnchor) { markAnchor = null; blockSel = null; }
        else { markAnchor = { ...cursor }; updateBlockFromAnchor(); }
        render();
        break;
      case 'copy': copyBlock(); break;
      case 'paste': pasteBlock(); break;
      case 'tr-dn': transposeBlock(-1); break;
      case 'tr-up': transposeBlock(1); break;
      case 'hold': enterHold(); break;
      case 'clear': clearCell(); break;
    }
  }

  async function open() {
    if (!await hooks.ready('Tracker')) return null;
    if (!scores.length) loadListing(hooks.listScores());
    if (win) { win.toFront(); win.activate(); render(); return win; }
    const a = screen.area.getBoundingClientRect();
    win = desk.window(screen, {
      id: 'tracker',
      title: 'Tracker',
      x: 32,
      y: 28,
      w: Math.min(980, a.width - 24),
      h: Math.min(660, a.height - 24),
      minW: 460,
      minH: 340,
      onMessage,
    });
    document.addEventListener('keydown', onDocKey);
    render();
    return win;
  }

  async function relist() {
    loadListing(hooks.listScores());
    if (win) render();
  }

  function reset() {
    document.removeEventListener('keydown', onDocKey);
    stopTransport();
    closeAudioContext();
    if (win) { win.close(); win = null; }
    gridHost = null;
    lcdEl = null;
    scores = [];
    instruments = [];
    selectedName = null;
    doc = null;
    instDrawerOpen = false;
    intDrawerOpen = false;
    instDraft = null;
    undoStack = [];
    redoStack = [];
    dirty = false;
    statusLine = '';
    muted = [false, false, false, false];
    solo = null;
    creatingScore = false;
    audioPeak = 0;
    auditionChunksLeft = 0;
    follow = true;
  }

  return {
    open,
    reset,
    relist,
    newScore,
    setPreset,
    toggleInstDrawer: (openFlag) => {
      instDrawerOpen = openFlag === undefined ? !instDrawerOpen : !!openFlag;
      if (instDrawerOpen) {
        intDrawerOpen = false;
        if (!instDraft && instruments.length) instDraft = cloneInstToDraft(instruments[0]);
      }
      if (win) render();
      return instDrawerOpen;
    },
    toggleIntDrawer: (openFlag) => {
      intDrawerOpen = openFlag === undefined ? !intDrawerOpen : !!openFlag;
      if (intDrawerOpen) { instDrawerOpen = false; syncIntDraftsFromDoc(doc); }
      if (win) render();
      return intDrawerOpen;
    },
    startNewInstrument,
    auditionCustomPatch: () => auditionCustomPatch(instDraft),
    applyInstrument,
    pumpNow: (chunks = 4) => pumpAudio(chunks),
    selectCell: (r, c) => {
      if (!doc || !doc.editable) return false;
      cursor = { row: Math.max(0, Math.min(doc.rows - 1, r)), ch: Math.max(0, Math.min(3, c)) };
      if (markAnchor) updateBlockFromAnchor();
      render();
      return true;
    },
    pressKey: (key, opts) => handleKey(key, opts),
    gadget: (id) => { if (win) win.port.post({ kind: 'gadget', id }); return Boolean(win); },
    state: () => ({
      open: !!win,
      score: doc ? doc.name : null,
      editable: doc ? doc.editable : false,
      rows: doc ? doc.rows : 0,
      patRows: doc ? doc.patRows : 0,
      order: doc ? doc.order.slice() : [],
      curOrder: doc ? doc.curOrder : 0,
      loopOrder: doc ? doc.loopOrder : null,
      scenes: doc ? doc.scenes.slice() : [],
      muted: muted.slice(),
      solo,
      playing,
      playMode,
      playRow,
      playOrder,
      follow,
      activePreset,
      instDrawerOpen,
      intDrawerOpen,
      marks: doc ? doc.marks.map((m) => ({ ...m })) : [],
      leaveAtMark: doc ? doc.leaveAtMark : false,
      layers: doc ? doc.layers.map((l) => (l ? { ...l, args: l.args.slice() } : null)) : [null, null, null, null],
      jumps: doc ? doc.jumps.map((j) => ({ ...j, args: j.args.slice() })) : [],
      fades: doc ? doc.fades.map((f) => ({ ...f, args: f.args.slice() })) : [],
      instruments: instruments.map((i) => ({ name: i.name, kind: i.kind })),
      instDraft,
      audioPeak,
      tempo: doc ? doc.tempo : 0,
      cursor: { ...cursor },
      dirty,
      undoDepth: undoStack.length,
      scores: scores.map((s) => ({ name: s.name, editable: s.editable })),
    }),
  };
}
