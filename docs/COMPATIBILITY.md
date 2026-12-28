# File Formats

BeSpoke reads three kinds of file: packages (`.bspk`, a compiled program), saves (`.sav`, a run in progress), and profiles (`.profile`, what a player keeps between runs). An engine reads the version of each that it writes and refuses any other by name (D-393). There is no promise yet that a later engine reads an earlier engine's packages or saves: rebuild a package from its script, and start the run again.

Profiles are the exception. A player's unlocks cannot be rebuilt, so every release reads every earlier profile version (D-361).

## Current formats

| File | Magic | Version | Any other version is refused with |
| --- | --- | ---: | --- |
| `.bspk` package | `BSP1` | format 1 | `UnsupportedPackageVersion`; `InvalidPackageMagic` for another magic |
| `.sav` save | `BSV1` | version 6 | `UnsupportedSaveVersion`; `InvalidSaveMagic` for another magic |
| `.profile` profile (P74-09, D-361) | `BSPF` | version 1 | `UnsupportedProfileVersion`, `InvalidProfile`, `ProfileKeyMismatch`, `ProfileTooLarge`; a profile refused is left as it is and not written for the session |

The command line turns an unsupported package format into a sentence naming the format it found and the one it reads.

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
| `ORGP` | required: which cue guard and `when` rule clauses sit in an `or` branch (P73-11, D-349), as (guard, clause, group) triples then (rule, clause, group) triples for each clause outside group 0; a reader without it refuses the package by name rather than read the branches as one conjunction that almost never holds. Written only when a script uses `or` in a rule or guard |
| `RNGE` | required: declared ranges on number properties (P74-06, D-357), as a u32 count then per range its relation (u16), minimum, and maximum (i64 each); a reader without it refuses the package by name rather than store values past a range the script relies on. Written only when a script declares a range |
| `KEPT` | required: the profile key and the kept relations (P74-09, D-360); a reader without it refuses the package by name rather than roll kept facts back on UNDO, rewind, RESTORE, and RESTART. Written only when a script keeps a relation |
| `RESP` | required: props' `respond` tables (P59-02, D-272), as (entity, cue, text) rows with an empty cue for `otherwise:`; a reader without it refuses the package rather than carry out verbs the script refuses. Written only when a script has a table. |
| `REGN` | required: `region` lines (P59-03, D-273), as a region entity and its room entities; a reader without it refuses the package rather than never moving `Here(<Region>)` or firing its hooks. Written only when a script declares a region. |

- A package writes only the sections its program uses; `NAME` and `CODE` are always present.
- A reader refuses a package with an unknown required section (`UnknownRequiredSection`) and skips an unknown optional one.
- A known section may appear once; its reader must use every byte of it.
- A reader refuses a package with an opcode it does not know at load, as `InvalidBytecode`: the loader runs `bytecode.validate` over `CODE` and reports every failure but size by that one name (`src/package.zig`, P74-13). `InvalidOpcode` is the name `validate` and the VM use internally, and no package load reports it.
- A browser build reads the packages its decks embed when it is built and links only the readers of the sections they hold (`package.sections_in`, `load_package_linked`).

## Profiles

A profile holds a game's kept facts by name (D-360, D-361). A later version may add entry fields only behind a new version number, and every release reads every earlier profile version. An entry the reading build does not keep is written back unchanged, so a profile passed between builds loses nothing.

## Saves

A save holds its metadata and program identity (D-162), the temporal envelope when a branch is involved, the world, the walking agents, and the VM: fibers with their local bases, routine entries, and hyper-temporal flags (D-225, D-236), rule edges, the run's dice (D-168), and each `when each` rule's rows (D-186). A save is tied to the build that wrote it: a different build refuses it unless both declare the same `save version`, and then its facts load by name and its routines restart (D-162). That is how a game's author keeps saves across an update of the game built with the same engine.

## Changing a format

Change the version number in the same commit as the bytes: raise `SAVE_VERSION` for a save, or `VERSION` in `src/temporal_snapshot.zig` for the envelope inside it. A package change that a reader could misread raises `PACKAGE_FORMAT`; a new section or opcode does not, since a reader refuses the ones it does not know. The old reader goes; none is kept.

## Failures

Readers reject a file they cannot read before allocating for or changing decoded state. A file in a format the reader knows whose checksum, bounds, section table, or contents are invalid is corrupt, not incompatible, and keeps its specific validation error.

`src/package.zig` and `src/save.zig` own the executable checks. Every part of a program round-trips from a script in `tests/fixtures/sections/`.
