# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51 through 64, Phase 66, and the completed items of 42 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor.

What recent phases taught:
- Phase 34 (loose ends): deferrals inside finished items were real work, and each browser deck exposed host gaps (startup routines, lock-aware walks, typed command bars).
- Phase 35 (original proofs): rewrites go fastest from an approved draft keeping mechanics intact; renaming exposed name collisions and host gaps.
- Phase 36 (one presentation): unifying desktop and browser on one 1280x720 canvas isolated all remaining differences to host plumbing.
- Phase 38: retiring source names and preserving serialized files require separate compatibility rules.
- Phase 39: input limits need boundary tests, and a CI pin needs a generated project built against the exact tag.
- Phase 40: authoring tools stay in sync when the editor grammar comes from the lexer and CI runs the tutorial itself.
- Phase 41: a synthetic load shows scaling costs, while a reference game shows whether they justify changing the engine.
- Phase 45: values, red lines, dilemmas, drift, and appeals compose as facts and declarations with no new runtime state; browser pages and smoke checks must rebuild alongside engine changes.
- Phase 47 (BeSpoke Studio): checked, minimal text edits preserve untouched bytes byte for byte; language gaps went in before editors, and hand testing still caught UI state issues.
- Phase 48 (the 1.0 freeze): freezing syntax and tagged binary sections works when a standalone conformance suite pins every rule.
- Phase 49 (classic parser adventures): parser games exposed rules that assumed a walking player; each fix belonged in facts or the host kit, not in a proof.
- Phase 50 (every demo in the Studio): demo Zig hooks catalogued what the language lacked; moving art and rules into scripts let one source drive desktop, showcase, and Studio.
- Phase 51 (Studio window management): z-index raising keeps pointer events intact, separate pre-tile bounds make restore exact, and reload layout tests catch state drift early.
- Phase 52 (Studio Art Editor): gating every tool, warp, stamp, and layer composite through one pixel/palette check keeps PNGs valid under `bespoke check`, while display-only cycling stays separate from author palettes.
- Phases 53 and 54 (FM and SID synthesis): data-only patch banks and integer phase/filter math plug cleanly into the MML clock without perturbing `@0`..`@7` chiptune goldens or 1.0 `.bspk` compatibility.
- Phase 55 (Music Tracker): fixed-step quantization with explicit refusal of free-form MML preserves byte-exact scripts under live pattern editing and AudioWorklet audition.
- Phase 56 (classic parser ergonomics and world-model depth): pronouns, replay, multi-object clauses, trait-based world state, room pre-action hooks, and GWIM/orphan merging compose cleanly on flat facts in `src/command.zig` and `src/host.zig` with zero save-format changes and full script override precedence.
- Phase 57 (scenario-craft hooks, sensory verbs, and cross-room scope): post-command room hooks (`AfterAct`), cross-room scenery (`VisibleFrom`), built-in sensory/posture verbs, opt-in absent-object cues (`NotHere`), and inventory-diff pronoun sync extend classic scenario craft cleanly without altering `D-214`, `BSP1`, or `BSV1`.
- Phase 58 (a featured text adventure): writing a whole game against the spec found the spec's untrue promises (Q-035); making the engine keep them beat rewording them.
- Phase 59 (adventure-engine authoring forms): one-line forms (`respond`, regions, `hands off`, `game over`) replaced 146 handlers; a form that only says a line belongs in data, and who speaks it was the one real choice (D-276).
- Phase 60 (motion and depth): each form split cleanly into presentation (layers' `behind`, scalers, loops, walk-area clicks) and a minimum of world state (`#SteppedIn`, `Faces`, the walker's spot), and only the world state touched saves; a showcase scene needed repainting before depth could show at all.
- Phase 61 (the forms in more games): each real scene found engine work before it could be painted (footprints, floors in the world, shut marks, waiting walkers, search cost); in a painted room, a free-standing block needs room for a crowd behind it, and every mark needs a walkway that clears the no-go footprints.
- Phase 62 (SCUMM-inspired scene forms): each form came apart into a fact a save keeps (`AreaShut`, `Shaded`, `Palette`) and motion the window draws, and each rode in an optional section an older reader skips.
- Phase 63 (interactive music): keeping the music's position in world facts, a fixed second of music per tick, let saves, rewinds, and the synthesizer agree on every mark; the showcase still had to be passed by ear.
- Phase 64 (floors, wide rooms, and staging): the larger systems fit as facts of one `Camera` entity and as the click's own walk; only `act`, which waits on a walk, needed new opcodes.
- Phase 66 ([demo parity](docs/archive/ROADMAP_2026_12.md#phase-66-demo-parity-and-polish)): a build and one smoke interaction can pass while a guided button hides a missing player action. Check a lasting outcome through each host’s controls.

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 65: Smooth Motion

Goal (maintainer, 2026-12-08): people and the camera move smoothly between ticks, as presentation only (D-312).

- [x] P65-01 Smooth motion between ticks (D-312): the window draws each walker and the camera a tick behind, partway between the last two ticks by the fraction of the interval passed; the desktop session supplies the fraction and browser pages pass it through `wasm_set_tick_progress`; snaps for scene changes, rewinds, loads, and moves longer than a walker's speed; clicks read the drawn positions. Offscreen renders and goldens draw the tick's own positions. Update the bundled pages (`bespoke init`, proof pages, Studio, Harbour and the three game pages) to pass the fraction, and check walks and a camera follow in Chrome.

## Phase 67: Breaking Known Limitations

Goal (maintainer, 2026-12-08): resolve the remaining actionable limitations listed in README.md while keeping 1.x `.bspk` and `.sav` compatibility, static manual (`D-047`), manual showcase upload (`D-074`), and deferred Windows (`P42-07`, `D-143`) intact.

- [ ] P67-01 Bound one-shot `when` rule bodies (amends D-161, D-170): sort matching rows in canonical name order (reusing `row_before` in `src/vm.zig`), bind the first row's trigger variables for the body, and keep the single fired flag with no `.bspk` or `.sav` format change. Record the decision in `docs/DECISIONS.md` and add conformance tests.
- [ ] P67-02 Falling and expiry edges for `when each` (amends D-186): lift the rising-only check in `src/compiler/parser.zig` so `when each ... stops being` and `forgets` diff `prev_set` minus `now_set` in `evaluate_each` and run departed rows in canonical name order, reusing the existing saved `rows` state. Record the decision in `docs/DECISIONS.md` and add conformance tests.
- [ ] P67-03 Multi-enforcer societies (`src/society.zig`): add `enforcer: bool = false` on `Member` (and settle whether `Config.enforcer: ?usize` stays as shorthand or retires in `docs/API.md`), route broadcasters toward the nearest unaware enforcer (roster order breaks ties), let any enforcer who learns a rumor issue a warrant and pursue, and clear stale warrants on other enforcers once `arrested` holds. Preserve single-enforcer behavior and add unit tests.
- [ ] P67-04 Windowed desktop runs for The Word Foundry and The Cinder Table (`proofs/word_foundry.zig`, `proofs/cinder_table.zig`, `proofs/main.zig`): add `run_interactive` using the `Session`, `PACKAGE`, command bar, and script button plumbing their browser decks already use so all nineteen proofs run windowed on desktop.
- [ ] P67-05 Automate Studio non-FSA file pickers and narrow-viewport touch checks (`tools/studio_smoke.js`, `docs/runbooks/studio-hand-test.md`): stub `showOpenFilePicker` and `showSaveFilePicker` as absent to verify `<input type="file">` load and blob download export, add narrow-viewport pointer and touch flows in the Paint and Room editors, and trim `docs/runbooks/studio-hand-test.md` to OS-native File System Access permission dialogs.
- [ ] P67-06 Single-command showcase and Studio rebuild plus `README.md` cleanup: add one rebuild entrypoint (`zig build site` or `tools/rebuild_site.py`) that runs `zig build wasm wasm-proofs studio harbour`, packs `sunken-vault`, `signal-47`, and `paper-kingdom`, and runs `build_site.py` and `build_studio.py` in order; update `README.md` to remove resolved limitations, move showcase roster and build notes out of Known Limitations, and keep `D-047`, `D-074`, and `D-143` stated accurately.

## Phase 68: Stage UI, Sidekicks, and Dialogue Staging

Goal (maintainer, 2026-12-09): add script-driven stage UI control, dynamic sidekicks, and mid-dialogue staging while keeping 1.x `.bspk` and `.sav` compatibility intact.

- [x] P68-01 Replaceable verb bar (D-319): declare named verb sets (`verbset <Name>:`) with targeted `verb <Cue>: "<Label>" [word "<Phrase>"] [at range]` entries, switched by the unary world fact `Verbs(<Name>)` (forgetting `Verbs` restores the stock 5-verb bar). Carry in optional `VRBS` package section; render and dispatch identically on desktop SDL and browser Wasm hosts with zero save-format change.
- [x] P68-02 Script-controlled stage HUD visibility and modal screens (D-320): let scripts hide and restore the stock verb/inventory/scrubber chrome by `HudHidden(<Scene>)` so full-backdrop screens (card indexes, terminals, turn-based minigames) run cleanly inside the engine.
- [x] P68-03 Dynamic party membership (D-321): allow adding and removing characters from the active `party` portrait bar via `InParty(<Character>)` so sidekicks can join and leave mid-game.
- [x] P68-04 Actor-as-tool `USE` (`Use Max on X`, D-322): allow a standing character marked `Usable(<Actor>)` to be selected as the first operand of a two-object point-and-click `USE <Actor> ON <Target>`, matching parser mode.
- [x] P68-05 Mid-dialogue staging statements in `dialogue` blocks (D-323): allow a bounded set of staging actions (`wait`, `animate`, `act`, `fire`, `shake screen`) inside `dialogue <Name>:` blocks while keeping Studio's Dialogue editor round-trippable.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
