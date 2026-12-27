// P66-04: check the exact exported HTML in Chrome, through its own controls.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// An input sequence and its immediate change in engine ticks and fact count. Native proof tests
// cover the underlying named facts and the full solutions; these checks cover the page wiring.
const proofChecks = {
  tavern: ['charm the guard and take the cheese', ['next', 'next'], 4, 3],
  spitting_contest: ['drink the cider and blow the conch', ['next', 'next'], 4, 4],
  borrowed_beard: ['collect disguise supplies from the washstand', ['next'], 1, 5],
  village: ['stir the village and advance the theft', ['next', 'n', 'n', 'n', 'n'], 4, 17],
  lamp_point: ['get shoved at the hatch and tangle the rope', ['next', 'next'], 10, 8],
  three_tides: ['send the cheap port to 1712', ['next'], 1, 1],
  grog_puzzle: ['pour through the cups and dissolve the lock', ['next'], 8, 4],
  sword_fighting: ['open a dialogue duel', ['next'], 0, 16],
  saltmarket: ['choose Cunning and run its logbook route',
    ['n', 'n', 'n', 'n', '1', 'next', 'next', '1', 'next'], 13, 12],
  weathercock: ['follow the current and flood Customs', ['next', 'next', 'next'], 3, 6],
  bell_tower: ['learn Kindle and weave it on the brazier', ['next', 'next'], 3, 5],
  grid_puzzle: ['fill the bucket and light the tapestry', ['next', 'next', 'next'], 4, 3],
  observatory_puzzle: ['start the archive search', ['next', 'next'], 1, 3],
  valerius: ['open the hearing and ask about Mercy', ['next', 'next'], 2, 5],
  lamplighter: ['get the taper and light the lane lamp', ['next', 'next', 'next'], 7, 5],
  long_gallery: ['watch the Locked Studio next door', ['v'], 1, 1],
  word_foundry: ['discover the words and cast Kindle', ['next', 'next', 'next', 'next'], 4, 11],
  cinder_table: ['start a round with private hands', ['g'], 1, 2],
  tide_beacon: ['stoke the signal brazier', ['next', 'next', 'next', 'next'], 12, 2],
};

const synthChecks = {
  fm_concert: ['Brass [B]'],
  sid_concert: ['PWM Lead [W]'],
  custom_synth: ['FM Brass [W]', 'SID PWM [P]'],
};

const parserChecks = {
  harbour: ['#start', '#form', '#log .story', [
    ['read tide board', 'Ebb tide. Keep the packet outside the eastern shoals.'],
  ]],
  lantern_watch: ['#start', '#command-form', '#turns .story', [
    ['go watch room', 'You enter the watch room.'],
    ['take oilcan', 'You take the oilcan.'],
    ['go bell landing', 'You reach the bell landing.'],
    ['oil bell', 'the pivot gives.'],
  ]],
  paper_kingdom: [null, '#command-form', '#room-name', [
    ['take thimble'], ['wear it'], ['east', 'Inkwell Rim'],
  ]],
  sunken_vault: [null, '#command-form', '#room-name', [
    ['east', 'Guardhouse'],
  ]],
};

function parityPages(root, exported) {
  const examples = JSON.parse(fs.readFileSync(path.join(root, 'studio/examples.json'), 'utf8')).examples;
  const gallery = JSON.parse(fs.readFileSync(path.join(root, 'tools/site_gallery.json'), 'utf8')).proofs;
  const pages = new Map();
  const routes = new Set();
  const checks = examples.map(({ id, title, showcase, deck }) => {
    assert.match(showcase || '', /^[a-z0-9-]+\.html(?:#[a-z0-9-]+)?$/, `${id}: missing or invalid showcase route`);
    assert(!routes.has(showcase), `${id}: duplicate showcase route ${showcase}`);
    routes.add(showcase);
    const file = showcase.split('#')[0];
    const destination = path.join(exported, file);
    assert(fs.existsSync(destination), `${id}: missing exported page ${file}`);
    pages.set('/' + file, fs.readFileSync(destination));

    if (deck) {
      const proof = gallery.find(entry => entry.page === file);
      assert(proof && (proof.title === title || proof.title.startsWith(title + ': ')),
        `${id}: ${file} does not match the proof gallery`);
      assert(proofChecks[id], `${id}: missing proof interaction check`);
      return { id, route: showcase, deck: proof.deck };
    }
    assert(parserChecks[id] || synthChecks[id] || id === 'signal_47', `${id}: missing interaction check`);
    return { id, route: showcase };
  });
  assert(checks.length > 0, 'Studio example roster is empty');
  pages.set('/music.html', fs.readFileSync(path.join(exported, 'music.html')));
  return { pages, checks };
}

// Observe the Wasm instance and the existing audio pump in pages without a diagnostic hook.
// Actions below still go through the exported page's click and keyboard handlers.
function observePage() {
  const instantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...args) => {
    const result = await instantiate(...args);
    window.parityWasm = (result.instance || result).exports;
    return result;
  };
}

function observeAudio() {
  const postMessage = MessagePort.prototype.postMessage;
  MessagePort.prototype.postMessage = function (data, ...rest) {
    if ([data?.l, data?.r].some(channel =>
      channel instanceof Float32Array && channel.some(sample => Number.isFinite(sample) && sample !== 0))) {
      window.parityAudio = true;
    }
    return postMessage.call(this, data, ...rest);
  };
}

function proofResult(actions) {
  const now = Date.now;
  const random = Math.random;
  Date.now = () => 1;
  Math.random = () => 0;
  try {
    document.querySelector('#btn-restart').click();
  } finally {
    Date.now = now;
    Math.random = random;
  }
  const initial = window.bespokePageState();
  for (const action of actions) {
    if (action === 'next') document.querySelector('#btn-next').click();
    else window.dispatchEvent(new KeyboardEvent('keydown', { key: action, bubbles: true }));
  }
  const after = window.bespokePageState();
  return {
    ticks: after.tick - initial.tick,
    facts: after.facts - initial.facts,
    dialogue: Boolean(window.parityWasm.wasm_dialogue_open()),
  };
}

function signalResult() {
  const wasm = window.parityWasm;
  const before = wasm.wasm_get_fact_count();
  const key = key => window.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true }));
  key('Enter');
  const focused = Boolean(wasm.wasm_command_bar_focused());
  for (const letter of 'open emergency locker') key(letter);
  key('Enter');
  return { focused, facts: wasm.wasm_get_fact_count() - before };
}

// A mouse press on the stage canvas at a canvas pixel, through the page's own mousedown handler.
function canvasClick(x, y) {
  const canvas = document.querySelector('#stage');
  const r = canvas.getBoundingClientRect();
  canvas.dispatchEvent(new MouseEvent('mousedown', {
    button: 0, bubbles: true,
    clientX: r.left + (x + 0.5) * r.width / canvas.width,
    clientY: r.top + (y + 0.5) * r.height / canvas.height,
  }));
}

// A hash of a canvas region's pixels, to tell whether what is drawn there changed.
function regionHash(selector, x0, y0, x1, y1) {
  const data = document.querySelector(selector).getContext('2d').getImageData(x0, y0, x1 - x0, y1 - y0).data;
  let hash = 0;
  for (let i = 0; i < data.length; i++) hash = (hash * 31 + data[i]) | 0;
  return hash;
}

function stageHasPixels(selector) {
  const canvas = document.querySelector(selector);
  const pixels = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height).data;
  const colours = new Set();
  for (let i = 0; i < pixels.length; i += 4 * 101) {
    colours.add((pixels[i] << 16) | (pixels[i + 1] << 8) | pixels[i + 2]);
    if (colours.size > 3) return true;
  }
  return false;
}

async function checkShowcase(cdp, evaluate, waitFor, origin, checks) {
  // A drawn game waits behind its title card (P76-07); Enter picks its first row, which is Start
  // until a game is saved, and Continue after.
  const begin = async (...keys) => {
    await waitFor('the title card', () => evaluate('window.parityWasm?.wasm_card() === 1'));
    await evaluate(`(() => {
      for (const key of ${JSON.stringify([...keys, 'Enter'])}) window.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true }));
    })()`);
    assert.equal(await evaluate('window.parityWasm.wasm_card()'), 0, 'Enter did not leave the title card');
  };
  await cdp.send('Page.addScriptToEvaluateOnNewDocument', { source: `(${observePage})(); (${observeAudio})();` });
  const homeUrl = new URL('/', origin).href;
  await waitFor('homepage', () => evaluate(`location.href === ${JSON.stringify(homeUrl)} && document.readyState === 'complete'`));
  for (const [route, control] of [['harbour.html', '#start:enabled'], ['sunken-vault.html', '#command-form input:enabled']]) {
    const link = `#more-games a[href="${route}"]`;
    const linked = await evaluate(`(() => {
      const link = document.querySelector(${JSON.stringify(link)});
      if (!link) return false;
      link.click();
      return true;
    })()`);
    assert(linked, `homepage More games is missing its link to ${route}`);
    const gameUrl = new URL(route, origin).href;
    await waitFor(route, () => evaluate(
      `location.href === ${JSON.stringify(gameUrl)} && document.querySelector(${JSON.stringify(control)}) !== null`
    ));
    await cdp.send('Page.navigate', { url: homeUrl });
    await waitFor('homepage', () => evaluate(`location.href === ${JSON.stringify(homeUrl)} && document.readyState === 'complete'`));
  }
  console.log('ok  More games: homepage opens The Harbour and The Sunken Vault');
  await waitFor('Music Showcase link', () => evaluate("document.querySelector('#synth-showcases a[href=\"music.html\"]') !== null"));
  const homeMusicLinks = await evaluate("[...document.querySelectorAll('#synth-showcases a')].map(link => link.getAttribute('href'))");
  assert.deepEqual(homeMusicLinks, ['music.html'], 'homepage must offer one Music Showcase entry');
  await evaluate("document.querySelector('#synth-showcases a').click()");
  await waitFor('Music Showcase hub', () => evaluate("location.pathname === '/music.html' && document.querySelector('main li a') !== null"));
  const musicRoutes = checks.filter(({ id }) => synthChecks[id]).map(({ route }) => route);
  const musicLinks = await evaluate("[...document.querySelectorAll('main li a')].map(link => link.getAttribute('href'))");
  assert.deepEqual(musicLinks, musicRoutes, 'Music Showcase links must match the Studio concerts');
  console.log('ok  Music Showcase: homepage opens the hub and the hub lists all three concerts');
  for (const { id, route, deck } of checks) {
    const url = new URL(route, origin).href;
    try {
      await cdp.send('Page.navigate', { url });
      await waitFor('exported page', () => evaluate(`location.href === ${JSON.stringify(url)} && document.readyState === 'complete'`));
      if (deck !== undefined) {
        await waitFor('proof engine', () => evaluate('window.bespokePageState?.().ready'));
        assert.equal(await evaluate("Number(document.querySelector('#stage').dataset.deck)"), deck, 'wrong canvas deck');
        assert.equal(await evaluate("document.querySelector('#game-status').textContent.trim()"), '', 'proof reported a startup error');
        assert(await evaluate(`(${stageHasPixels})('#stage')`), 'proof stage is blank');
        const [label, actions, ticks, facts] = proofChecks[id];
        const actual = await evaluate(`(${proofResult})(${JSON.stringify(actions)})`);
        assert.equal(actual.ticks, ticks, `${label}: unexpected tick change (${JSON.stringify(actual)})`);
        assert.equal(actual.facts, facts, `${label}: unexpected fact change (${JSON.stringify(actual)})`);
        if (id === 'sword_fighting') assert(actual.dialogue, 'duel did not open its choices');
        console.log(`ok  ${id}: ${label}`);
      } else if (parserChecks[id]) {
        const [start, form, output, commands] = parserChecks[id];
        if (start) {
          await waitFor('start button', () => evaluate(`document.querySelector(${JSON.stringify(start + ':enabled')}) !== null`));
          await evaluate(`document.querySelector(${JSON.stringify(start)}).click()`);
        } else {
          await waitFor('parser engine', () => evaluate('window.parityWasm?.wasm_get_tick() > 0'));
        }
        for (const [command, expected] of commands) {
          await evaluate(`(() => {
            const form = document.querySelector(${JSON.stringify(form)});
            form.querySelector('input').value = ${JSON.stringify(command)};
            form.requestSubmit();
          })()`);
          if (expected) {
            await waitFor(`reply to "${command}"`, () => evaluate(
              `[...document.querySelectorAll(${JSON.stringify(output)})]
                .some(node => node.textContent.includes(${JSON.stringify(expected)}))`
            ));
          }
        }
        console.log(`ok  ${id}: ${commands.at(-1)[1]}`);
      } else if (id === 'signal_47') {
        await waitFor('the title card', () => evaluate('window.parityWasm?.wasm_card() === 1'));
        assert(await evaluate(`(async () => {
          const before = window.parityWasm.wasm_get_tick();
          await new Promise(done => setTimeout(done, 2500));
          return window.parityWasm.wasm_get_tick() === before;
        })()`), 'the clock ran behind the title card');
        await begin();
        await waitFor('stage engine', () => evaluate('window.parityWasm?.wasm_get_tick() > 0'));
        assert(await evaluate(`(${stageHasPixels})('#stage')`), 'Signal 47 stage is blank');
        assert.deepEqual(await evaluate(`(${signalResult})()`), { focused: true, facts: -1 },
          'the typed parser did not open the emergency locker');
        await waitFor('two rewindable Signal 47 ticks', () => evaluate('window.parityWasm?.wasm_get_tick() >= 2'));
        // The command bar keeps the keyboard after a typed command, so Escape hands it back
        // before R; otherwise R is typed into the bar and the rewind is never asked for.
        const rewound = await evaluate(`(() => {
          const key = key => window.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true }));
          key('Escape');
          const barFocused = Boolean(window.parityWasm.wasm_command_bar_focused());
          const before = window.parityWasm.wasm_get_tick();
          // The clock keys answer only with the developer HUD, which F8 shows (D-380).
          key('r');
          const held = window.parityWasm.wasm_get_tick() >= before;
          key('F8');
          key('r');
          const after = window.parityWasm.wasm_get_tick();
          key('F8');
          return { barFocused, before, held, after };
        })()`);
        assert(!rewound.barFocused, 'Escape did not release the Signal 47 command bar');
        assert(rewound.held, 'R rewound Signal 47 without the developer HUD');
        assert(rewound.after < rewound.before,
          `Signal 47 rewind failed (tick ${rewound.before} -> ${rewound.after}; snapshot may have overflowed)`);
        console.log('ok  signal_47: open the emergency locker through the stage command bar and rewind with R');

        // The game menu (P76-02, D-384): the page's button opens it and stops the clock, a click
        // on the stage waits, and P goes on.
        await cdp.send('Page.navigate', { url });
        await begin();
        await waitFor('a running Signal 47', () => evaluate('window.parityWasm?.wasm_get_tick() >= 1'));
        const paused = await evaluate(`(async () => {
          const w = window.parityWasm;
          const button = [...document.querySelectorAll('#controls button')].find(b => b.textContent === 'Menu [P]');
          button.click();
          const before = w.wasm_get_tick();
          (${canvasClick})(100, 300);
          await new Promise(done => setTimeout(done, 2500));
          const held = w.wasm_get_tick() === before && w.wasm_pause_state() === 2 && button.textContent === 'Resume [P]';
          window.dispatchEvent(new KeyboardEvent('keydown', { key: 'p', bubbles: true }));
          return { before, held, state: w.wasm_pause_state() };
        })()`);
        assert(paused.held, 'the menu did not hold the Signal 47 clock');
        assert.equal(paused.state, 1, 'P did not resume Signal 47');
        await waitFor('the clock after a pause', () => evaluate(`window.parityWasm.wasm_get_tick() > ${paused.before}`));
        console.log('ok  signal_47: the Menu button holds the clock and P resumes');

        // Save to the menu's second slot by keys, which the page keeps in its storage, and load it
        // back after a reload; the first slot stays empty, so F-keys and typed SAVE are not in it.
        const menuKeys = (keys) => evaluate(`(() => {
          for (const key of ${JSON.stringify(keys)}) window.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true }));
          const kept = (n) => localStorage.getItem('bespoke-save:' + location.pathname + (n === 1 ? '' : ':' + n));
          return { tick: window.parityWasm.wasm_get_tick(), state: window.parityWasm.wasm_pause_state(), first: kept(1), second: kept(2) };
        })()`);
        const saved = await menuKeys(['p', 'ArrowDown', 'Enter', '2', 'p']);
        assert(saved.second && !saved.first, 'the menu did not save Signal 47 to its second slot');
        assert.equal(saved.state, 1, 'P did not close the menu after a save');
        await cdp.send('Page.navigate', { url });
        await begin('ArrowDown');
        const loaded = await menuKeys(['p', 'ArrowDown', 'ArrowDown', 'Enter', '2']);
        assert.equal(loaded.tick, saved.tick, 'the menu did not load the saved Signal 47');
        assert.equal(loaded.state, 1, 'loading a game did not close the menu');
        console.log(`ok  signal_47: the menu saves to slot 2 and loads it after a reload (tick ${loaded.tick})`);

        // Continue, the title card's first row once a game is saved, loads the newest one.
        await cdp.send('Page.navigate', { url });
        await begin();
        assert.equal(await evaluate('window.parityWasm.wasm_get_tick()'), saved.tick, 'Continue did not load the saved Signal 47');
        await evaluate("localStorage.removeItem('bespoke-save:' + location.pathname + ':2')");
        console.log('ok  signal_47: the title card holds the clock, starts the game, and continues a saved one');

        // The walkthrough game_test.zig plays, to the harmonic split, stepped by the page's own
        // clock call so the 340 seconds pass at once. The ending card comes by itself, and its
        // Undo, the first row, goes back to before the broadcast (P76-07, D-391).
        const walkthrough = fs.readFileSync(path.join(__dirname, '..', 'scenarios', 'signal_47', 'walkthrough.txt'), 'utf8')
          .split('\n').filter(line => /^\d+ /.test(line))
          .map(line => [parseInt(line, 10), line.slice(line.indexOf(' ') + 1).trim()]);
        await cdp.send('Page.navigate', { url });
        await begin();
        const eve = await evaluate(`(() => {
          const w = window.parityWasm;
          const refused = [];
          let stepped = 0;
          let eve;
          for (const [at, line] of ${JSON.stringify(walkthrough)}) {
            while (stepped < at) { w.wasm_step_tick(); stepped++; }
            if (line === 'broadcast split') eve = { tick: w.wasm_get_tick(), facts: w.wasm_get_fact_count() };
            const bytes = new TextEncoder().encode(line);
            new Uint8Array(w.memory.buffer, w.wasm_query_ptr(), bytes.length).set(bytes);
            if (!w.wasm_submit_command(bytes.length)) refused.push(line);
          }
          for (let i = 0; i < 10; i++) w.wasm_step_tick();
          return { ...eve, refused };
        })()`);
        assert.deepEqual(eve.refused, [], 'the page refused a walkthrough line');
        await waitFor("Signal 47's ending card", () => evaluate('window.parityWasm.wasm_card() === 2'));
        const undone = await evaluate(`(() => {
          const w = window.parityWasm;
          window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
          return { card: w.wasm_card(), tick: w.wasm_get_tick(), facts: w.wasm_get_fact_count() };
        })()`);
        assert.deepEqual(undone, { card: 0, tick: eve.tick, facts: eve.facts }, 'Undo did not go back to before the broadcast');
        console.log('ok  signal_47: the harmonic split ends on the ending card, and Undo takes the broadcast back');

        // The menu's Sound page (P76-03, D-385): Music two steps down and Effects one, by keys,
        // kept by the page and back after a reload with no Sound button pressed.
        const volumes = () => evaluate(`({
          music: window.parityWasm.wasm_music_volume(),
          effects: window.parityWasm.wasm_effects_volume(),
          kept: localStorage.getItem('bespoke-sound:' + location.pathname),
        })`);
        await menuKeys(['p', 'ArrowDown', 'ArrowDown', 'ArrowDown', 'ArrowDown', 'Enter',
          'ArrowDown', 'ArrowLeft', 'ArrowLeft', 'ArrowDown', 'ArrowLeft', 'p']);
        const quieter = await volumes();
        assert.deepEqual([quieter.music, quieter.effects], [8, 9], 'the Sound page did not set the Signal 47 volumes');
        assert.equal(quieter.kept, '{"on":true,"music":8,"effects":9}', 'the page did not keep the volumes');
        await cdp.send('Page.navigate', { url });
        await begin();
        const back = await volumes();
        assert.deepEqual([back.music, back.effects], [8, 9], 'the volumes did not come back after a reload');
        await evaluate("localStorage.removeItem('bespoke-sound:' + location.pathname)");
        console.log('ok  signal_47: the menu sets music and effects volumes, and a reload keeps them');

        // Clicks on the stage itself, as a player plays: USE on the canvas verb bar, then the
        // Emergency Locker twice. The first click walks over and opens it; the second takes
        // the Spare Fuse, which the item tray then draws. The native stage tests in
        // scenarios/signal_47/game_test.zig pin these canvas points and the replies.
        await cdp.send('Page.navigate', { url });
        await begin();
        await waitFor('a fresh Signal 47', () => evaluate('window.parityWasm?.wasm_get_tick() >= 3'));
        const click = (x, y) => evaluate(`(${canvasClick})(${x}, ${y})`);
        const tray = () => evaluate(`(${regionHash})('#stage', 480, 642, 1280, 720)`);
        const emptyTray = await tray();
        await click(350, 652);
        assert.equal(await evaluate('window.parityWasm.wasm_active_verb()'), 4, 'a click on USE in the canvas verb bar did not select it');
        await click(676, 356);
        const opened = (await evaluate('window.parityWasm.wasm_get_tick()')) + 10;
        await waitFor('the walk to the locker', () => evaluate(`window.parityWasm.wasm_get_tick() >= ${opened}`), 20000);
        assert.equal(await tray(), emptyTray, 'the first USE click on the locker filled the item tray');
        await click(676, 356);
        await waitFor('the Spare Fuse in the item tray', async () => (await tray()) !== emptyTray, 20000);
        console.log('ok  signal_47: canvas clicks select USE, open the locker, and take the fuse into the tray');
      } else {
        await begin();
        await waitFor('synth engine', () => evaluate('window.parityWasm?.wasm_get_tick() > 0'));
        for (const audition of synthChecks[id]) {
          const auditionTicks = await evaluate(`(() => {
            const before = window.parityWasm.wasm_get_tick();
            [...document.querySelectorAll('#controls button')]
              .find(button => button.textContent.trim() === ${JSON.stringify(audition)}).click();
            window.parityAudio = false;
            const sound = document.querySelector('#sound');
            if (sound.textContent === 'Sound: off') sound.click();
            return window.parityWasm.wasm_get_tick() - before;
          })()`);
          assert(auditionTicks > 0, `audition control did not respond: ${audition}`);
          await waitFor('non-silent audition audio', () => evaluate(
            "window.parityAudio && document.querySelector('#sound').textContent === 'Sound: on'"
          ));
          console.log(`ok  ${id}: audition ${audition} with non-silent audio`);
        }
      }
    } catch (error) {
      throw new Error(`${id} (${route}): ${error.message}`, { cause: error });
    }
  }
  console.log(`ok  showcase parity: ${checks.length} exported counterparts`);
}

module.exports = { parityPages, checkShowcase, observeAudio };
