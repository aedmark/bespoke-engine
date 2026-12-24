// What the standalone proof pages (D-086, D-094, D-122) add to the engine's page script
// (src/page.js): one page per proof in site/, tavern.html through tide-beacon.html.
// tools/build_site.py embeds this file, bespoke-proofs.wasm, and the engine's script into each.
// A page plays one deck, named by its canvas's data-deck attribute; the deck itself
// (proofs/wasm_deck.zig) runs the proof's own script, so this file holds no game content.
const WASM_BASE64 = '__BESPOKE_PROOFS_WASM_BASE64__';

window.bespokePage = (() => {
  // The verb selected at start (WALK 0 to USE 4).
  const START_VERB = Number(document.querySelector('#stage').dataset.startVerb || 0);
  const verbButtons = [...document.querySelectorAll('[data-verb]')];
  // A page's own buttons for its deck's one-off actions (D-095), such as Spit: data-action is
  // the deck's number for it, data-key an optional key that presses it.
  const actionButtons = [...document.querySelectorAll('[data-action]')];
  let page = null;

  // P37-02: the CI browser check reads the same state a player can observe, without reaching
  // into the WebAssembly instance. Keep this small and read-only so it does not become a host API.
  window.bespokePageState = () => ({
    ready: page !== null,
    tick: page && page.w.wasm_get_tick(),
    facts: page && page.w.wasm_get_fact_count(),
    soundOn: page !== null && page.soundOn,
    audioPlaying: page !== null && page.playing,
  });

  const deckAction = (button) => {
    if (!page) return;
    page.w.wasm_deck_action(Number(button.dataset.action));
    page.draw();
  };
  const open = () => page.w.wasm_dialogue_open() === 1;
  const pending = () => page.w.wasm_message_pending() === 1;

  verbButtons.forEach((button, i) => button.addEventListener('click', () => {
    if (!page) return;
    page.w.wasm_set_verb(i);
    page.draw();
  }));
  actionButtons.forEach((button) => button.addEventListener('click', () => deckAction(button)));
  document.querySelector('#btn-next').addEventListener('click', () => { if (page && !open() && !pending()) page.press(83); });
  document.querySelector('#btn-restart').addEventListener('click', () => { if (page) page.newGame(); });

  return {
    // The module comes in the page, gzip-compressed (D-233).
    async load() {
      const stream = new Blob([Uint8Array.from(atob(WASM_BASE64), (c) => c.charCodeAt(0))]).stream();
      const bytes = await new Response(stream.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
      return WebAssembly.instantiate(bytes, {});
    },
    label(button, text, key) {
      button.textContent = key ? `${text} ` : text;
      if (!key) return;
      const kbd = document.createElement('kbd');
      kbd.textContent = key;
      button.append(kbd);
    },
    ready(ready) { page = ready; },
    began({ w }) { w.wasm_set_verb(START_VERB); },
    // The verb bar in the canvas and the buttons under it select the same verb. The canvas
    // keeps the truth (taking an item in hand selects USE), so the buttons follow it each frame.
    drawn({ w }) {
      const active = w.wasm_active_verb();
      // On a phone the engine's panel has the verbs, so the page's own row steps aside (P76-05).
      const phone = document.documentElement.classList.contains('bespoke-phone');
      verbButtons.forEach((button, i) => { button.classList.toggle('active', i === active); button.hidden = phone; });
    },
    // One module holds every deck, so a key a deck does not use must not reach the runtime,
    // where a number would load another proof. Every key ends here.
    key(event, { w, press }) {
      const typed = event.key.length === 1 ? event.key.toLowerCase() : event.key;
      const send = (code) => { event.preventDefault(); if (code) press(code); };
      const action = actionButtons.find((b) => b.dataset.key && b.dataset.key === typed);
      if (action) {
        event.preventDefault();
        deckAction(action);
      } else if (typed === 'i') {
        // The state inspector, which pauses the game; while it is open the arrows, Enter,
        // Backspace, Home, and F move around it (D-070) and the game's keys wait.
        send(73);
      } else if (w.wasm_inspector_open()) {
        const code = { ArrowLeft: 37, ArrowRight: 39, Enter: 13, Backspace: 8, Home: 36, f: 70, r: 114 }[typed];
        if (code) send(code);
      } else if (pending() && ['Enter', ' ', 's'].includes(typed)) {
        send(13);
      } else if (typed >= '1' && typed <= '9' && typed.length === 1) {
        // The number keys answer an open dialogue; with none open they switch party members in
        // a game with a party (D-222), and otherwise do nothing here.
        send(!pending() && (open() || Number(typed) <= w.wasm_party_count()) && typed.charCodeAt(0));
      } else if (typed === 's') {
        // [S] would answer an open dialogue with its first line; here it only plays the next
        // step (or, in the duel, starts the next duel).
        send(!open() && 83);
      } else if (typed === 'h') {
        // Asks the engine for a hint on the banner (P48-19, D-176).
        send(!open() && !pending() && 104);
      } else if (typed === 'Enter') {
        // Opens a deck's command bar, if it has one (P34-04).
        send(!open() && 13);
      } else if ({ ' ': 32, p: 112, r: 114, n: 110 }[typed]) {
        // Pause, the game menu, rewind, and step, as the desktop window's keys do (D-094).
        send({ ' ': 32, p: 112, r: 114, n: 110 }[typed]);
      } else if (typed.length === 1 && 'cdefgab'.includes(typed)) {
        // Distaff notes (D-071): The Bell Tower plays drafts on C to B. Decks whose script
        // declares no drafts ignore them.
        send(typed.toUpperCase().charCodeAt(0));
      }
      return true;
    },
  };
})();
