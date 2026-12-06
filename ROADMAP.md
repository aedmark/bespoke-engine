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

## Phase 59: Adventure-Engine Authoring Forms

Goal (maintainer, 2026-12-04): borrow four authoring forms that classic graphical adventure engines made routine, so a scenario says in one line what now takes a handler. Borrowed clean-room: from published fan documentation of those engines and from play behaviour, never from their code, and with no borrowed names in the engine or docs (D-075).

- [x] P59-01 Study: which forms the classic engines' script layers shared (per-noun verb messages, room groups, input locks, a death prompt) and which BeSpoke already covers (room hooks, `look` text, turn settle, rewind). Items 2 to 5 follow from it; motion and depth forms go to Phase 60.
- [x] P59-02 Verb responses (D-272): `respond <Prop>:` with `<Cue>[, <Cue>]: "text"` lines and `otherwise:` answers verbs with no handler, beside the prop's `look` text. Most specific wins: a handler naming an object beats the table, and the table beats catch-all handlers and the built-in verb. A new required `RESP` package section, written only when used.
- [x] P59-03 Regions (D-273): `region <Name>: <Room>, <Room>` groups rooms. `Here(<Region>)` holds in any member room; `on enter`/`on leave` fire for a region only on crossing its edge; `BeforeAct`, `AfterAct`, and `NotHere` try the region after the room. A new required `REGN` package section, written only when used.
- [x] P59-04 Hands off / hands on (D-274): `hands off` locks player input during a scripted beat and `hands on` returns it. Hosts refuse typed commands, clicks, and buttons while it holds; a turn-clock host keeps ticking until the beat ends (`host.settle_more`, up to `MAX_HANDS_OFF_TICKS`).
- [x] P59-05 Game over (D-275): `game over "text"` ends play with a prompt; every host offers RESTART and UNDO (`host.Endings`, `host.run_turn`) and the desktop window RESTORE from its quick save, and refuses other input until the player picks one.
- [x] P59-06 Simplify the showcases: rewrite the existing showcase games and demos with P59-02 to P59-05 wherever a handler only says a line, repeats a room hook across rooms, or hand-rolls an input lock or ending; goldens follow any change in output. Done: The Paper Kingdom (`look` lines, `respond` tables, and `game over`; its walkthrough is 72 moves), then, after D-276 answered Q-036, 146 one-line handlers in seventeen scripts (nine more in The Paper Kingdom, Signal 47, Sunken Vault, Lantern Watch, Night Watch, and twelve proof decks) became spoken `respond` lines. Duel outcomes, appeals, guarded handlers, and catch-alls stay handlers.
- [x] P59-07 Browser saves, so a page's `game over` prompt offers RESTORE as the desktop window's does (D-275): one save slot in the Wasm runtime, typed SAVE and RESTORE, kept in the page's `localStorage` (D-277).

## Phase 60: Adventure-Engine Motion and Depth

Goal (maintainer, 2026-12-04): the motion and depth forms from the same study (P59-01), for scenes with walking actors. Same clean-room rule as Phase 59.

- [x] P60-01 Movers (D-278): `wander <Actor>`, `follow <Actor> after <Target>`, `chase <Actor> after <Target>`, and `stop <Actor>` keep an actor moving across its room's marks until stopped, on the tick clock; a chase fires `Catches(Actor, Target)`. The Borrowed Beard's dog follows Tamsin.
- [x] P60-02 Depth and control layers (D-279): `layers: <Image>` under a scene and `behind`, `trigger`, and `no-go` colour lines in its room give walk-behind depth by feet position, a `Steps(Walker, Prop)` cue on entering a trigger colour, and walkways that do not cross no-go colours. A new required `LAYR` section.
- [x] P60-03 Scalers (D-280): a room's `scale <percent> at <y> to <percent> at <y>` line draws people at the size their feet's row gives, in proportion between the two rows; clicks follow the drawn size. A new optional `SCAL` section.
- [x] P60-06 Show 2.5D in The Lamplighter's Round (maintainer, 2026-12-05; before P60-04): Market Steps gets people standing at several depths, smaller with distance, passing behind the fountain. Tallow Lane stays on one row, and themed stages without a backdrop keep their entity order (maintainer's choice). Three steps, each its own change:
  - [x] P60-06a Repaint Market Steps for depth: the cobbled square recedes from the front edge to the wall, with the fountain standing in the square rather than against the wall, so people can stand behind it and in front of it. Paint it from code in `tools/draw_art.py`, so `--check` guards it like the other drawn art (today's PNG is hand-made). Done 2026-12-05: `market_steps_backdrop()` paints perspective cobbles and the fountain at the square's middle; the `Fountain` area moved to match; marks stay on one row until P60-06c.
  - [x] P60-06b A layer image for Market Steps (D-279): the fountain's basin and pillar as a `behind` colour with its baseline at the basin's foot, and the steps' sides as `no-go`. Painted by `draw_art.py` beside the backdrop. Done 2026-12-05: `market_steps_layers.png` paints the fountain's shape (shared with the backdrop through `market_fountain()`) as `behind 0 0 255 at 141`, and a 2-pixel line along the steps' stepped left end and the hall's left wall as `no-go 255 0 0`; a proof test pins the cover and which walkway lines cross.
  - [x] P60-06c Re-lay Market Steps: marks on several rows (the steps' foot near the front, a place behind the fountain, the hall door up the steps), walkways that go round the fountain, and a `scale` line (D-280) so far marks draw smaller. Pike's round passes behind the fountain. Check the clicks, hover outlines, and walks in Chrome, then update the golden, the page, and the Studio backdrop snapshot. Done 2026-12-05: seven marks on rows 58 to 117 with eight walkways, `scale 100 at 120 to 50 at 58`, and Pike's closing walk to the lamp taking the path behind the fountain. The fountain moved up 28 rows (`MARKET_FOUNTAIN_FOOT = 113`) and its basin's footprint became no-go: people, marks, and their hover discs stay out of the message band from row 126 (D-124), so the flat foot at row 141 left no room in front of it.
- [x] P60-04 Direction loops (D-281): an actor's walk picks the animation loop facing its heading (four or eight directions) with no per-walk script. Done 2026-12-05 (maintainer's choices): diagonal walks, `stand <direction>` loops for a person standing still, the facing kept as a `Faces(Actor, Direction)` fact that `face` also turns, and `mirror` lines that draw a loop flipped. A new required `DIRS` section.
- [x] P60-05 Walk polygons (D-282): a scene declares walkable polygons, so a click anywhere inside walks there and a click outside walks to the nearest edge point. Done 2026-12-05 (maintainer's choices): `walk area` corner lines in the room block, walks along the marks to the nearest one with a clear line and then straight, player clicks only, and Market Steps as the showcase. An optional `WALK` section and save version 3 for the walker's spot.

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
