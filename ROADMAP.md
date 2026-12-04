# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51, 52, completed items of 42, core items of Phases 53 through 55, and Phases 56 and 57 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor; Phases 53 through 55 retain only optional patch-extension items.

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

## Phase 58: A Featured Text Adventure

Goal (maintainer, 2026-12-04): a text-only demo that is a fully playable parser adventure in the classic mould, built on the Phase 56 and 57 world model, featured on the showcase and openable in the Studio.

- [x] P58-01 Settle fired cues in a turn (D-270). In a turn-clock game every host ticks again, up to `host.MAX_SETTLE_TICKS`, while the last tick queued cue handlers, so a move's `fire Surveys(Hero)` describes the new room in the same turn. `host.turn_unsettled`, `Session.advance`, `WasmRuntime.step_tick`, the headless and window loops, and the text template's test helper share the rule; a loaded or rewound game starts settled.
- [x] P58-02 The Paper Kingdom (`scenarios/paper_kingdom/`): fourteen rooms, five treasures, fifteen points with ranks, darkness and light, containers, supporters, wearables, scenery seen from other rooms, four characters, hints, and a 73-move walkthrough. Native tests, a Wasm transcript golden, and a Chrome play-through (`tools/build_paper_kingdom.py`).
- [x] P58-03 `site/paper-kingdom.html`: a paper-styled text page with a status line (room, score, moves), room headings, command history, hints, and sound; featured on the showcase homepage (a hero button, a nav link, and a screenshot that opens the game in a new tab) and exported by `tools/deploy_site.py`. Signal 47's homepage frame becomes a screenshot the same way, so the homepage runs no engine; `tools/capture_shots.js` retakes both into `site/shots/`.
- [x] P58-04 The Paper Kingdom opens in the Studio as its 29th example.
- [x] P58-05 The engine keeps the spec's promises (Q-035, D-271): a lone `!` is `not`; cue guards and `when` rules join facts with `and` or commas and negate any of them (a new required `NGRD` package section, written only when used); `if` takes `else:`; a bare `stop` ends a routine; `wait N` needs no `ticks`; `routine Name:` belongs to the Scene. The P57-05 pattern examples compile and run as written (one wrong `At(Hero, ...)` guard now reads `Here(...)`), with conformance cases in `tests/conformance/d271-negation-and-else/` and the `format-1-negation.bspk` fixture.

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
