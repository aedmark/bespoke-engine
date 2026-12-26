// P76-05 (D-387): plays built pages on a 375 CSS-pixel phone with real touches, which Chrome
// turns into the pointer, mouse, and click events a finger makes. tools/browser_smoke.js runs
// it with --phone.
'use strict';

const assert = require('node:assert/strict');

// The least a row of drawn text may measure before the page must say it in its own (D-387).
const READABLE = 9;

// Keeps the last line the page hands the engine, as the engine's own memory holds it.
function watchTyping() {
  const instantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...args) => {
    const result = await instantiate(...args);
    const real = (result.instance || result).exports;
    const exports = { ...real, wasm_submit_command(length) {
      window.phoneTyped = new TextDecoder().decode(new Uint8Array(real.memory.buffer, real.wasm_query_ptr(), length));
      return real.wasm_submit_command(length);
    } };
    return result.instance ? { module: result.module, instance: { exports } } : { exports };
  };
}

async function checkPhone(cdp, evaluate, waitFor, origin) {
  const phone = async (on, width = 375, height = 812) => {
    await cdp.send('Emulation.setDeviceMetricsOverride', on
      ? { width, height, deviceScaleFactor: 2, mobile: true }
      : { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
    await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: on, maxTouchPoints: on ? 5 : 1 });
  };
  const open = async (name, ready) => {
    await cdp.send('Page.navigate', { url: `${origin}/site/${name}?${Date.now()}` });
    await waitFor(`${name} on a phone`, () => evaluate(`location.pathname.endsWith('/${name}') && Boolean(${ready})`), 30000);
  };
  // Elements by selector and the start of their words, only where a player sees them.
  const find = (selector, words) => `[...document.querySelectorAll(${JSON.stringify(selector)})].find((n) => n.getClientRects().length && !n.disabled && n.textContent.startsWith(${JSON.stringify(words)}))`;
  const touch = async (x, y) => {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  };
  const tap = async (selector, words = '') => {
    await waitFor(`"${words || selector}" to tap`, () => evaluate(`Boolean(${find(selector, words)})`));
    const at = await evaluate(`(() => {
      const node = ${find(selector, words)};
      let box = node.getBoundingClientRect();
      if (box.top < 0 || box.bottom > innerHeight) { node.scrollIntoView({ block: 'center' }); box = node.getBoundingClientRect(); }
      return { x: box.left + box.width / 2, y: box.top + box.height / 2 };
    })()`);
    await touch(at.x, at.y);
  };
  // A finger on the picture, at a pixel of its 1280x720 frame.
  const tapPicture = async (x, y) => {
    const at = await evaluate(`(() => {
      const stage = document.querySelector('#stage');
      if (stage.getBoundingClientRect().top < 0) stage.scrollIntoView({ block: 'start' });
      const r = stage.getBoundingClientRect();
      return { x: r.left + ${x} * r.width / 1280, y: r.top + ${y} * r.height / 720 };
    })()`);
    await touch(at.x, at.y);
  };
  const sees = (what, selector, words = '') => waitFor(what, () => evaluate(`Boolean(${find(selector, words)})`)).catch(async (error) => {
    throw new Error(`${error.message}; the panel says ${JSON.stringify(await evaluate("document.querySelector('#phone-panel')?.innerText"))}`);
  });
  const fits = async (where) => {
    const bad = await evaluate(`(() => {
      const root = document.documentElement;
      const out = root.scrollWidth > root.clientWidth ? ['the page scrolls sideways'] : [];
      const stage = document.querySelector('#stage').getBoundingClientRect();
      const panel = document.querySelector('#phone-panel');
      const shown = panel && panel.getClientRects().length > 0;
      if (stage.width && stage.width / 80 < ${READABLE} && !shown) out.push('the drawn text is too small and no panel shows');
      if (!shown) return out;
      for (const node of panel.querySelectorAll('button, input, div, span')) {
        const box = node.getBoundingClientRect();
        if (!box.width || !node.textContent && node.tagName !== 'INPUT') continue;
        const size = parseFloat(getComputedStyle(node).fontSize);
        const name = node.textContent.slice(0, 30) || node.tagName;
        if (size < 16) out.push(name + ' is ' + size + ' px text');
        if (/BUTTON|INPUT/.test(node.tagName) && (box.height < 44 || box.width < 44)) out.push(name + ' is ' + Math.round(box.width) + ' by ' + Math.round(box.height));
        if (box.left < 0 || box.right > root.clientWidth) out.push(name + ' runs off the screen');
      }
      return out;
    })()`);
    assert.deepEqual(bad, [], where);
  };
  const type = async (field, words, send) => {
    await tap(field);
    await waitFor('the field to take the keyboard', () => evaluate(`document.activeElement === document.querySelector(${JSON.stringify(field)})`));
    await cdp.send('Input.insertText', { text: words });
    await tap(send);
  };
  const button = '#phone-panel button';

  await phone(true);
  await cdp.send('Page.addScriptToEvaluateOnNewDocument', { source: `(${watchTyping})()` });
  // The title card (P76-07): its rows are buttons under the picture, and Start is the touch the
  // game's sound waits for.
  await open('signal-47.html', find(button, 'Start'));
  await sees('the title', '#phone-panel', 'Signal 47');
  await fits('the title card');
  assert(!await evaluate(`Boolean(${find('#controls button', 'Resume')})`), 'a card has a Resume button');
  await tap(button, 'Start');
  await sees('the game after its title', '#phone-panel .phone-verb', 'WALK');
  await sees('sound from Start', '#sound', 'Sound: on');
  await fits('Signal 47');

  // The menu: a save, the volumes, and a load after the page is opened again.
  await tap('#controls button', 'Menu');
  await fits('the menu');
  await tap(button, 'Save');
  await tap(button, '2. Empty');
  await sees('the game to say it saved', '#phone-panel .phone-note', '[Game saved.]');
  await tap(button, 'Sound');
  await sees('the volumes', '#phone-panel .phone-volume', 'Effects: 10');
  await fits('the Sound page');
  await tap('#phone-panel .phone-volume:nth-last-child(2) button', '\u2212');
  await sees('a lower volume', '#phone-panel .phone-volume', 'Effects: 9');
  await tap(button, 'Sound: on');
  await sees('no sound from a touch', '#sound', 'Sound: off');
  await tap(button, 'Sound: off');
  await sees('sound from a touch', '#sound', 'Sound: on');
  await tap(button, 'Back');
  await tap(button, 'Help');
  await sees('help for a finger', '#phone-panel .phone-note', 'Pick a verb');
  await tap(button, 'Back');
  await tap(button, 'Resume');
  await sees('the game after the menu', '#phone-panel .phone-verb', 'WALK');
  await open('signal-47.html', find(button, 'Continue'));
  await tap(button, 'Start');
  await tap('#controls button', 'Menu');
  await tap(button, 'Load');
  await tap(button, '2. Observation Deck');
  await sees('the loaded game', '#phone-panel .phone-log', '[Game restored.]');
  console.log('ok  phone: the menu saves, loads, sets sound, and helps by touch');

  // The verbs and the picture: a finger that lands beside the terminal still talks to it.
  // First the door at the right, missed by 60 of the frame's pixels: 17 on the glass.
  await tapPicture(1172, 448);
  await sees('the walk to the next room', '#phone-panel .phone-log', 'Relay');
  await tap(button, 'TALK');
  await sees('the verb to be picked', '#phone-panel .phone-verb[aria-pressed="true"]', 'TALK');
  await tapPicture(706, 200);
  await sees('the terminal to answer', '#phone-panel .phone-choice', 'Open SPINE-47');
  await fits('an open dialogue');
  // The choices drawn on the picture are a few pixels tall, so a touch there picks none.
  await tapPicture(640, 400);
  await sees('the choices to stay', '#phone-panel .phone-choice', 'Switch to relay');
  await tap(button, 'Switch to relay bench verbs.');
  await waitFor("the script's own verbs", () => evaluate(`!${find('#phone-panel .phone-verb', 'WALK')} && document.querySelectorAll('#phone-panel .phone-verb').length > 1`));
  console.log('ok  phone: verbs, a tap beside a prop, and choices work by touch');

  // Typed commands: the drawn bar hands over to a real field, which brings up the keyboard.
  await tapPicture(400, 698);
  await waitFor('the typing field to take the keyboard', () => evaluate("document.activeElement === document.querySelector('#phone-panel input')"));
  await type('#phone-panel input', 'what\u2019s this', '#phone-panel .phone-part-type button');
  await waitFor('the line to reach the game', () => evaluate('Boolean(window.phoneTyped)'));
  assert.equal(await evaluate('window.phoneTyped'), "what's this", 'a phone\'s curled apostrophe reaches the game plain');
  await type('#phone-panel input', 'inventory', '#phone-panel .phone-part-type button');
  await sees('the answer to a typed line', '#phone-panel .phone-log:last-child', 'Operator: "Your pockets are empty');
  assert.equal(await evaluate("document.querySelector('#phone-panel input').value"), '', 'the field is empty after Send');
  console.log('ok  phone: a typed command is answered');

  // A text-first page reads as it is; its menu has only the picture to be on, so the panel has it.
  await open('paper-kingdom.html', "document.querySelector('#turns .reply')");
  await sees('the transcript', '#turns .reply');
  await type('#command', 'inventory', '#command-form button');
  await waitFor('the typed turn', () => evaluate("document.querySelectorAll('#turns .command').length === 1"));
  await tap('#controls button', 'Menu');
  await tap(button, 'Help');
  await sees('help for a game that is typed', '#phone-panel .phone-note', 'Type what you want');
  await fits('a text game menu');
  await tap(button, 'Back');
  await tap(button, 'Resume');
  await waitFor('the panel to close', () => evaluate("document.querySelector('#phone-panel').getClientRects().length === 0"));
  console.log('ok  phone: a text-first game types and has its menu by touch');

  // Held sideways the picture can be read, but a finger still has no keyboard for it.
  await phone(true, 812, 375);
  await open('signal-47.html', `document.querySelector('#stage').getBoundingClientRect().width > 720 && ${find(button, 'Continue')}`);
  await tap(button, 'Continue');
  await sees('the last save', '#phone-panel .phone-log', '[Game restored.]');
  await type('#phone-panel input', 'inventory', '#phone-panel .phone-part-type button');
  await sees('the answer to a line typed sideways', '#phone-panel .phone-log:last-child', 'Operator: "Your pockets are empty');
  await fits('a phone held sideways');
  console.log('ok  phone: a phone held sideways types too');

  // With a mouse and a wide screen the picture can be read, and the page is as it was.
  await phone(false);
  await open('signal-47.html', "document.querySelector('#controls button:not(#sound)')");
  await evaluate("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }))");
  assert(!await evaluate("document.querySelector('#phone-panel')?.getClientRects().length"), 'the phone panel shows on a wide screen');
  console.log('ok  phone: a wide screen has no panel');

  // A log fades unless its script says it stays (P76-06), so the page has a switch for it. The
  // developer HUD always shows the log; the switch goes then, whatever `display` a page gives
  // its buttons.
  await evaluate("document.head.insertAdjacentHTML('beforeend', '<style>button { display: inline-flex }</style>')");
  await sees('the log switch', '#controls button', 'Log: on');
  await tap('#controls button', 'Log: on');
  await sees('the log to be off', '#controls button', 'Log: off');
  await evaluate("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'l', bubbles: true }))");
  await sees('L to bring the log back', '#controls button', 'Log: on');
  // A player who types "look" before pressing Enter keeps the log (D-389).
  await evaluate("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'l', bubbles: true }))");
  assert(await evaluate(`Boolean(${find('#controls button', 'Log: on')})`), 'L hid the log where a player types');
  await tap('#controls button', 'Log: on');
  await tap('#controls button', 'Log: off');
  await sees('the log to be back', '#controls button', 'Log: on');
  await evaluate("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'F8', bubbles: true }))");
  await waitFor('the log switch to go', () => evaluate(`!${find('#controls button', 'Log')}`));
  console.log('ok  page: a fading log has a switch, and none under the developer HUD');
}

module.exports = { checkPhone };
