// Browser wrapper for the standalone proof pages (D-086, D-094, D-122): one page per proof in
// site/, tavern.html through tide-beacon.html. tools/build_site.py embeds this file and
// bespoke-proofs.wasm into each. A page plays one deck, named by its canvas's data-deck
// attribute; the deck itself (proofs/wasm_deck.zig) runs the proof's own script, so this
// wrapper holds no game content.
(() => {
  const canvas = document.querySelector('#game-canvas');
  if (!canvas) return;
  const ctx = canvas.getContext('2d');
  if (!ctx) return;
  const statusEl = document.querySelector('#game-status');
  const btnNext = document.querySelector('#btn-next');
  const btnRestart = document.querySelector('#btn-restart');
  const btnSound = document.querySelector('#btn-sound');
  // The game menu (P76-02, D-384), beside the sound button; the engine draws it over the game.
  const btnMenu = document.createElement('button');
  btnMenu.type = 'button';
  btnMenu.id = 'btn-menu';
  btnMenu.hidden = true;
  btnSound.before(btnMenu);
  const verbButtons = [...document.querySelectorAll('[data-verb]')];
  // A page's own buttons for its deck's one-off actions (D-095), such as Spit: data-action is
  // the deck's number for it, data-key an optional key that presses it.
  const actionButtons = [...document.querySelectorAll('[data-action]')];
  // The script's own `button` lines (P50-24, D-221), built from the module once it loads and
  // placed before the Next step button: each fires its cue for the player and takes a tick.
  let scriptButtons = [];

  // The deck's index in the proof module's deck table (proofs/wasm_deck.zig), and the verb
  // selected at start (WALK 0 to USE 4).
  const DECK = Number(canvas.dataset.deck);
  const START_VERB = Number(canvas.dataset.startVerb || 0);
  const TICK_INTERVAL_MS = 1000;
  const WASM_BASE64 = '__BESPOKE_PROOFS_WASM_BASE64__';

  let exp = null;
  let lastTickTime = 0;
  // People and the camera glide between ticks (D-312): a new tick, from the timer or from an
  // action, glides over the time left before the timer's next one. Keyed to the tick number,
  // so a paused game or an idle turn clock never replays the last glide.
  let seenTick = -1;
  let glideAt = 0;
  let glideSpan = TICK_INTERVAL_MS;
  let engineAudio = null;
  let soundOn = false;

  // P37-02: the CI browser check reads the same state a player can observe, without reaching
  // into the WebAssembly instance. Keep this small and read-only so it does not become a host API.
  window.bespokePageState = () => ({
    ready: exp !== null,
    tick: exp && exp.wasm_get_tick ? exp.wasm_get_tick() : null,
    facts: exp && exp.wasm_get_fact_count ? exp.wasm_get_fact_count() : null,
    soundOn,
    audioPlaying: Boolean(engineAudio && engineAudio.playing),
  });

  function decodeBase64(value) {
    const binary = atob(value);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }

  function syncMenuButton() {
    const state = exp.wasm_pause_state();
    btnMenu.hidden = state === 0;
    const text = state === 2 ? 'Resume' : 'Menu';
    // A script button that holds P keeps it, so the label does not offer the key.
    const taken = scriptButtons.some((b) => b.dataset.key === 'p');
    const shows = text + (taken ? '' : ' P');
    if (btnMenu.dataset.shows === shows) return;
    btnMenu.dataset.shows = shows;
    btnMenu.textContent = taken ? text : `${text} `;
    if (!taken) {
      const kbd = document.createElement('kbd');
      kbd.textContent = 'P';
      btnMenu.append(kbd);
    }
  }

  // The verb bar in the canvas and the buttons under it select the same verb. The canvas
  // keeps the truth (taking an item in hand selects USE), so the buttons follow it each frame.
  function syncVerbButtons() {
    const active = exp.wasm_active_verb ? exp.wasm_active_verb() : -1;
    verbButtons.forEach((b, i) => b.classList.toggle('active', i === active));
  }

  function draw() {
    if (!exp) return;
    exp.wasm_render_frame();
    const pixels = new Uint8ClampedArray(exp.memory.buffer, exp.wasm_framebuffer_ptr(), exp.wasm_framebuffer_len());
    ctx.putImageData(new ImageData(pixels, 1280, 720), 0, 0);
    syncVerbButtons();
    syncMenuButton();
    syncScriptButtons();
  }

  // A button declared `waits` is disabled while a choice set is open (P74-26, D-373).
  function syncScriptButtons() {
    if (!exp.wasm_button_waiting) return;
    scriptButtons.forEach((b, i) => { b.disabled = exp.wasm_button_waiting(i) === 1; });
  }

  function selectVerb(index) {
    if (!exp) return;
    exp.wasm_set_verb(index);
    draw();
  }

  // Browser saves (P59-07, D-277, D-384): the runtime keeps four saved games, and the page keeps
  // them in localStorage so the menu's Save and Load, and typed SAVE and RESTORE, outlast a
  // reload. A page whose storage is blocked leaves saves off, and SAVE stays the script's word.
  // The first slot keeps the name it had when it was the only one.
  const saveKey = 'bespoke-save:' + location.pathname + ':' + DECK;
  const SLOTS = 4;
  const slotKey = (slot) => (slot === 1 ? saveKey : `${saveKey}:${slot}`);
  const enableSaves = () => {
    if (typeof exp.wasm_saves_enable !== 'function') return;
    try {
      localStorage.setItem(saveKey + ':probe', '1');
      localStorage.removeItem(saveKey + ':probe');
    } catch (e) { return; }
    exp.wasm_saves_enable(SLOTS);
    for (let slot = 1; slot <= SLOTS; slot++) {
      try {
        const stored = localStorage.getItem(slotKey(slot));
        if (!stored) continue;
        const bytes = Uint8Array.from(atob(stored), (c) => c.charCodeAt(0));
        exp.wasm_save_select(slot);
        const at = exp.wasm_save_reserve(bytes.length);
        if (at) new Uint8Array(exp.memory.buffer, at, bytes.length).set(bytes);
      } catch (e) { /* a damaged entry is refused when it is loaded */ }
    }
  };
  const keepSave = () => {
    keepProfile();
    if (typeof exp.wasm_save_changed !== 'function') return;
    for (let slot = exp.wasm_save_changed(); slot; slot = exp.wasm_save_changed()) {
      const bytes = new Uint8Array(exp.memory.buffer, exp.wasm_save_ptr(), exp.wasm_save_len());
      let text = '';
      for (let i = 0; i < bytes.length; i += 0x8000) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
      try { localStorage.setItem(slotKey(slot), btoa(text)); } catch (e) { /* kept for this visit only */ }
    }
  };
  // Kept facts (P74-09, D-360): a game that keeps relations keeps its profile under
  // bespoke.profile.<key>. The page hands it over once the game has started, before the first
  // tick, and copies it back when a tick changes it. Blocked storage keeps it for this visit.
  const profileName = () => {
    if (typeof exp.wasm_profile_key_len !== 'function') return '';
    const len = exp.wasm_profile_key_len();
    if (!len) return '';
    return 'bespoke.profile.' + new TextDecoder().decode(new Uint8Array(exp.memory.buffer, exp.wasm_profile_key_ptr(), len));
  };
  const loadProfile = () => {
    const name = profileName();
    if (!name) return;
    try {
      const stored = localStorage.getItem(name);
      if (!stored) return;
      const bytes = Uint8Array.from(atob(stored), (c) => c.charCodeAt(0));
      const at = exp.wasm_profile_reserve(bytes.length);
      if (!at) return;
      new Uint8Array(exp.memory.buffer, at, bytes.length).set(bytes);
      exp.wasm_profile_load(bytes.length);
    } catch (e) { /* a damaged profile is refused and left as it is */ }
  };
  const keepProfile = () => {
    if (typeof exp.wasm_profile_changed !== 'function' || !exp.wasm_profile_changed()) return;
    const name = profileName();
    const bytes = new Uint8Array(exp.memory.buffer, exp.wasm_profile_ptr(), exp.wasm_profile_len());
    let text = '';
    for (let i = 0; i < bytes.length; i += 0x8000) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    try { localStorage.setItem(name, btoa(text)); } catch (e) { /* kept for this visit only */ }
  };

  // The player's sound (P76-03, D-385): on or off, and the menu's two volumes, 0 to 10, kept in
  // localStorage between visits. Sound that was on last time starts at the first click or key,
  // since a browser allows none before it.
  const soundKey = 'bespoke-sound:' + location.pathname;
  const volume = (v) => (Number.isInteger(v) && v >= 0 && v <= 10 ? v : 10);
  let soundKept = '';
  let sound = {};
  try { sound = JSON.parse(localStorage.getItem(soundKey)) || {}; } catch (e) { /* none kept */ }
  sound = { on: sound.on === true, music: volume(sound.music), effects: volume(sound.effects) };
  soundKept = JSON.stringify(sound);
  let soundWanted = sound.on;
  const keepSound = () => {
    sound = { on: soundOn || soundWanted, music: exp.wasm_music_volume(), effects: exp.wasm_effects_volume() };
    const text = JSON.stringify(sound);
    if (text === soundKept) return;
    soundKept = text;
    try { localStorage.setItem(soundKey, text); } catch (e) { /* kept for this visit only */ }
  };

  function restart() {
    if (!exp) return;
    // A new game rolls from the clock (D-184); the module keeps the seed through rewinds.
    exp.wasm_init(DECK, Date.now() >>> 0, (Math.random() * 0x100000000) >>> 0);
    enableSaves();
    exp.wasm_set_sound(soundOn ? 1 : 0);
    exp.wasm_set_volumes(sound.music, sound.effects);
    loadProfile();
    lastTickTime = performance.now();
    selectVerb(START_VERB);
  }

  function key(code) {
    if (!exp) return;
    exp.wasm_on_key_down(code);
    acted();
    lastTickTime = performance.now();
    draw();
  }

  // After a click or a key: a save the menu wrote goes to storage, and a sound it asked for
  // starts now, since a browser starts sound only from the player's own click or key.
  function acted() {
    keepSave();
    if (exp.wasm_sound_asked()) toggleSound();
    keepSound();
  }

  // The engine's own synthesizer: the proof's soundtrack and effects, played through an
  // AudioWorklet (P34-05, tools/engine_audio.js) and started on a click, because browsers
  // block audio until the page is touched.
  function startSound() {
    if (!engineAudio) engineAudio = new window.BespokeEngineAudio(exp);
    engineAudio.start().catch(() => {
      // Sound is optional; say so instead of stopping the game.
      soundOn = false;
      exp.wasm_set_sound(0);
      btnSound.textContent = 'Sound: unavailable';
    });
  }

  function stopSound() {
    if (engineAudio) engineAudio.stop();
  }

  function canvasCoords(event) {
    const box = canvas.getBoundingClientRect();
    return [
      Math.round(((event.clientX - box.left) / box.width) * 1280),
      Math.round(((event.clientY - box.top) / box.height) * 720),
    ];
  }

  canvas.addEventListener('pointerdown', (event) => {
    if (!exp) return;
    const [x, y] = canvasCoords(event);
    exp.wasm_on_pointer_down(x, y);
    acted();
    draw();
  });
  // Hover highlights the person a click would act on (D-088).
  canvas.addEventListener('pointermove', (event) => {
    if (!exp || !exp.wasm_on_pointer_move) return;
    const [x, y] = canvasCoords(event);
    exp.wasm_on_pointer_move(x, y);
    draw();
  });

  canvas.addEventListener('contextmenu', (event) => {
    event.preventDefault();
    if (!exp) return;
    exp.wasm_on_right_click(0, 0);
    draw();
  });

  function buildScriptButtons() {
    if (!exp || !exp.wasm_button_count || scriptButtons.length) return;
    const count = exp.wasm_button_count();
    for (let i = 0; i < count; i++) {
      const len = exp.wasm_button_label(i);
      const label = new TextDecoder().decode(new Uint8Array(exp.memory.buffer, exp.wasm_query_ptr(), len));
      const code = exp.wasm_button_key(i);
      const b = document.createElement('button');
      b.type = 'button';
      b.dataset.scriptButton = String(i);
      b.textContent = label;
      if (code) {
        b.dataset.key = String.fromCharCode(code).toLowerCase();
        b.append(' ');
        const kbd = document.createElement('kbd');
        kbd.textContent = String.fromCharCode(code);
        b.append(kbd);
      }
      b.addEventListener('click', () => pressScriptButton(i));
      btnNext.before(b);
      scriptButtons.push(b);
    }
  }

  function pressScriptButton(i) {
    if (!exp) return;
    exp.wasm_press_button(i);
    lastTickTime = performance.now();
    draw();
  }

  function deckAction(button) {
    if (!exp || !exp.wasm_deck_action) return;
    exp.wasm_deck_action(Number(button.dataset.action));
    lastTickTime = performance.now();
    draw();
  }

  window.addEventListener('keydown', (event) => {
    if (!exp) return;
    // F8 shows or hides the developer HUD (D-333), even while the command bar has the keyboard.
    if (event.key === 'F8' && exp.wasm_toggle_dev_hud) {
      event.preventDefault();
      exp.wasm_toggle_dev_hud();
      return;
    }
    // The typed-command bar (P34-04): while it has the keyboard every key goes to it, editing
    // keys by code and the rest as characters, and none of this page's shortcuts fire.
    if (exp.wasm_command_bar_focused && exp.wasm_command_bar_focused()) {
      event.preventDefault();
      const edit = { Enter: 13, Backspace: 8, Escape: 27, Tab: 9, ArrowUp: 38, ArrowDown: 40 }[event.key];
      if (edit) { exp.wasm_on_key_down(edit); keepSave(); }
      else if (event.key.length === 1) exp.wasm_on_char(event.key.charCodeAt(0));
      draw();
      return;
    }
    // The open menu takes every key, over the page's and the game's own.
    if (exp.wasm_pause_state() === 2 && !exp.wasm_inspector_open()) {
      const named = { ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Enter: 13, Escape: 27 }[event.key];
      const code = named || (event.key.length === 1 ? event.key.charCodeAt(0) : 0);
      if (code) {
        event.preventDefault();
        key(code);
      }
      return;
    }
    const scripted = scriptButtons.find((b) => b.dataset.key === event.key.toLowerCase());
    if (scripted) {
      event.preventDefault();
      pressScriptButton(Number(scripted.dataset.scriptButton));
      return;
    }
    const action = actionButtons.find((b) => b.dataset.key && b.dataset.key === event.key.toLowerCase());
    if (action) {
      event.preventDefault();
      deckAction(action);
      return;
    }
    // I opens the state inspector, which pauses the game; while it is open the arrows, Enter,
    // Backspace, Home, and F move around it (D-070) and the game's keys wait.
    if (event.key === 'i' || event.key === 'I') {
      event.preventDefault();
      key(73);
      return;
    }
    if (exp.wasm_inspector_open && exp.wasm_inspector_open()) {
      const named = { ArrowLeft: 37, ArrowRight: 39, Enter: 13, Backspace: 8, Home: 36, f: 70, F: 70, r: 114, R: 114 }[event.key];
      if (named) {
        event.preventDefault();
        key(named);
      }
      return;
    }
    const pending = exp.wasm_message_pending && exp.wasm_message_pending();
    const open = exp.wasm_dialogue_open && exp.wasm_dialogue_open();
    if (pending && (event.key === 'Enter' || event.key === ' ' || event.key === 's' || event.key === 'S')) {
      event.preventDefault();
      key(13);
    } else if (event.key >= '1' && event.key <= '9') {
      // The number keys answer an open dialogue; with none open they switch party members
      // in a game with a party (D-222), and otherwise do nothing here, since in the runtime
      // they would switch decks and this page holds one.
      event.preventDefault();
      const party = exp.wasm_party_count ? exp.wasm_party_count() : 0;
      if (!pending && (open || Number(event.key) <= party)) key(event.key.charCodeAt(0));
    } else if (event.key === 's' || event.key === 'S') {
      // [S] would answer an open dialogue with its first line; here it only plays the next
      // step (or, in the duel, starts the next duel).
      event.preventDefault();
      if (!open) key(83);
    } else if (event.key === ' ') {
      // [Space]: Pause, as the desktop window's key does; a waiting message took it above.
      event.preventDefault();
      key(32);
    } else if (event.key === 'p' || event.key === 'P') {
      // [P]: the game menu; the runtime leaves the key to a script button that holds it.
      event.preventDefault();
      key(112);
    } else if (event.key === 'r' || event.key === 'R') {
      // [R]: Rewind to tick 0, as the desktop window's key does.
      event.preventDefault();
      key(114);
    } else if (event.key === 'n' || event.key === 'N') {
      // [N]: Step, as the desktop window's key does (D-094). The runtime steps one tick.
      event.preventDefault();
      key(110);
    } else if (event.key === 'h' || event.key === 'H') {
      // [H]: Ask the engine for a hint on the banner (P48-19, D-176).
      event.preventDefault();
      if (!open && !pending) key(104);
    } else if ('cdefgab'.includes(event.key.toLowerCase()) && event.key.length === 1) {
      // Distaff notes (D-071): The Bell Tower plays drafts on C to B. Decks whose script
      // declares no drafts ignore them.
      event.preventDefault();
      key(event.key.toUpperCase().charCodeAt(0));
    } else if (event.key === 'Enter') {
      // Enter opens a deck's command bar, if it has one (P34-04).
      event.preventDefault();
      if (!open) key(13);
    }
  });

  btnNext.addEventListener('click', () => {
    if (exp && !(exp.wasm_dialogue_open && exp.wasm_dialogue_open()) && !(exp.wasm_message_pending && exp.wasm_message_pending())) key(83);
  });
  btnMenu.addEventListener('click', () => {
    if (!exp) return;
    exp.wasm_toggle_pause();
    draw();
  });
  btnRestart.addEventListener('click', restart);
  btnSound.addEventListener('click', toggleSound);
  function toggleSound() {
    if (!exp) return;
    soundWanted = false;
    soundOn = !soundOn;
    exp.wasm_set_sound(soundOn ? 1 : 0);
    btnSound.textContent = soundOn ? 'Sound: on' : 'Sound: off';
    if (soundOn) startSound(); else stopSound();
    keepSound();
  }
  // On the window, so it runs after the game's and the button's own handlers, which may have
  // turned the sound on or off already.
  function startWanted() {
    if (!exp || (soundWanted && navigator.userActivation && !navigator.userActivation.isActive)) return;
    window.removeEventListener('click', startWanted);
    window.removeEventListener('keydown', startWanted);
    if (soundWanted) toggleSound();
  }
  window.addEventListener('click', startWanted);
  window.addEventListener('keydown', startWanted);
  verbButtons.forEach((button, index) => button.addEventListener('click', () => selectVerb(index)));
  actionButtons.forEach((button) => button.addEventListener('click', () => deckAction(button)));

  function loop(now) {
    // Sprite animations run on 60 Hz display frames counted from elapsed time, so a faster
    // monitor or a redraw on input does not speed them up (P46-03, D-152).
    if (exp && exp.wasm_set_animation_clock) exp.wasm_set_animation_clock(Math.floor(now * 60 / 1000) >>> 0);
    if (exp && now - lastTickTime >= TICK_INTERVAL_MS) {
      exp.wasm_step_tick();
      keepProfile();
      lastTickTime = now;
    }
    if (exp && exp.wasm_set_tick_progress) {
      const tick = exp.wasm_get_tick();
      if (tick !== seenTick) {
        seenTick = tick;
        glideAt = now;
        glideSpan = Math.max(1, lastTickTime + TICK_INTERVAL_MS - now);
      }
      // A handler's performance.now() can run ahead of this frame's timestamp; never negative.
      exp.wasm_set_tick_progress(Math.min(1000, Math.max(0, Math.floor((now - glideAt) * 1000 / glideSpan))));
    }
    draw();
    requestAnimationFrame(loop);
  }

  async function inflateWasm(b64) {
    const bytes = decodeBase64(b64);
    if (bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) {
      const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
      return new Uint8Array(await new Response(stream).arrayBuffer());
    }
    return bytes;
  }

  async function boot() {
    try {
      if (typeof WebAssembly === 'undefined') throw new Error('WebAssembly is unavailable');
      const result = await WebAssembly.instantiate(await inflateWasm(WASM_BASE64), {});
      exp = result.instance.exports;
      restart();
      buildScriptButtons();
      statusEl.textContent = '';
      requestAnimationFrame(loop);
    } catch (error) {
      statusEl.textContent = `Could not start the game: ${error.message}`;
      console.error(error);
    }
  }

  boot();
})();
