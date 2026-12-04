# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51, 52, completed items of 42, core items of Phases 53 through 55, and Phase 56 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor; Phases 53 through 55 retain only optional patch-extension items.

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

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.

## Phase 57: Scenario-Craft Hooks, Sensory Verbs, and Cross-Room Scope

Goal: translate the generalizable scenario-craft mechanisms from the `P56-06` study into orthogonal engine hooks, cross-room scope, built-in sensory/turn verbs, and authoring documentation on BeSpoke's flat-fact spine (`src/command.zig`, `src/host.zig`, `docs/script_spec.md`) with zero `.bspk` or `.sav` format changes.

- [x] P57-01 Post-command room hook (`AfterAct`): fire `AfterAct(actor, room [, target])` after a resolved typed command completes (parallel to ZIL `M-END`), enabling room-end escalations, first-turn scene triggers, and post-action transitions without polling.
- [ ] P57-02 Multi-room scenery and landmarks (`VisibleFrom`): extend `Scope` discovery to include entities linked via `VisibleFrom(entity, room)` so shared doors, windows, and distant landmarks exist as one entity visible across multiple rooms (parallel to ZIL `LOCAL-GLOBALS`).
- [ ] P57-03 Built-in sensory, turn-pass, and posture verbs: add canonical parser frames and default handlers for `Waits` (`wait`, `z`), `Listens` (`listen`, `listen to <thing>`), `Smells` (`smell`, `smell <thing>`), and posture commands (`sit`, `stand`, `lie`).
- [ ] P57-04 Absent-object hook (`NotHere`) and pronoun continuity: fire a script-overridable `NotHere(actor, room, target)` cue when a typed command names a known world entity outside current `Scope` before falling back to `"You can't see any such thing."`, and keep `it` (`last_target`) synced when built-in or scripted events transfer items.
- [ ] P57-05 Classic scenario-craft authoring patterns: document idiomatic BeSpoke patterns in `docs/script_spec.md` for timed escalating countdowns (`wait N` routines + `AfterAct`), bounded conversational/follow windows (`for N ticks` expiring facts), posture/impairment gating (`BeforeAct` + `where`), dynamic room descriptions (`on cue Surveys`), and multi-component physical puzzle chains.
