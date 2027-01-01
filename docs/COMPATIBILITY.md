# File Formats

BeSpoke reads three kinds of file: packages (`.bspk`, a compiled program), saves (`.sav`, a run in progress), and profiles (`.profile`, what a player keeps between runs). An engine reads the version of each that it writes and refuses any other by name (D-393). There is no promise yet that a later engine reads an earlier engine's packages or saves: rebuild a package from its script, and start the run again.

Profiles are the exception. A player's unlocks cannot be rebuilt, so every release reads every earlier profile version (D-361).

## Current formats

| File | Magic | Version | Any other version is refused with |
| --- | --- | ---: | --- |
| `.bspk` package | `BSP1` | format 2 | `UnsupportedPackageVersion`; `InvalidPackageMagic` for another magic |
| `.sav` save | `BSV1` | version 6 | `UnsupportedSaveVersion`; `InvalidSaveMagic` for another magic |
| `.profile` profile (P74-09, D-361) | `BSPF` | version 1 | `UnsupportedProfileVersion`, `InvalidProfile`, `ProfileKeyMismatch`, `ProfileTooLarge`; a profile refused is left as it is and not written for the session |

The command line turns an unsupported package format into a sentence naming the format it found and the one it reads.

## Packages are sections

A package is a 16-byte header (magic, format, a CRC32 of the payload, and the payload's length) followed by sections (P48-17, D-172, D-187). Each section is a four-character tag, its length (u32), and its bytes, and holds everything about its subject (P76-09, D-394). There are 26, read in this order.

| Tag | Holds |
| --- | --- |
| `NAME` | entities; relations, each with its type, object kind, whether it is `kept`, and its declared range; the profile key (D-357, D-360) |
| `PLAC` | marks, walkways, hotspots, exits (D-199), and regions (D-273) |
| `CODE` | bytecode, the first statement, routine and cue handler entries, the handler chain (D-160), the save version and fingerprint (D-162), `rewinds reroll` (D-184), and the clock (D-188) |
| `RULE` | `when` rules, with each rule's `each` flag and owner (D-186) |
| `GURD` | cue guards |
| `DRFT` | drafts, with the rule a random one is drawn by (D-329) |
| `SOCI`, `DGRD`, `GRID`, `AGND`, `GOAL`, `DCSN`, `AXIS`, `REDL`, `DLMA` | one subsystem each: societies, degradation, grids, agendas, goals, decisions, axes, red lines, and dilemmas |
| `DUEL` | duels, each with its `deal among` and `stumped` lines (D-226) |
| `CMND` | commands, aliases, and props' `respond` tables (D-272) |
| `SCOR` | FM and SID instruments, scores, and what moves each score: layers, jumps, fades, and `leave at mark` (D-302 to D-305) |
| `CAST` | the player and whether it is unseen, cast places, speeds, and the party (D-214, D-215, D-222, D-375) |
| `SPEL` | spellbooks, and the prop they are worked at (D-231) |
| `IMGS` | images, as QOI streams (D-182) |
| `ARTB` | backdrops, sprites and looks with every loop, areas, parts, colour cycles, layer images, scalers, shades, second palettes, and the room fade |
| `WALK` | walk areas with their names, facings, scales, and heights, and walk-to points (D-282, D-295, D-297, D-309) |
| `TEXT` | display names and phrase overrides (D-179) |
| `SCRN` | what the screen shows: the speech style, whether the log stays, centred cards, the title, status lines, buttons, and verb sets |
| `BRCH` | the script's `branch` blocks (D-235) |

A `RULE` or `GURD` clause carries its own negation and `or` branch in one byte (D-271, D-349).

- A package writes only the sections its program uses; `NAME` and `CODE` are always present.
- A reader refuses a section it does not know (`UnknownSection`). A section appears once, and its reader must use every byte of it.
- A reader refuses a package with an opcode it does not know at load, as `InvalidBytecode`: the loader runs `bytecode.validate` over `CODE` and reports every failure but size by that one name (`src/package.zig`, P74-13). `InvalidOpcode` is the name `validate` and the VM use internally, and no package load reports it.
- A browser build reads the packages its decks embed when it is built and links only the readers of the sections they hold (`package.sections_in`, `load_package_linked`).

## Profiles

A profile holds a game's kept facts by name (D-360, D-361). A later version may add entry fields only behind a new version number, and every release reads every earlier profile version. An entry the reading build does not keep is written back unchanged, so a profile passed between builds loses nothing.

## Saves

A save holds its metadata and program identity (D-162), the temporal envelope when a branch is involved, the world, the walking agents, and the VM: fibers with their local bases, routine entries, and hyper-temporal flags (D-225, D-236), rule edges, the run's dice (D-168), and each `when each` rule's rows (D-186). A save is tied to the build that wrote it: a different build refuses it unless both have the same `save version` (1 when the script does not say), and then its facts load by name and its routines restart (D-162). That is how a game's author keeps saves across an update of the game built with the same engine.

## Changing a format

Change the version number in the same commit as the bytes: raise `SAVE_VERSION` for a save, or `VERSION` in `src/temporal_snapshot.zig` for the envelope inside it. Raise `PACKAGE_FORMAT` when a section's layout or an opcode's meaning changes; a new section or opcode number does not need it, since a reader refuses the ones it does not know. A retired opcode number is not used again within a format. The old reader goes; none is kept.

## Failures

Readers reject a file they cannot read before allocating for or changing decoded state. A file in a format the reader knows whose checksum, bounds, section table, or contents are invalid is corrupt, not incompatible, and keeps its specific validation error.

`src/package.zig` and `src/save.zig` own the executable checks. Every part of a program round-trips from a script in `tests/fixtures/sections/`.
