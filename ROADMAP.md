# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51 through 71 and 73 and the completed items of 42 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor.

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
- Phase 65 ([smooth motion](docs/archive/ROADMAP_2026_12.md#phase-65-smooth-motion)): drawing a tick behind keeps interpolation purely presentational across native and Wasm hosts while snaps and tick resets prevent stale slides when paused or jumping.
- Phase 67 ([breaking known limitations](docs/archive/ROADMAP_2026_12.md#phase-67-breaking-known-limitations)): deterministic canonical ordering lets rising/expiry one-shot `when` rules bind rows and `when each` fire on departing edges without breaking saved rule state, while one rebuild entrypoint keeps every showcase surface aligned.
- Phase 68 ([stage UI, sidekicks, and dialogue staging](docs/archive/ROADMAP_2026_12.md#phase-68-stage-ui-sidekicks-and-dialogue-staging)): world facts (`Verbs`, `HudHidden`, `InParty`, `Usable`) and an optional `VRBS` section express custom verb bars, modal scenes, sidekick rosters, and actor tools across desktop and Wasm with zero save-format changes.
- Phase 69 ([musical draft extensions](docs/archive/ROADMAP_2026_12.md#phase-69-musical-draft-extensions-and-loom-ergonomics)): resolving constrained randomized drafts at startup into `#DraftNotes` world facts and routing feedback modes, motifs, and `Portrait` insets cleanly through `RenderFrame` keeps 7-note goldens and `BSV1` saves untouched.
- Phase 70 ([Studio authoring ergonomics](docs/archive/ROADMAP_2026_12.md#phase-70-studio-authoring-ergonomics-for-18-and-19-forms)): non-destructive Play/Room inspection toggles and byte-exact structured line emitters let Studio surface depth, interactive music, sidekick/stage UI, and mid-dialogue staging without inventing separate file formats.
- Phase 71 ([Signal 47 expansion](docs/archive/ROADMAP_2026_12.md#phase-71-signal-47-expansion-18-and-19-engine-showcase)): the flagship game stayed pure `.bespoke` under the page budget by using each 1.8 and 1.9 form where the story needed it; the budget (D-306, D-341) was the real design constraint.
- Phase 73 ([script readability](docs/archive/ROADMAP_2026_12.md#phase-73-script-readability)): a review of the reference scripts and a real jam game found the language straying from stage directions in places the spec called fine; fixes went in as additions under the 1.0 freeze (D-173), each choosing between a warning, a new form, and a preferred spelling, and the cost of a new opcode or required section was always that older engines refuse the package by name, never run it wrongly.

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 72: External Jam Game in BeSpoke

Goal (maintainer, 2026-12-10): build and ship a standalone jam-scale game strictly as an external user via `bespoke init` and BeSpoke Studio to test real authoring ergonomics end to end.

- [x] P72-01 External project bootstrap (done 2026-12-11 in `../bespoke_jam/`, on the `v1.11.0` pin): scaffold a fresh repository with `bespoke init` pinned to the published engine release tag (`v1.9.0`+), exercising multi-file `include` layout, PNG asset imports, and Studio disk folder editing.
- [x] P72-02 Complete jam game build and release (The Purser's Ledger, played at https://aedmark.github.io/pursers-ledger/): scope, implement, playtest, and publish a complete playable single-file HTML jam entry outside the engine tree, logging language, Studio, and diagnostic friction found during real production.
- [x] P72-03 Fold learnings back upstream (done through Phase 73 and P72-05; F1 to F15 are all answered): turn confirmed authoring, compiler diagnostic, Studio, and onboarding (`FIRST_GAME.md`, `AUTHORING.md`) improvements from the jam postmortem into scoped fixes or roadmap items.
  - Done in this item: speech boxes, `speech: click | timed | log` (D-332), from the first playtest; the player HUD by default with F8 for the developer HUD (D-333); the command bar under the verb bar with placeholder help (D-334).
- [x] P72-05 Starter and page friction left from the jam (F1 to F4, F8 to F10), carved from P72-03. Done 2026-12-13 as the maintainer chose (D-351): `bespoke init` names the engine path it looked for, the starter's `zig build test` reruns when a script or image changes, the headless rewind footer is gone, the starter ignores `dist/` and the packer takes `--force`, a browser game that is over stops its clock and shows the RESTART prompt, and the browser HUD no longer advertises speed keys it does not have (F9 stays a desktop feature).
- [x] P72-04 Speech over the speaker's head. Done 2026-12-13 as the maintainer chose (D-352): `speech: above`, a further `speech:` style that draws each `say` line over its speaker (wrapped, clamped to the room, stacked where two overlap, off-stage and narration lines in a timed box), in the browser and desktop hosts and, as P72-06 found, in the Studio play window, which runs the same browser runtime.
- [x] P72-06 Speech balloons in the Studio play window (done 2026-12-13). D-352 said the window was not covered; it is, because it runs the engine's browser runtime. `studio_smoke.js` now runs the Lamplighter example and fails when no balloon fill pixels appear on the play canvas.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
