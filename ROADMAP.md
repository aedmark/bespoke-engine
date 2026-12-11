# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51 through 68 and the completed items of 42 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor.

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

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 69: Musical Draft Extensions and Loom Ergonomics

Goal (maintainer, 2026-12-10): close the remaining engine and presentation gaps needed to build a full *Loom*-grade musical-draft adventure natively inside `.bespoke` scripts without breaking 1.x `.bspk` or `.sav` compatibility.

- [x] P69-01 Eight-note octave distaff (`C`..`c'`): extend `draft.Note`, `DistaffReach` (cap 7 to 8), staff HUD geometry (`src/display/renderer.zig`), compiler note parsing (`C5`), desktop runner (`src/runner.zig`), browser (`src/wasm.zig`), audio (`DISTAFF_MIDI`), and `.bspk` `DRFT` validation cleanly while preserving existing 7-note scripts and goldens (`D-327`).
- [x] P69-02 By-ear distaff modes and world motif playback: let scripts toggle labelled vs. unlabelled/staff-hidden distaff feedback (`DistaffMode(Practice | Standard | Expert)`) and trigger echoed 4-note draft audio cues (`echo <Draft>` and literal notes) directly from world interactions (`D-328`).
- [x] P69-03 Seeded runtime-randomized drafts: allow scripts to mark constrained `random` drafts (`palindrome`, `up to <Note>`, `needs <Note>`, `reverse`) resolved deterministically from `VM.dice.seed` into `#DraftNotes` world facts (preserved across saves, rewinds, and branches) with compile/load pool validation and required `DRND` packaging (`D-329`).
- [x] P69-04 Dialogue close-up portrait insets: add an optional portrait frame/look attachment (`Portrait(<Speaker>, <LookOrImage>)`) during `Beats` and `SpeechBalloon` dialogue panels without distorting the `1280x720` frame or message-band clearance rules (`D-124`, `D-133`, `D-330`).

## Phase 70: Studio Authoring Ergonomics for 1.8 and 1.9 Forms

Goal (maintainer, 2026-12-10): bring BeSpoke Studio's visual editors up to parity with the script language features added in Phases 62 through 68.

- [x] P70-01 Room editor depth, rules, and palette previews: preview and edit `walk area` `height` (`D-309`), `AreaShut` testing, and `shade`/`palette` lighting previews (`D-299`) inside `studio/room.js`.
- [ ] P70-02 Interactive Music Tracker forms: author and round-trip `!Name` marks, `jump ... while`, layer guards (`while ... fade`), `leave at mark`, and `fade` score lines (`D-301`..`D-305`) inside `studio/tracker.js` and `studio/project.zig`.
- [ ] P70-03 Stage UI and sidekick inspection in Studio: surface `verbset` previews, `HudHidden` toggle testing, `InParty` roster switches, and `Usable(<Actor>)` cues (`D-319`..`D-322`) inside Studio's project/Play panels.
- [ ] P70-04 Mid-dialogue staging support in `studio/talk.js`: parse, display, and round-trip `wait`, `animate`, `act`, `fire`, and `shake screen` lines inside `dialogue` blocks (`D-323`).

## Phase 71: Signal 47 Expansion (1.8 and 1.9 Engine Showcase)

Goal (maintainer, 2026-12-10): expand `scenarios/signal_47/` so the flagship game exercises the 1.8 and 1.9 spatial, UI, staging, sidekick, and interactive music features while staying pure `.bespoke` scripts under the standalone page budget (`D-306`).

- [ ] P71-01 Scene depth and camera upgrade: upgrade Signal 47's rooms with `walk area` floors, layer images (`behind`/`trigger`/`no-go`), scalers, `talk:` loops, `height` (`Raised`/`Lowered`), and at least one wide scrolling room with camera panning (`D-279`..`D-309`).
- [ ] P71-02 Stage UI, modal terminal, and companion mechanics: add at least one context-specific `verbset`, a `HudHidden` modal terminal/calibration screen (`D-320`), and dynamic `InParty` / `Usable(<Actor>)` team puzzle beats (`D-321`, `D-322`).
- [ ] P71-03 Cutscene choreography and atmosphere: upgrade station crisis beats with `act` sequences (`D-311`), `shake screen` bursts (`D-310`), `shade`/`palette` lighting shifts (`D-299`), and mid-dialogue staging (`D-323`).
- [ ] P71-04 Interactive station score: wire Signal 47's existing custom FM/SID soundtrack to world-clock `!Name` marks, jumps, layers, and fades reacting to storm intensity and relay power (`D-301`..`D-305`).
- [ ] P71-05 Verification and showcase rebuild: keep Signal 47 100% pure `.bespoke` (zero custom Zig hooks), update `scenarios/signal_47/DESIGN.md` and `SCRIPT.md`, pass native/Chrome walkthroughs, and rebuild `site/signal-47.html` via `tools/rebuild_site.py` within the `2.5 MiB` budget.

## Phase 72: External Jam Game in BeSpoke

Goal (maintainer, 2026-12-10): build and ship a standalone jam-scale game strictly as an external user via `bespoke init` and BeSpoke Studio to test real authoring ergonomics end to end.

- [ ] P72-01 External project bootstrap: scaffold a fresh repository with `bespoke init` pinned to the published engine release tag (`v1.9.0`+), exercising multi-file `include` layout, PNG asset imports, and Studio disk folder editing.
- [ ] P72-02 Complete jam game build and release: scope, implement, playtest, and publish a complete playable single-file HTML jam entry outside the engine tree, logging language, Studio, and diagnostic friction found during real production.
- [ ] P72-03 Fold learnings back upstream: turn confirmed authoring, compiler diagnostic, Studio, and onboarding (`FIRST_GAME.md`, `AUTHORING.md`) improvements from the jam postmortem into scoped fixes or roadmap items.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
