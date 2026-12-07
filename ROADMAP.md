# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51 through 60 and the completed items of 42 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor.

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

## Phase 61: The New Forms in More Games

Goal (maintainer, 2026-12-05): bring the Phase 60 forms (movers, layers, scalers, direction loops, walk areas) to three more games, so each form shows in more than one scene. Each game is its own change, with its art painted from code in `tools/draw_art.py`, its golden and page updated, and its clicks and walks checked in Chrome.

- [x] P61-04 People take room on the floor (D-284; maintainer, 2026-12-05, done before P61-01 to P61-03 so they use it): in a scene with walk areas, each person but the player blocks a scaled footprint, so clicks and the last straight leg go round them; a verb on a person walks to stand beside them, on the near side, and the two face each other. Studied clean-room from a classic engine's published manual and play behaviour, never its code (D-075). Done 2026-12-05: `walk_area.Floor`, `footprint`, `beside`, and `resolve_floor`; `renderer.approach_target` and `DisplayWindow.approach_person`; the browser's `approach_person`; `host.face_each_other`.
- [x] P61-05 Floor pathfinding for the player's walks (D-285; maintainer, 2026-12-06): a walk the player asks for in a scene with walk areas routes over the floor round its corners and other people's feet, planned once when the click lands; the world walks the route's turns, saved in save version 4. Script and character walks keep their marks. Done 2026-12-06: `walk_area.plan_route`, `renderer.plan_floor_walk`, `host.walk_player_floor`, `SpatialSystem.walk_floor`, `MotorAgent.via`, fixture `format-4-via.sav`.
- [x] P61-06 Deeper footprints (D-286; maintainer, 2026-12-06): `walk_area.FOOT_HALF_H` from 2 to 4, so walkers pass people a step clear. Done 2026-12-06.
- [x] P61-07 Floors in the world (D-287; maintainer, 2026-12-06): every walk in a room with a floor routes over it, and a walker steps round someone who walks into its way (people standing still, and walkers with a lower id, have right of way). Done 2026-12-06: `SpatialSystem.floors`, `set_floors`, `route_on_floor`, `leg_blocked`; the host planner of D-285 removed.
- [x] P61-08 Blocked marks and stuck walkers on floors (D-289; maintainer, 2026-12-06): a mark a script or a blocking grid cell shuts takes room on the floor, so routes go round it; a walker with no way round searches once and not again until someone it yields to moves. Done 2026-12-06: `SpatialSystem.blocked_marks`, `step_tick_in`, `MotorAgent.no_route`, `walk_area.NoRoute`, `plan_route_learning`.
- [x] P61-09 Spots clear of people, and walkers who wait (D-290, D-291; maintainer, 2026-12-06): a walk to a spot inside someone's room ends at their edge, also when someone steps onto it later; a walker with no way round waits two ticks before it walks on through, saved in save version 5. Done 2026-12-06: `SpatialSystem.free_spot`, `MotorAgent.waited`, `WAIT_TICKS`, fixture `format-5-wait.sav`.
- [x] P61-01 Tallow Lane in depth (The Lamplighter's Round; D-292): repaint the lane to recede like Market Steps (P60-06a), with a layer image for its stoop (the lamp post is a sprite, drawn in depth by its feet), marks on several rows, a `scale` line, and `walk area` lines so a click on the cobbles walks there. Done 2026-12-06: `draw_art.tallow_lane_backdrop` and `tallow_lane_layers`; Hobb behind a stone stoop that hides his legs; seven walk areas round the stoop and the post.
- [x] P61-02 The Borrowed Beard in depth (D-293): the inn landing, net loft yard, and harbour office get receding backdrops, layer images, scalers, and walk areas; Tamsin and Bramble get direction loops, so the dog's `follow` (P60-01) turns and walks with her. Done 2026-12-06: a settle on the landing, a net rack and a rain barrel in the yard, and Wick's counter in the office hide whoever stands behind them; every person is a sprite (Rook and Wick too), and Tamsin's beard is a look the script picks.
- [x] P61-10 Cheaper floor searches (maintainer, 2026-12-06, found by P61-03 and done before it): a goal in plain sight returns at once without building the search grid, and the grid is built area by area and footprint by footprint instead of testing every pixel against every area and footprint; routes are identical, by the same pixel tests. Done 2026-12-06: Harbour's floor-heavy benchmark from 7,851 to 2,030 ms per 8,192 ticks native; `walk_area.plan_route_learning`, `Grid.build`, and test `P61-10: the search grid opens exactly the pixels open_px opens`.
- [x] P61-03 Harbour in depth (D-294): the quay first, then the scenes it leads to, with backdrops, layers, scalers, walk areas, and direction loops for the walkers; a mover (`wander`) for a harbour figure who keeps the quay busy. Which scenes beyond the quay is the maintainer's call at the start of the item. Done 2026-12-06 (maintainer chose the quay and the watch office, shown in the Studio): the dispatcher's desk and the cargo on the quay and the chart table in the office hide whoever stands behind them; everyone on the quay is a sprite, and the packet's deckhand wanders; Harbour's page reads PNG (amends D-193), and the standalone page budget is 2.25 MiB.

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.
