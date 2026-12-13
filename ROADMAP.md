# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51 through 70 and the completed items of 42 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor.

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

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 71: Signal 47 Expansion (1.8 and 1.9 Engine Showcase)

Goal (maintainer, 2026-12-10): expand `scenarios/signal_47/` so the flagship game exercises the 1.8 and 1.9 spatial, UI, staging, dialogue portrait, sidekick, and interactive music features while staying pure `.bespoke` scripts under the standalone page budget (`D-306`).

- [x] P71-01 Scene depth and camera upgrade: upgrade Signal 47's rooms with `walk area` floors, layer images (`behind`/`trigger`/`no-go`), scalers, `talk:` loops, `height` (`Raised`/`Lowered`), and at least one wide scrolling room with camera panning (`D-279`..`D-309`).
- [x] P71-02 Stage UI, modal terminal, and companion mechanics: add at least one context-specific `verbset`, a `HudHidden` modal terminal/calibration screen (`D-320`), and dynamic `InParty` / `Usable(<Actor>)` team puzzle beats (`D-321`, `D-322`).
- [x] P71-03 Cutscene choreography, portraits, and atmosphere: upgrade station crisis beats with `act` sequences (`D-311`), `shake screen` bursts (`D-310`), `shade`/`palette` lighting shifts (`D-299`), mid-dialogue staging (`D-323`), and close-up `Portrait` dialogue insets (`D-330`).
- [x] P71-04 Interactive station score: wire Signal 47's existing custom FM/SID soundtrack to world-clock `!Name` marks, jumps, layers, and fades reacting to storm intensity and relay power (`D-301`..`D-305`).
- [x] P71-05 Verification and showcase rebuild: keep Signal 47 100% pure `.bespoke` (zero custom Zig hooks), update `scenarios/signal_47/DESIGN.md` and `SCRIPT.md`, pass native/Chrome walkthroughs, and rebuild `site/signal-47.html` via `tools/rebuild_site.py` within the `2.5 MiB` budget.

## Phase 72: External Jam Game in BeSpoke

Goal (maintainer, 2026-12-10): build and ship a standalone jam-scale game strictly as an external user via `bespoke init` and BeSpoke Studio to test real authoring ergonomics end to end.

- [ ] P72-01 External project bootstrap: scaffold a fresh repository with `bespoke init` pinned to the published engine release tag (`v1.9.0`+), exercising multi-file `include` layout, PNG asset imports, and Studio disk folder editing.
- [ ] P72-02 Complete jam game build and release: scope, implement, playtest, and publish a complete playable single-file HTML jam entry outside the engine tree, logging language, Studio, and diagnostic friction found during real production.
- [ ] P72-03 Fold learnings back upstream: turn confirmed authoring, compiler diagnostic, Studio, and onboarding (`FIRST_GAME.md`, `AUTHORING.md`) improvements from the jam postmortem into scoped fixes or roadmap items.
  - Done in this item: speech boxes, `speech: click | timed | log` (D-332), from the first playtest; the player HUD by default with F8 for the developer HUD (D-333); the command bar under the verb bar with placeholder help (D-334).
- [ ] P72-04 Speech over the speaker's head: draw a `say` line above its speaker on the stage, with placement at room edges, wrapping, and overlap between speakers, as a further `speech:` style (deferred from D-332).

## Phase 73: Script Readability

Goal (maintainer, 2026-12-12): close the places where the script language strays from plain, readable stage directions, found by a review of `docs/script_spec.md`, `bespoke check` probes, and counts over the 40 scripts in `scenarios/`, `proofs/scripts/`, and the jam game (10,474 lines). The 1.0 language is frozen by the conformance suite (D-173): new forms are additions, and changing what a written script means needs the maintainer's call per item.

- [x] P73-01 Compound conditions: `if`, `wait until`, and choice `if` guards took one condition through 1.11; `and` and `or` were refused in all three, while `when` rules and `where` guards take `and`. Scripts nest instead (Signal 47 has 83 `if` lines indented three levels or more; the jam's ending nests four, jam F6), and `docs/AUTHORING.md` claims choice conditions take `and` and `or`. Maintainer's choices (2026-12-12): `and` and `or` in all three; mixing them needs parentheses; no comma for `and`; `or` in `when` and `where` is P73-11 and number comparison P73-12.
  - Done (D-335): all three take `and`, `or`, parentheses, and `not (...)`; a compound `wait until` emits `wait_until_jumps` (0x66). Found in testing and fixed with the maintainer's agreement: `wait until roll ...` never resumed through 1.11, and the wait evaluator read any opcode it lacked as false.
- [x] P73-02 Multi-way branches and the `if` / `if not` trap: no `else if` form existed (more than two cases nested inside `else:`), and the scripts hold 439 `if not` lines against 2 `else:` lines. Writing `if X` then `if not X` runs both branches when the first changes X (jam F11). Choose a multi-way form, and decide whether `bespoke check` warns on the trap and whether the reference scripts move to `else`.
  - Done (D-336): `else if`; a `bespoke check` warning only where the first block can change the tested fact (7 real cases of 195 pairs); the 7 fixed in Signal 47 and The Paper Kingdom. The other pairs move with P73-10.
- [x] P73-03 Composed text: a `say` line can insert only `{who}` and `{count Rel(...)}`, so text that depends on state is written out whole for each combination (Signal 47's Observation Deck `Surveys` handler is a 17-line tree). Propose a conditional or state-reading text form.
  - Done (D-338): `text <Name>:` blocks of `if <condition>: "words"` rows and an optional `else:`, named in a `say` line as `{Name}`. Maintainer's choices (2026-12-12): named blocks over guarded parts or inline conditions; `say` lines only; Signal 47's Surveys handler as the example.
- [x] P73-04 Typo warnings: `bespoke check` passes a misspelled thing (`Lit(Lmap)`), relation (`if Lt(Lamp)`), cue (`on cue Usse(...)`), speaker (`say Haro:`), and an undeclared mark (`walk Hero to Nowhere`). D-111 keeps implicitly declared names legal and undiagnosed, so the fix is a warning, such as a name used once within one edit of a declared one, unless the maintainer revisits D-111.
  - Done (D-339): warnings for names that do nothing. Maintainer's choice (2026-12-12), after a spelling-only rule gave 10 false alarms in 266 shipped scripts and caught 2 of the 5 cases: unwritten relations and unknown marks always warn; undeclared things, speakers, and unfired cue handlers warn beside a name one edit away. All five cases warn; the shipped scripts raise one true warning (the Pip-Spitting Green's walk to `Fairgoers`, fixed).
- [x] P73-05 Words that promise more than they do: `when X forgets Y` fires only on expiry, not on `forget` (D-012, jam F7), with no warning even when the script also uses `forget` on that fact; `say <Room>:` is how a script narrates. Decide per form between a warning, a new form, or a rename.
  - Done (D-340). Maintainer's choices (2026-12-12): `forgets` keeps its meaning (the Paper Kingdom's match and Signal 47's coolant rely on expiry only) and warns when nothing remembers the fact for a time, pointing to `stops being`; narration gets `narrate "words"`, compiling to `say Scene:`, which stays valid. The shipped scripts raise no new warning; the text starter and the guide narrate with `narrate`.
- [x] P73-06 Common moves that take several lines: a person leaving a room takes four (walk to the door, wait, walk to the other room's door, walk on; jam F12); every line a player may overhear needs its own `if Here(<Room>):`; dialogues take no parameters, so the jam's four ledger dialogues are copies differing in one word. Done 2026-12-12 as the maintainer chose: `walk X through Door [to Mark]` (D-342), `hearing: room` (D-343), and `dialogue Name(who):` with `talk Name(Thing)` (D-344).
- [x] P73-07 Positional number rows: society `need` lines (`need Hunger high 100 3 1 55 trade Baker 5 50 5 80 60 10 "a meal"`), and to a lesser degree duel, degradation, and room lines, cannot be read without the reference. Propose labelled forms that compile to the same declarations. Done 2026-12-12 as the maintainer chose: a `need Name:` block and labelled member, routine, work, flight, stage, and vessel rows, every value required, shipped scripts rewritten (D-345). Duel rows and prop areas were left as they are.
- [ ] P73-08 Settings written as facts: appearance, height, distaff mode, and the turn-counter reset are switched with `remember` (`Looks` alone appears 62 times), and engine-internal `#` relations (`#TurnCount`, `#SceneScore`) appear in the user-facing reference. Decide which deserve statements of their own and which stay facts.
- [ ] P73-09 Synonym sprawl: `Rel[A, B]` and `Rel(A, B)`, `verb` and `on cue`, `done` and `resume`, `!` and `not`, a scene colon before or after its name, and others. All are frozen 1.0 syntax (D-173); the choice is a canonical spelling in the docs, examples, and Studio, with or without a formatter or lint, rather than removal.
- [ ] P73-10 Discoverability: features that would have saved real work went unfound (`if 4 of Correct(_):` already replaces the jam's four nested `if`s; the reference files it as an "evidence threshold"). Reorganise the guide around tasks, and update the reference scripts that predate `else` (D-271).
- [ ] P73-11 `or` in `when` rules and `where` guards: both take `and` (and a comma) but not `or`. Open: when a `when ... or ...` rule fires (the whole condition turning true, or either side), and what a variable bound on only one side of an `or` holds in a `where` guard and its body (D-160, D-324). Split from P73-01 by the maintainer.
- [ ] P73-12 Number comparison: `if Gold(Hero) >= 3` is refused. Today only `3 points of Gold(Hero, _)` says "at least", and nothing says less than or equal to. Open: which operators, how a missing value reads, and whether a new opcode (which an older 1.x engine refuses) is acceptable. Split from P73-01 by the maintainer.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
