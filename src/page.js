// The BeSpoke page script (P76-04, D-386): loads the game's module and drives it in the page
// that holds this. `bespoke page` puts it there from the engine a game is built with, so edit
// src/page.js in the engine and never the built page.
//
// The page holds its title, its words, and its style. This script finds the parts it knows by
// id, leaves out what a page leaves out, and asks `window.bespokePage` for a game's own touches.
// Both are listed in docs/API.md, "The page script".
(() => {
  const TICK_MS = 1000; // One tick a second (D-028); the picture redraws at the display's rate.
  const SLOTS = 4;
  const TURNS_SHOWN = 400;
  const LINE_BYTES = 256;
  // What a browser calls a key, as the runtime's codes; other keys go as characters.
  const NAMED = { ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Enter: 13, Backspace: 8, Escape: 27, Home: 36 };
  // A row of the frame's text is 16 of its 1280 pixels. Under this many CSS pixels it cannot be
  // read, and the phone panel says the same in the page's own text (P76-05, D-387).
  const READABLE = 9;
  // A device with only a finger has no keyboard for the drawn command bar, whatever its width.
  const TOUCH_ONLY = matchMedia('(hover: none) and (pointer: coarse)');
  const FINGER = 22; // How far from a finger's tap, in CSS pixels, a thing may be and still be meant.
  const EDIT = { Enter: 13, Backspace: 8, Escape: 27, Tab: 9, ArrowUp: 38, ArrowDown: 40 };

  const el = (id) => document.getElementById(id);
  const own = window.bespokePage || {};
  const status = el('game-status');
  const stage = el('stage');
  const ctx = stage && stage.getContext('2d');
  const controls = el('controls');
  const soundButton = el('sound');
  const pictureWrap = el('picture-wrap');
  const pictureToggle = el('picture-toggle');
  const transcript = el('transcript');
  const turns = el('turns');
  const roomName = el('room-name');
  const turnCount = el('turn-count');
  const form = el('command-form');
  const command = el('command');
  const hintButton = el('hint-btn');
  const startButton = el('start');

  // The phone panel's rows, in the order of `Kind` in src/phone_panel.zig, by the part of the
  // panel each goes in. The rows of a part that hold a press are buttons.
  const ROWS = [
    ['title', 'words'], ['note', 'words'], ['entry', 'menu'], ['volume', 'menu'], ['status', 'status'], ['log', 'log'],
    ['speaker', 'words'], ['heading', 'words'], ['line', 'words'], ['next', 'answers'], ['choice', 'answers'],
    ['type', 'type'], ['send', 'type'], ['sentence', 'sentence'], ['verb', 'verbs'], ['item', 'items'],
    ['member', 'members'], ['note-key', 'notes'], ['hint', 'verbs'],
  ];
  const PARTS = ['status', 'log', 'words', 'menu', 'answers', 'type', 'sentence', 'verbs', 'items', 'members', 'notes'];
  const PRESSED = new Set(['entry', 'next', 'choice', 'verb', 'item', 'member', 'note-key', 'hint']);
  // The page's own style wins over what is inside `:where`; the sizes and states hold anywhere.
  const PANEL_STYLE = `
    :where(#phone-panel) { width: 100%; max-width: 720px; margin: 8px auto; padding: 8px; background: #12161d; color: #e2e6ee; border: 1px solid #2c3442; font: 16px/1.4 system-ui, sans-serif; text-align: left; }
    :where(#phone-panel button, #phone-panel input) { font: inherit; padding: 6px 14px; background: #242b36; color: #e2e6ee; border: 1px solid #3a4352; border-radius: 4px; }
    :where(#phone-panel .phone-item) { border-color: #d9a441; }
    #phone-panel, #phone-panel * { box-sizing: border-box; }
    #phone-panel, #phone-panel button, #stage { touch-action: manipulation; }
    #phone-panel > div + div { margin-top: 8px; }
    #phone-panel button, #phone-panel input { min-height: 44px; min-width: 44px; margin: 0; font-size: 16px; }
    #phone-panel button { white-space: pre-line; }
    #phone-panel button:disabled { opacity: 0.5; }
    #phone-panel button[aria-pressed="true"] { background: #facc15; color: #12161d; }
    #phone-panel .phone-picked { outline: 2px solid #4ade80; }
    #phone-panel .phone-title, #phone-panel .phone-speaker, #phone-panel .phone-heading { font-weight: 700; }
    #phone-panel .phone-speaker { color: #f0b26a; }
    #phone-panel .phone-line, #phone-panel .phone-note { white-space: pre-line; }
    #phone-panel .phone-sentence, #phone-panel .phone-status { color: #facc15; }
    /* A set height, so a new line never moves a button out from under a finger. */
    #phone-panel .phone-part-log { height: 5.8em; overflow-y: auto; color: #aeb8c8; }
    #phone-panel .phone-part-log > :last-child { color: #e2e6ee; }
    #phone-panel .phone-part-menu, #phone-panel .phone-part-answers { display: grid; gap: 8px; }
    #phone-panel .phone-part-menu > button, #phone-panel .phone-part-answers > button { width: 100%; text-align: left; }
    #phone-panel .phone-part-verbs, #phone-panel .phone-part-items, #phone-panel .phone-part-members, #phone-panel .phone-part-notes, #phone-panel .phone-volume, #phone-panel form { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
    #phone-panel .phone-volume > span { flex: 1; }
    #phone-panel input { flex: 1; width: 0; }
    #phone-panel[hidden], #phone-panel [hidden] { display: none; }`;

  const decoder = new TextDecoder();
  const encoder = new TextEncoder();

  // Browser storage. A page whose storage is blocked keeps what it can for this visit only.
  const stored = (name) => { try { return localStorage.getItem(name); } catch (e) { return null; } };
  const store = (name, text) => { try { localStorage.setItem(name, text); } catch (e) { /* this visit only */ } };
  const toText = (bytes) => {
    let text = '';
    for (let i = 0; i < bytes.length; i += 0x8000) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(text);
  };
  const fromText = (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));

  // The engine's synthesizer: the module renders stereo samples on this thread and an
  // AudioWorklet plays them, kept a fifth of a second ahead (P34-05). The worklet loads from a
  // data: URL, so the page stays one file; a Blob URL is refused on a file:// page.
  const PLAYER = `class P extends AudioWorkletProcessor {
    constructor() { super(); this.q = []; this.o = 0; this.port.onmessage = (e) => this.q.push(e.data); }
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

  const failed = (error) => {
    console.error(error);
    const line = status || document.body.insertBefore(document.createElement('p'), document.body.firstChild);
    line.textContent = `Could not start the game: ${error.message}`;
  };

  const run = (w) => {
    let running = false;
    const bytesAt = (at, len) => new Uint8Array(w.memory.buffer, at, len);
    const textAt = (at, len) => decoder.decode(bytesAt(at, len));
    const menuOpen = () => w.wasm_pause_state() === 2;
    // The opening card (1) or the ending card (2) that is up (P76-07, D-390); a card is the menu.
    const cardUp = () => w.wasm_card();

    // -------------------------------------------------------------- saves and kept facts

    // The runtime keeps four saved games, and the page copies them to storage, so the menu's
    // Save and Load, and typed SAVE and RESTORE, outlast a reload (P59-07, D-277, D-384). The
    // first slot keeps the name it had when it was the only one.
    const deck = stage ? stage.dataset.deck : undefined;
    const saveKey = 'bespoke-save:' + location.pathname + (deck === undefined ? '' : ':' + deck);
    const slotKey = (slot) => (slot === 1 ? saveKey : `${saveKey}:${slot}`);
    const enableSaves = () => {
      // With storage blocked, saves stay off and SAVE stays the script's word.
      try {
        localStorage.setItem(saveKey + ':probe', '1');
        localStorage.removeItem(saveKey + ':probe');
      } catch (e) { return; }
      w.wasm_saves_enable(SLOTS);
      for (let slot = 1; slot <= SLOTS; slot++) {
        try {
          const text = stored(slotKey(slot));
          if (!text) continue;
          const bytes = fromText(text);
          w.wasm_save_select(slot);
          const at = w.wasm_save_reserve(bytes.length);
          if (at) bytesAt(at, bytes.length).set(bytes);
        } catch (e) { /* a damaged entry is refused when it is loaded */ }
      }
    };
    // Kept facts (P74-09, D-360): a game that keeps relations keeps its profile under
    // bespoke.profile.<key>, handed over once the game has started and before its first tick.
    const profileName = () => {
      const len = w.wasm_profile_key_len();
      return len ? 'bespoke.profile.' + textAt(w.wasm_profile_key_ptr(), len) : '';
    };
    const loadProfile = () => {
      const text = profileName() && stored(profileName());
      if (!text) return;
      try {
        const bytes = fromText(text);
        const at = w.wasm_profile_reserve(bytes.length);
        if (!at) return;
        bytesAt(at, bytes.length).set(bytes);
        w.wasm_profile_load(bytes.length);
      } catch (e) { /* a damaged profile is refused and left as it is */ }
    };
    const keepProfile = () => {
      if (w.wasm_profile_changed()) store(profileName(), toText(bytesAt(w.wasm_profile_ptr(), w.wasm_profile_len())));
    };
    const keepSaves = () => {
      for (let slot = w.wasm_save_changed(); slot; slot = w.wasm_save_changed()) {
        store(slotKey(slot), toText(bytesAt(w.wasm_save_ptr(), w.wasm_save_len())));
      }
    };

    // -------------------------------------------------------------- sound

    // The player's sound (P76-03, D-385): on or off, and the menu's two volumes, kept between
    // visits. Storage is the player's to edit, so a value that is no step is passed over.
    const soundKey = 'bespoke-sound:' + location.pathname;
    const level = (v) => (Number.isInteger(v) && v >= 0 && v <= 10 ? v : 10);
    let sound = {};
    try { sound = JSON.parse(stored(soundKey)) || {}; } catch (e) { /* none kept */ }
    const soundChosen = typeof sound.on === 'boolean';
    sound = { on: sound.on === true, music: level(sound.music), effects: level(sound.effects) };
    let soundKept = JSON.stringify(sound);
    // Sound that was on last time starts at the first click or key: a browser allows none before.
    let wanted = sound.on;
    let audio = null;
    let pump = null;
    const keepSound = () => {
      sound = { on: audio !== null || wanted, music: w.wasm_music_volume(), effects: w.wasm_effects_volume() };
      const text = JSON.stringify(sound);
      if (text === soundKept) return;
      soundKept = text;
      store(soundKey, text);
    };
    // Behind the opening card the sound that will start with the game reads as on already.
    const soundOn = () => audio !== null || (wanted && running && cardUp() === 1);
    const showSound = (word) => {
      if (soundButton) soundButton.textContent = `Sound: ${word || (soundOn() ? 'on' : 'off')}`;
      if (running) w.wasm_set_sound(soundOn() ? 1 : 0);
    };
    const stopSound = () => {
      clearInterval(pump);
      pump = null;
      if (audio) audio.close();
      audio = null;
    };
    const startSound = async () => {
      const mine = new AudioContext({ sampleRate: w.wasm_audio_sample_rate() });
      audio = mine;
      showSound();
      await mine.audioWorklet.addModule('data:text/javascript;charset=utf-8,' + encodeURIComponent(PLAYER));
      // Turned off again while the worklet loaded.
      if (audio !== mine) return;
      const node = new AudioWorkletNode(mine, 'bespoke-engine', { numberOfInputs: 0, outputChannelCount: [2] });
      (own.mix ? own.mix(mine, node) : node).connect(mine.destination);
      const start = mine.currentTime;
      let queued = 0;
      pump = setInterval(() => {
        // After a stall (a background tab slows timers) the gap is dropped, not played late.
        const played = (mine.currentTime - start) * mine.sampleRate;
        if (queued < played) queued = played;
        while (queued - played < 0.2 * mine.sampleRate) {
          const pcm = new Int16Array(w.memory.buffer, w.wasm_audio_render(1024), 2048);
          const l = new Float32Array(1024), r = new Float32Array(1024);
          for (let i = 0; i < 1024; i++) { l[i] = pcm[2 * i] / 32768; r[i] = pcm[2 * i + 1] / 32768; }
          node.port.postMessage({ l, r }, [l.buffer, r.buffer]);
          queued += 1024;
        }
      }, 25);
    };
    // The page's button and the menu's Sound turn the same sound on and off.
    const setSound = (on) => {
      wanted = false;
      if (!on) {
        stopSound();
        showSound();
      } else if (!audio) {
        // Sound is optional: a browser that refuses it says so and the game goes on.
        startSound().catch(() => { stopSound(); showSound('unavailable'); keepSound(); });
      }
      if (running) keepSound();
    };
    const toggleSound = () => setSound(!soundOn());

    // -------------------------------------------------------------- buttons

    let small = false; // The picture is too small to read, or to be typed into, so the phone panel shows.
    const shown = new Map();
    const label = (button, text, key) => {
      const now = `${text}\n${key || ''}`;
      if (shown.get(button) === now) return;
      shown.set(button, now);
      if (own.label) own.label(button, text, key);
      else button.textContent = key ? `${text} [${key}]` : text;
    };
    const makeButton = (press) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.addEventListener('click', press);
      return button;
    };
    // The script's `button` lines (P50-24, D-221): each fires its cue for the player and takes a
    // tick; its key, if it has one, presses it too.
    const scriptButtons = [];
    const buttonKeys = {};
    const pressButton = (i) => { w.wasm_press_button(i); acted(); };
    // The game menu (P76-02, D-384), drawn by the engine over the game, which waits meanwhile.
    const menuButton = makeButton(() => { w.wasm_toggle_pause(); acted(); });
    // The message log's switch, for a game whose log fades (P74-29, D-379).
    const logButton = makeButton(() => { w.wasm_toggle_log(); draw(); });
    const buildButtons = () => {
      if (!controls || scriptButtons.length) return;
      const place = el('script-buttons') || controls;
      for (let i = 0; i < w.wasm_button_count(); i++) {
        const text = textAt(w.wasm_query_ptr(), w.wasm_button_label(i));
        const code = w.wasm_button_key(i);
        // Letters typed on a text-first page are words, so no key is offered there.
        const key = code && playable ? String.fromCharCode(code) : '';
        const button = makeButton(() => pressButton(i));
        if (key) buttonKeys[key] = i;
        scriptButtons.push({ button, text, key });
        place.append(' ', button);
      }
      place.append(' ', logButton);
      if (soundButton) soundButton.after(' ', menuButton);
      else controls.append(' ', menuButton);
    };
    // P and L work the menu and the log, unless the script gives them to buttons of its own. A
    // text-first page's keys go to its command line, except while the menu is open, and its
    // story is in the transcript, so it has no log to hide. L may only bring the log back (D-389),
    // so the button names it while the log is off. A phone has no keys to name.
    let cardWasUp = false;
    const syncButtons = () => {
      // A page may give its buttons a `display`, which outranks `hidden`.
      const show = (button, on) => { button.hidden = !on; button.style.display = on ? '' : 'none'; };
      const menu = w.wasm_pause_state();
      // A card is left by picking from it, so neither button has anything to do.
      const card = cardUp() !== 0;
      if (cardWasUp !== card) { cardWasUp = card; showSound(); }
      show(menuButton, menu !== 0 && !card);
      label(menuButton, menu === 2 ? 'Resume' : 'Menu', small || (form && menu !== 2) || 'P' in buttonKeys ? '' : 'P');
      const log = w.wasm_log_state();
      show(logButton, log !== 0 && form === null && !card);
      label(logButton, `Log: ${log === 2 ? 'off' : 'on'}`, small || log !== 2 || 'L' in buttonKeys ? '' : 'L');
      // A button declared `waits` is disabled while a choice set is open (P74-26, D-373).
      scriptButtons.forEach(({ button, text, key }, i) => {
        label(button, text, small ? '' : key);
        button.disabled = w.wasm_button_waiting(i) === 1;
      });
    };

    // -------------------------------------------------------------- the transcript

    const showLine = (text, kind) => {
      if (own.line) [text, kind] = own.line(text, kind);
      // A transcript with a scroll bar of its own follows the story unless the player has
      // scrolled up; one as tall as its text scrolls the page, clear of a command line stuck to
      // the foot. `scrollIntoView` would also scroll a page that embeds this one.
      const boxed = getComputedStyle(transcript).overflowY !== 'visible';
      const atEnd = transcript.scrollHeight - transcript.scrollTop - transcript.clientHeight < 12;
      const row = document.createElement('p');
      row.className = kind;
      row.textContent = text;
      turns.append(row);
      if (turns.childElementCount > TURNS_SHOWN) turns.firstElementChild.remove();
      if (boxed) {
        if (atEnd || kind === 'command') transcript.scrollTop = transcript.scrollHeight;
      } else {
        const below = row.getBoundingClientRect().bottom - (window.innerHeight - 160);
        if (below > 0) window.scrollBy(0, below);
      }
    };
    const syncText = () => {
      if (turns && w.game_text_len && w.game_text_len()) {
        const text = textAt(w.game_text_ptr(), w.game_text_len());
        w.game_text_clear();
        for (const line of text.trimEnd().split('\n')) if (line) showLine(line, 'story');
      }
      const set = (node, text) => { if (node && node.textContent !== text) node.textContent = text; };
      if (turnCount) set(turnCount, String(w.game_turn_count ? w.game_turn_count() : w.wasm_get_tick()));
      if (roomName && w.game_scene_len && w.game_scene_len()) set(roomName, textAt(w.game_scene_ptr(), w.game_scene_len()));
    };

    // -------------------------------------------------------------- the phone panel

    const sendLine = (line) => {
      const bytes = encoder.encode(line);
      if (bytes.length > LINE_BYTES) return false;
      bytesAt(w.wasm_query_ptr(), bytes.length).set(bytes);
      w.wasm_submit_command(bytes.length);
      acted();
      return true;
    };
    // A phone's keyboard curls an apostrophe, which in a script's words is a plain one. The
    // parser skips the other marks a phone changes.
    const plain = (text) => text.trim().replace(/[\u2018\u2019]/g, "'");

    let panel = null;
    let typeField = null;
    const parts = new Map();
    const makePanel = () => {
      panel = el('phone-panel') || document.createElement('div');
      panel.id = 'phone-panel';
      panel.hidden = true;
      if (!panel.isConnected) stage.after(panel);
      const style = document.createElement('style');
      style.textContent = PANEL_STYLE;
      document.head.append(style);
      for (const name of PARTS) {
        const node = document.createElement('div');
        node.className = `phone-part-${name}`;
        node.hidden = true;
        // A picture says nothing to a screen reader; the story here is read out as it comes.
        if (name === 'log' || name === 'words') node.setAttribute('aria-live', 'polite');
        parts.set(name, { node, now: '' });
        panel.append(node);
      }
      const typing = document.createElement('form');
      typeField = document.createElement('input');
      typeField.type = 'text';
      typeField.maxLength = 120;
      typeField.autocomplete = 'off';
      typeField.autocapitalize = 'off';
      typeField.spellcheck = false;
      typeField.enterKeyHint = 'send';
      const send = document.createElement('button');
      typing.append(typeField, send);
      typing.addEventListener('submit', (e) => {
        e.preventDefault();
        const line = plain(typeField.value);
        if (!running || !line || !sendLine(line)) return;
        typeField.value = '';
      });
      parts.get('type').node.append(typing);
      parts.get('type').send = send;
    };
    const pressRow = (row, value) => {
      w.wasm_panel_press(row.kind, row.arg, value);
      acted();
    };
    const rowButton = (row, text, value) => {
      const button = makeButton((e) => {
        pressRow(row, value);
        // A mouse or a finger leaves the keyboard with the game.
        if (e.detail) button.blur();
      });
      button.textContent = text;
      button.disabled = (row.flags & 2) !== 0;
      return button;
    };
    const rowNode = (row) => {
      let node;
      if (PRESSED.has(row.name)) {
        node = rowButton(row, row.text, 0);
        if (['verb', 'item', 'member'].includes(row.name)) node.setAttribute('aria-pressed', String((row.flags & 1) !== 0));
      } else {
        node = document.createElement('div');
        if (row.name === 'volume') {
          const less = rowButton(row, '\u2212', Math.max(0, row.value - 1));
          const more = rowButton(row, '+', row.value + 1);
          less.setAttribute('aria-label', `${row.text} \u2212`);
          more.setAttribute('aria-label', `${row.text} +`);
          const name = document.createElement('span');
          name.textContent = `${row.text}: ${row.value}`;
          node.append(name, less, more);
        } else node.textContent = row.text;
      }
      node.classList.add(`phone-${row.name}`);
      // The menu's own row, which the arrow keys move.
      if (row.name === 'entry' || row.name === 'volume') node.classList.toggle('phone-picked', (row.flags & 1) !== 0);
      return node;
    };
    const readRows = () => {
      const bytes = bytesAt(w.wasm_panel_ptr(), w.wasm_panel_rows());
      const rows = [];
      for (let at = 0; at + 6 <= bytes.length;) {
        const [kind, flags, arg, value, low, high] = bytes.subarray(at, at + 6);
        const len = low + high * 256;
        const known = ROWS[kind];
        if (known) rows.push({ kind, flags, arg, value, name: known[0], part: known[1], text: decoder.decode(bytes.subarray(at + 6, at + 6 + len)) });
        at += 6 + len;
      }
      return rows;
    };
    // How to play: the page's own words, unless the game is first person and never walks (D-375),
    // or the player has a phone and no mouse.
    const help = el('help');
    const helpWords = help ? help.textContent : '';
    const syncHelp = () => {
      if (!help) return;
      const unseen = w.wasm_player_unseen() === 1 && help.dataset.firstPerson;
      const text = (small && help.dataset.phone) || unseen || helpWords;
      if (help.textContent !== text) help.textContent = text;
    };
    // Each part is made again only when its own rows change, so a line that comes in as a finger
    // goes down on a choice does not take the choice away.
    const syncPanel = () => {
      if (!stage) return;
      const width = stage.getBoundingClientRect().width;
      small = width > 0 && (TOUCH_ONLY.matches || width * 16 / stage.width < READABLE);
      document.documentElement.classList.toggle('bespoke-phone', small);
      syncHelp();
      const shows = small && (playable || menuOpen());
      if (shows && !panel) makePanel();
      if (!panel) return;
      if (panel.hidden === shows) panel.hidden = !shows;
      if (!shows) return;
      const rows = readRows();
      for (const [name, part] of parts) {
        const mine = rows.filter((row) => row.part === name);
        const now = JSON.stringify(mine);
        if (now === part.now) continue;
        part.now = now;
        part.node.hidden = mine.length === 0;
        if (name === 'type') {
          if (mine.length < 2) continue;
          typeField.placeholder = mine[0].text;
          typeField.setAttribute('aria-label', mine[0].text);
          part.send.textContent = mine[1].text;
        } else {
          part.node.replaceChildren(...mine.map(rowNode));
          if (name === 'log') part.node.scrollTop = part.node.scrollHeight;
        }
      }
    };

    // -------------------------------------------------------------- the picture

    let pictureShown = !pictureWrap || (!('folded' in pictureWrap.dataset) && (!w.game_has_picture || w.game_has_picture() === 1));
    if (pictureToggle) pictureToggle.hidden = Boolean(w.game_has_picture && w.game_has_picture() !== 1);
    let menuWasOpen = false;
    let readAt = 0;
    // The menu is drawn on the picture, so a page that hides or has no picture shows one while
    // the menu is open, and after gives the reader their place and the command line back.
    const syncPicture = () => {
      const open = menuOpen();
      if (open && !menuWasOpen) readAt = window.scrollY;
      if (pictureWrap) pictureWrap.hidden = !(pictureShown || open);
      if (pictureToggle) {
        pictureToggle.setAttribute('aria-expanded', String(pictureShown));
        label(pictureToggle, pictureShown ? pictureToggle.dataset.hide || 'Hide picture' : pictureToggle.dataset.show || 'Show picture');
      }
      // On a phone the menu's rows are under the picture, which may be off the screen.
      if (!form && small && open && !menuWasOpen && cardUp() !== 1) stage.scrollIntoView({ block: 'nearest' });
      if (form && open !== menuWasOpen) {
        if (open) {
          command.blur();
          if (stage) stage.scrollIntoView({ block: 'nearest' });
        } else {
          window.scrollTo(0, readAt);
          command.focus({ preventScroll: true });
        }
      }
      menuWasOpen = open;
      return Boolean(ctx) && (pictureShown || open);
    };

    // People and the camera glide between ticks (D-312): the page says how far through the tick
    // it is, counted from the draw that first showed it, over the time left before the timer's
    // next tick, so a tick a click took finishes its glide too.
    const startMs = performance.now();
    let seenTick = -1;
    let tickAt = startMs;
    let tickSpan = TICK_MS;
    let stepAt = startMs;
    const draw = () => {
      if (!running) return;
      syncButtons();
      syncText();
      if (own.drawn) own.drawn(page);
      const pictured = syncPicture();
      syncPanel();
      if (!pictured) return;
      const now = performance.now();
      const tick = w.wasm_get_tick();
      if (tick !== seenTick) { seenTick = tick; tickAt = now; tickSpan = Math.max(1, stepAt + TICK_MS - now); }
      w.wasm_set_tick_progress(Math.min(1000, Math.max(0, Math.floor((now - tickAt) * 1000 / tickSpan))));
      w.wasm_set_animation_clock(Math.floor((now - startMs) * 60 / 1000) >>> 0);
      w.wasm_render_frame();
      const px = new Uint8ClampedArray(w.memory.buffer, w.wasm_framebuffer_ptr(), w.wasm_framebuffer_len());
      ctx.putImageData(new ImageData(new Uint8ClampedArray(px), stage.width, stage.height), 0, 0);
    };
    // After a click or a key: what the game saved goes to storage, and a sound the menu asked
    // for starts now, since a browser starts sound only from the player's own click or key.
    const acted = () => {
      keepSaves();
      keepProfile();
      if (w.wasm_sound_asked()) toggleSound();
      keepSound();
      draw();
    };
    const press = (code) => { w.wasm_on_key_down(code); acted(); };

    // A new game rolls from the clock; the seed stays with the run through rewinds (D-184).
    // The page's title names a game whose script gives none. A text-first page tells its opening
    // and its ending in the transcript, and a page with a Start button of its own has its opening.
    let begun = false;
    const useCards = () => {
      if (form) return;
      const title = encoder.encode(document.title).subarray(0, LINE_BYTES);
      bytesAt(w.wasm_query_ptr(), title.length).set(title);
      // Picking Start is the click a browser needs before sound may play, so a player who has
      // never chosen gets the game's sound; the card has the switch.
      if (w.wasm_use_cards(title.length, begun || startButton ? 0 : 1) && !soundChosen) wanted = true;
      begun = true;
    };
    const newGame = () => {
      w.wasm_init(Number(deck || 0), Date.now() >>> 0, (Math.random() * 0x100000000) >>> 0);
      running = true;
      enableSaves();
      w.wasm_set_volumes(sound.music, sound.effects);
      loadProfile();
      useCards();
      showSound();
      buildButtons();
      if (own.began) own.began(page);
      draw();
    };

    // What a page's own script may use.
    const page = {
      w, draw, press, newGame, toggleSound,
      get running() { return running; },
      get soundOn() { return audio !== null; },
      get playing() { return pump !== null; },
    };

    // -------------------------------------------------------------- the player's hands

    // On a stage page the picture is the game. A text-first page's picture is one to look at,
    // unless the page makes it focusable; then its keys play while it holds the keyboard.
    const playable = !form || (stage !== null && stage.tabIndex >= 0);
    if (stage) {
      const at = (e) => {
        const r = stage.getBoundingClientRect();
        return [Math.round((e.clientX - r.left) * stage.width / r.width), Math.round((e.clientY - r.top) * stage.height / r.height)];
      };
      const hears = () => running && (playable || menuOpen());
      // A tap comes as a mouse press too, just after the pointer event that says it is a finger.
      let finger = false;
      stage.addEventListener('pointerdown', (e) => { finger = e.pointerType === 'touch'; });
      stage.addEventListener('mousedown', (e) => {
        if (!hears() || e.button !== 0) return;
        if (finger) w.wasm_on_tap(...at(e), Math.round(FINGER * stage.width / stage.getBoundingClientRect().width));
        else w.wasm_on_pointer_down(...at(e));
        // The drawn command bar brings up no keyboard, so a tap on it goes to the panel's field.
        if (small && typeField && w.wasm_command_bar_focused()) {
          e.preventDefault();
          w.wasm_on_key_down(EDIT.Escape);
          typeField.focus();
        }
        acted();
      });
      stage.addEventListener('mousemove', (e) => { if (hears()) w.wasm_on_pointer_move(...at(e)); });
      stage.addEventListener('contextmenu', (e) => {
        if (!hears()) return;
        e.preventDefault();
        w.wasm_on_right_click(...at(e));
        draw();
      });
    }
    window.addEventListener('keydown', (e) => {
      // Ctrl and Cmd belong to the browser, but AltGr, which types characters, also reads as Ctrl.
      if (!running || ((e.ctrlKey || e.metaKey) && !e.getModifierState('AltGraph'))) return;
      if (e.target instanceof Element && e.target.matches('input, textarea, select')) return;
      // A button of the panel that holds the keyboard is what Enter and Space press.
      if (panel && e.target instanceof Element && panel.contains(e.target) && (e.key === 'Enter' || e.key === ' ')) return;
      const code = NAMED[e.key] || (e.key.length === 1 ? e.key.charCodeAt(0) : 0);
      // The open menu takes every key, over the game's and the page's own.
      if (menuOpen()) {
        if (!code) return;
        e.preventDefault();
        press(code);
        return;
      }
      if (form && (!playable || e.target !== stage || e.key === 'Tab')) return;
      // F8 shows or hides the engine's developer HUD (D-333).
      if (e.key === 'F8') {
        e.preventDefault();
        w.wasm_toggle_dev_hud();
        draw();
        return;
      }
      // A typed-command bar, if the game has one, takes every key while it has the keyboard:
      // editing keys by code, the rest as characters.
      if (w.wasm_command_bar_focused()) {
        e.preventDefault();
        if (EDIT[e.key]) w.wasm_on_key_down(EDIT[e.key]);
        else if (e.key.length === 1) w.wasm_on_char(e.key.charCodeAt(0));
        acted();
        return;
      }
      if (e.key.length === 1 && e.key.toUpperCase() in buttonKeys) {
        e.preventDefault();
        pressButton(buttonKeys[e.key.toUpperCase()]);
        return;
      }
      if (own.key && own.key(e, page)) return;
      if (!code) return;
      e.preventDefault();
      press(code);
    });

    if (form) {
      const typed = [];
      let recall = 0;
      command.addEventListener('keydown', (e) => {
        const step = e.key === 'ArrowUp' ? -1 : e.key === 'ArrowDown' ? 1 : 0;
        const next = recall + step;
        if (!step || next < 0 || next > typed.length) return;
        e.preventDefault();
        recall = next;
        command.value = typed[recall] || '';
      });
      form.addEventListener('submit', (e) => {
        e.preventDefault();
        const line = plain(command.value);
        if (!running || !line) return;
        command.value = '';
        // Typing goes back to the game: a command behind the open menu would go unheard.
        if (menuOpen()) { w.wasm_toggle_pause(); draw(); }
        typed.push(line);
        if (typed.length > 100) typed.shift();
        recall = typed.length;
        showLine('> ' + line, 'command');
        if (!sendLine(line)) {
          showLine('That command is too long.', 'story');
          return;
        }
        // A game that starts over by loading its page again asks for it here.
        if (w.game_restart_requested && w.game_restart_requested()) { location.reload(); return; }
        command.focus();
      });
    }
    if (hintButton) {
      let tier = 1;
      hintButton.addEventListener('click', () => {
        if (!running) return;
        const len = w.wasm_hint(tier);
        showLine(len ? 'Hint: ' + textAt(w.wasm_query_ptr(), len) : 'No further hints right now.', 'hint');
        if (len) tier = tier < 3 ? tier + 1 : 1;
      });
    }
    if (pictureToggle) pictureToggle.addEventListener('click', () => { pictureShown = !pictureShown; draw(); });
    if (soundButton) soundButton.addEventListener('click', toggleSound);
    showSound();
    // On the window, so it runs after the game's and the button's own handlers, which may have
    // turned the sound on or off already.
    const startWanted = () => {
      if (!running || (wanted && navigator.userActivation && !navigator.userActivation.isActive)) return;
      window.removeEventListener('click', startWanted);
      window.removeEventListener('keydown', startWanted);
      if (wanted) setSound(true);
    };
    window.addEventListener('click', startWanted);
    window.addEventListener('keydown', startWanted);

    // -------------------------------------------------------------- the start

    const start = () => {
      newGame();
      setInterval(() => { stepAt = performance.now(); w.wasm_step_tick(); keepProfile(); draw(); }, TICK_MS);
      const frame = () => { draw(); requestAnimationFrame(frame); };
      requestAnimationFrame(frame);
    };
    // A page that embeds this one keeps its reader's keyboard.
    const alone = window.self === window.top;
    if (startButton) {
      // The game waits for the player to begin it.
      startButton.addEventListener('click', () => {
        startButton.hidden = true;
        try { start(); } catch (error) { failed(error); return; }
        if (command) command.focus();
      }, { once: true });
      startButton.disabled = false;
      if (alone) startButton.focus();
    } else {
      start();
      if (command && alone) command.focus();
    }
    if (status) status.textContent = '';
    if (own.ready) own.ready(page);
  };

  // A page opened from a file cannot fetch a module: serve the folder over HTTP, or pack the
  // page into one file, which replaces the call below with the module itself.
  WebAssembly.instantiateStreaming(fetch('{{module}}'), {}).then(({ instance }) => run(instance.exports)).catch(failed);
})();
