# BeSpoke Engine

[![CI](https://github.com/aedmark/bespoke-engine/actions/workflows/ci.yml/badge.svg)](https://github.com/aedmark/bespoke-engine/actions/workflows/ci.yml)

**A small engine and scripting language for story-driven games, written in Zig.**

BeSpoke runs games where the story comes from rules interacting: a guard who gets distracted, a rumour that spreads, a cup that leaks on the way to the door. You write the game as a script of scenes, characters, facts, and rules. The engine plays it one tick at a time, the same way every run, and can rewind to any recent moment.

It suits point-and-click adventures, turn-based parser games, and small systemic simulations. It is not a 3D or physics engine.

Drawing spiritual inspiration from the tight, deterministic simulation models of Chris Sawyer's *RollerCoaster Tycoon*, the actor/cue architecture of Sierra's *SCI* and LucasArts' *SCUMM*, and the emergent relationship graphs of *Dwarf Fortress*, BeSpoke treats **the language runtime as the spine of the engine**.

---

## Core Tenets

1. **The engine runs the game; the screen only shows it (Engine-as-Spine).** The engine owns the clock, the characters, the map, and the facts. The window (SDL2 on the desktop, a canvas in the browser) and the audio draw and play what the engine reports, and pass player input back; they never change the world directly.
2. **Scripts compile to bytecode.** A hand-written compiler in Zig turns a `.bespoke` script into compact instructions for the engine's virtual machine (VM), either when the game starts or ahead of time into a checked `.bspk` package.
3. **The world is a table of facts.** Everything the game knows is a row of four values: `(subject, relation, object, expires_at_tick)`, such as "the Guard carries the Cheese". A fact with an expiry tick disappears on its own. The rows sit in four flat columns (`std.MultiArrayList(Fact)`) with no pointers, so a snapshot copies those columns and the name tables as raw bytes, and rewinding copies them back.
4. **Time is whole ticks.** A routine can `wait`, `wait until` a fact holds, or be interrupted by a rule and then resume where it paused. The clock counts whole ticks (one per second by default, adjustable while playing); nothing in the simulation depends on frame timing or fractional seconds.

---

## A First Script: The Tavern Heist

This is [`scenarios/scripts/tavern_heist.bespoke`](scenarios/scripts/tavern_heist.bespoke), runnable with the stock engine CLI:

```
scene Tavern:
  cast: Guard, Bard, Cat
  props: Fireplace, BarCounter, WineCask
  marks: Hearth, Bar, Cellar

relation Carries(holder, item)
relation CharmedBy(listener, musician)

entity Cheese

remember Carries(Guard, Cheese)

routine Patrol(Guard):
  walk Guard to Cellar
  wait 5 ticks
  walk Guard to Hearth

when CharmedBy(Guard, Bard):
  interrupt Guard with:
    face Guard toward Bard
    wait 4 ticks

when Carries(Cat, Cheese):
  interrupt Guard with:
    face Guard toward Cat
    wait 2 ticks
```

```bash
zig build run -- run scenarios/scripts/tavern_heist.bespoke --headless
```

Read it as: the Guard patrols; if the Bard charms him, or the Cat gets the Cheese, he stops to look before carrying on. The language also covers dialogue choices, several scenes, combining items, what characters believe, and short melodies that act as spells (`draft Kindle(C, D, E, C) reverse Douse`, `weave Kindle on Brazier`). See the [authoring guide](docs/AUTHORING.md), the [script reference](docs/script_spec.md), the [manual](docs/manual.html), and the [glossary](docs/GLOSSARY.md) for the terms used here.

---

## What the Engine Provides

| Area | Highlights |
| --- | --- |
| Relational spine | Facts in one fixed memory block, expiry ticks, single-value properties, multi-clause pattern queries, raw-byte snapshots with a checksum |
| VM & fibers | Cooperative routines, `wait` / `wait until`, priority interrupts, edge-triggered `when` rules |
| Language | Hand-written lexer, parser, and code generator; `bespoke check` diagnostics with line and column; `room` blocks placing marks, props, walkways, and exits in art pixels; `dialogue` blocks run by `talk`; one-line `respond` tables, regions, `hands off`, and `game over` |
| Spatial | Waypoint graphs, A* pathfinding, scene partitioning, hotspots, portals; movers (`wander`, `follow`, `chase`), walk-behind layers with triggers and no-go areas, scalers, eight-way direction loops, and `walk area` floors for ground clicks |
| Narrative | Dialogue choices pruned by facts, NPC beliefs, values, red lines, dilemmas and persuasion, derived hints, private-hand decisions, spellbooks, item combining and transfer, musical drafts on a distaff |
| Art & Formats | True-colour QOI pixel art from PNGs or inline scripts, `look` appearances, clickable `area`s and attached `part`s, `include` files, `clock: turns`, `BSP1` format-1 packages, and `BSV1` version 1 to 5 saves |
| Emergent society | Autonomous needs-driven agents, witnesses, rumor spread, and justice cascades over the fact store, configured per game: any roster, needs, roles, and places (`src/society.zig`) |
| Time | Rewind and timeline scrubbing; temporary branch worlds on a countdown (`TemporalHypervisor`) |
| Peripherals | SDL2 window with verb bar and HUD, procedural chiptune + OPL2 FM (`@f0`..`@f7`) + SID (`@s0`..`@s7`) synth audio (`--no-audio` for quiet desktop runs), CRC32-checked `.sav` slots, `wasm32-freestanding` target |
| Studio | [`site/studio.html`](site/studio.html), one browser page to start a project or open any demo example, edit script text, paint PNG art (brushes, shapes, palettes, stencils, symmetry, copy/paste, animation, text stamps, warps, layers, dockable toolbars), lay out rooms and grids, compose 4-channel MML in the Music Tracker, edit cast/dilemmas/dialogue, play beside live facts, and export one HTML page |

---

## Quick Start

The current release is [1.10.0](https://github.com/aedmark/bespoke-engine/releases/tag/v1.10.0), with a static Linux x86_64 CLI, an SDL2 desktop build, and the stock browser runtime. To build from source on Linux, use Zig 0.17.1 and the SDL2 development libraries.

```bash
# Engine and proof tests, and the WebAssembly builds
zig build test
zig build wasm wasm-proofs harbour
python3 tools/build_site.py

# Both public command-line tools report the package version
zig build run -- --version
zig build run-proof -- --version

# The engine CLI: run, compile, and check scripts (`--root` sets project root, `--no-audio` disables SDL audio)
zig build run -- check scenarios/scripts/tavern_heist.bespoke
zig build run -- compile scenarios/scripts/tavern_heist.bespoke -o /tmp/tavern_heist.bspk
zig build run -- run /tmp/tavern_heist.bspk --headless

# Showcase and Studio: rebuild Wasm modules, packed games, site/, and site/studio.html
python3 tools/rebuild_site.py

# Start your own game beside this checkout (default stage UI, or `--template text` for a parser game)
./zig-out/bin/bespoke init lighthouse
./zig-out/bin/bespoke init my_text_game --template text
cd lighthouse && zig build test && zig build run
```

`bespoke init` includes the engine's MIT notice as `LICENSE-BeSpoke` and leaves the game's license to you. For a new game from start to finish, read in order: [First-Game Tutorial](docs/FIRST_GAME.md) (scaffolding and publishing), [Authoring Guide](docs/AUTHORING.md) (scripts, scenes, parser flow, art, audio, testing), [Script Reference](docs/script_spec.md) (full language syntax), and [Supported Zig API](docs/API.md) (custom hosts). See [editor setup](editors/vscode/README.md) for TextMate syntax highlighting.

Run `zig build bench` to measure native and browser simulation throughput, or `zig build harbour` to verify, benchmark, and play the [ten-scene Harbour reference game](scenarios/harbour/README.md). See [benchmarks and size budgets](docs/BENCHMARKS.md) for requirements and interpretation.

The repository layers:

| Path | What it is |
| --- | --- |
| `src/` | The engine, exported as the `bespoke` module and built as the `bespoke` CLI |
| [`scenarios/`](scenarios/README.md) | Full game projects (`harbour/`, `lantern_watch/`, `sunken_vault/`) and standalone CLI scripts (`scenarios/scripts/`) |
| [`proofs/`](proofs/README.md) | Proofs of concept: Zig programs that drive the engine to verify a feature end to end, built as `bespoke-proofs` |
| `studio/` | BeSpoke Studio's sources, built into `site/studio.html` |

---

## Proofs of Concept

Each proof is a small playable scene that shows an engine feature working end to end. All nineteen run headless, open in the SDL2 window on desktop, check their own outcome with exact rewind/replay where applicable, and have standalone browser pages in [`site/`](site/index.html). Proofs depend on the engine; the engine never imports a proof (the compiler enforces this, see [D-031](docs/DECISIONS.md)).

```bash
zig build run-proof -- --bell-tower       # interactive
zig build run-proof -- --bell-tower --headless  # scripted verification
zig build test-proofs                     # every proof's tests
```

| Flag | Proof | Demonstrates |
| --- | --- | --- |
| `--tavern` (default) | The Tavern Heist | Facts, a patrolling routine, rules that interrupt it, rewind |
| `--spitting-contest` | The Pip-Spitting Green | Rules that fire when a fact stops holding or expires |
| `--borrowed-beard` | The Borrowed Beard | Several scenes; combining items in the inventory |
| `--sword-fighting` | Brackwater Barbs | Turn-taking duels where you learn comebacks by hearing them; characters tire of repeated questions |
| `--village` | The Living Village | The society mechanic: six villagers with needs, rumours, and an arrest |
| `--lamp-point` | The Donkey of Lamp Point | A hazard that interrupts the player, timed windows, moving down to a new scene |
| `--three-tides` | The Well of Three Tides | Three playable characters, items passed between them, the past changing the future |
| `--weathercock` | The Copper Weathercock | A temporary copy of the world on a countdown that merges back or is thrown away |
| `--bell-tower` | The Bell Tower | Four-note tunes (drafts) that act as spells, forwards or reversed |
| `--grog` | Caustic Grog | Containers that wear out, pouring between them, spilling while carried |
| `--saltmarket` | The Saltmarket | Three routes through one puzzle; choosing one locks the others and limits the dialogue |
| `--grid` | The Castle Fire Escape | Fire, smoke, and water spreading across a grid of cells |
| `--observatory` | The Larkspur Observatory | Characters with goals who chase and intercept the player; typed commands |
| `--word-foundry` | The Word Foundry | Spell words learned from clues; two combinations resolve and a wrong one refuses without changing anything |
| `--cinder-table` | The Cinder Table | Private hands and scored plays: each seat plays only cards it knows, follows the led suit, and leads into a suit an opponent has shown to be void in |
| `--valerius` | Valerius and the Bread | Values, red lines, a five-tier dilemma, appeals the player must learn, and drift carried into a later scene |
| `--lamplighter` | The Lamplighter's Round | Pixel art imported from PNG files at build time: backdrops, animated sprites, and lamps whose art follows a fact |
| `--tide-beacon` | The Tide Beacon | Four palette colour cycles animating one static 320x180 PNG backdrop and a hand lantern at 60 Hz without touching world state |
| `--long-gallery` | The Long Gallery | Watching a room the player is not in: an agenda plays out in a locked studio while the gallery frame stays put |

---

## Showcase Website

The showcase homepage links [Lantern Watch](site/lantern-watch.html), [BeSpoke Studio](site/studio.html), the [Music Showcase](site/music.html) (FM, SID, and custom patches), and standalone pages for all nineteen proofs in `site/`. [The Harbour](site/harbour.html), [The Sunken Vault](site/sunken-vault.html), [Signal 47](site/signal-47.html), and [The Paper Kingdom](site/paper-kingdom.html) also have standalone pages. All showcase pages run from `file://` with the engine's audio (`D-122`); the [manual](docs/manual.html) is a static reference (`D-047`).

Run `python3 tools/rebuild_site.py` (or `python3 tools/rebuild_site.py --check`) to rebuild the Wasm modules, packed game pages, showcase pages, and BeSpoke Studio in order. See the [showcase build sequence](docs/TESTING.md#showcase-build) for individual steps and `python3 tools/deploy_site.py export` to prepare `dist/site/` for hand upload (`D-074`).

---

## Known Limitations

- A falling one-shot `when` rule (`when !...`) still cannot read trigger variables because no active row remains (`D-161`); rising and expiry one-shot `when` rules (`D-324`), `when each` (`D-170`, `D-325`), and `on cue` handler bodies bind them.
- BeSpoke Studio's automated checks cover tiled window management, the Art Editor, the 4-channel Music Tracker, non-FSA file pickers, and narrow-viewport touch flows in headless Chrome; OS-native File System Access permission dialogs and physical-device touch feel live in [`docs/runbooks/studio-hand-test.md`](docs/runbooks/studio-hand-test.md).
- All nineteen proofs run headless and open in the SDL2 desktop window (`P67-04`); seventeen windowed proofs passed the 1.0.0 [release hand-test](docs/runbooks/release-hand-test.md) on Linux (2026-11-26, `P48-05`). A project made by `bespoke init` builds, tests, and runs on Linux and macOS in its own GitHub CI; Windows is not a release target until a Windows contributor maintains it (`D-143`).
- The uploaded showcase site is checked by hand by the maintainer (`D-074`), and the [manual](docs/manual.html) stays a static reference (`D-047`).

---

## Repository Documentation

The [documentation map](docs/README.md) says which document owns which fact. The [manual](docs/manual.html) answers What, How, and Why for each component and links the code that backs it.

| Document | Purpose |
| :--- | :--- |
| [`AGENTS.md`](AGENTS.md) | Canonical instructions and standing conventions for coding agents |
| [`ROADMAP.md`](ROADMAP.md) | Planned and finished work by phase, with stable IDs (`P<phase>-<nn>`) |
| [`docs/FIRST_GAME.md`](docs/FIRST_GAME.md) | Executable first-game tutorial from `bespoke init` to single-file web export |
| [`docs/AUTHORING.md`](docs/AUTHORING.md) | Authoring guide: scenes, dialogue, reactive puzzles, parser games, testing, and the host API |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | Component map, data flows, invariants, and trust boundaries |
| [`docs/DECISIONS.md`](docs/DECISIONS.md) | Append-only design decisions (`D-NNN`), held tensions, and open questions (`Q-NNN`) |
| [`docs/GLOSSARY.md`](docs/GLOSSARY.md) | Plain-language definitions of the project's terms, and which word to use |
| [`docs/HANDOFF.md`](docs/HANDOFF.md) | Current project state, verification tally, and session log |
| [`docs/TESTING.md`](docs/TESTING.md) | Verification suites, commands, and proof boundaries |
| [`docs/SECURITY.md`](docs/SECURITY.md) | Security model, bytecode/package/save bounds verification, and reporting |
| [`docs/COMPATIBILITY.md`](docs/COMPATIBILITY.md) | Compatibility guarantees for released `.bspk` packages and `.sav` saves |
| [`docs/API.md`](docs/API.md) | Supported Zig API for desktop hosts, headless tools, and browser decks |
| [`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md) | Contribution workflow for human and agent contributors |
| [`docs/CHANGELOG.md`](docs/CHANGELOG.md) | User-visible change notes |
| [`docs/manual.html`](docs/manual.html) | Standalone interactive 3x What/How/Why manual and developer guide |
| [`docs/state.html`](docs/state.html) | What the engine can do today, for newcomers and for development teams |
| [`scenarios/README.md`](scenarios/README.md) | Index of full sample games (`harbour/`, `lantern_watch/`, `sunken_vault/`) and CLI scripts |
| [`proofs/README.md`](proofs/README.md) | Feature-verification proofs built as `bespoke-proofs`, scripts, and goldens |
| [`site/index.html`](site/index.html) | Public showcase website; its gallery links one standalone page per proof |
| [`site/studio.html`](site/studio.html) | BeSpoke Studio, the browser workspace for editing, playing, and exporting a game |
| [`docs/whitepaper.md`](docs/whitepaper.md) | The original vision statement (2026-11-04), kept as written |

---

## Verifying Documentation

The project includes an invariant checker that verifies document consistency, link validity, and roadmap references:

```bash
python3 tools/check_docs.py
```
