// Drives bespoke-studio.wasm the way the page does (P47-01): files in as raw bytes, one check,
// JSON out. Positions match `bespoke check` on the same files (yard.bespoke:6:1 below).
// Run after `zig build studio`:  node studio/check_wasm.js zig-out/bin/bespoke-studio.wasm
'use strict';
const fs = require('fs');
const path = require('path');

function fail(message) {
  console.error(`FAIL ${message}`);
  process.exit(1);
}

async function main() {
  const wasmPath = process.argv[2];
  if (!wasmPath) fail('usage: node studio/check_wasm.js <bespoke-studio.wasm>');
  const { instance } = await WebAssembly.instantiate(fs.readFileSync(wasmPath), {});
  const x = instance.exports;
  const enc = new TextEncoder();

  function put(bytes) {
    const ptr = x.studio_alloc(bytes.length || 1);
    if (!ptr) fail('studio_alloc returned null');
    new Uint8Array(x.memory.buffer, ptr, bytes.length).set(bytes);
    return [ptr, bytes.length || 1, bytes.length];
  }
  function add(path, text) {
    const p = put(enc.encode(path));
    const d = put(typeof text === 'string' ? enc.encode(text) : text);
    const ok = x.studio_add_file(p[0], p[2], d[0], d[2]);
    x.studio_free(p[0], p[1]);
    x.studio_free(d[0], d[1]);
    return ok;
  }
  function check(main) {
    const p = put(enc.encode(main));
    const status = x.studio_check(p[0], p[2]);
    x.studio_free(p[0], p[1]);
    const bytes = new Uint8Array(x.memory.buffer, x.studio_result_ptr(), x.studio_result_len());
    return { status, result: JSON.parse(new TextDecoder().decode(bytes)) };
  }

  const yard = 'scene Yard:\n  cast: Walker\n  marks: Gate, Well\n\nroutine Stroll(Walker):\n  walk Walker to Well\n';
  x.studio_reset();
  add('scripts/main.bespoke', 'include "scripts/rooms/yard.bespoke"\n');
  add('scripts/rooms/yard.bespoke', yard);
  let r = check('scripts/main.bespoke');
  if (r.status !== 1 || !r.result.valid || r.result.scenes !== 1) fail(`valid project: ${JSON.stringify(r)}`);
  console.log('ok  a project with an include checks valid');

  add('scripts/rooms/yard.bespoke', 'scene Yard:\n  cast: Walker\n\nroutine Stroll(Walker):\n  walk Walker to\n');
  r = check('scripts/main.bespoke');
  if (r.status !== 0 || r.result.valid) fail(`broken include must fail: ${JSON.stringify(r)}`);
  if (r.result.file !== 'scripts/rooms/yard.bespoke' || r.result.line !== 6 || r.result.column !== 1 || r.result.kind !== 'UnexpectedToken') {
    fail(`diagnostic must name the included file and line: ${JSON.stringify(r.result)}`);
  }
  console.log(`ok  a broken include names ${r.result.file}:${r.result.line} (${r.result.kind})`);

  x.studio_reset();
  add('scripts/main.bespoke', 'include "../secret.bespoke"\n');
  add('secret.bespoke', yard);
  r = check('scripts/main.bespoke');
  if (r.result.valid || !/Outside/.test(`${r.result.kind} ${r.result.message}`)) {
    fail(`a path outside the script folder must be refused by name: ${JSON.stringify(r.result)}`);
  }
  console.log('ok  an include outside the script folder is refused');

  x.studio_reset();
  r = check('scripts/main.bespoke');
  if (r.result.kind !== 'MainScriptMissing') fail(`missing main: ${JSON.stringify(r.result)}`);
  if (add('../escape.bespoke', 'x')) fail('the table must refuse a path with ..');
  console.log('ok  a missing main script is a diagnostic; unclean paths are refused');

  // PNG art (D-193, D-256): The Sunken Vault checks valid both as the scenario folder sits in the
  // repository and as tools/build_sunken_vault.py lays out its generated project (script in
  // scripts/, images in art/ at the project root), and fails as `bespoke check` does when an image is missing.
  const vault = path.join(__dirname, '..', 'scenarios', 'sunken_vault');
  const pngs = fs.readdirSync(path.join(vault, 'art')).filter((n) => n.endsWith('.png')).sort();
  for (const [main, dir] of [['main.bespoke', 'art'], ['scripts/main.bespoke', 'art']]) {
    x.studio_reset();
    add(main, fs.readFileSync(path.join(vault, 'main.bespoke')));
    for (const n of pngs) add(`${dir}/${n}`, fs.readFileSync(path.join(vault, 'art', n)));
    r = check(main);
    if (!r.result.valid) fail(`Sunken Vault at ${main}: ${JSON.stringify(r.result)}`);
  }
  console.log(`ok  PNG art decodes: The Sunken Vault checks valid in place and as generated, ${pngs.length} images (${r.result.scenes} scenes)`);
  x.studio_reset();
  add('main.bespoke', fs.readFileSync(path.join(vault, 'main.bespoke')));
  for (const n of pngs.slice(1)) add(`art/${n}`, fs.readFileSync(path.join(vault, 'art', n)));
  r = check('main.bespoke');
  if (r.result.valid || r.result.file !== 'main.bespoke' || !/cannot read "art\/cistern.png" \(FileNotFound\)/.test(r.result.message)) {
    fail(`a missing image must fail as bespoke check does: ${JSON.stringify(r.result)}`);
  }
  console.log(`ok  a missing image reports main.bespoke:${r.result.line}:${r.result.column} FileNotFound, as bespoke check does`);

  // Repeated checks must not grow memory without bound: the compiler's arena is freed per check.
  x.studio_reset();
  add('main.bespoke', yard);
  check('main.bespoke');
  const before = x.memory.buffer.byteLength;
  for (let i = 0; i < 40; i += 1) check('main.bespoke');
  const after = x.memory.buffer.byteLength;
  if (after > before + 16 * 1024 * 1024) fail(`memory grew from ${before} to ${after} over 40 checks`);
  console.log(`ok  40 checks hold memory at ${Math.round(after / 1048576)} MiB`);

  // P53-03: build scenarios/scripts/fm_concert.bespoke and verify deterministic FM audio in bespoke-play.wasm.
  const playWasmPath = path.join(path.dirname(wasmPath), 'bespoke-play.wasm');
  const playBytes = fs.readFileSync(playWasmPath);
  const playMod = new WebAssembly.Module(playBytes);
  const fmSource = fs.readFileSync(path.join(__dirname, '..', 'scenarios', 'scripts', 'fm_concert.bespoke'), 'utf8');

  function buildPkg(source) {
    x.studio_reset();
    add('main.bespoke', source);
    const p = put(enc.encode('main.bespoke'));
    const status = x.studio_build(p[0], p[2]);
    x.studio_free(p[0], p[1]);
    if (status !== 1) {
      const errBytes = new Uint8Array(x.memory.buffer, x.studio_result_ptr(), x.studio_result_len());
      fail(`studio_build failed: ${new TextDecoder().decode(errBytes)}`);
    }
    return new Uint8Array(x.memory.buffer, x.studio_package_ptr(), x.studio_package_len()).slice();
  }

  function renderPlayAudio(pkgBytes) {
    const px = new WebAssembly.Instance(playMod, {}).exports;
    const ptr = px.play_alloc(pkgBytes.length);
    if (!ptr) fail('play_alloc returned null');
    new Uint8Array(px.memory.buffer, ptr, pkgBytes.length).set(pkgBytes);
    px.wasm_init(0, 42, 0);
    px.wasm_step_tick();
    if (px.wasm_audio_sample_rate() !== 44100) {
      fail(`unexpected wasm_audio_sample_rate: ${px.wasm_audio_sample_rate()}`);
    }
    const framesPerBuf = 4096;
    const out = new Int16Array(4 * 2 * framesPerBuf);
    for (let b = 0; b < 4; b += 1) {
      const aPtr = px.wasm_audio_render(framesPerBuf);
      const chunk = new Int16Array(px.memory.buffer, aPtr, 2 * framesPerBuf);
      out.set(chunk, b * 2 * framesPerBuf);
    }
    return out;
  }

  const fmPkg = buildPkg(fmSource);
  const pcmA = renderPlayAudio(fmPkg);
  const pcmB = renderPlayAudio(fmPkg);
  let energy = 0;
  for (let i = 0; i < pcmA.length; i += 1) {
    if (pcmA[i] !== pcmB[i]) fail(`FM Wasm audio non-deterministic at sample ${i}: ${pcmA[i]} !== ${pcmB[i]}`);
    energy += Math.abs(pcmA[i]);
  }
  if (energy === 0) fail('FM Wasm audio rendered silence');

  const chipPkg = buildPkg(fmSource.replace(/@f[0-7]/g, '@1'));
  const pcmChip = renderPlayAudio(chipPkg);
  let diffs = 0;
  for (let i = 0; i < pcmA.length; i += 1) {
    if (pcmA[i] !== pcmChip[i]) diffs += 1;
  }
  if (diffs === 0) fail('FM Wasm audio matched chiptune-only control');
  console.log(`ok  bespoke-play.wasm FM audio deterministic (energy ${energy}, ${diffs} samples distinct from @1)`);

  // P54-03: build scenarios/scripts/sid_concert.bespoke and verify deterministic SID audio in bespoke-play.wasm.
  const sidSource = fs.readFileSync(path.join(__dirname, '..', 'scenarios', 'scripts', 'sid_concert.bespoke'), 'utf8');
  const sidPkg = buildPkg(sidSource);
  const sidA = renderPlayAudio(sidPkg);
  const sidB = renderPlayAudio(sidPkg);
  let sidEnergy = 0;
  for (let i = 0; i < sidA.length; i += 1) {
    if (sidA[i] !== sidB[i]) fail(`SID Wasm audio non-deterministic at sample ${i}: ${sidA[i]} !== ${sidB[i]}`);
    sidEnergy += Math.abs(sidA[i]);
  }
  if (sidEnergy === 0) fail('SID Wasm audio rendered silence');

  const sidChipPkg = buildPkg(sidSource.replace(/@s[0-7]/g, '@1').replace(/A-?\d+(?:,-?\d+)?/g, ''));
  const sidChipPcm = renderPlayAudio(sidChipPkg);
  let sidDiffs = 0;
  for (let i = 0; i < sidA.length; i += 1) {
    if (sidA[i] !== sidChipPcm[i]) sidDiffs += 1;
  }
  if (sidDiffs === 0) fail('SID Wasm audio matched chiptune-only control');
  console.log(`ok  bespoke-play.wasm SID audio deterministic (energy ${sidEnergy}, ${sidDiffs} samples distinct from @1)`);

  // P70-03: verify bespoke-play.wasm Stage UI & sidekick inspection/toggle exports.
  const stageSource = [
    'scene Pier:', '  cast: Rosa, Joey, Clerk', '  marks: Steps, Bench', '',
    'party Rosa, Joey', '',
    'verbset Spirits:', '  verb Attunes: "Attune" word "attune with" at range', '  verb Releases: "Release"', '',
    'room Pier:', '  mark Steps at 80 120', '  mark Bench at 180 120', '',
    'routine Idle(Rosa):', '  wait 1 ticks', '',
  ].join('\n');
  const stagePkg = buildPkg(stageSource);
  const spx = new WebAssembly.Instance(playMod, {}).exports;
  const sPtr = spx.play_alloc(stagePkg.length);
  if (!sPtr) fail('play_alloc returned null for stage test');
  new Uint8Array(spx.memory.buffer, sPtr, stagePkg.length).set(stagePkg);
  spx.wasm_init(0, 7, 0);
  spx.wasm_step_tick();
  function readPlayStage() {
    const n = spx.play_stage();
    if (!n) fail('play_stage returned 0');
    return JSON.parse(new TextDecoder().decode(new Uint8Array(spx.memory.buffer, spx.play_stage_ptr(), n)));
  }
  function toggleStage(kind, name) {
    const b = enc.encode(name || '');
    const ptr = spx.play_toggle_ptr();
    new Uint8Array(spx.memory.buffer, ptr, b.length).set(b);
    if (!spx.play_stage_toggle(kind, ptr, b.length)) fail(`play_stage_toggle(${kind}, ${JSON.stringify(name)}) returned 0`);
    return readPlayStage();
  }
  let st = readPlayStage();
  if (st.scene !== 'Pier' || st.player !== 'Rosa' || st.hud_hidden || st.active_verbset !== '' || st.verbsets.length !== 1) {
    fail(`unexpected initial play_stage: ${JSON.stringify(st)}`);
  }
  st = toggleStage(0, 'Spirits');
  if (st.active_verbset !== 'Spirits' || !st.verbsets[0].active) fail(`Verbs toggle on failed: ${JSON.stringify(st)}`);
  st = toggleStage(0, '');
  if (st.active_verbset !== '') fail(`Stock bar restore failed: ${JSON.stringify(st)}`);
  st = toggleStage(1, '');
  if (!st.hud_hidden) fail(`HudHidden toggle on failed: ${JSON.stringify(st)}`);
  st = toggleStage(1, '');
  if (st.hud_hidden) fail(`HudHidden toggle off failed: ${JSON.stringify(st)}`);
  st = toggleStage(3, 'Joey');
  if (st.player !== 'Joey') fail(`Switch to Joey failed: ${JSON.stringify(st)}`);
  st = toggleStage(2, 'Joey');
  const joey = st.actors.find((a) => a.name === 'Joey');
  if (st.player !== 'Rosa' || !joey || joey.in_party) fail(`InParty removal + reconcile failed: ${JSON.stringify(st)}`);
  st = toggleStage(4, 'Joey');
  st = toggleStage(5, 'Joey');
  if (st.selected_tool !== 'Joey') fail(`Usable tool selection failed: ${JSON.stringify(st)}`);
  st = toggleStage(5, 'Joey');
  if (st.selected_tool !== '') fail(`Usable tool clear failed: ${JSON.stringify(st)}`);
  console.log('ok  bespoke-play.wasm Stage UI & sidekick toggles (P70-03) passed');
}

main().catch((err) => fail(err.stack || err.message));
