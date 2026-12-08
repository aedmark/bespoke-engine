# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51 through 61 and the completed items of 42 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor.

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

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.

## Phase 62: SCUMM-Inspired Scene Forms

Goal (maintainer, 2026-12-06): borrow scene forms from SCUMM, read in ScummVM's source under D-288 (ideas only, nothing copied, no borrowed names). Each form says in one line what a Phase 61 scene had to work round.

- [x] P62-01 Study: SCUMM's walk boxes and their next-box table, scripts, cutscenes and overrides, the sentence queue, actors (talk frames, turning, elevation, per-box facing), objects (walk-to point and facing, states, parent objects), the camera, palette effects, and interactive music, against what BeSpoke already covers (looks, parts, `cycle`, `hands off`, direction loops, scalers, layers, walk areas, movers, `respond`, `fire`). The maintainer chose items 2 to 5 here, interactive music as Phase 63, and the floor table, wide rooms, heights, shake, and queued verbs as Phase 64. Skippable cutscenes were not taken.
- [x] P62-02 Walk-to points: a prop names the spot a walk to it ends on and the way the walker faces there (a `walk to <Prop>: <x> <y> facing <Direction>` line, or the form the item settles), instead of the mark nearest its area's foot (renderer `prop_anchor`). A walk to the duty book in Harbour's watch office is the first case. Done 2026-12-06 (maintainer's choices, D-295): a room line with `at` and an optional `facing`, the nearest mark in a room without a floor, facing toward the prop by default, and clicks and typed commands agreeing; `Art.walk_tos`, optional `WKTO` section, `SpatialSystem.prop_reach`, `renderer.prop_walk_target`, `WasmRuntime.approach_prop`, facing at the point in `facing.step`; Harbour's `ChartTable` mark is gone.
- [x] P62-03 Shut and ruled walk areas: a script shuts or opens a walk area by a fact, and routes change at once; a walk area may carry its own facing (stairs, a ladder) and its own scale. How an area is named for the fact is part of the item. Done 2026-12-07 (maintainer's choices, D-297): `walk area <Name>: ...` shut by `AreaShut(<Name>)`; walkers on an area that shuts may walk off it, and a mark on it is blocked; `facing` turns people walking or standing; `scale` is the room scaler's form; optional `WKRL` section, `SpatialSystem.refresh_shut`, `RenderFrame.shut_areas`.
- [x] P62-04 Talking animations: a `talk:` loop (and talking stand loops by direction, if wanted) in sprites and looks, played while that person's line shows. Presentation only, like the other loops; nothing enters the world or saves. Done 2026-12-07 (D-298): `talk:` and `talk <direction>:`, timed by each line's length and held while the speaker's click-through message waits; a walk wins; optional `TALK` section.
- [x] P62-05 Palette effects: fades between rooms, darkening a run of palette colours (lights out), and a timed shift from one palette to another (dusk). Which of these are facts a save keeps, and which are presentation, is the item's first question. Done 2026-12-07 (D-299): facts hold the state (`Shaded(<Shade>)`, `Palette(<Palette>)`) and the window the motion; `shade <Name>: ... to <percent>`, `palette <Name> [over N]:`, and `fade N`; optional `PEFX` section.

## Phase 63: Interactive Music

Goal (maintainer, 2026-12-06): an homage to SCUMM's interactive music system (iMUSE), read in ScummVM's source under D-288. Music follows play: it changes at musically safe moments, layers parts by what is true in the world, and tells scripts where it is. It extends the MML scores of D-060 and must keep `@0` to `@7` and the FM and SID goldens unchanged.

- [x] P63-01 Study and design: how the original system marks jump points and markers in a score, arms a jump from a script, switches parts on and off, fades parameters, and queues commands until a marker, and what an MML score with section marks needs to do the same on BeSpoke's tick and audio clocks. The item ends with a decision record and the list of items that follow. Done 2026-12-07 (D-300): a world music clock, marks that fire cues, jumps and layers guarded by facts; Q-037 answered: a tick holds a fixed second of music at any speed, and a turn-based game's music runs on its own with marks firing no cues.
- [x] P63-02 Marks and the world music clock (D-301): an MML mark `!Name` in any part, at one score time across parts; the world steps the playing score's position each tick in whole numbers and fires `MusicAt(<Score>, <Mark>)` as it passes each mark; `#` facts of `Music` keep the position, so saves carry it with no new save version, with a fixture; the synthesizer plays from the world's position and resynchronizes. A tick holds one second of music at any clock speed; a `clock: turns` game keeps today's synthesizer-led music, with no cues and no saved position (Q-037).
- [x] P63-03 Jumps by fact (D-302): `jump <From> to <To> while [!]<Fact>`, a score line that jumps from one mark to another in the same score while a fact holds, decided by the world at the mark and applied there by the synthesizer. Jumps into another score moved to P63-05.
- [x] P63-04 Layers by fact (D-303): `drums "..." while [!]<Fact> fade <beats>`, a part line guarded by a fact, silent but in time until the fact holds, coming in and going out at the next mark and fading over its beats (one by default, `fade 0` a cut); the world keeps the parts heard and wanted in `#ClockLayers`, and a score with a layer needs a mark.
- [x] P63-05 Changing scores at a safe moment (D-304): a score line `leave at mark` makes `play score`, `stop score`, and a scene's music wait for that score's next mark, counted from the tick after the change, then switch cleanly there; scores without it change at once as before; and `jump <From> to <Score> <Mark> while [!]<Fact>` lands in another score and writes `#PlayingScore` (moved from P63-03, D-302).
- [x] P63-06 Fades (D-305): `fade music <what> to <N> [over <beats>]` in a script and `fade <what> to <N> [over <beats>] while [!]<Fact>` in a score move a part's volume (0 to 100 percent), the tempo (25 to 400 percent), or the transposition (-24 to 24 semitones) over beats; the world keeps them in `#Fade...` facts and steps them each second, a score line steers from the next mark, and a new score starts unfaded.
- [x] P63-07 A showcase (heard and passed by the maintainer 2026-12-08): a scene in a shipped game whose music answers play with marks, jumps, and layers, checked by ear in the browser and by a headless transcript of the cues its marks fire.

## Phase 64: Floors, Wide Rooms, and Staging

Goal (maintainer, 2026-12-06): the larger SCUMM-inspired systems from P62-01, read in ScummVM's source under D-288.

- [x] P64-01 Faster floor routing: a per-room table of the next walk area on the way to each other area, computed once and again only when an area is shut (P62-03), with the pixel search kept for the stretch near people's footprints. Routes may change, so goldens and the Harbour benchmark are called out. Done 2026-12-07 (D-307): the table holds the doors between areas and each walk searches them from where it stands; Harbour's benchmark from 4,315 to 11,537 ticks/s native and 3,617 to 8,426 in Chrome; the lamplighter deck's wasm frames and Harbour's music transcript moved by one tick of walking.
- [x] P64-02 Wide rooms and a camera (D-308): backdrops wider than 320, a camera that follows the player within bounds, and scripted pans. This changes the fixed 320x180 frame, so the item starts with a decision on frames, clicks, layers, walk areas, and the Studio's room editor.
- [x] P64-03 Heights above and below the floor (D-309): a person or prop drawn raised (a ledge, a hanging sign) or lowered (wading, a pit), with its feet's row still deciding depth, scale, and the floor.
- [x] P64-04 Screen shake (D-310): a script shakes the stage for a number of ticks. Presentation only.
- [x] P64-05 Queued verbs (D-311): where `fire` (D-223) falls short of a click, a script makes the player walk to the target and act there as a click does, and several such verbs run one after another.
