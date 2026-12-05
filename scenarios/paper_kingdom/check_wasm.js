// Node Wasm check for The Paper Kingdom (P58-02). Plays walkthrough.txt through the browser
// module, one command per turn as the page submits them, and compares the whole transcript
// with golden.txt. The golden is the browser's own text, so a change to the script's prose or
// to how a turn settles (D-270) shows up here as a reviewable diff.
//
//   node check_wasm.js <paper_kingdom.wasm> <walkthrough.txt> <golden.txt> [--update]
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

const [wasmPath, walkPath, goldenPath] = process.argv.slice(2, 5);
const update = process.argv.includes('--update');
const mod = new WebAssembly.Module(fs.readFileSync(wasmPath));
const enc = new TextEncoder();
const dec = new TextDecoder();

function makeGame() {
  const w = new WebAssembly.Instance(mod, {}).exports;
  w.wasm_init(0, 42, 0);
  const drain = () => {
    const len = w.game_text_len();
    if (!len) return [];
    const text = dec.decode(new Uint8Array(w.memory.buffer, w.game_text_ptr(), len));
    w.game_text_clear();
    // The heading mark (U+0001) becomes "## " here, so the golden reads as plain text.
    return text.trimEnd().split('\n').filter(Boolean).map((l) => l.replace(/^\u0001/, '## '));
  };
  const submit = (line) => {
    const bytes = enc.encode(line);
    new Uint8Array(w.memory.buffer, w.wasm_query_ptr(), bytes.length).set(bytes);
    w.wasm_submit_command(bytes.length);
    return drain();
  };
  return { w, drain, submit };
}

// 1. The walkthrough wins with every point, and its transcript matches the golden.
{
  const { w, drain, submit } = makeGame();
  assert.equal(w.game_has_picture(), 0, 'a text-only game shows no picture');
  const out = drain();
  assert(out.includes('## The Workbench'), 'the opening describes the first room in the same turn');
  const commands = fs.readFileSync(walkPath, 'utf8').split('\n')
    .map((l) => l.trim()).filter((l) => l && !l.startsWith('#'))
    .map((l) => l.replace(/^\d+\s+/, ''));
  for (const c of commands) {
    out.push('> ' + c);
    out.push(...submit(c));
  }
  out.push(`[score ${w.game_score()}, turns ${w.game_turn_count()}]`);
  assert.equal(w.game_score(), 15, 'the walkthrough scores every point');
  const text = out.join('\n') + '\n';
  if (update) {
    fs.writeFileSync(goldenPath, text);
    console.log(`wrote ${goldenPath}`);
  } else {
    const golden = fs.readFileSync(goldenPath, 'utf8');
    if (text !== golden) {
      const a = golden.split('\n');
      const b = text.split('\n');
      let i = 0;
      while (i < a.length && a[i] === b[i]) i++;
      fs.writeFileSync(goldenPath.replace(/\.txt$/, '.actual.txt'), text);
      assert.fail(`transcript differs from golden at line ${i + 1}:\n  golden: ${a[i]}\n  actual: ${b[i]}\n(rerun the builder with --update-golden for an intended change)`);
    }
  }
  // The win ends the game (D-275): a line asks for an ending, UNDO takes back the winning
  // move, and RESTART asks the page to reload.
  const turns = w.game_turn_count();
  assert.deepEqual(submit('look'), ['Would you like to RESTART, or UNDO your last move?']);
  assert.equal(w.game_turn_count(), turns, 'a line after the end takes no turn');
  assert.deepEqual(submit('undo'), ['[Previous turn undone.]']);
  assert.equal(w.game_turn_count(), turns - 1, 'UNDO takes back the winning move');
  assert.match(submit('read card').join('\n'), /You have been unfolded/);
  assert.equal(w.game_restart_requested(), 0);
  submit('restart');
  assert.equal(w.game_restart_requested(), 1, 'RESTART asks the page to reload');
}

// 2. A move describes the room it reaches in the same turn (D-270), and a refusal takes none.
{
  const { w, drain, submit } = makeGame();
  drain();
  const turns = w.game_turn_count();
  assert.match(submit('xyzzy').join('\n'), /don't know the word/);
  assert.equal(w.game_turn_count(), turns, 'an unknown word takes no turn');
  const moved = submit('west');
  assert(moved.includes('## The Edge of the Bench'), 'west describes the bench edge at once');
  assert.equal(w.game_turn_count(), turns + 1, 'a move is one turn, however many ticks it settles');
  assert.match(submit('jump').join('\n'), /decide, firmly, not to/);
}

// 3. In the dark gap the silverfish see you off, and nothing can be lost there.
{
  const { drain, submit } = makeGame();
  drain();
  submit('west');
  submit('west');
  const dark = submit('west');
  assert(dark.join('\n').includes('pitch dark'));
  assert.match(submit('z').join('\n'), /many-legged/);
  const fled = submit('z').join('\n');
  assert.match(fled, /scramble out of the gap/);
  assert(fled.includes('## The Shelf Ledge'));
}

// 4. A hint is offered from the start.
{
  const { w, drain } = makeGame();
  drain();
  const len = w.wasm_hint(1);
  assert(len > 0, 'a hint is available');
}

console.log('The Paper Kingdom wasm check passed.');
