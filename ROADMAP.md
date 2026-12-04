# Roadmap

Item IDs are permanent: `P<phase>-<nn>`. Never renumber; append new items at the end of their phase.
`[ ]` open · `[~]` in progress · `[x]` done · `[-]` dropped.

Phases 1 through 41 and 43 through 50 are complete and archived in [the November 2026 roadmap archive](docs/archive/ROADMAP_2026_11.md). Phases 51, 52, completed items of 42, and core items of Phases 53 through 55 are archived in [the December 2026 roadmap archive](docs/archive/ROADMAP_2026_12.md). Phase 42 retains `P42-07` while Windows waits on a contributor; Phases 53 through 55 retain only optional patch-extension items.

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

## Post-1.0 Maintenance and Optional Extensions

Goal (maintainer): maintain BeSpoke on Linux desktop and browser targets (with macOS CI on generated projects), keeping 1.x `.bspk` and `.sav` compatibility intact while evaluating optional extensions below.

## Phase 42: Release Preparation (Deferred Item)

- [ ] P42-07 Windows as a release target, once a contributor who uses Windows maintains it (D-143). Restore the template's Windows CI job, make the engine's SDL2 translation find MSYS2 headers through `--search-prefix`, and add Windows to the release hand-test. Deferred 2026-11-21 by the maintainer.

## Phase 56: Classic Parser Ergonomics and World-Model Depth

Goal: adapt proven Infocom/ZIL parser ergonomics and orthogonal world-model traits onto BeSpoke's flat-fact spine (`src/command.zig`, `src/host.zig`) with zero `.bspk` or `.sav` format changes and full script `on cue` override precedence, followed by a deeper study of historical ZIL scenario craft (`D-075` clean: mechanisms only, never third-party names or text).

- [x] P56-01 Parser ergonomics bundle: `it` pronoun tracking and `again`/`g` command replay in `command.Interpreter`, preposition synonym normalization (`inside`/`onto`/`using`/`toward`), built-in `inventory`/`inv`/`i` and `drop <thing>` (`Drops`) default handlers, and implicit take (`ITAKE`) for accessible items.
- [x] P56-02 World-model fact traits bundle: `Supports` surfaces (`put <thing> on <thing>`), `Transparent` closed containers (visible to `look`/`examine`, blocked to `take`), `Wearable`/`Worn` (`wear`/`remove`), `Dark`/`Lit` room visibility gating, and `Switchable`/`On` (`turn on`/`turn off`).
- [ ] P56-03 Multi-object clauses: `all`/`everything`, `all but`/`all except`, and `and`/comma-chained nouns for `Takes`, `TakesFrom`, `Drops`, and `PutsIn`.
- [ ] P56-04 Pre-action room-level interception and verb synonyms: room-scoped pre-action interception before individual prop handlers (ZIL `M-BEG` / `PRE-VERB` pattern) and canonical verb/preposition synonym tables to cut repeated `command` frames.
- [ ] P56-05 Orphan merging and GWIM ("Get What I Mean"): extend `Interpreter.pending` to prompt for missing noun slots and merge bare-noun answers, plus unique-trait GWIM inference for incomplete single-object verbs (`open`, `close`, `take`).
- [ ] P56-06 Deeper ZIL scenario-craft study (after P56-01 through P56-05): study `earth.zil`, `vogon.zil`, `heart.zil`, and `unearth.zil` for timed daemon orchestration, sensory gating, `NOT-HERE-OBJECT` responses, and systemic puzzle patterns, translating generalizable ideas into BeSpoke engine or authoring patterns.
