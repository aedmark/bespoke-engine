# File Compatibility

BeSpoke reads two kinds of file: packages (`.bspk`, a compiled program) and saves (`.sav`, a run in progress). This page states what each 1.x release reads. The promise starts at 1.0: no 1.x release reads a package or save written before 1.0 (D-174), and each one names such a file rather than misreading it.

## Current formats

| File | Magic | Writer emits | Reader accepts | Refused with |
| --- | --- | ---: | ---: | --- |
| `.bspk` package | `BSP1` | format 1 | format 1 | `UnsupportedPackageVersion` (another format), `PackageFromBeforeOne` (`BSPB`, before 1.0) |
| `.sav` save | `BSV1` | version 5 | versions 1 to 5 | `UnsupportedSaveVersion` (another version), `SaveFromBeforeOne` (`BSAV`, before 1.0) |

The command line turns these into a sentence: an unsupported format names the format it found and the one it reads, and a file from before 1.0 says to rebuild the package from its script.

## Packages are sections

A package is a 16-byte header (magic, format, a CRC32 of the payload, and the payload's length) followed by sections (P48-17, D-172, D-187). Each section is a four-character tag, a flags byte, its length, and its bytes. Bit 0 of the flags marks the section required; no other bit is defined, and a set one is corrupt.

| Tag | Holds |
| --- | --- |
| `NAME` | entities, and relations with their type and object kind |
| `PLAC` | marks, walkways, and hotspots |
| `CODE` | bytecode, the first statement, routine and cue handler entries, the handler chain (D-160), the save version and fingerprint (D-162), `rewinds reroll` (D-184), and the clock (D-188) |
| `RULE` | `when` rules, with each rule's `each` flag and owner (D-186) |
| `DRFT`, `SOCI`, `DUEL`, `DGRD`, `GRID`, `AGND`, `CMND`, `SCOR`, `CAST`, `GURD`, `GOAL`, `SPEL`, `DCSN`, `AXIS`, `REDL`, `DLMA` | one subsystem each: drafts, societies, duels, degradation, grids, agendas, commands and aliases, scores, cast places, cue guards, goals, spellbooks, decisions, axes, red lines, and dilemmas |
| `IMGS` | images, as QOI streams (D-182) |
| `ARTB` | backdrops, sprites, areas, looks, and parts |
| `TEXT` | display names and phrase overrides (D-179) |
| `CYCL` | optional (`flags = 0`): palette colour cycles (P49-01, D-190); 1.0 readers skip it and render static QOI art |
| `EXIT` | required: a script's room-block exits (P47-11, D-199); a reader without it refuses the package by name rather than play a game with its doors shut. Written only when a script declares exits, so every earlier package is unchanged |
| `SPED` | optional (`flags = 0`): the script's `speed` lines (P50-07, D-215); a reader without it walks everyone at the standard speed. Written only when a script sets a speed |
| `DBTS` | optional (`flags = 0`): each duel's `deal among` and `stumped` lines (P50-11, D-226); a reader without it deals nothing and uses the shared fallback lines. Written only when a duel has either |
| `BRCH` | optional (`flags = 0`): the script's `branch` blocks (P50-13, D-235); a reader without it opens no branch. Written only when a script declares one |
| `SPAT` | optional (`flags = 0`): the spellbook's `at` prop (P50-20, D-231); a reader without it opens no word menu, and typed casts fire with no target. Written only when a spellbook has an `at` line |
| `PRTY` | optional (`flags = 0`): the script's `party` line (P50-25, D-222); a reader without it plays the starting player alone. Written only when a script names a party |
| `BTNS` | optional (`flags = 0`): the script's `button` lines (P50-24, D-221); a reader without it shows no buttons. Written only when a script declares one |
| `PLYR` | optional (`flags = 0`): the script's `player` line (P50-14, D-214); a reader without it skips it and takes the first routine's actor. Written only when a script names its player |
| `NGRD` | required: which cue guard and `when` rule clauses are negated (P58-05, D-271), as rising (guard, clause) then (rule, clause) pairs; a reader without it refuses the package by name rather than run the guards inverted. Written only when a script negates a fact |
| `RESP` | required: props' `respond` tables (P59-02, D-272), as (entity, cue, text) rows with an empty cue for `otherwise:`; a reader without it refuses the package rather than carry out verbs the script refuses. Written only when a script has a table. |
| `REGN` | required: `region` lines (P59-03, D-273), as a region entity and its room entities; a reader without it refuses the package rather than never moving `Here(<Region>)` or firing its hooks. Written only when a script declares a region. |

- A package writes only the sections its program uses; `NAME` and `CODE` are always present. Every 1.0 section is required.
- A reader refuses a package with an unknown required section (`UnknownRequiredSection`) and skips an unknown optional one, so a later 1.x adds what it needs as a new section, optional where an older reader may safely ignore it, without a new format.
- A known section may appear once; its reader must use every byte of it.
- A reader refuses code with an opcode it does not know (`InvalidOpcode`). An optional section lets an older reader skip a new table, but a statement that compiles to a new opcode needs a reader that knows it: a 1.3 package whose script uses 1.3's statements (`fire`, `choose path`, `start`, `duel ... with`, `{...}` in lines, `watch`, `is near`, `open branch`, `place`; D-223 to D-235) loads only in 1.3 and later.
- BeSpoke 1.4 adds no package section or opcode, so every 1.0 to 1.3 package and every version 1 or 2 save loads unchanged; a `SCOR` track that uses 1.4's FM presets (`@f0` to `@f7`, D-253), SID presets (`@s0` to `@s7`, D-254), or arpeggio offsets (`A<o1>,<o2>`) requires a 1.4 reader (`bespoke check` / `bespoke-studio` / runtime with MML validation).
- Phase 58 adds one required section, `NGRD` (D-271), written only when a script negates a fact in a cue guard or `when` rule (`where !Lit(Lamp)`). Every package without negation is unchanged and loads in 1.0 and later; one with negation needs a reader that knows `NGRD`, and an older reader refuses it as an unknown required section instead of running the guards inverted. `else:`, a bare `stop`, `wait N`, and `routine Name:` compile to existing opcodes.
- Phase 59 adds two required sections, `RESP` (D-272) and `REGN` (D-273), each written only when a script uses it; every other package is unchanged. `hands off` (D-274) and `game over` (D-275) compile to `say` and ordinary fact opcodes on engine bookkeeping (`#HandsOff`, `#GameOver`), so they need no section: a 1.5 engine loads such a package and plays it without the input lock or the ending prompt. Saves are unchanged; the bookkeeping facts ride in them as any fact does.
- Phase 60 adds two required sections, `LAYR` (D-279), written only when a scene names a layer image, and `DIRS` (D-281), written only when a sprite or look declares a diagonal walk, a stand loop, or a `mirror` line, and two optional sections, `SCAL` (D-280), written only when a room has a `scale` line, and `WALK` (D-282), written only when a room has a `walk area` line; an older reader skips `SCAL` and draws people at full size, and skips `WALK` and walks a ground click to the nearest mark. The sprite and look sections keep their five 1.0 loops either way. From 1.6 a game with a stand loop, a `face` line, or a script that reads `Faces` keeps `Faces` facts (D-281); a game that declared its own `Faces` keeps it. Movers (D-278) compile to ordinary fact opcodes and need none. Save version 3 (D-282) adds each walking agent's spot past its last mark; `#SteppedIn` and the mover facts ride in saves as any fact does.
- Phase 62 adds four optional sections, each written only when a script uses it: `WKTO` (D-295, walk-to points), `WKRL` (D-297, walk area names, facings, and scales), `TALK` (D-298, talk loops), and `PEFX` (D-299, shades, second palettes, and the room fade). An older reader skips them: a walk to a prop ends at the mark nearest it, every walk area is open and plain, a speaker shows the stand loop, and rooms cut with their art as painted while `Shaded` and `Palette` facts still hold. `DIRS` keeps the walk and stand loops it held in 1.6, so a talk loop or its mirror never reaches a 1.6 reader's `DIRS` check. Saves are unchanged; talking is never saved.
- Phase 63's music marks (P63-02, D-301) add no section, opcode, or save version: a mark lives in a `SCOR` track's MML text, and the music position rides in saves as `#` facts of `Music`. A package whose score uses a mark (`!Name`) requires a reader from this release, since every reader re-parses MML on load; every other package and save loads unchanged, and a save from before starts a marked score from its top. Jumps (P63-03, D-302) add one optional section, `SJMP`, written only when a score has a `jump` line; an older reader skips it and plays the score straight through. `#ClockArmed` rides in saves as any fact does. Layers (P63-04, D-303) add one optional section, `SLYR`, written only when a part line has a `while`; an older reader skips it and plays every part. `#ClockLayers` rides in saves as any fact does. Changing scores at a mark (P63-05, D-304) adds one optional section, `SLVE`, written only when a score says `leave at mark`; an older reader skips it and changes scores at once. A jump into another score rides in `SJMP` with a flag and the score's index, a layout no release has shipped. `#ClockLeaving` rides in saves as any fact does. Fades (P63-06, D-305) add one optional section, `SFAD`, written only when a score has a `fade` line; an older reader skips it and plays the score unfaded. `fade music` compiles to a `remember` of an order fact, so it adds no opcode; the `#Fade...` facts and `#ClockFadeLines` ride in saves as any fact does, and a 1.7 reader keeps an order without acting on it.
- A browser build reads the packages its decks embed when it is built and links only the readers of the sections they hold (`package.sections_in`, `load_package_linked`).

## Saves

A 1.0 save holds its metadata and program identity (D-162), the temporal envelope when a branch is involved, the world, the walking agents, and the VM: fibers with their local bases, rule edges, the run's dice (D-168), and each `when each` rule's rows (D-186). Version 2 adds each fiber's hyper-temporal flag and routine entry, so a restored routine stays running across a `start` (D-225, D-236); version 1 saves read with both absent. Version 3 adds each walking agent's spot past its last mark (D-282); earlier saves read with none. Version 4 adds the turns of a walk across the floor (D-285); earlier saves read with none. A save is tied to the build that wrote it: a different build refuses it unless both declare the same `save version`, and then its facts load by name and its routines restart (D-162). A later 1.x that changes the save layout adds a version and still reads every earlier 1.x version.

## Changing a format

Every 1.x reader loads every earlier 1.x package and save (D-172 point 3). A package change is a new section; a save change is a new save version whose reader keeps the older ones. A change that cannot be expressed that way needs a new format number, which no 1.x release will make.

Removing or renaming a script-language or supported host API name follows the [deprecation policy](CONTRIBUTING.md#deprecation-policy) (P38-04, D-108).

## Failures

Readers reject a file they cannot read before allocating for or changing decoded state. A file in a format the reader knows whose checksum, bounds, section table, or contents are invalid is corrupt, not incompatible, and keeps its specific validation error.

## Compatibility fixtures

The 1.0 files live in `tests/fixtures/compat/` (`format-1-package.bspk` with its script `format-1.bespoke`, `format-1-save-dice.sav`, and `format-1-save-each.sav`), joined in 1.x by `format-1-cycles.bspk` (`format-1-cycles.bespoke`, `CYCL`, P49-01), in 1.2 by `format-1-exits.bspk` (`format-1-exits.bespoke`, `EXIT`, P47-11), by `format-1-negation.bspk` (`format-1-negation.bespoke`, `NGRD`, D-271) with Phase 58, by `format-1-respond-regions.bspk` (`format-1-respond-regions.bespoke`, `RESP` and `REGN`, D-272, D-273) with Phase 59, by `format-1-layers.bspk` (`format-1-layers.bespoke` and its PNG, `LAYR`, D-279) `format-1-scalers.bspk` (`format-1-scalers.bespoke`, `SCAL`, D-280), `format-1-directions.bspk` (`format-1-directions.bespoke`, `DIRS`, D-281), and `format-1-walk-areas.bspk` (`format-1-walk-areas.bespoke`, `WALK`, D-282) with Phase 60, by `format-2-fibers.sav`, a version 2 save holding one plain and one hyper-temporal fiber (D-236), by `format-3-spot.sav`, a version 3 save of a walk heading to a spot (D-282), and with Phase 61 by `format-4-via.sav`, a version 4 save of a walk across the floor partway through its turns (D-285), and `format-5-wait.sav`, a version 5 save of a walker that has waited a tick for someone in its way (D-291), and with Phase 62 by `format-1-walk-tos.bspk` (`format-1-walk-tos.bespoke`, `WKTO`, D-295) `format-1-walk-rules.bspk` (`format-1-walk-rules.bespoke`, `WKRL`, D-297), `format-1-talk.bspk` (`format-1-talk.bespoke`, `TALK`, D-298), and `format-1-palette-effects.bspk` (`format-1-palette-effects.bespoke`, `PEFX`, D-299), and with Phase 63 by `format-5-music.sav`, a version 5 save holding the music clock's facts (D-301), `format-1-score-jumps.bspk` (`format-1-score-jumps.bespoke`, `SJMP`, D-302), `format-1-score-layers.bspk` (`format-1-score-layers.bespoke`, `SLYR`, D-303), `format-1-score-changes.bspk` (`format-1-score-changes.bespoke`, `SLVE` and a jump into another score in `SJMP`, D-304), and `format-1-score-fades.bspk` (`format-1-score-fades.bespoke`, `SFAD`, D-305). Tests and the fuzzer load them without rewriting them. When a 1.x release adds a section or a save version, add a fixture that uses it, and keep every earlier one. The fixtures from before 1.0 were retired with their readers (D-174); git history keeps them.

Decisions D-172, D-174, and D-187 own the policy. `src/package.zig` and `src/save.zig` own the executable checks.
