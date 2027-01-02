# Decisions

Short, append-only record of choices that a future session might otherwise re-litigate. One entry per decision.
Newest at the bottom. To reverse a decision, add a new entry that supersedes it; the old one keeps its text and only
its status changes ("superseded by D-MMM"). An "Update, same session" note at the end of an entry is fine while it is
still on the working branch.

Record pre-existing choices too, the first time a session has to understand them ("status: accepted, recorded
YYYY-MM-DD"): the reason something is the way it is gets lost faster than the code. Every constraint in the codebase is
an answer to an earlier question or failure mode; recording that originating question here stops a future session from
removing a fence whose purpose it forgot.

Format:

```
## D-NNN Title  (YYYY-MM-DD, status: proposed | accepted | rejected | superseded by D-MMM)
**Context:** the originating question, failure mode, or measurement this choice answers (and the roadmap item or bug).
**Decision:** what we chose (numbered points if there are several).
**Alternatives:** what else was considered, and why not (one line each). Optional, but it is what stops the
re-litigation.
**Consequences:** what it costs or constrains; what was left out and why.
**Review trigger:** an event that should cause reconsideration. Optional.
```

---

## D-001 Unified Engine-as-Spine Architecture (2026-11-04, status: accepted)
**Context:** Debated whether BeSpoke should be a drop-in behavioral script plugin for external general-purpose engines (Godot, Unity, Unreal) or an independent engine runtime.
**Decision:** Build BeSpoke as a unified standalone engine runtime where the language runtime is `main()` and owns simulation state, ticks, and spatial topology.
**Alternatives:**
- Drop-in decision box / plugin for Godot or Unity: rejected due to the "split-brain" dual-truth problem, heavy FFI glue code tax, and having to nerf high-level spatial semantics like `walk` to the lowest common denominator across disparate physics/gravity setups.
- Text-only narrative plugin (Ink/Yarn model): rejected because our target is embodied systemic and physical agent simulation, not dialogue trees.
**Consequences:** We must implement our own discrete spatial model (node/waypoint graphs or tilemaps) and a downstream display bridge (Raylib/Sokol), but we gain absolute simulation determinism, zero-cost memory snapshot saves, time-travel debugging, and pristine domain-level verbs.

## D-002 Custom Bytecode VM in Zig (2026-11-04, status: accepted)
**Context:** Need a fast, lightweight, self-contained compilation and runtime environment without multi-gigabyte compiler toolchains.
**Decision:** Implement both the compiler front-end and the execution virtual machine in Zig, compiling source directly to a custom, compact bytecode.
**Alternatives:**
- Heavyweight optimizing compiler backend: rejected because of slow compilation times, heavy dependencies, and bloated binary footprints.
- Embed Lua or WASM: rejected because we require direct control over memory layout arenas, custom fiber stacks, and cache-coherent Structure-of-Arrays (SoA) fact storage.
**Consequences:** Hand-written lexer, parser, and bytecode emitter are required; in return, we get sub-millisecond compile times, instant script reloading, and zero external build dependencies beyond the Zig compiler.

## D-003 Flat Relational Fact Model with Built-in Expiration (2026-11-04, status: accepted)
**Context:** Entities in systemic narrative games need rich dynamic relationships (possession, moods, temporary status effects, charm, alerts) without complex pointer graphs or GC fragmentation.
**Decision:** All mutable game state is represented as flat 4-tuple relational facts: `(subject: EntityId, relation: RelationKind, object: EntityId, expires_at_tick: u64)`, stored contiguously in a Zig `std.MultiArrayList(Fact)`. State changes occur via declarative `remember` and `forget`. Temporary effects specify `for N ticks`, setting `expires_at_tick = current_tick + N`.
**Alternatives:**
- Traditional OOP scene graph / component pointers: rejected due to pointer swizzling overhead on save/load, cache misses, and memory fragmentation.
- Archetype-based ECS (e.g. Flecs): rejected because binary and ternary relationships between multiple entities (e.g., `Carries(Guard, Cheese)` or `CharmedBy(Target, Bard)`) are awkward to model as single-entity archetypes.
**Consequences:** Memory snapshots for save games and replays are trivial `memcpy` operations over contiguous arenas. Status effects decay naturally without manual timer bookkeeping.

## D-004 Fiber-Based Temporal Primitives and Interrupt Stacks (2026-11-04, status: accepted)
**Context:** Game scripting often degenerates into state-machine boilerplate, tick counters, and callback spaghetti when managing long-running behaviors (patrols, waiting, interruptions).
**Decision:** Entity routines run as lightweight bytecode fibers with first-class `wait <ticks>` and `wait until <condition>` suspension. Preemptive events (`when <condition>: interrupt <entity> with:`) pause the active routine, push an execution frame onto the entity's interrupt stack, execute the interruption sub-routine, and pop to resume the prior routine once the condition clears.
**Alternatives:**
- Frame delta callbacks (`_process(delta)` in Godot / `Update()` in Unity): rejected because state machine boilerplate and timer variables proliferate rapidly.
- Behavior Trees: rejected because linear narrative flows with interrupts become overly complex node trees.
**Consequences:** Writing complex multi-step behaviors with emergency interruptions feels like sequential code while running fully cooperatively and deterministically.

## D-005 Room/Waypoint Node Graphs for Spatial Topology (2026-11-04, status: accepted)
**Context:** Choosing the initial spatial representation model for the BeSpoke Engine spine.
**Decision:** Implement a Room and Waypoint Node Graph model as the primary spatial topology, tailored for graphical point-and-click adventure games (in the tradition of Sierra SCI and LucasArts SCUMM). Rooms are container entities; waypoints and walk-boxes define navigation within rooms; portals link rooms. 2D discrete tile grids are deferred to future roadmap phases.
**Alternatives:**
- 2D Discrete Tile Grid as primary: deferred; better suited for top-down construction/management simulations, but less natural for cinematic adventure scenes with perspective scaling and walk-polygons.
- Full continuous 3D physics mesh: rejected per D-001; creates unnecessary complexity and bloat.
**Consequences:** Pathfinding is fast A* graph traversal over sparse waypoint networks. Moving between rooms is modeled as discrete portal transitions.

## D-006 Linear Scan Baseline for Relational Queries (2026-11-04, status: accepted)
**Context:** Determining indexing strategy for pattern-matching queries like `where Relation(subject, _)`.
**Decision:** Use contiguous linear scans over `MultiArrayList(Fact)` Structure-of-Arrays (SoA) columns as the engine's query baseline.
**Alternatives:**
- Secondary hash tables or entity-indexed sparse bitsets: rejected for initial phases; secondary indices add overhead to every `remember`/`forget` mutation and complicate pure `memcpy` arena serialization.
**Consequences:** In adventure game scenes with hundreds to low thousands of facts, scanning contiguous 2-byte relation slices in L1 cache executes in nanoseconds with zero allocation overhead. Secondary indexing can be introduced transparently in the future if profiling indicates a bottleneck.

## D-007 Unified Ternary Facts with Functional Property Overwrites (2026-11-04, status: accepted)
**Context:** Deciding how to represent continuous stats (e.g. Health, Gold, Alertness) vs. entity-entity relations.
**Decision:** Unify all state into ternary relational facts where the third slot (`object_or_value: u32`) can hold either an `EntityId` or an immediate scalar value. Relations are categorized as either sets (multiple rows allowed per subject, e.g. `Carries`) or functional properties (single row per subject, e.g. `Alertness`), where `remember Property(subject, new_val)` automatically overwrites any existing value for that property.
**Alternatives:**
- Dedicated component stats tables per entity: rejected; bifurcates the query syntax and introduces multiple distinct storage paradigms into the engine.
**Consequences:** The entire engine state remains in one contiguous fact table with uniform DSL query syntax (`where Alertness(Guard, lvl) and lvl > 50`).

## D-008 SDL2 Peripheral Display Consumer (2026-11-04, status: accepted)
**Context:** Need a fast, portable 2D graphical display peripheral to consume double-buffered `RenderFrame` snapshots, render waypoints, rooms, actors, and HUD, and capture mouse input for point-and-click adventure gameplay.
**Decision:** Implement an SDL2 display consumer (`src/display/renderer.zig`) linked strictly as a downstream peripheral. The core simulation engine remains self-contained with zero external dependencies. Mouse clicks on waypoints emit high-level motor intents (`walk_to`) targeting the designated player character.
**Alternatives:**
- Sokol (`sokol_app` + `sokol_gfx`): rejected for initial graphics window because SDL2 is already installed natively on the host environment and provides built-in 2D primitive rendering (`SDL_Renderer`) and immediate event queues without writing custom OpenGL shaders.
- Raylib: rejected because SDL2 is directly available and links cleanly via `-lSDL2` without package installation or vendoring.
**Consequences:** Core engine (`bespoke` static library) remains pure Zig with zero dependencies. Executables that include the graphical frontend link against `SDL2` and `libc`.

## D-009 Unifying Adventure Verbs as Cues and Hotspots as Entities (2026-11-04, status: accepted)
**Context:** Need a clean model for classic point-and-click adventure interactions (LookAt, PickUp, TalkTo, Use) and static scene hotspots (examine text, props) without bloating the runtime with separate scripting subsystems.
**Decision:** Treat all classic adventure verbs as discrete cues (`on cue LookAt(actor, target)`), and model scene hotspots as first-class `EntityId`s registered in the spatial graph with interaction bounds, examine descriptions, and hover tags.
**Alternatives:**
- Hardcoded verb tables and bespoke hotspot script callbacks: rejected because it introduces a duplicate state and handler pipeline alongside the existing VM cue dispatcher.
- Full UI-driven interaction scripting in host/peripheral: rejected because it violates D-001 (Engine-as-Spine) by shifting game interaction logic into the display consumer.
**Consequences:** Hotspots participate in the uniform relational fact database (`InRoom`, `Carries`, etc.), can be dynamically enabled or disabled via relational facts, and are examined or triggered using the existing `VM` cue mechanism.

## D-010 Reactive Simulation Engine with Multi-Clause Relational Joins and Priority Rule Cascades (2026-11-04, status: accepted)
**Context:** Need continuous reactive rule evaluation (`when <conditions>:`) in the simulation engine spine so NPC behaviors, systemic alertness, and world reactions respond immediately without manual polling boilerplate in routine loops.
**Decision:** Implement a multi-clause relational pattern matcher in `World` supporting relational conjunctions (`where A and B and C`) and variable joins across active facts. Implement a reactive rule engine in `VM` that tracks edge-triggered condition satisfaction (`false -> true`), evaluating rules on tick boundaries and fact mutations, and automatically preempts target fibers via priority-tiered interrupt stacks.
**Alternatives:**
- Manual polling in fiber routines (`wait 1 tick`, `if has_fact(...)`): rejected because it litters entity routine scripts with defensive polling and causes latency/jitter in reaction times.
- RETE algorithm network: rejected as overly complex for hundreds to thousands of facts; backtracking join over contiguous SoA fact columns in L1 cache executes in microseconds and preserves zero-overhead `memcpy` state serialization (D-001, D-003, D-006).
**Consequences:** Entities react systemically to world changes (e.g. theft, alerts, charm) with deterministic priority resolution and clean resumption once interrupts complete.

## D-011 In-Engine Developer Dashboard, Snapshot Scrubber, and Live REPL Console (2026-11-04, status: accepted)
**Context:** Need immediate live visibility into the running simulation (active facts, fibers, call stacks, spatial coordinates) and the ability to scrub historical state and inject facts or commands on the fly.
**Decision:** Implement an in-engine developer dashboard overlay, an interactive timeline scrubber bar, and an in-game live REPL console directly within the peripheral window consumer (`src/display/renderer.zig`) reading double-buffered `RenderFrame` debug state. Commands (`remember`, `forget`, `walk`, `rewind`, `step`) modify the simulation spine directly without pausing or recompiling.
**Alternatives:**
- External web-based debugger / WebSocket server: rejected as external bloat; native SDL2 rendering gives instant 60 Hz zero-latency in-game inspection.
- GDB / lldb CLI only: rejected because low-level memory debuggers do not understand high-level relational facts, fibers, or simulation ticks.
**Consequences:** Developers can inspect active facts, rewind to any tick with a single click, and inject systemic facts live in running simulations.

## D-012 High-Level Stageplay Taxonomy, Falling-Edge Triggers, and TTL Expiration Hooks (2026-11-06, status: accepted)
**Context:** Authors writing systemic adventure games need natural theater-like script syntax (`scene:`, `cast:`, `props:`, `marks:`, `now <X> is <State>`) and reactive lifecycle hooks for when states terminate or temporary facts expire (`when <X> stops being <Y>:`, `when <Entity> forgets <Relation>:`), demonstrated by the classic Monkey Island 2 Spitting Contest puzzle.
**Decision:** Extend the BeSpoke compiler front-end with stageplay taxonomy declarations that register rooms, agents, hotspots, and waypoints directly from script text. Lower natural state assertions (`now X is Y`, `now X is not Y`) into relational database operations on `World`. Extend the VM reactive rule engine to support falling-edge transitions (`true -> false`) and TTL fact expiration events, firing interrupts without manual timer bookkeeping or polling.
**Alternatives:**
- Requiring authors to write low-level `entity`, `relation`, and Zig setup code for every waypoint/hotspot: rejected as overly verbose and hostile to narrative designers.
- Polling in background routines to check if a timer ended: rejected because it reintroduces frame-based polling boilerplate that BeSpoke's Engine-as-Spine explicitly eliminates (D-004, D-010).
**Consequences:** Authors can write readable, theater-like scripts with ambient routines, natural state transitions, and edge-triggered event cascades.

## D-013 Two-Operand Inventory Combining and In-Hand Crafting (2026-11-06, status: accepted)
**Context:** Classic adventure games require combining items in inventory (e.g. `Use Syrup on CatHairTape` or `Combine Tape + Wire`) to create composite items before applying them to the world. Currently, the BeSpoke engine only handles unary verbs (`Use Item on WorldHotspot`) with 2 cue parameters `(Actor, Target)`.
**Decision:** Extend the cue system and language front-end to support ternary `Uses` cue signatures: `Uses(Actor, ItemA, ItemB)`. When the player selects an inventory item and clicks a second inventory item in the tray, the engine emits a 3-argument cue `(actor, primary_item, secondary_item)`. The cue matcher treats item combining as commutative by default: a handler declared as `on cue Uses(Gabriel, MapleSyrup, CatHairTape):` will match whether the player applies syrup to tape or tape to syrup.
**Alternatives:**
- Requiring authors to write two separate cue declarations for every combination (`Uses(A, B)` and `Uses(B, A)`): rejected as error-prone script duplication.
- Inventing a separate `combine` keyword and subsystem distinct from `Uses`: rejected because conceptually "combining" is simply using one item on another, and keeping `Uses` preserves uniform cue mechanics (D-009).
**Consequences:** The compiler lowers 3-parameter cue declarations with composite signature indexing; the VM cue dispatcher matches commutative item pairs; and the display renderer tracks an `active_in_hand_item` state allowing players to click an item, see an in-hand cursor indicator, and click either a world object or another inventory item.

## D-014 Multi-Scene Graph Partitioning, Routine Scoping, and Dynamic Backdrop Transitions (2026-11-06, status: accepted; routine scoping superseded by D-139)
**Context:** Systemic adventure simulations require multiple distinct narrative locales (e.g., Tavern Common Room vs. Wine Cellar, or Hotel Corridor vs. Garden Fence in GK3). Navigating between them requires switching active waypoints, stage marks, and visual backdrop palettes, while ambient behaviors specific to the previous scene pause and target scene routines start or resume. Crucially, all global relational facts (player inventory, item states, cross-scene puzzle progression) must persist uninterrupted in the relational World arena.
**Decision:** Implement first-class multi-scene simulation support across compiler, VM, spatial system, and renderer:
1. **DSL Syntax & Opcode:** Add `transition to scene: <TargetScene>` to BeSpoke grammar and `Opcode.transition_scene` (0x44) to bytecode. The VM tracks `current_scene: ?EntityId`.
2. **Routine Scoping:** When transitioning between scenes, the VM pauses fibers whose owner is the departed scene and wakes or resumes fibers associated with the target scene.
3. **Spatial Partitioning:** Partition `SpatialGraph` waypoints and `SpatialSystem` hotspots by `room: EntityId`. Introduce `transition_actor` to reposition actors onto entry marks in the new topological environment.
4. **Display Renderer Dynamic Backdrops:** Extend `RenderFrame` with `current_scene`. The peripheral renderer switches backdrops dynamically (e.g. Booty Island outdoor field, Tavern interior, Wine Cellar) and scopes visible waypoints and interactables to the active scene.
5. **Relational Fact Invariant:** Relational facts in `World` remain global and continuous across scene boundaries, preserving inventory, functional properties, and causal state without manual serialization.
**Alternatives:**
- Destroying and reinitializing the entire simulation World per scene: rejected because cross-scene inventory, character knowledge, and relational world states would require cumbersome save/load serialization cycles.
- Monolithic single-scene coordinate planes with all waypoints active simultaneously: rejected because unrelated scene marks and background routines would clutter the renderer and leak ambient events across distant rooms.
**Consequences:** Multiple narrative locations can be authored within a single unified script; scene transitions smoothly swap ambient audio/visual context while preserving relational puzzle progression.

**Update (D-139, 2026-11-20):** The routine-scoping clause is retired. `transition_to_scene` no longer pauses or wakes fibers, so a scene's routines keep running whether or not the player is there. The rest stands: scene identity partitions waypoints, hotspots, and the view, and relational facts stay global.

## D-015 Relational Dialogue Choice Trees and Dynamic Fact-Based Pruning (2026-11-06, status: accepted)
**Context:** Narrative adventure games require branching conversation trees where dialogue choices dynamically appear, disappear, or modify based on active relational world facts (e.g. asking to rent a motorcycle requires carrying a driver's license; inquiring about a mystery clue disappears once answered). Hardcoding choice trees in host-language if/else ladders causes script fragmentation and breaks hot-reloading and time-travel rewinds.
**Decision:** Implement first-class conditionally guarded dialogue choices in BeSpoke DSL (`P13-01`), VM runtime pruning (`P13-02`), and display renderer balloon UX (`P13-03`):
1. **Grammar & AST:** Add `kw_choice` keyword to lexer and parser. A choice statement `choice "Option text" [if Condition]: <body stmts>` supports relational fact patterns (`if HasFact(...)`, `if not HasFact(...)`, `if Carries(...)`). Consecutive choice statements compile into a unified choice block.
2. **VM Runtime Pruning:** The VM evaluates choice condition expressions against the contiguous `World` fact store at balloon spawn time (`eval_expr`, `prune_dialogue_choices`). Unsatisfied branches are culled before rendering, ensuring the player is presented only with valid conversational options.
3. **Display Renderer Dynamic Sizing & Hotkeys:** Extend `SpeechBalloon` to support variable-length choice sets (up to 9 choices) with dynamic height calculation (`bh = 48 + choice_count * 26`). Add dual input handling: clicking with mouse or pressing keyboard number keys (`1-9` / numpad `1-9`) selects corresponding dialogue options.
**Alternatives:**
- Static dialogue trees where unavailable options are shown grayed out: rejected as default because narrative immersion in detective/investigation games requires secret or unearned leads to remain hidden until discovered.
- External dialogue node editors (Yarn/Twine/Ink JSON): rejected because external dialogue graphs lack direct sub-microsecond access to BeSpoke's contiguous SoA relational fact store and cannot participate seamlessly in simulation time-travel rewinds (D-001, D-003).
**Consequences:** Authors can declare rich, responsive branching dialogues directly in script text; dialogue options react systemically to inventory, knowledge facts, and world states with zero runtime garbage collection.

## D-016 The Gabriel Knight 3 Cat Moustache Puzzle Scenario and Multi-Scene Narrative Integration (2026-11-06, status: accepted)
**Context:** Proving the engine's capability for systemic adventure game narratives requires executing a complex, multi-scene puzzle with multi-step item crafting, dynamic inventory interactions, and relational dialogue pruning. The infamous "Cat Moustache" puzzle from *Gabriel Knight 3* represents the ultimate stress test: breaking into a room, taping a fence hole, startling a cat with a water spray, peeling fur from adhesive, crafting fake facial hair with breakfast syrup, altering a passport photo with a marker, and deceiving a skeptical French shopkeeper through dynamically guarded dialogue trees.
**Decision:** Implement the complete Gabriel Knight 3 vertical slice in `src/gk3_moustache.zig` (`P14-01`), integrate multi-scene backdrops and custom actor tokens in `src/display/renderer.zig` (`P14-02`), and provide `--gk3` CLI execution with headless simulation and interactive 60 Hz playability (`P14-03`):
1. **BeSpoke DSL Narrative Scenario:** Author `GK3_MOUSTACHE_SCRIPT` declaring 3 partitioned scenes (`Hotel Corridor`, `Hotel Garden`, `Bike Rental Shop`), ambient routines (`MoselyPacing`, `CatNapping`), item-on-item crafting (`Uses(Gabriel, CatHair, Syrup)`, `Uses(Gabriel, Marker, MoselyPassport)`), and fact-guarded dialogue choice blocks (`choice "..." if Disguised(Gabriel):`).
2. **2D Scene Visual Backdrops & Actor Tokens:** Extend `DisplayBridge` and `renderer.zig` to render authentic French provincial backdrops: Burgundy damask wallpaper and room doors 25/33 for the hotel corridor, stone walls and picketed fence with taped hole for the courtyard garden, and timber beams and motorcycle display for the bike rental shop. Draw custom tokens for Gabriel Knight (tan trench coat, blonde hair, dark shades, and cat moustache when disguised), Franklin Mosely (detective suit with moustache), Madame Buthane (auburn hair, crimson vest), and the stray cat.
3. **Headless & Interactive Playability:** Support `--gk3` and `--cat-moustache` flags in `src/main.zig` with 13-step deterministic headless simulation verification (including time-travel rewinds restoring pre-disguise state) and 60 Hz interactive play with scene jumping hotkeys (`[H]`, `[G]`, `[B]`), puzzle progression hotkeys (`[1]`..`[8]`), and interactive speech balloons.
**Alternatives:**
- Hardcoding the GK3 puzzle in an isolated C/Python script: rejected because BeSpoke's purpose is to prove that complex systemic adventure game scenarios can be scripted cleanly and natively in BeSpoke DSL without engine modifications.
- Implementing a simpler single-room toy puzzle: rejected because the Cat Moustache puzzle exercises every major subsystem built in Phases 1 through 13 (multi-scene transitions, item-on-item combining, falling-edge triggers, spatial waypoints, relational inventory, and dynamic dialogue choice pruning).
**Consequences:** Demonstrates BeSpoke's readiness for production-grade narrative adventure games, validating that complex systemic puzzles with multi-step crafting, spatial movement, and dynamic dialogue trees run deterministically with zero garbage collection and instant time-travel reversibility.

## D-017 Relational Epistemology, Insult Sword Fighting Combinatorial Queries, and Repetition Fatigue Mood Decay (2026-11-07, status: accepted)
**Context:** Dialogue trees in classic adventure games often drown in ad-hoc boolean flag spaghetti (e.g., tracking 16 heard insults and 16 mastered counters across roaming pirates and the Sword Master Carla in *The Secret of Monkey Island*). Furthermore, conventional engines (Inform, TADS, AGS) model conversations as static vending machines: NPCs repeat identical monologues indefinitely without acknowledging player pestering.
**Decision:** Implement relational epistemological dialogue modeling in BeSpoke DSL (`P13-04`), runtime combinatorial queries (`P13-05`), and CLI playability (`P13-06`):
1. **Combinatorial Dialogue Memory:** Model conversational knowledge as relational facts (`HeardInsult(fighter, insult)`, `MasteredReply(fighter, reply)`, `Counters(reply, insult)`, `SwordMasterVariant(carla_insult, standard_insult)`). Dialogue choices are generated and pruned dynamically via relational queries over the world fact arena rather than hardcoded flag trees.
2. **Sword Master Target Invariant:** Enforce target-specific validity rules natively in the query layer. When confronting standard pirates, Sword Master insults are pruned or rejected ("if you try to use a Sword Master insult on a regular pirate it won't fly"), while challenging Carla maps her unique elevated retorts to standard counters via `SwordMasterVariant`.
3. **Conversational Repetition Fatigue and Mood Decay:** Track conversational frequency with `Inquired(speaker, topic, count)`. Escalating repetitions transition NPC mood from `.welcoming` to `.annoyed` (`AnnoyedWith(npc, speaker)` for 100 ticks) to `.furious` (`FuriousWith(npc, speaker)` for 250 ticks). When furious, the NPC slams the door and dialogue choices are blocked. As simulation ticks advance via `step_tick()`, the temporary mood facts expire automatically from the contiguous SoA arena, cooling the NPC down.
4. **Tangled World State Interconnection:** Expose player traits and achievements (`DuelsWon`, `Swagger`, `PathChosen`) to dialogue choices, enabling branching paths inspired by *Disco Elysium* and *Indiana Jones and the Fate of Atlantis*.
**Alternatives:**
- 32 mutable boolean flags per character: rejected because combinatorial flag checking creates exponential branching logic that is impossible to maintain and inspect cleanly.
- Static cooldown timers in host script variables: rejected because host-language variables cannot participate in BeSpoke's zero-copy `memcpy` snapshots and instant time-travel rewinds (D-001, D-003).
**Consequences:** Authors can author complex conversational duels and living, reactive NPCs using concise relational rules without flag fluff; conversational state deterministically rewinds alongside physical simulation.

## D-018 Standalone Script File Execution, Bytecode Package Serialization (.bspk), and Diagnostic Tooling (2026-11-07, status: accepted)
**Context:** BeSpoke previously executed scenarios compiled from in-memory Zig string constants (`TAVERN_SCRIPT`, `GK3_MOUSTACHE_SCRIPT`, etc.). Narrative designers need to author external `.bespoke` text files on disk, validate them with compiler line/column diagnostics, compile them into standalone binary asset packages (`.bspk`), and run them in both headless and 60 Hz GUI modes without recompiling the Zig engine spine.
**Decision:** Implement external script execution, binary serialization, and diagnostic tooling across Phases 15-01 through 15-03:
1. **CLI Subcommand Structure (P15-01):** Establish first-class subcommands in `src/main.zig` and `src/runner.zig`:
   - `bespoke run <script.bespoke | game.bspk> [--headless] [--ticks N]`: loads and executes source or bytecode in headless or interactive GUI mode.
   - `bespoke compile <script.bespoke> -o <game.bspk>`: compiles source text into an optimized binary package.
   - `bespoke check <script.bespoke>`: validates syntax and semantics without execution.
2. **Bytecode Binary Asset Specification (.bspk, P15-02):** Implement `src/package.zig` defining a self-contained binary container:
   - Header: 4-byte magic (`BSPB` - BeSpoke Binary), schema version (`u32 = 1`), payload size, and CRC32 checksum over the payload.
   - Payload: Interned entity & relation dictionary tables, spatial waypoints & hotspots, raw bytecode chunk, and entry tables (routines with actor metadata, cue handlers, when rules, and reactive simulation rules).
3. **Untrusted Boundary Validation (P15-02, SECURITY.md):** The asset loader validates magic header, version, CRC32 checksum, element counts, and slice bounds before allocating structures, ensuring malformed or maliciously crafted packages cannot cause buffer overflows or host crashes.
4. **Diagnostic Error Reporting (P15-03):** Enhance `src/compiler/parser.zig` and `src/compiler.zig` with a structured `Diagnostic` type (`line: u32, column: u32, message: []const u8`). The parser emits standard Unix compiler error diagnostics (`<file>:<line>:<col>: error: <message>`) and exits with non-zero code on failure.
**Alternatives:**
- Embedding an external scripting runtime (Lua/Wren): rejected because BeSpoke's Engine-as-Spine architecture requires zero external dependencies, deterministic memory layout, and full integration with continuous `when` rules.
- JSON-based bytecode serialization: rejected for a CRC32-checksummed binary format matching BeSpoke's snapshot serialization architecture (D-001, D-003).
**Consequences:** Complete decoupling of narrative authoring from the Zig toolchain. Game creators can write `.bespoke` files on disk, validate them in CI via `bespoke check`, compile them to `.bspk`, and distribute them to end users running the standalone `bespoke` engine binary.

## D-019 Peripheral Audio Subsystem, Procedural Chiptune Synthesizer, and Decoupled Audio Cue Bridge (2026-11-07, status: accepted)
**Context:** Narrative adventure games require rich auditory feedback—action sound effects (footsteps, pickups, combining items, ship horn blasts, splashes, sword clashes, alert stingers, NPC dialogue chirps, UI clicks) and dynamic scene-specific musical accompaniment. However, BeSpoke's Engine-as-Spine architecture (D-001) mandates that the core simulation runs deterministically on discrete ticks, with zero hardware dependencies, zero external WAV/MP3 asset files, and zero runtime audio thread blocking.
**Decision:** Implement a peripheral procedural chiptune audio subsystem in pure Zig (`src/audio.zig`) with a thread-safe `AudioBridge` consumer in `src/display.zig` and SDL2 callback:
1. **Decoupled Audio Cue Bridge (P16-01, D-001):** The simulation spine emits discrete audio cues into an atomic/mutex-guarded ring buffer inside `AudioBridge`. The peripheral audio thread (SDL2 audio callback at 44.1 kHz) drains events asynchronously without stalling simulation ticks or modifying simulation state. In headless mode or environments lacking audio drivers, the audio device safely bypasses hardware playback while preserving deterministic cue recording and offline PCM buffer rendering for test suites.
2. **Procedural Chiptune Synthesizer (P16-02):** Pure Zig integer DSP engine with zero audio asset files (no WAV/MP3/OGG dependencies). Borrowing phase accumulation and waveform generation techniques from `/home/gordonk/PycharmProjects/whimsy-machine/`:
   - 32-bit phase accumulators (`phase += phase_inc`) with precomputed 44.1 kHz MIDI phase increment lookup table.
   - Pure integer waveforms: variable-duty pulse (12.5%, 25%, 50%, 75%), linear triangle, sawtooth, and 32-bit LCG pseudo-random noise generator.
   - Attack/Decay envelope generators, pitch sweeps (falling sweeps for kicks/splashes, rising sweeps for pickups), and polyphonic voice pooling.
   - Procedural action SFX: `footstep`, `pickup`, `combine`, `horn`, `splash`, `sword_clash`, `alert`, `dialogue_blip`, `click`, `whistle`.
3. **Dynamic Scene Musical Accompaniment (P16-03, D-014):** 4-channel procedural step sequencer (Bass, Lead, Harmony/Chords, Percussion) synthesizing looping thematic melodies tailored to narrative locations:
   - The Tavern Heist (`.tavern`): lively G-Dorian pipe/lute jig.
   - The Wine Cellar (`.cellar`): moody subterranean bassline with ambient triangle echoes.
   - Booty Island Spitting Contest (`.spitting_contest`): jaunty Caribbean pirate march with bouncy pulse bass and snappy snare crack.
   - Mêlée Island High Road (`.high_road`): adventurous seafaring shanty progression.
   - Carla's Sanctuary (`.sanctuary`): dramatic dueling cadence with rapid arpeggios.
   - The Scumm Bar (`.scumm_bar`): rowdy pirate tavern waltz in 3/4 time.
   - French Hotel Courtyard Garden (`.courtyard`): peaceful provincial waltz.
   - French Bike Rental Shop (`.bike_shop`): breezy café accordion/lead rhythm.
   Track switching occurs automatically upon scene transitions (`RenderFrame.get_current_scene()`) or narrative cue triggers.
**Alternatives:**
- Loading external WAV/OGG audio files from disk: rejected because BeSpoke aims for zero external asset dependencies, instant load times, and self-contained executable distribution.
- Embedding a third-party audio engine (SoLoud, FMOD, miniaudio): rejected to maintain zero C/C++ dependencies in core synthesis logic and ensure deterministic integer sample synthesis across all platforms.
**Consequences:** Complete auditory immersion with zero audio asset files, zero audio thread contention on simulation ticks, seamless graceful headless fallback for CI, and reproducible verification via offline PCM buffer rendering.

## D-020 Persistent Save/Load Disk Storage (.sav), Slot Management API, and In-Engine Save Drawer (2026-11-07, status: accepted)
**Context:** While BeSpoke Engine's contiguous memory arena and `World.save_state` / `World.restore_state` (D-003) provide instantaneous in-memory time-travel scrubbing, durable cross-session persistence requires a file-backed save state format on disk, a slot management API supporting numbered slots, quick-save/quick-load, and automatic corrupted save recovery, as well as an interactive in-engine Save/Load drawer and pause menu overlay.
**Decision:** Implement persistent disk save/load storage, slot management, and UI overlay across Phases 17-01 through 17-03 (`src/save.zig` and `src/display/renderer.zig`):
1. **File-Backed Save State Format (`.sav`, P17-01):** Define a self-contained binary save container in `src/save.zig` starting with a fixed header: 4-byte magic (`BSAV`), format version (`u32 = 1`), 32-bit CRC32 integrity checksum computed over the entire payload, and payload byte size. The payload embeds rich slot metadata (`SaveMetadata`: slot ID, simulation tick, playtime in seconds, Unix timestamp, active fact and entity counts, active scene entity ID and human-readable scene name, description string, actor preview coordinates, and a 16x12 RGB332 miniature graphical frame thumbnail), followed by the deterministic `World` snapshot (`World.save_state`), spatial motor agent states (`MotorAgent` positions, waypoints, and active A* path segments), and VM execution state (`current_scene`, cooperative fiber stacks, program counters, wait states, interrupt call stacks, and reactive rule edge states).
2. **Slot Management API & Corrupted Save Recovery (`SaveManager`, P17-02):** Manage 8 numbered save slots (`slot_1.sav` .. `slot_8.sav`) plus a dedicated quick-save slot (` slot 0`, `quicksave.sav`) inside a configurable directory (`saves/`). Before overwriting an existing valid `.sav` file, `SaveManager` preserves a backup copy at `<slot>.sav.bak`. If loading a primary `.sav` file fails magic, version, truncation, or CRC32 checksum verification, `SaveManager` automatically falls back to `<slot>.sav.bak`, restoring the valid state and repairing the primary slot file transparently.
3. **In-Engine Save/Load Drawer & Pause Menu Overlay (P17-03, D-008, D-011):** Integrate a modal Pause & Save/Load Drawer overlay into `DisplayWindow` (`src/display/renderer.zig`), toggled via `[P]`, `[F2]` (Save mode), or `[F3]` (Load mode), alongside direct `[F5]` Quick-Save and `[F9]` Quick-Load hotkeys. The overlay renders each slot card with its 16x12 RGB332 graphical scene thumbnail, occupation/corruption badge, scene name, simulation tick, fact count, and playtime, and emits `UserAction` intents (`save_slot`, `load_slot`, `quick_save`, `quick_load`) handled across all interactive scenario loops.
**Alternatives:**
- Saving only the `World` fact table without spatial motor agents or VM fiber stacks: rejected because mid-walk actor positions, active scene IDs, and suspended fiber wait/interrupt states must resume seamlessly upon loading a disk save.
- Unchecked raw binary dumps without backup files: rejected because disk truncation or bit rot would cause unrecoverable slot loss or unchecked memory corruption at the host filesystem boundary (SECURITY.md).
**Consequences:** Full cross-session durability with CRC32 integrity verification, automatic `.bak` corruption recovery, miniature visual slot thumbnails, and 1-key quick-save/quick-load across all BeSpoke scenarios.

## D-021 Systemic Emergent Simulation Sandbox ("The Living Village"), Autonomous Physiological Drives, Rumor Propagation, and Justice Cascades (2026-11-08, status: accepted)
**Context:** Phases 1 through 17 established BeSpoke Engine's relational fact database, multi-clause joins, continuous reactive `when` rules, A* spatial navigation, and deterministic time-travel and disk persistence across classic adventure game vertical slices. Phase 18 (`P18-01` through `P18-03`) validates BeSpoke's systemic simulation ambition ("The Living Village"): an unscripted settlement where autonomous NPCs act on continuous physiological drives, social relationships, witness detection, rumor propagation, and emergent law enforcement cascades without hard-coded plot trees.
**Decision:** Implement the Living Village systemic emergent simulation sandbox in `src/village.zig` and `src/display/renderer.zig`:
1. **Relational Physiological Drives & Social Schema (`P18-01`, `D-003`, `D-007`, `D-010`):** Represent every villager's internal needs (`Hunger` `0..100`, `Energy` `0..100`, `Gold` `0..100`, `Activity`, `Mood`) as `.property` relations with automatic scalar overwrite (`D-007`), alongside `.set` social and ownership relations (`Friend(a, b)`, `Rival(a, b)`, `Trust(a, b)`, `Grudge(victim, offender)` with TTL, `Owns(owner, item)`, `Carries(holder, item)`). Every discrete simulation tick metabolizes villager drives (`Hunger` rises, `Energy` falls during work/patrol) and evaluates autonomous utility transitions (working at trade posts to earn gold, walking to the `Bakery` or `Tavern` to purchase food when hungry with gold, or walking to `Cottages` to sleep when exhausted).
2. **Emergence Engine: Desperation Theft, Witness Detection, Rumor Propagation, and Justice Cascade (`P18-02`, `D-004`, `D-010`):**
   - *Desperation Crime:* When an impoverished villager's `Hunger` crosses the desperation threshold (`>= 80`) while `Gold == 0`, they navigate to the `Bakery` and commit emergent property theft (`StolenFrom(thief, Baker)`, `CrimeScene(thief, Bakery)`), consuming a stolen `BreadLoaf` to survive.
   - *Witness Detection:* Any non-sleeping villager co-located at or adjacent to the crime scene detects the act, asserting `Witnessed(witness, thief)`, `KnowsRumor(witness, thief)`, and a TTL-bounded `Grudge(witness, thief)`.
   - *Rumor Propagation:* During each tick, co-located villagers connected by `Friend` links or sharing a landmark with the `Sheriff` propagate `KnowsRumor(speaker, thief)` -> `KnowsRumor(listener, thief)` across the social graph.
   - *Sheriff Investigation & Arrest Cascade:* When `KnowsRumor(Sheriff, thief)` is asserted, a high-priority reactive interrupt (`D-004`) preempts the `Sheriff`'s routine patrol, issuing `WarrantFor(Sheriff, thief)`, dispatching the `Sheriff` to inspect the crime scene and pursue the suspect across the waypoint graph, executing `Arrested(thief, Sheriff)`, and escorting the offender to `SheriffsPost` (`SheriffJail`) while logging each step to a bounded `ChronicleEntry` ring buffer.
3. **Settlement Spatial Topology & Social Graph / Chronicle Visualization (`P18-03`, `D-005`, `D-008`, `D-011`):** Construct a 6-building settlement (`Bakery`, `Farm`, `TownSquare`, `Cottages`, `Tavern`, `SheriffsPost`) interconnected by cobblestone village roads. Extend `RenderFrame` (`src/display.zig`) and `DisplayWindow` (`src/display/renderer.zig`) to render the multi-building settlement, villager drive/status badges, and a live **Village Social Graph & Event Chronicle HUD** panel displaying active `Friend`/`Rival`/`Grudge`/`KnowsRumor`/`WarrantFor` edges alongside real-time emergent chronicle events.
**Alternatives:**
- Pre-scripted timed cutscenes for the theft and arrest: rejected because BeSpoke's core thesis is that narrative events emerge from relational state rules, metabolic drives, spatial co-location, and social graph topology.
- Storing NPC needs in private struct fields outside `World`: rejected because keeping `Hunger`, `Energy`, `Gold`, and `KnowsRumor` as first-class `World` facts ensures that in-memory time-travel scrubbing (`P9-02`), live REPL queries (`P9-03`), and `.sav` disk snapshots (`P17-01`) automatically capture and restore the entire emergent simulation state.
**Consequences:** Demonstrates a full autonomous systemic simulation running on the exact same relational fact store, fiber VM, and spatial spine as the point-and-click adventure slices, with deterministic headless verification and interactive catalyst controls.

## D-022 WebAssembly (wasm32-freestanding) Runtime Harness, Browser Event Bridge, and Embedded 3x Manual Simulator (2026-11-08, status: accepted)
**Context:** Phase 19 (`P19-01` through `P19-03`) brings the BeSpoke Engine to web browsers and interactive documentation: compiling the core simulation spine to `wasm32-freestanding` using Zig's native cross-compiler, bridging browser mouse/keyboard/touch events to BeSpoke motor and adventure verb intents, and embedding an interactive HTML5 Canvas simulator directly inside `docs/manual.html`.
**Decision:** Implement the WebAssembly target, browser event bridge, and embedded manual simulator across `src/wasm.zig`, `build.zig`, `tools/manual.py`, and `docs/manual.html`:
1. **`wasm32-freestanding` Build Target & RGBA8888 Canvas Harness (`P19-01`, `D-001`):** Create `src/wasm.zig` backed by a static `FixedBufferAllocator` (zero libc or OS syscalls required) and a pure Zig `640x360` RGBA8888 software framebuffer (`WasmCanvas`) using the 5x7 bitmap font (`src/display/font.zig`). Add a `zig build wasm` step in `build.zig` targeting `wasm32-freestanding` (`.entry = .disabled`, `.rdynamic = true`) that produces `zig-out/bin/bespoke.wasm` exporting C-ABI symbols (`wasm_init`, `wasm_step_tick`, `wasm_render_frame`, `wasm_framebuffer_ptr`, `wasm_framebuffer_len`, `wasm_load_scenario`, `wasm_scrub_to_tick`, `wasm_exec_repl`).
2. **Browser Event Bridge (`P19-02`, `D-008`):** Implement `BrowserInputEvent` and `WasmRuntime.dispatch_event` in `src/wasm.zig` (exposed via `wasm_on_pointer_down`, `wasm_on_pointer_move`, `wasm_on_right_click`, `wasm_on_key_down`, `wasm_on_touch`) translating normalized canvas coordinates and DOM key codes into BeSpoke intents: timeline bar scrubbing, 5-verb bar selection (`WALK`, `LOOK`, `TALK`, `TAKE`, `USE`), right-click/two-finger verb cycling, A* waypoint navigation (`walk_to`), hotspot/actor inspection, and scenario catalyst hotkeys.
3. **Interactive Embedded Manual Simulator (`P19-03`, `D-001`, `D-011`):** Extend `tools/manual.py` to generate an interactive HTML5 `<canvas>` simulator deck inside `docs/manual.html` hosting live playable vertical slices (*The Tavern Heist*, *Booty Island Spitting Contest*, *GK3 Cat Moustache*, and *The Living Village*) with point-and-click/touch canvas controls, timeline scrubbing, live relational fact inspection, and REPL command execution, capable of running standalone in any browser or binding to `bespoke.wasm`.
**Alternatives:**
- Requiring Emscripten SDK (`emcc`) and external SDL2-wasm ports: rejected because Zig's built-in `wasm32-freestanding` target compiles pure Zig code out-of-the-box with zero external toolchains, and rendering directly to a linear-memory RGBA8888 framebuffer (`ImageData`) keeps the binary compact and deterministic.
- Hosting the simulator only on an external server: rejected because `docs/manual.html` is designed as a 100% portable, self-contained single-file developer guide that works offline from `file://` URLs.
**Consequences:** Complete browser portability via `zig build wasm` with zero external SDK dependencies, unified mouse/keyboard/touch input translation tested in pure Zig, and a live playable simulator embedded directly inside `docs/manual.html`.

**Update, 2026-11-10 (P32-29):** The manual now embeds `bespoke-proofs.wasm` and runs the six proof decks through the browser runtime. The fact-list and REPL controls are gone because the module exports a fact count, not fact rows or an injection API.

## D-023 The Broken Sword Lochmarne Goat Puzzle Scenario, Dynamic Threat-Radius Tethering, and Subterranean Scene Transition (2026-11-08, status: accepted)
**Context:** The Lochmarne Castle Goat Puzzle from *Broken Sword: The Shadow of the Templars* (1996) subverts traditional static point-and-click adventure pacing: an aggressive tethered Billy Goat guards the entrance to an archaeological excavation, knocking the player down whenever they approach the pit. The solution requires seizing a fleeting recovery window while the goat retreats to its stake to drag a heavy farm plough into the rope path, tangling the goat and clearing the ladder to the subterranean Templar crypt.
**Decision:** Implement the Broken Sword Goat Puzzle vertical slice in `src/goat_puzzle.zig`, `src/display/renderer.zig`, and `src/audio.zig`:
1. **DSL Stageplay & Reactive Threat-Radius Modeling (`P20-01`, `D-001`, `D-004`, `D-010`, `D-012`):** Represent Lochmarne Castle Courtyard and Subterranean Templar Dig Crypt with `cast: George, BillyGoat`, `props: CellarEntrance, FarmPlough, TetherStake, CarvedMural`, and spatial waypoints (`CourtyardEntrance`, `PloughMark`, `TetherCenter`, `DigOpening`, `FallMark`, `CryptLadder`, `AltarMark`). Model the goat's autonomous reactive loop: entering the cellar threat zone triggers a high-priority charge interrupt (`D-004`), knocking George back to `FallMark` and initiating a 30-tick retreat window (`GoatRetreating(BillyGoat, true) for 30 ticks`).
2. **Dynamic Tether Constraint & Plough Dragging (`P20-01`, `D-003`, `D-007`):** Interacting with `FarmPlough` during the active retreat window hauls the plough into the rope line, asserting `TangledWith(BillyGoat, FarmPlough)` and `now BillyGoat is tangled`. The goat's tether constraint shifts from the center stake to the plough, locking its movement radius away from the dig entrance.
3. **Subterranean Scene Transition (`P20-01`, `D-014`):** Once tangled, descending `CellarEntrance` executes `transition to scene: Templar Crypt`, preserving global facts while switching spatial waypoints and visual backdrops to the ancient underground vault.
4. **Visual Backdrops, Actor Tokens, and Procedural Audio (`P20-02`, `P20-03`, `D-008`, `D-019`):** Render authentic Irish castle ruins (stone towers, mossy turf, cellar pit with ladder, wooden stake, dynamic rope line that wraps around the plough when tangled) and dark subterranean crypt (carved Templar cross, torchlight sconces, altar), custom actor tokens (George in trench/leather jacket, Billy Goat with curved horns, beard, and tangled stars), procedural Celtic whistle melody in 6/8 jig time (`.lochmarne`), and action SFX (`goat_bleat`, `headbutt_thud`).
**Alternatives:**
- Hard-coded timer outside VM: rejected because BeSpoke's core principle is that timing and reactive states emerge deterministically from discrete ticks, relational fact TTLs, and fiber interrupts, ensuring 100% determinism and seamless time-travel rewind.
- Single courtyard scene: rejected because testing multi-scene transitions (`transition to scene`) validates the complete narrative payoff of descending into the Templar crypt.
**Consequences:** Demonstrates reactive threat-radius mechanics, finite temporal recovery windows, dynamic physical constraint shifting, and multi-scene descent within pure BeSpoke DSL.

## D-024 Centralized Text Layout Resolver, Floating Label Collision Avoidance, and Visual Hierarchy Standardization (2026-11-08, status: accepted)
**Context:** When multiple actors, waypoints, and interactive hotspots occupy close spatial proximity (such as George Stobbart, FallMark, and the Billy Goat in the Lochmarne Castle courtyard), naive static label offsets produce illegible overlapping text (e.g. `[StandiFallMarkarding Dig Entrance]`). Hardcoding scene-specific pixel nudges is fragile and violates the systemic design of the engine.
**Decision:** Implement a centralized, deterministic 2D label layout engine (`TextLayoutResolver`) in `src/display/text_layout.zig` and integrate it into `src/display/renderer.zig`:
1. **Deterministic Multi-Tier Collision Resolver (`P20-02`, `D-008`, `D-024`):** Centralize all floating in-world text labels into `TextLayoutResolver` (`MAX_LABELS = 64`, `MAX_OBSTACLES = 32`, zero heap allocations). Register actor and waypoint tokens as physical obstacles.
2. **Priority-Based Placement Order:** Sort candidate labels by descending priority (`hover_tooltip = 10`, `actor_alert = 9`, `actor_name = 8`, `actor_status = 7`, `waypoint_target = 6`, `waypoint_idle = 2`, `backdrop_prop = 1`). Higher priority labels claim their preferred bounding boxes first.
3. **Visual Hierarchy & Scale Standardization:** Standardize actor status tags and idle waypoints to font scale 1 (crisp 5x7 bitmap font, 6px width per char), cutting width by 50% compared to scale 2 while preserving scale 2 (12px per char) for primary actor names and active hover tooltips.
4. **Collision Avoidance Strategies:** When collision occurs, actor statuses stagger downward across vertical tiers (Tiers 1-3) or flip above; actor names stagger upward or nudge horizontally; idle waypoints yield by testing alternative placement or suppressing their idle text (while ground circles remain visible and hover prompts retain highest priority).
5. **Elimination of Redundant Backdrop Text:** Remove hardcoded static text banners on interactive props (such as `FARM PLOUGH` and `PEAGRAM'S DIG`) that collide with interactive waypoint and hotspot prompts.
**Alternatives:**
- Ad-hoc pixel offsetting per scenario: rejected because it introduces fragile coupling between scene layout and renderer code and breaks whenever entities move dynamically.
- Hiding all actor statuses when clustered: rejected because persistent status feedback (e.g. `[Guarding Dig Entrance]`, `[Standing]`, `[KNOCKED DOWN!]`) provides vital emergent narrative clues.
**Consequences:** Complete elimination of floating text collisions across all point-and-click and systemic simulation scenes, standardized crisp visual hierarchy (scale 2 names, scale 1 statuses), and 100% deterministic, zero-allocation rendering verified in pure Zig.

## D-025 Multi-Character Party Coordination, Generalized Item Transfer, and Temporal Epistemic Dialogue (2026-11-08, status: accepted)
**Context:** Multi-character adventure scenarios (such as *Day of the Tentacle*, *Maniac Mansion*, or ensemble party simulations) require players to control multiple distinct protagonists, switch active perspective across geographically or temporally partitioned scenes, exchange inventory items across characters without physical contact, and engage in dialogue where NPCs evaluate player propositions against their active world knowledge and beliefs.
**Decision:** Implement generalized party coordination, atomic inventory transfer, and epistemic belief evaluation in `src/spatial.zig`, `src/vm.zig`, `src/display.zig`, and `src/display/renderer.zig`:
1. **Generalized Party Inventory Transfer (`P21-01`, `D-001`, `D-003`, `D-009`):** Track registered party members (`party: []const EntityId`) and the currently active player protagonist (`active_player_character: EntityId`). Implement `transfer_item(item, from, to)` as an atomic relational fact swap: `world.forget(from, Carries, item)` followed by `world.remember(to, Carries, item, 0)`, emitting the `ItemTransferred(from, to, item)` simulation cue. Support configurable transfer policies: `.remote` (instantaneous transmission regardless of scene, such as Chron-o-Johns or telecom) and `.colocated` (requiring co-location in the same spatial room).
2. **Party Perspective Switching & Portrait HUD (`P21-01`, `D-008`, `D-014`):** Provide in-engine perspective switching (`switch_actor(target)`) via hotkeys (`[1]`, `[2]`, `[3]`) and interactive HUD portrait tokens. Switching active perspective synchronously swaps the active camera viewport, room scene graph, and visible inventory tray. Using an in-hand item on another party member's portrait initiates `transfer_item`.
3. **Epistemological Dialogue Belief Evaluation (`P21-02`, `D-015`, `D-017`):** Extend the relational dialogue engine (`D-015`, `D-017`) so NPCs dynamically evaluate candidate dialogue options against their active beliefs, knowledge facts (`Believes`, `Knows`, `Rejects`), and historical precedents before rendering choice blocks. Persuading historical figures (e.g. Betsy Ross or George Washington) requires asserting prerequisite evidence facts in the world.
4. **Forward-Propagating Temporal Causality (`P21-02`, `D-010`, `D-014`):** Enforce strict Directed Acyclic Graph (DAG) temporal propagation (Past -> Present -> Future). Actions executed in earlier eras project downstream into future topologies and prop states via reactive rule cascades (`when Past has X: mutate Present and Future`), preventing paradoxical retrocausal cycles. Model container duration catalysts (such as wine aging into vinegar inside sealed time capsules across centuries).
5. **The Day of the Tentacle Trio Scenario (`P21-03`, `D-008`, `D-011`, `D-019`):** Implement the three-era *Day of the Tentacle* milestone (*The Chrono-Mansion Trio*) in `src/dott_puzzle.zig` with 1790 Colonial Workshop (Hoagie), 1993 Motel Lobby (Bernard), and 2193 Dystopian Guard Post (Laverne), verifying the complete parallel puzzle diamond, item transfers, epistemic dialogue, and time-travel rewind.
**Alternatives:**
- Hardcoding a scenario-specific "Chron-o-John" flush action in the engine core: rejected because inventory exchange between party members is a fundamental game simulation mechanic that belongs in the general runtime, with narrative framing (time toilets, carrier pigeons, teleporters) provided by DSL scripts.
- Bidirectional temporal simulation: rejected because retrocausal loops introduce unsolvable constraint cycles; forward-only DAG propagation is 100% deterministic and preserves instantaneous time-travel snapshot rewinds.
**Consequences:** Enables multi-protagonist party simulations, seamless cross-character inventory logistics, belief-aware dialogue branches, and deterministic multi-era temporal causality verified in pure Zig.

## D-026 Portal-Anchored Transfers, Scene-Local Spatial Topology, Relational Constraint Logic, and Temporal Feedback Asymmetry (2026-11-08, status: accepted)
**Context:** Multi-era time-travel simulations (such as *Day of the Tentacle*) and parallel split-party adventures raise four fundamental design tensions:
1. **Geometric Topology vs. Relational State:** Naive implementations attempt to unify eras onto an overlaid Euclidean coordinate space $(x, y)$, assuming the mansion or location has a 1:1 spatial bijection across centuries. In reality, physical room layouts diverge completely over 400 years (open colonial lawn vs. commercial motel vs. dystopian security checkpoint).
2. **Diegetic Backtracking vs. Abstract UI Transparency:** Requiring characters to physically walk all the way back to their temporal portal (Chron-o-John) for every item swap destroys puzzle momentum and game pacing, while pure telepathic transfer ignores physical portal constraints (such as Laverne being trapped in a tree, or an unpowered portal).
3. **Imperative Scripting vs. Relational Constraint Solving (Prolog/Datalog):** As relational fact systems scale across multiple eras and actors, writing manual imperative state pipelines becomes unmanageable; the engine acts as a declarative constraint solver evaluating Horn clause conditions, invariants, and reactive rules.
4. **Temporal Telegraphing Asymmetry:** Players need to understand how past interventions affect downstream eras, but broadcasting cutscenes for every temporal interaction causes narrative fatigue.
**Decision:** Formalize and implement the following architecture across `src/spatial.zig`, `src/world.zig`, `src/vm.zig`, and `docs/ARCHITECTURE.md`:
1. **Topology is Scene-Local; Causality is Relational:** Never enforce coordinate overlays or geometric congruence across different eras or parallel dimensions. Each scene maintains its own discrete waypoint graph and visual perspective. The unified `World` relational fact arena serves as the singular cross-epoch truth (D-001, D-003, D-025).
2. **`TransferPolicy.portal_anchored` and Sender/Recipient Accessibility:** Implement an anti-backtracking transfer policy in `src/spatial.zig` that permits transparent inventory swaps from anywhere *provided* both sender and recipient can physically access their respective scene's transit portal (`SpatialSystem.can_access_portal`, `can_transfer_item_with_world`). Accessibility is an implied baseline for unblocked actors (Bernard in 1993 Motel Lobby and Hoagie in 1790 Colonial Workshop have open routes to their Chron-o-Johns); obstructed actors (Laverne in 2193 Dystopian Guard Post) can access their Chron-o-John *only* once physical obstacles are cleared (`not Trapped`) *and* security constraints are satisfied (she is granted bathroom yard escort `DoingBusiness` / `InYard` or disguised in the tentacle costume `TentacleDisguiseActive`). When an actor is physically proximate to the portal waypoint, the engine promotes the transfer to a concrete scene prop interaction (`ToiletFlush`, item in bowl).
3. **Constraint Logic over Imperative Plumbing:** Frame simulation rules declaratively: facts represent assertions, queries evaluate Horn clause conjunctions, and reactive `when` rules enforce invariants without imperative state plumbing.
4. **Asymmetric Downstream Feedback (Structural Mutation vs. Incubation):** Downstream physical mutations (e.g., felling a tree, altering a national flag pattern, modifying a statue's posture) telegraph their consequence to the player via reactive interrupt cutscenes (`interrupt Laverne with: ...`). Passive temporal incubations (e.g., running a sweater in a dryer for 200 years, aging wine in a time capsule) do not trigger interrupts; their transformed state is discovered organically upon future player inspection or retrieval.
**Alternatives:**
- Forcing a unified 3D/2D coordinate grid across all eras: rejected because historical architectural drift makes geometric congruence non-existent and arbitrarily limits level design.
- Mandatory physical transit to portal for every transfer: rejected because repetitive backtracking degrades puzzle pacing.
- Playing cutscenes for every temporal item transfer: rejected because predictable container incubations are more satisfying when discovered through natural inspection.
**Consequences:** Enables flexible, era-specific spatial level designs with transparent inventory logistics, grounded in diegetic portal constraints and clear narrative telegraphing rules.

## D-027 Cinematic Temporal Hypervisors, The Roberta Sparrow Tangent Model, and Pre-Cognitive Spatial Conduits (2026-11-08, status: accepted)
**Context:** Traditional adventure game time-travel (such as *Day of the Tentacle*, D-025, D-026) operates on sequential, unidirectional forward cascades across distinct epochs. Cinematic time-travel narratives introduce deeper simulation dynamics:
1. *Donnie Darko* ("The Philosophy of Time Travel" by Roberta Sparrow): Ephemeral Tangent Universe forking from a Primary Universe at $T_0$, bounded by an inevitable collapse countdown budget ($T_{\text{collapse}}$), teleological NPC manipulation ("The Ensured Trap"), illegal mass duplication ("The Artifact of Metal"), and fourth-dimensional pre-cognitive spatial pathways ("Vector Worms").
2. *Frequency*: Real-time bitemporal point-to-point synchronization across decades, where past physical alterations (carving letters into wood) instantly scorch and materialize on the corresponding object in the present viewport without resetting scene state.
3. *The Butterfly Effect*: Sensory anchor snapshot rewinding to historical keyframes, followed by fast-forward delta re-simulation that deposits the protagonist in an altered present with dual epistemic memory dissonance.
4. *12 Monkeys*: Strict Novikov self-consistency where all interventions are revealed to be the historical preconditions of the disaster.
5. *Back to the Future*: Asynchronous propagation latency where alterations cause gradual existence probability decay (photographic fading).
**Decision:** Formalize Phase 31 in `ROADMAP.md` and define the following engine architecture:
1. **Tangent Universe Hypervisor (`World.fork_tangent` / `collapse_tangent`):** An ephemeral copy-on-write world arena tracking a strict tick countdown deadline (`collapse_tick`). If the player satisfies the Roberta Sparrow loop invariants before expiration, the Artifact of Metal is committed to $T_0$ of the Primary Universe and the Tangent arena collapses safely into emotional dream residue; otherwise, the hypervisor executes a gravitational singularity fail-state.
2. **Pre-Cognitive Vector Conduits:** Expose the deterministic spatial A* planner's future waypoint trajectory across $K$ ticks in `DisplayBridge` and render it as a fluid, translucent Fourth-Dimensional conduit projecting from an actor's token to their destination.
3. **Teleological Horn Clause Solving:** Supplement greedy NPC behavior with backward-chaining teleological guidance, allowing future entities ("The Manipulated Dead", e.g. Frank the Rabbit) to emit priority interrupts and guidance cues back to the Living Receiver in the present.
4. **Concurrent Bitemporal Transceivers & Latency Decay:** Support synchronous dual-scene rendering for *Frequency*-style instant materialization, and probabilistic existence decay for *Back to the Future*-style fading.
**Alternatives:**
- Treating time travel as static branch trees: rejected because static trees cannot model dynamic countdown budgets, pre-cognitive spatial conduits, or bitemporal real-time materialization.
- Purely scripted cutscene time jumps: rejected because interactive emergence requires physical simulation over discrete relational facts.
**Consequences:** Establishes BeSpoke as an expressive engine for complex cinematic time mechanics, supporting countdown collapse budgets, visible spatial intention, and teleological puzzle design in pure Zig.

## D-028 Centralized Master Clock Frequency, 1.0 Hz Narrative Pacing, and Interactive Speed Scaling (2026-11-08, status: accepted)
**Context:** Simulation clock intervals in interactive runners were previously hardcoded between 150ms and 250ms (4 to 7 Hz), with *The Living Village* stepping every 20 frames (~333ms). This pacing caused rapid state expiration (threat-radius and distraction TTL windows vanishing in 3 to 6 seconds) and gave users insufficient real-world time to read narrative banners, inspect hotspots, or observe emergent relational cascades.
**Decision:**
1. **Centralized Master Clock Constants:** Define canonical simulation timing constants in `src/vm.zig` (`DEFAULT_TICK_INTERVAL_MS = 1000` ms / 1.0 Hz, `MIN_TICK_INTERVAL_MS = 100` ms / 10.0 Hz, `MAX_TICK_INTERVAL_MS = 3000` ms / 0.33 Hz) and provide stepping helper functions (`step_tick_interval_slower`, `step_tick_interval_faster`), re-exported in `src/root.zig`.
2. **Interactive Speed Adjustment:** Track `current_tick_interval_ms` in `DisplayWindow`, binding `[-]` / `[NumPad-]` to decrease speed and `[+]` / `[=]` / `[NumPad+]` to increase speed. Display active clock speed in the top-left HUD (`[RUNNING 1.0s] ([-]/[+] speed)` or `[PAUSED] (Space to run, N to step)`) and control prompt bar.
3. **Uniform Runner Integration:** Standardize all interactive scenario runners (`src/main.zig`, `src/dott_puzzle.zig`, `src/darko_puzzle.zig`, `src/goat_puzzle.zig`, `src/gk3_moustache.zig`, `src/spitting_contest.zig`, `src/runner.zig`, and `src/village.zig`) to drive simulation clock progression against `window.current_tick_interval_ms` using real-time millisecond timestamps (`std.time.milliTimestamp()`) rather than frame counters or scenario-specific constants.
4. **Decoupled Simulation and Display Rates:** Maintain complete decoupling between 60 Hz display rendering and discrete simulation clock steps. Single-step stepping (`[N]`) and pause toggling (`[Space]`) remain fully orthogonal to tick speed scaling.
**Alternatives:**
- Hardcoding a 500ms (2.0 Hz) fixed interval: rejected because 1000ms (1.0 Hz) matches deliberate theatrical timing for adventure dialogues and puzzles, and runtime speed controls allow instant acceleration when desired.
- Continuous delta-time (`dt`) accumulation in simulation logic: rejected because deterministic discrete integer ticks are a core architectural invariant of BeSpoke; variable time steps break replayability and snapshot serialization.
**Consequences:** Establishes deliberate, human-readable simulation pacing across all scenarios, eliminates hurried TTL window expiration, and gives players granular runtime control over simulation speed.

## D-029 Musical Drafts as Program Data, Reverse Entries, and Host Re-Dispatch of In-Script Weaves (2026-11-08, status: accepted)
**Context:** Phase 22 adds pitch-based spellcraft: a caster plays four diatonic notes, the sequence names a draft, and the draft acts on a target. Playing a draft backwards yields its complementary effect. Two forces shape the design. First, the VM executes bytecode without holding the `CompiledProgram`, so a `weave` statement cannot jump to a cue handler mid-tick. Second, save/restore must stay a pure arena copy (D-003), so draft data cannot grow pointer-bearing structures inside the world.
**Decision:**
1. **Grammar:** `draft <Name>(n1, n2, n3, n4) [reverse <Inverse>]` at top level; `weave <Draft> on <Target>` inside routine, cue, and rule bodies, with the executing fiber's owner as caster. Notes are `C D E F G A B` (`draft.Note`, values 0 to 6). Top-level `weave` is a compile error because it has no caster.
2. **Drafts are program data:** `CompiledProgram.drafts` holds `CompiledDraft{entity, notes, inverse}`. A declared reverse becomes its own entry with reversed notes, so note lookup needs no direction flag. Learning a draft is an ordinary fact the script asserts. Any caster may play any draft; gating is the script's job.
3. **Unambiguous sequences:** The parser rejects wrong note counts, unknown notes, a palindrome with a declared reverse, a draft named as its own reverse, duplicate names, and any draft whose notes match another draft forward or reversed. A played sequence therefore names at most one draft.
4. **Dispatch through the `Weave` cue (D-009):** `VM.weave_notes` and `VM.weave_draft` run the handler keyed `Weave:caster:draft:target`, then `Weave:caster:draft`. Matching is exact and ordered: no operand swap and no bare-name fallback, because either would run a different draft's effect where the weave should fail. A non-draft entity, or no matching handler, records a `WeaveFizzled` peripheral cue (draft id 0 for unrecognized notes).
5. **Host re-dispatch for in-script weaves:** Opcode `weave` (0x51) appends to `VM.pending_weaves`. The host calls `VM.dispatch_pending_weaves(&compiled)` after every `step_tick`; handlers run on the following tick. A chain of weaves advances one link per tick. `src/runner.zig` performs this call.
6. **Save safety:** `save.write_save_state` returns `error.PendingWeavesNotDispatched` while the queue is non-empty, and VM restore clears the queue. The `.sav` format is unchanged.
7. **Package format version 2:** `.bspk` appends the draft table to the payload tail. Version 1 packages still load with an empty table. Loaded note bytes and entity ids are range-checked.
**Alternatives:**
- Transient fact `WovenOn(target, draft)` with one-tick TTL consumed by `when` rules: rejected by the maintainer in favour of cue dispatch; it keeps weaves in the relational store but blocks re-weaving the same draft on the same target until the fact clears.
- Giving the VM a pointer to the compiled handler table for immediate dispatch: rejected for P22-01 because it widens the VM/program boundary; revisit if more opcodes need handler access.
- Implicit inverses for every draft: rejected because an undeclared inverse has no name for handlers to key on; reversing an undeclared draft fizzles unless it matches another draft, which rule 3 forbids.
**Consequences:** Musical drafts reuse the verb/cue path and the existing handler table. Hosts that drive `step_tick` directly must call `dispatch_pending_weaves`, or in-script weaves never fire and saves are refused. Cue handler `where` guards are not evaluated (see Claims vs. code in ARCHITECTURE), so weave affordances are expressed with `if` checks in handler bodies or with separate handler keys.

## D-030 Distaff Input as Host-Side Peripheral State, Mode-Gated Note Keys, and Degree-Only Audio (2026-11-08, status: accepted)
**Context:** P22-02 adds note input, note audio, and a staff HUD for the drafts of D-029. A half-played phrase, the set of playable notes, and the result of the last phrase all need a home. Only seven letter keys suit note input, and three of them already have global meanings (`c` console, `d` debug, `f`/`g` scenario actions).
**Decision:**
1. **Phrase state lives in the host:** `draft.DistaffInput` holds the phrase in progress, `reach` (playable notes counted from C), and the last `WeaveOutcome`. The runner owns it; `DisplayBridge.attach_distaff` copies it by value into `RenderFrame.distaff` each capture. It never enters the world arena, so snapshots and rewinds never capture a half-played phrase. The host sets `reach` from script facts.
2. **Mode-gated keys:** While `frame.distaff.enabled` and no dialogue balloon is open, the letters C D E F G A B play notes and Backspace clears the phrase. They shadow `c`, `d`, `f`, and `g` only in that mode; F1 (debug) and the backquote (console) stay available, and the footer advertises them. Notes beyond `reach` click and do nothing.
3. **Degree-only audio:** `AudioEvent.play_note` carries the raw degree (0 to 6), mapped to C4..B4 by `audio.DISTAFF_MIDI`. The synthesizer imports nothing from the simulation. Out-of-range degrees are dropped. `weave_success` and `weave_fizzle` are ordinary SFX the host triggers from the weave result.
4. **Immediate note feedback:** The window enqueues each note's audio on input, before the host processes the action, so the sound does not wait for a tick (D-001, D-019).
**Alternatives:**
- Phrase as world facts (`Played(Caster, Note)` with TTL): rejected because rewind would replay half-typed input and every keystroke would grow the fact table.
- Number keys 1 to 7: rejected because 1 to 4 already switch party members and select dialogue choices.
- Passing `draft.Note` to audio: rejected to keep `src/audio.zig` free of simulation imports.
**Consequences:** P22-03's runner owns a `DistaffInput`, attaches it, handles `.play_note` and `.clear_distaff`, calls `VM.weave_notes` on a full phrase, and sets `outcome` and the matching stinger. The wasm target and the manual simulator have no distaff yet.

## D-031 Engine and Proofs of Concept Separated by Module Boundary, Staged Purge of Proof Content (2026-11-08, status: accepted)
**Context:** Eight vertical slices (`dott_puzzle`, `gk3_moustache`, `spitting_contest`, `goat_puzzle`, `darko_puzzle`, `sword_fighting`, `loom_puzzle`, `village`) lived in `src/` beside the engine and were exported from the engine's root module, and The Tavern Heist was written inline in the engine CLI's `main()`. The maintainer clarified that these are proofs of concept: empirical evidence that engine features exist and work, not engine components. The coupling also runs the other way: engine files name proof entities and carry proof art, music, and flags.
**Decision:**
1. **Location:** All nine proofs live in `proofs/`. The Tavern Heist is extracted to `proofs/tavern_heist.zig`. `scenarios/` stays as sample `.bespoke` scripts for the stock CLI; those are game content, not host programs.
2. **Module boundary:** `build.zig` exports `src/root.zig` as the `bespoke` module. Proofs import it by name. Because `proofs/` lies outside the module's path, the compiler rejects any import from engine code into a proof.
3. **Binaries:** `bespoke` is engine-only (`run`, `compile`, `check`, `help`); former scenario flags print a pointer to the new binary. `bespoke-proofs` (`zig build proofs`, `zig build run-proof -- --<proof>`) keeps the old flag spellings.
4. **Tests:** `zig build test` runs both sides; `test-engine` and `test-proofs` run each alone.
5. **Staged purge:** Stage 1 (P32-01) moves files and splits the build. Proof content remaining inside engine files is removed in later, separately reviewable stages: presentation extension hooks for renderer and audio (P32-02), proof-specific logic and flags out of core logic and `RenderFrame` (P32-03), and the wasm deck split (P32-04).
**Alternatives:**
- Same binary with scenario flags, proofs linked as a second module: rejected by the maintainer so the engine binary links no scenario code.
- Full decoupling in one change: rejected by the maintainer; the renderer alone carries over 240 proof-specific lines, and one change would be hard to review.
- Leaving proof content in the engine permanently: rejected; it would keep the engine's core files coupled to demo names.
**Consequences:** Engine and proofs can evolve and be reviewed separately, and new proofs cannot leak into the engine by import. Until P32-02 to P32-04 land, engine files still name proof content (recorded under Claims vs. code in ARCHITECTURE). Commands of the form `bespoke --dott` become `bespoke-proofs --dott`.

## D-032 Emergent Society Simulation Is an Engine Mechanic; The Living Village Is Its Proof (2026-11-08, status: accepted)
**Context:** D-031 moved `village.zig` to `proofs/` with the other vertical slices. The maintainer clarified that the Living Village's emergent society simulation is a core mechanic, meant to be scalable and customizable/themeable, not only a demonstration. The current `VillageSimulation` hardcodes six named villagers, their need thresholds, and the settlement map, so it cannot serve other games as written.
**Decision:**
1. **Split:** A data-driven emergent society module moves into `src/` (P32-05): any roster size, configurable needs and thresholds, locations, and theme hooks supplied by the host or script. It names no villager, building, or setting.
2. **Proof:** `proofs/village.zig` keeps The Living Village content (Sheriff, Baker, Bakery, and the rest) and becomes a client of the engine module, verifying it end to end.
3. **Until P32-05 lands:** the simulation stays in `proofs/village.zig`. Front-facing docs present emergent society simulation as an engine feature being generalized, with The Living Village as its proof.
This amends D-031 rule 1 for `village.zig` only; the rest of D-031 stands.
**Alternatives:**
- Move `village.zig` back to `src/` unchanged: rejected by the maintainer; it would put demo names back into the engine that D-031 is removing.
- Leave the mechanic in `proofs/` permanently: rejected; other games could not reuse it.
**Consequences:** The engine gains a reusable social simulation layer, and the village proof gains the same role as the other proofs. Generalizing the drives, witness, rumor, and justice systems is new design work with its own review.

## D-033 Host Kit Module and One Time-Travel Model for Interactive Hosts (2026-11-09, status: accepted)
**Context:** Every proof carried its own copy of the plumbing around the VM: speech readers, look-at helpers, tick and dispatch, top-level statement runners, and an interactive loop with pause, step, scrub, rewind, and save handling. The copies drifted. Three speech readers took a cue index before `step_tick`, which clears `emitted_cues`, so later lines silently fell back to Zig-coded text or kept only the last speaker's line. Scrub semantics differed: some proofs kept the future while scrubbing, others truncated it immediately. One loop stepped the VM every display frame, contrary to D-028.
**Decision:**
1. **`src/host.zig`** provides `tick` (step plus weave re-dispatch), `SpeechLog` and `speech_this_tick` (speech read after the tick, every line attributed to its speaker, optionally filtered to one speaker), `act`, `run_initial_statements`, `has_state`, `place_waypoint`, `Timeline`, and `Session`. `DistaffInput.set_reach_from` covers the reach-from-fact pattern.
2. **One time-travel model:** scrubbing restores a snapshot and pauses without discarding the future; advancing from a past point discards the future first (a divergent timeline). This is the model TESTING's manual checks already describe. `[R]` steps back one snapshot by default.
3. **Proof overrides:** a proof may claim an action before `Session.handle_common` sees it. The Tavern Heist keeps `[R]` jumping to tick 2, Spitting Contest and Village to tick 0 (`Session.jump_to`). The Middlesex Anomaly disables scrub and rewind, because the hypervisor's tangent world and countdown live outside the world snapshot.
4. **Recording order:** a proof with post-tick rules ticks through `host.tick`, runs its rules, then calls `Session.record_now`, so snapshots include those effects.
**Alternatives:**
- Keep each proof's loop and fix the speech bug in place: rejected; the duplication is what let the bug and the drift spread.
- A callback-driven `Session.run(hooks)` that owns the loop: rejected for now; proofs have very different action handling, and a host-owned loop with shared pieces is easier to read and migrate.
**Consequences:** The DOTT and Middlesex Anomaly goldens changed in four lines: scripted dialogue the old readers dropped now appears (reviewed). DOTT, Middlesex Anomaly, and Insult Sword Fighting gain shared save actions; DOTT and Sword Fighting gain scrub and rewind; Sword Fighting now ticks at the D-028 interval instead of every frame. Interactive behaviour was verified only by offscreen launches, not by hand.

## D-034 Emergent Society Module: Host Config, Data Needs, Data Roles (2026-11-09, status: accepted)
**Context:** D-032 makes emergent society simulation an engine mechanic. P32-05 extracts it from `proofs/village.zig`, where six named villagers, their needs, their schedules, and the settlement were hardcoded. The maintainer chose (2026-11-09): host-supplied Zig configuration, an arbitrary need list, roles as data, and a byte-identical village golden.
**Decision:**
1. **Module:** `src/society.zig` provides `Society`, built from a `Config`: needs, a roster of members, an optional enforcer, holding and gathering waypoints, a flight route, radii, grudge durations, a currency unit, and themeable relation names. The config is copied into fixed capacities (32 members, 8 needs, 8 routine stops), so the society owns no heap memory.
2. **Needs are data:** each need is a property relation with a direction (`worse = .high` or `.low`), a per-tick rate, a resting rate, and a seek threshold, met either by a `Stay` (go to a place and recover until a value) or a `Trade` (buy relief from a merchant, or steal it past a critical value without the price). Internally every need is compared as pressure (0 is satisfied, `max` is worst).
3. **Roles are data:** a member may be a merchant (post and goods), a broadcaster (shares with anyone and seeks the enforcer with news), or the single enforcer (config index). Routines cycle through stops every `period` ticks, with optional work that earns currency and restocks goods.
4. **Fixed priority:** each tick a member takes the first applicable branch: held, staying, decay, enforcer on duty, start a stay, desperation theft, flight, trade, broadcast, routine. Then witnesses, rumors (one hop per tick), and justice run for everyone.
5. **State in facts only:** all society state is World facts, including the new `Tending` property (which stay need a member is meeting), so world snapshots, rewind, and saves cover it. The chronicle is presentation and is not part of the snapshot.
6. **Host order:** the host ticks the VM (`host.tick`), then calls `Society.step`.
**Alternatives:**
- Script declarations (`society:` blocks in the DSL): deferred to P32-22; it touches the parser, compiler, and package format.
- Fixed Hunger, Energy, and Gold drives with tunable thresholds: rejected by the maintainer; other games need other needs.
- Host callbacks for roles and routines: rejected by the maintainer; role behaviour would stay in proof code.
**Consequences:** The village proof is a client of the module and its golden is byte-identical. Behaviour outside the golden changed in reviewed ways: grudge expiry is now relative (the old code passed an absolute tick as a TTL, doubling it); members return to their idle activity after a meal (the Gossip and Drifter now show Socializing, not Working); an arrest without stolen goods no longer claims to recover bread; the unused `Mood` relation is gone. One enforcer per society. `RenderFrame` villager drives in `src/display.zig` still read `Hunger`, `Energy`, and `Gold` by name (P32-03), and the wasm village deck still runs its own copy (P32-04). D-032 rule 3 (the interim state) no longer applies.

## D-035 Dialogue Duel Module: Host Config, Choices Through the Dialogue Engine, Fatigue per Speaker and NPC (2026-11-09, status: accepted; learning rule superseded by D-078, scoring by D-079)
**Context:** The P32-11 audit found `DialogueDuelSystem` trapped in `proofs/sword_fighting.zig`: a challenge/response duel and an inquiry-fatigue mechanic, parameterized only by that proof's names (D-017). It built its candidate lists with its own World queries instead of the engine's fact-guarded choices, stored knowledge on raw entity ids 1 to 16 and 101 to 116 (ids that also belong to interned entities), and counted inquiries per speaker while ignoring its topic argument, so pestering one NPC tired every NPC. The maintainer chose (2026-11-09): host-supplied Zig configuration, candidates through `VM.prune_dialogue_choices`, and fatigue keyed per speaker and NPC.
**Decision:**
1. **Module:** `src/duel.zig` provides `Duel` and `InquiryFatigue`, each built from a config whose slices are borrowed. Ids are copied into fixed capacities (64 pairs, 4 tiers, 8 fatigue stages), so neither owns heap memory.
2. **Pairs and tiers are data:** a `Pair` is a name stem, a challenge line, the reply that counters it, and up to three tier variants of the challenge. Every challenge, variant, and reply is an interned entity (`<name>Challenge`, `<name>ChallengeT<tier>`, `<name>Reply`); `init` asserts `Counters(reply, challenge)` and `VariantOf(variant, challenge)` as permanent facts. An opponent's tier is a property fact. A variant of tier N is usable only against an opponent of exactly tier N; base challenges work against anyone.
3. **Candidates are dialogue choices:** `Duel.challenges` and `Duel.replies` build one `DialogueChoice` per line with `where` patterns over the knowledge facts (heard, mastered, tier) and filter them with `VM.prune_dialogue_choices` (D-015). Candidates come back in table order. With no reply mastered, the configured fallback line is the only reply.
4. **Rounds:** `resolve_round` teaches the defender the challenge, moves one point of advantage to whoever took the round, and on a failed reply teaches the defender the correct one. An optional `win_at` threshold raises the winner's win count and resets both advantages.
5. **Fatigue:** `InquiryFatigue.record(speaker, npc)` raises a count stored as a property on an entity interned per pair (`<speaker>-><npc>`), then asserts the highest stage that count reaches as `stage(npc, speaker)` with the stage's TTL. Stages are data (relation, count threshold, TTL, label). The count does not decay; moods do.
6. **State in facts only:** knowledge, tiers, advantage, wins, counts, and moods are World facts, so snapshots, rewind, and saves cover them. `init` runs before the first snapshot a host may restore.
**Alternatives:**
- A duel block in the DSL: deferred to P32-24; it touches the lexer, parser, codegen, and package format.
- Moving the proof's direct World queries into `src/` unchanged: rejected by the maintainer; the duel would sit beside the dialogue engine instead of on it.
- Keeping the per-speaker inquiry count: rejected by the maintainer; a second NPC would inherit the first one's irritation.
- A count packed into a fact's object beside the NPC id: rejected; the debug overlay and scripts could not read it. The per-pair entity keeps the count a plain property.
- Fatigue keyed by topic as D-017 rule 3 words it (`Inquired(speaker, topic, count)`): not done; a fact holds one subject and one object, and the proof never used the topic. D-017 rule 3 is amended to per speaker and NPC.
**Consequences:** The sword-fighting proof is a client of the module and its golden is byte-identical. Its fact vocabulary keeps `HeardInsult`, `MasteredReply`, `Counters`, `SwordMasterVariant`, and `IsSwordMaster` through the config's relation names, but the objects of those facts are now named entities, not raw numbers, and the inquiry count moves from `Inquired(speaker)` to `Inquiries(<speaker>-><npc>)`. Tier matching is exact because fact patterns test equality only. Each candidate query resolves entity names through pattern strings, a cost linear in the table size per call. The proof leaves `win_at` unset and scripts its own victory, so the win threshold is covered by engine tests only. The interactive sword-fighting loop still handles none of the duel keys it prints (P32-23).

**Update (P32-23, 2026-11-10):** The proof now declares `win 3`, so `Duel.resolve_round` owns its win threshold, and the interactive loop drives rounds through runtime-generated dialogue choices. The consequences above that the proof leaves `win_at` unset and that the loop ignores its duel keys are superseded. The sword-fighting golden remains byte-identical.

## D-036 Arrival Rules: `when <Actor> arrives at <Mark>:` as a Reactive Edge Fired Inside the Tick (2026-11-09, status: accepted)
**Context:** The P32-12 audit found the goat proof's interactive loop deciding, in Zig, what happens when George reaches the dig or the plough: the DSL had no way to react to an arrival, so the rule could not live in the script. The loop's check was a level (true on every tick George stood on the mark), which also sent him back down the ladder on the tick after he climbed out. The maintainer chose (2026-11-09) the rule form over an engine-fired cue, and chose to make arrival the single home of the goat proof's dig and plough rules.
**Decision:**
1. **Form:** `when <Actor> arrives at <Mark>:` is a fourth `when` form beside rising, `stops being`, and `forgets` (D-010, D-012). `arrives` is a keyword; `at` is matched as an ordinary word, so names may still contain it. The mark must be declared; an unknown mark or a missing `at` is a located compile error.
2. **What counts as arriving:** a walk intent completing at the mark, including a walk to the mark the actor already stands on. Resting on a mark, walking through it toward another mark, an abandoned walk, and being placed there (`SpatialSystem.transition_actor`) are not arrivals.
3. **Where it fires:** `MotorAgent` raises `arrival_pending` when a walk completes. `VM.evaluate_reactive_rules` checks arrival rules after the motor has stepped in the same tick, then clears every pending arrival, so each arrival is seen by exactly one rule pass. A walk completing in tick N fires in tick N; a zero-length walk issued by a fiber fires in tick N+1. No host dispatch is involved.
4. **Dispatch:** like other reactive rules, an arrival rule interrupts the actor's routine at the rule's priority, or spawns a routine for the actor when none is running.
5. **Encoding:** the compiled rule has one clause, `ArrivesAt(actor, waypoint id)`, with edge `on_arrive`. `ArrivesAt` is never asserted as a fact. `.bspk` format version 3 adds edge byte 3; the layout is unchanged, versions 1 and 2 still load, and a version 2 package carrying edge 3 is rejected.
**Alternatives:**
- An engine-fired `Arrives(Actor, Mark)` cue dispatched by the host after the tick, as weaves are (D-029): rejected by the maintainer; a host that steps the VM itself would miss arrivals, and cue handlers do not interrupt the actor's routine.
- A level rule (`when George is at DigOpening`): rejected; it re-fires or needs re-arming by leaving, which is what made the old loop bounce George between scenes.
- Counting a placement as an arrival: rejected; a host placing an actor in a new scene would re-trigger the rule that changed the scene.
- Excluding the zero-length walk: rejected; a player clicking the hotspot beside the actor would get no response.
**Consequences:** The goat proof's `Uses(George, CellarEntrance)` and `Uses(George, FarmPlough)` handlers only walk George; the charge, the retreat window, the tangle, the descent, and the climb back out are arrival rules, and the headless run now walks and waits for them, with a byte-identical golden. In the window a knocked-down George walks back to `FallMark` instead of snapping there, because the DSL has no placement statement, and clicking the ladder while standing on it climbs out. A rule whose body walks its actor to the same mark re-fires every tick; authors must avoid it. Arrival state lives in the motor, which world snapshots do not cover, so an arrival pending at the moment of a snapshot is not restored (one tick wide). A host that drives motors without a VM never clears `arrival_pending`; `SpatialSystem.clear_arrivals` is public for that case. P32-25 later made a mid-edge walk back to the waypoint just left replace the in-flight path with a return path and report arrival normally.

## D-037 Cue Dispatch Without a Bare-Name Fallback; Variable Parameters as Wildcards (2026-11-09, status: accepted)
**Context:** Codegen registered the first handler of every cue name under the bare name as a "fallback key", and `find_cue_handler` fell back to it. A cue fired for a pair no handler named ran that first handler: `Uses(George, TetherStake)` ran `Uses(George, CellarEntrance)`, and looking at an undescribed object repeated the first description in the script. P32-19 found two proofs carrying Zig fallback tables that this made unreachable. The same key was the only route to handlers declared with variable parameters (`verb TalkTo(speaker, target):`, `on cue PlayLute(Bard, target):` in `script_spec.md`), whose signatures were stored under the literal variable names. The maintainer chose (2026-11-09) to remove fallback to other targets.
**Decision:**
1. **No bare-name key.** A cue that no declared signature covers has no handler; `fire_cue` returns null and nothing runs.
2. **Variable parameters are wildcards.** A handler parameter starting with a lowercase letter, `_`, or `?` (the rule `when` triggers already use) is stored as `*` and matches any entity in that position. This keeps generic handlers reachable by declaration, not by accident.
3. **Order, most specific first:** the exact signature (two targets also swapped, D-013), then signatures with wildcards, then the actor-only handler `on cue X(Actor):`, which is the declared default for that actor.
4. **A handler needs an actor.** `on cue X():` is a located compile error; it could never be fired.
**Alternatives:**
- A parameterless handler as a catch-all for any actor: not chosen by the maintainer; `on cue X(anyone):` now says the same thing explicitly.
- Leaving dispatch as it was and requiring defaults in every script: rejected by the maintainer.
- Removing the fallback without wildcards: rejected during implementation; it would have made the spec's variable-parameter handlers unreachable.
**Consequences:** No proof golden changed. Interactive proofs that fire a cue for an unscripted pair now get no response where they used to get an unrelated handler. Variable parameters are still not bound in handler bodies: a body that names `target` refers to an entity called `target` (ARCHITECTURE, Claims vs. code). `.bspk` packages compiled before this change keep their old keys; handlers with variable parameters in them are unreachable until recompiled, and their bare-name keys are ignored.

## D-038 Proactive Social Agency: Dynamic Pursuit Agendas and Epistemic Contests (2026-11-09, status: accepted; refined by D-056)
**Context:** Classic mystery games (*The Colonel's Bequest*, *The Dagger of Amon Ra*) present wandering characters on static schedules that respond passively when interrogated. In BeSpoke, autonomous actors can possess social survival instincts: reacting to player actions or omissions by dynamically intercepting the player to persuade, dissuade, warn, or plant false alibis. The maintainer chose (2026-11-09) to architect this as a generalized, data-driven engine subsystem in `src/agency.zig` coordinating between `Society`, `SpatialSystem`, and `VM`, backed by idiomatic relational `World` facts and validated by "The Bayou Estate" vertical slice (`proofs/bayou_puzzle.zig`, `--bayou`).
**Decision:**
1. **Engine module (`src/agency.zig`):** `AgencySystem` is a reusable engine component holding data-driven `AgendaDef` configurations. It names no characters or narrative tokens (D-031).
2. **State is World facts:** All agenda states (`AgendaState(NPC, Pursuing)`, `AgendaState(NPC, Succeeded)`, `AgendaOutcome`), action telemetry, and epistemic beliefs exist as flat relational tuples in `World`. Zero internal agency state bypasses snapshot save/restore.
3. **Telemetry and omissions:** Actions write standard facts (e.g. `Investigated(Laura, CarriageHouse)`). Omission clauses evaluate negation against current facts (`where not Fact(...)`); temporal omission windows use TTL decay on prerequisite facts.
4. **Dynamic waypoint pursuit:** Alerted NPCs continuously track the target actor across the spatial waypoint graph via A* path recalculation on target movement or periodic intervals.
5. **Soft interrupts:** When an NPC achieves co-presence with the target, the interaction yields until the target completes their current edge and becomes idle. This launches the dialogue routine fiber without corrupting motor queues.
6. **Contention resolution:** If multiple NPCs target the player simultaneously, candidate agendas are resolved by highest priority, with graph distance as the tie-breaker. Unselected agendas pause or queue.
7. **Epistemic branching dialogue:** Interception encounters branch through fact-guarded dialogue trees (`VM.prune_dialogue_choices`). Rebuttals require physical evidence or witness facts; absence of evidence leaves the player vulnerable to persuasion or intimidation, writing outcome facts into `World`.
**Alternatives:**
- A direct extension to `src/society.zig`: rejected; `Society` focuses on schedules, roles, needs, and rumors. Separating agency into `src/agency.zig` keeps modular responsibilities clean.
- Automatic VM verb logging into a dedicated journal: rejected; idiomatic `World` facts asserted by cue handlers keep memory layout contiguous and debuggable via the existing fact inspector and snapshot engine.
- Hard mid-edge interrupts: rejected; freezing player movement mid-path corrupts motor agent state and camera transitions.
- Multi-turn social duel minigame: rejected; standard epistemic dialogue choice trees with evidence pruning naturally resolve persuasion and leverage while staying integrated with the narrative DSL.
**Consequences:** Actors actively counter player investigations in real time. The subsystem will be validated by Phase 33 ("The Bayou Estate" vertical slice).

## D-039 Presentation Through a Theme of Callbacks; Proof Art in One Shared Module (2026-11-09, status: accepted)
**Context:** After D-031 the engine's `render_frame` still chose a look by scene-name substring (20 flags), drew every proof's backdrop, drew props by hotspot-name substring and tokens by entity name, and picked footer hints per proof: about 2,400 lines of proof art and 62 proof colours inside `src/display/renderer.zig`, and the engine's default backdrop was the tavern. The maintainer chose (2026-11-09) callbacks over declarative art data, a staged delivery (P32-02a to P32-02d), and pixel goldens before the move.
**Decision:**
1. **Hook:** `renderer.Theme` is a struct of optional callbacks registered with `DisplayWindow.set_theme`: `backdrop`, `prop`, `actor`, `walkway`, `shows_walkways`, and `footer`. A drawing callback returns true when it drew the element; false hands it back to the engine. The theme draws with the window's public drawing functions and receives a `PropView` or `ActorView` holding the element, its screen position, and the label resolver.
2. **Engine defaults are neutral:** a plain framed stage titled with the scene name, a box for a prop, a labelled disc for an actor, a corridor line for a walkway, the generic key hints. The tavern is no longer the engine's default scene.
3. **Proof art lives in `proofs/art.zig`** as one theme shared by all nine proofs, with its scene detection, backdrops, prop and token chains, walkway style, footer hints, and palette. Each proof window calls `window.set_theme(&art.theme)`.
4. **Behaviour preserved by test:** the move had to leave every hash in `proofs/golden/render.txt` unchanged, and did.
5. **Keys (P32-02c):** `Theme.keys` lists `KeyBinding`s (an SDL keycode, a `u16` action, an optional SFX). `poll_events` checks them after the console, save drawer, dialogue, distaff, and party keys and before the engine's own letters, and returns `UserAction{ .custom = action }`. A proof binds keys with `art.with_keys(&...)` and decodes the action with its own enum. The engine's five scenario actions (`spit_contest_spit`, `sound_horn`, `drink_green_drink`, `tamper_flags`, `darko_follow_conduit`) and their global letter keys are gone, as is per-frame keyboard polling in proof loops.
**Alternatives:**
- Declarative art data interpreted by the engine: not chosen by the maintainer; every drawing would be rewritten as data and conditional art needs an expression format.
- One theme per proof: not done in this change. The prop chain matches generic substrings (`Door`, `Desk`, `Bar`) in a fixed order shared across proofs, so splitting it per proof risks changing which branch a prop takes. The boundary does not need the split; it can follow as its own change, checked by the same hashes.
- A theme that owns the whole frame: rejected; labels, hover prompts, HUD, and overlays are engine behaviour every game shares.
**Consequences:** The renderer shrinks from 6,214 to about 3,570 lines and names no proof scene, prop, or character outside tests (lint: 219 hits to 0 in that file; total 351 to 132). A proof without a theme still runs, with the neutral look. The theme is borrowed and must outlive the window. Callbacks run inside `render_frame` and must only draw. Bound keys fire once per press (plus OS key repeat); the GK3 and goat proofs polled `SDL_GetKeyboardState` every frame, so a held key used to act about 60 times a second. A binding wins over an engine letter: the goat proof's `[C]` now only changes scene, where it also toggled the REPL (still on `` ` `` and `[Tab]`). Still in the renderer and tracked elsewhere: HUD elements driven by proof-specific `RenderFrame` fields, such as the collapse countdown and the collapse modal (P32-03). The render goldens cover default states only, so progress-dependent art (a moved plough, a tampered flag) moved without pixel coverage; it was moved mechanically with the rest.

## D-040 Sounds as Data: Effect Patches and a Host Soundtrack (2026-11-10, status: accepted)
**Context:** After D-039 the audio module still held every proof's sound: an 11-value `MusicTrackKind` with each proof's 32-step pattern, a scene-name substring chain that picked a proof track (and the tavern for any unknown scene), and 18 sound effects, 9 of them proof-specific, each written as its own voice setup and its own per-sample mixing code. The maintainer chose (2026-11-10) effects as data patches over callbacks, the engine keeping only interface and distaff sounds, and audio goldens before the move.
**Decision:**
1. **Effects are `SfxPatch` data.** A patch gives two oscillator notes, a list of mix terms (oscillator 1 or 2 through a pulse, triangle, or saw shape; the noise generator, drawn once per sample; or a ring product of the two oscillators), a weight per term, a shift or truncating divide, duty, pitch sweep, envelope, length, and note steps that may loop. One generic voice renders every patch. The engine's nine sounds (`footstep`, `pickup`, `combine`, `alert`, `dialogue_blip`, `click`, and the three distaff sounds) are patches in `STOCK_SFX`.
2. **A host registers a `Soundtrack`:** named `Music` patterns, `SfxPatch`es, and a `track_for_scene` callback, all referred to by index. `AudioBridge.set_soundtrack` hands it to the audio thread through the event queue; `Theme.soundtrack` registers it when a window's theme is set. `Sound` names either an engine effect or a soundtrack effect.
3. **No engine music or default track.** Without a soundtrack the engine plays no music; with one, the callback decides, including the fallback for unknown scenes.
4. **Behaviour preserved by test:** `proofs/audio_golden_test.zig` hashes every effect, distaff note, track, a crossfade, and the track chosen for each proof scene; the move left `proofs/golden/audio.txt` unchanged.
**Alternatives:**
- Callbacks for voice setup and per-sample synthesis: not chosen by the maintainer; host code would run on the SDL audio thread.
- Keeping splash, whistle, sword clash, and thud as stock effects: not chosen by the maintainer; only effects the engine plays itself stay in it.
- An engine default track: rejected; the old default was the tavern's music.
**Consequences:** `MusicTrackKind` is gone and tracks are `?u8` indices; `SoundEffectKind` lists only engine sounds. The proofs' 11 tracks, scene rule, and 9 effects live in `proofs/art.zig` (`art.track`, `art.sfx`). A program that opens a window without a soundtrack, including the stock `bespoke run` runner, now plays no music where it played the tavern jig. The mix-term model reproduces the 18 existing effects exactly but is not a general synthesizer: an effect with a different per-sample rule needs a new term kind. A soundtrack is read by the audio thread and must not change after registration; a dropped queue event (queue full) would leave the synth on the old soundtrack. The separation lint reports no proof names in `src/audio.zig` (total 132 to 117).

## D-041 Proof Status in a Host Block; Guard Rule and Thumbnails From Host Data (2026-11-10, status: accepted)
**Context:** After D-039 and D-040 the core still knew the proofs in three places. `RenderFrame` carried 41 proof fields (goat, bell, DOTT, Middlesex, village drives, the tavern's cheese) that `capture_frame` filled by probing proof relation names, and the engine HUD drew the Middlesex countdown banner and collapse modal from them; `capture_frame` also guessed the player from a list of proof characters. `SpatialSystem.can_access_portal` special-cased the entity name `"Laverne"` and the relation `TentacleDisguiseActive`. Save thumbnails chose colours by proof scene and character name, and a save without a scene was named `Tavern`. The maintainer chose (2026-11-10) a host status block, theme overlay callbacks, a guard rule from facts the script or host asserts, and a thumbnail painter, with the render golden widened to progress states first.
**Decision:**
1. **Host status block:** `RenderFrame.host_status_bytes` is 2,048 bytes the engine never reads. A host registers a `StatusHook` with `DisplayBridge.set_status_hook`; it runs at the end of every `capture_frame` and fills the block, which the host's theme reads as its own type (`frame.host_status(T)`, size and alignment checked at compile time). The type must be valid when every byte is zero. The block is not cleared between frames.
2. **HUD and overlays:** `Theme.hud` draws after the top status bar and `Theme.overlay` last, above the save drawer, the two places the countdown banner and collapse modal were drawn.
3. **Player:** the inventory tray shows the player the host names (`set_party` or `set_active_character`), or none.
4. **Guard rule:** a `Guarded` (or `Detained`) actor reaches a portal only while it holds `PassesGuard` or `DoingBusiness` / `InYard`, or stands at the portal. The engine names no actor or disguise.
5. **Thumbnails:** a `ThumbnailPainter` (backdrop pixel and actor colour callbacks, each may decline) passes through `SaveOptions.thumbnail` and `SaveManager.thumbnails`, which `Theme.thumbnails` sets. The default is a neutral two-tone stage with gold actor dots; a save without a scene has an empty scene name.
6. **Preserved by test:** the render golden draws each scene once per piece of proof status (85 lines) and hashes each scene's thumbnail (20 lines); recorded before the move, unchanged after it.
**Alternatives:**
- A generic named flag table in `RenderFrame`: not chosen by the maintainer; the village panel and countdown text would need a second mechanism.
- Generic engine countdown and fail-state HUD elements: not chosen by the maintainer.
- Configurable relation names for the guard rule: not chosen by the maintainer; the script or host states the facts instead.
**Consequences:** All proof status, its capture, the countdown banner, the collapse modal, the guard facts, and the thumbnail palettes live in `proofs/` (`art.Status`, `art.capture_status`, `art.thumbnails`; DOTT asserts `Guarded` and `PassesGuard`). `DisplayBridge.set_tangent_countdown` and `set_singularity_collapsed` are gone (`art.set_countdown`, `art.set_collapsed`). Four engine renderer tests that rendered proof scenes from proof fields were removed; the render golden covers those scenes. A host that never names its player gets an empty inventory tray where the engine used to guess from proof names. Status a host writes directly to `back_buffer` lands in one of two swapped buffers, so it alternates frames unless rewritten each frame or captured by the hook (as before). The separation lint now skips `proofs/art.zig`, whose names all belong to proof scripts, and `--update-baseline` refuses a key the baseline has never seen unless `--accept-increase` is given. Engine lint hits: 117 to 79, all in `src/wasm.zig` (P32-04).

## D-042 Browser Runtime Decks Supplied by the Host; Two WebAssembly Modules (2026-11-10, status: accepted)
**Context:** `src/wasm.zig` held the browser runtime and, inside it, six proof decks: each deck's stage, the village's hand-written hunger and arrest rule, `[S]` catalysts, titles, and colours, chosen by a `WasmScenario` enum. It was the last engine file naming proofs (79 lint hits). Its `export fn`s were compiled into every build of the engine module. The manual's "Wasm32" simulator turned out to be a JavaScript model that never loads the module, and the committed `bespoke.wasm` faulted on its first call: `WasmRuntime.init` returns a 1.2 MB struct by value and the default wasm stack is 1 MB. The maintainer chose (2026-11-10) a deck table with an export builder, correcting the manual's claim, a wasm golden first, and fixing the stack in this change.
**Decision:**
1. **Decks are data:** `wasm.Deck` has a title, a background colour, and `load`, `after_tick`, and `catalyst` callbacks. `WasmRuntime.init(allocator, decks, index)` and `load_deck(index)` replace the scenario enum; keys `[1]` to `[9]` pick decks in table order.
2. **Exports are built per module:** `wasm.export_runtime(comptime decks)` emits the fourteen `wasm_*` C-ABI exports with `@export`, so the engine module itself exports nothing. `src/wasm_engine.zig` is the root of `zig build wasm` (`bespoke.wasm`, one neutral demo deck); `proofs/wasm_main.zig` is the root of the new `zig build wasm-proofs` (`bespoke-proofs.wasm`, the six proof decks from `proofs/wasm_deck.zig`). Both export the same names.
3. **The proofs' wasm module uses the engine as a module:** `build.zig` builds `src/root.zig` for `wasm32-freestanding` and imports it as `bespoke`, as the native proofs do (D-031); the wasm build references none of the SDL code.
4. **8 MB wasm stack** for both modules.
5. **The manual's simulator is a JavaScript model** and is described as one. `tools/wasm_smoke.js` runs both real modules in Node.
**Alternatives:**
- Moving the whole runtime into `proofs/`: not chosen by the maintainer; the engine would have no browser target of its own.
- Loading `bespoke-proofs.wasm` in the manual now: not chosen by the maintainer; a `file://` page cannot fetch it, so it would be embedded (about 1.2 MB).
- Building the runtime in place instead of returning it by value: a smaller stack would do, but it changes the runtime's API; a larger stack fixes the fault without that.
**Consequences:** `proofs/golden/wasm.txt` (six decks through a ten-step event script) was unchanged by the split. The separation lint finds no proof names in `src/` (79 to 0). Engine wasm tests drive two neutral test decks; the proof decks' behaviour is covered by the golden. Node is used only by the optional smoke check, not by the build. Neither module has run in a browser page here; Node exercised their exports.

**Update, 2026-11-10 (P32-29):** The manual now embeds `bespoke-proofs.wasm` as base64 and loads it without `fetch`, so it works from `file://`; the wrapper is `tools/manual_simulator.js`. `python3 tools/manual.py build` requires `zig build wasm-proofs` first and fails with a clear error when the artifact is missing. The fact list and REPL were removed because the module exports only `wasm_get_fact_count`, not fact rows or injection.

**Update, 2026-11-10 (P30-01 partial):** `site/index.html` uses the same embedded module through `tools/build_site.py` and `tools/site_simulator.js`. It remains a single self-contained page that runs from `file://`. The six decks auto-tick and use the module's pointer, key, catalyst, pause, and timeline exports. Its JavaScript model, fact rows, action bank, and deterministic event stream are gone. The site clamps the timeline to the runtime's 32-snapshot window; `Reset Deck` returns to tick 0. Audio and the remaining three decks are open.

**Update, 2026-11-10 (P23-03):** The proofs' module now carries seven decks; Caustic Grog joined the table with its own after-tick spill and stage rule. `proofs/golden/wasm.txt` records seven decks. The deck is proof content, so the engine's boundary is unchanged.

## D-043 Unary States Modelled as Predicate Presence (2026-11-10, status: accepted)
**Context:** `true` had three conflicting meanings in the codebase (P32-28): `now X is Y` interned the entity `true` as `object_or_value`; `VM.has_fact_pattern` read string `"true"` as numeric value 1; `when` reactive triggers parsed lowercase `"true"` as an unbound pattern variable `?true`. A host asserting a state fact with value 1 was invisible to script conditions.
**Decision:**
1. Unary states (`now X is Y`, `if X is Y`, `when X is Y`) represent predicate presence `Y(X)` without a synthetic second argument.
2. In `Fact`, `object_or_value` is 0 (`EntityId.none.to_int()`) when a state fact is asserted.
3. `if X is Y` compiles to `query_has` with mask `0x03` (`has_fact(X, Y, null)`).
4. `now X is not Y` forgets `(X, Y, null)`, clearing the predicate.
5. `when X is Y` and `when X stops being Y` trigger on rising and falling edges of `Y(X)` with wildcard object matching.
6. Host code asserts a state with `world.remember(subject, state, 0, ttl)` without interning `"true"`.
**Alternatives:**
- Numerical booleans (`1` and `0`): rejected because reserving `"true"` and `"false"` as numeric literals across the DSL complicates pattern variables and forces arbitrary integer values onto relational predicates.
- Reserved canonical entities (`EntityId.TRUE = 1`): rejected because unary predicates do not have objects; forcing an object entity creates an artificial dependency on entity IDs.
**Consequences:** Eliminates the synthetic `"true"` string and entity interning hack. All nine proof goldens remain unchanged. Unit test in `src/compiler/codegen.zig` verifies state lifecycle without entity interning.

## D-044 Neutral Mechanic Vocabulary for Temporal Hypervisors (2026-11-10, status: accepted)
**Context:** `TemporalHypervisor` used film-specific terminology from Donnie Darko (Tangent Universe, Artifact of Metal, vortex, singularity collapse) for generic branch-world mechanics (P32-21, P32-14 audit).
**Decision:**
1. The subsystem retains `TemporalHypervisor` as its core module name.
2. Branch classification uses `UniverseBranchKind` with `.primary` and `.branch` (aliasing `.tangent`).
3. Branch states use `BranchCollapseState` with `.dormant`, `.active`, `.budget_expired`, and `.resolved_and_merged` (aliasing `TangentCollapseState` and `.collapsed_singularity`).
4. Step results use `HypervisorStepResult` with `.running`, `.budget_expired`, and `.loop_resolved` (aliasing `.singularity_collapse`).
5. Hypervisor methods use `fork_branch`, `collapse_branch`, and `set_convergence_target` (aliasing `fork_tangent`, `collapse_tangent`, and `set_vortex_target`).
6. Entities and marks are named `keystone_entity`, `convergence_waypoint`, and `receiver_entity` (aliasing `artifact_entity`, `vortex_waypoint`, and `living_receiver`).
**Alternatives:**
- Full breaking purge without aliases: rejected because maintaining backwards-compatible aliases preserves existing proof callers and characterization goldens.
**Consequences:** Hypervisor API is completely generic and decoupled from narrative film vocabulary. All nine proof goldens remain unchanged.
**Update, 2026-11-15 (P35-07):** The Copper Weathercock and its browser deck call only the neutral names, so nothing in the repo uses the aliases (`fork_tangent`, `set_vortex_target`, `collapse_tangent`, `.tangent`, `.collapsed_singularity`, `.singularity_collapse`, `tangent_active`, `artifact_entity`, `vortex_waypoint`, `living_receiver`) except the engine's own tests of them. The maintainer kept them; removing them is a later choice and would change the engine API.
**Update, 2026-11-17 (P38-03, D-107):** The deprecated aliases are removed before the supported 1.x API is frozen. Temporal snapshot enum value 3 remains reserved so `.resolved_and_merged` keeps wire value 4 (D-106).

## D-045 Society and Duel Configuration as Script-Owned Program Data (2026-11-10, status: accepted)
**Context:** D-034 and D-035 extracted reusable society and dialogue-duel mechanics, but every game still needed Zig arrays to configure them. P32-22 and P32-24 require those tables in the language and distributable package. The maintainer accepted complete script authority over both proof configurations while retaining the direct Zig APIs for engine embedding and tests.
**Decision:**
1. Top-level `society Name:` declarations define needs, member initial values, roles, routines, places, friendships, tuning, currency, and relation vocabulary. Top-level `duel Name:` declarations define challenge/reply pairs, tier variants and opponent assignments, win threshold, fallback reply, relation vocabulary, and inquiry-fatigue stages.
2. Declaration directives use one canonical positional grammar. Nested blocks express member and pair data. Names resolve during code generation; missing members, providers, activities, waypoints, and invalid capacities are compile errors.
3. `CompiledProgram` owns `societies` and `duels` declaration arrays and their allocated slices. Declaration text is interned in the World's entity-name table, giving it the same lifetime as other compiled program symbols.
4. Runtime modules keep their direct config APIs. A host selects a compiled declaration, calls `Society.init`, `Duel.init`, or `InquiryFatigue.init`, and applies a duel declaration's tier assignments. This supports multiple independent declarations without embedding proof content in the engine.
5. `.bspk` format version 4 appends society and duel tables to the payload. The loader validates capacities, references, enum values, indexes, and waypoints. Versions 1 through 3 remain loadable and produce empty declaration tables.
**Alternatives:**
- Retaining host-authored Zig tables as the game-facing format: rejected because games could not ship or theme these mechanics from `.bespoke` source alone.
- Encoding configuration as ordinary startup bytecode facts: rejected because routines need typed, immutable topology and tuning data, while runtime state belongs in facts.
- A free-form named-argument grammar: deferred. The positional grammar supplies a single representation and keeps this phase bounded; future syntax can lower to the same declaration types.
**Consequences:** The Living Village and Insult Sword Fighting scripts own their complete mechanic configurations. Their proofs contain no corresponding Zig config tables, and their goldens remain unchanged. Package v4 must be used to distribute these declarations. Program declarations borrow stable World text and therefore cannot outlive the World used to compile or load them.

## D-046 Executable Dialogue Lifecycle in World Facts (2026-11-10, status: accepted)
**Context:** Phase 13 introduced `choice` blocks and fact-based pruning, but codegen executed the first eligible choice body immediately; no fiber suspended for a player's selection. Hosts that wanted interactive dialogue kept their own if-ladders and `show_dialogue` calls (the GK3 proof did), so dialogue could not carry the same state through snapshots or serve as the foundation for P32-23's duel UI and Phase 33's epistemic encounters.
**Decision:**
1. A `choice` block compiles to `choices_begin`, one `offer_choice` per choice after its `if` and `where` guards, `choices_end`, then each body. The VM writes the offered set as World facts and suspends the fiber at `choices_end`; selecting a choice resumes that fiber at the selected body. With no eligible choice, the fiber continues at the instruction after the set and never suspends.
2. `src/dialogue.zig` owns the fact vocabulary: `DialogueRevision`, `DialogueOpen`, `DialoguePrompt`, `DialogueFiber`, `DialogueEnd`, `DialogueOption`, `DialogueBody`, `DialogueAction`, `DialogueChosen`, and `DialogueSpeaker`. Option entities are named `<owner>#<n>`; at most 9 are offered. The module names no game, speaker, or line.
3. The same lifecycle serves runtime-generated choices through `open_generated` and `VM.open_generated_dialogue`: text and an opaque host action id are stored as facts, no fiber is involved, and `choose` returns the action for the host to resolve. This is the interface P32-23's duel and Phase 33's encounters use.
4. Dialogue state is World facts, not host fields or VM-only state. Snapshots, `.sav` files, and timeline rewinds therefore carry the open set; `VM.sync_dialogue` reconciles a suspended fiber after a restore, releasing it when the restored world no longer contains its set. Save tag 6 preserves a `waiting_dialogue` fiber.
5. `RenderFrame.dialogue` publishes the open set to peripherals by revision; the renderer mirrors it into the speech balloon and dismisses it when the set closes. `DialogueSpeaker` lets a host present an NPC as speaking while the set stays keyed by the fiber owner for unambiguous selection.
6. `host.Session.choose_dialogue` selects a choice, advances one tick for scripted sets so the body runs, and records generated selections without ticking. Hosts call it from their dialogue-choice action.
**Alternatives:**
- Keep host-side if-ladders and only extend `prune_dialogue_choices`: rejected because the script's bodies would remain host logic and selection would not survive a rewind.
- Store the open set in the VM: rejected because `World` is the snapshot boundary, and dialogue must rewind with the facts it reads.
- Encode the display speaker in bytecode: rejected because a `choice` block does not name its conversation partner; presentation is host intent, not script structure.
**Consequences:** The GK3 Buthane conversation now runs through its script's choices with an unchanged headless transcript. `script_spec.md` documents the lifecycle, and `src/dialogue.zig` has fact-layer tests plus a compiler-to-VM test covering pruning, suspension, selection, generated actions, and snapshot restore. Older saves remain readable.

## D-047 Removal of Embedded WebAssembly Simulator from the Technical Manual in Favor of the Standalone Showcase (2026-11-10, status: accepted)
**Context:** P19-03 and P32-29 embedded `bespoke-proofs.wasm` into `docs/manual.html` as a base64 payload to provide an interactive canvas simulator deck. In practice, the simulator duplicated minimal wireframe scenarios without running full DSL scripts or fibers, provided minimal feedback on tick, inflated `docs/manual.html` from ~240 KB to 1.8 MB, and required `zig build wasm-proofs` before building manual documentation. The standalone showcase site (`site/index.html`) already contains the full interactive simulation viewport and browser event wrapper (`tools/site_simulator.js`, `tools/build_site.py`).
**Decision:** Remove the embedded simulator deck, canvas styles, base64 payload, and `tools/manual_simulator.js` wrapper from `tools/manual.py` and `docs/manual.html`. Retain the standalone `wasm32-freestanding` compilation pipeline and exports (`src/wasm.zig`, `proofs/wasm_deck.zig`, `zig build wasm`, `zig build wasm-proofs`) powering `site/index.html` and headless Node checks (`tools/wasm_smoke.js`).
**Alternatives:**
- Keep the simulator in `docs/manual.html` and expand `proofs/wasm_deck.zig` with full scripted routines: rejected because it duplicates the showcase website, inflates documentation size, and adds build coupling to offline developer docs.
- Revert to the JavaScript-only mock simulator: rejected because an inaccurate mock contradicts the 3x documentation contract.
**Consequences:** `docs/manual.html` is restored to a standalone ~240 KB document without binary bloat. `python3 tools/manual.py build` no longer depends on pre-building WebAssembly binaries. `tools/manual_simulator.js` is deleted. The WebAssembly target and browser bridge remain fully supported and verified via `site/index.html` and `tools/wasm_smoke.js`.

## D-048 Atomic Temporal Snapshots for Hypervisor Branch State and Saves (2026-11-10, status: accepted)
**Context:** D-033 disabled scrub and rewind in the Middlesex Anomaly because `TemporalHypervisor` keeps its branch world and countdown outside `World`'s snapshot. The save drawer still exposed save/load for that proof, so a restore could rewind the primary world while leaving the branch and countdown ahead. This was an inconsistency between the claimed timeline and the persisted state, not a limitation of the hypervisor model.
**Decision:**
1. Define a versioned temporal envelope in `src/temporal_snapshot.zig` carrying the branch world, branch active flag, budget and elapsed ticks, collapse state, receiver and keystone entities, convergence waypoint, teleological dependencies, and dream residue.
2. `host.Timeline` records and restores `World` plus the optional envelope as one snapshot. `Session.initWithHypervisor` opts a host into temporal recording; `restore_with_temporal` rejects a snapshot that has no envelope.
3. Write `.sav` version 2 with a length-delimited temporal section before the world, spatial, and VM sections. Decode and validate the envelope before mutating primary state, then apply it only after the primary restore. Version 1 saves remain readable by non-temporal loaders; a temporal loader rejects a version 1 or envelope-less save with `MissingTemporalState`.
4. Darko uses `initWithHypervisor`, records after actions and hypervisor ticks, and no longer intercepts scrub or rewind.
**Alternatives:**
- Keep the fixed timeline and disable save/load in Darko: rejected because it hides state the UI already offered and leaves the phase's rewind claim false.
- Store the branch world and countdown as ordinary `World` facts: rejected because the branch is a separate arena with its own tick and clone lifecycle; flattening it would collapse the hypervisor boundary.
- Write a world-only version 2 and reconstruct the branch on load: rejected because countdown, dependencies, and residue cannot be reconstructed deterministically.
**Consequences:** `.sav` version 2 is larger by one encoded branch world for temporal sessions. Existing version 1 saves still load in non-temporal tools; they cannot be loaded into a temporal session. Darko's timeline and saves now restore branch and countdown atomically. D-033's fixed-timeline override is retired. D-049 closes the subsequent action-routing gap.

## D-049 The Active Temporal Branch Is the Gameplay Action World (2026-11-10, status: accepted)
**Context:** D-048 made the primary and branch arenas one atomic persistence unit, but Darko's interactive VM, display, and direct actions still targeted primary while `TemporalHypervisor.check_loop_closure` inspected the branch. Player actions therefore appeared in the window yet could not close the loop. The maintainer required P31-05 to close before Phase 23.
**Decision:**
1. `TemporalHypervisor.active_world` returns its branch while the branch is active and its primary world otherwise.
2. A temporal `host.Session` binds the VM to the active world and captures display and dialogue state from it. Initialization, refresh, tick advancement, timeline restore, and save restore re-establish the binding because applying a temporal snapshot replaces the branch arena.
3. Game actions query and mutate `Session.active_world`; they never mirror ordinary mutations into both arenas. Primary and branch remain separately serialized under D-048.
4. Branch collapse returns action authority to primary. The generic hypervisor commits only the keystone and declared dream residue. A proof or game explicitly projects any additional causal consequences that its narrative preserves after collapse.
**Alternatives:**
- Mirror every interactive mutation into primary and branch: rejected because primary would accumulate events that occurred only in a failed branch.
- Leave VM and display on primary while routing only loop facts to branch: rejected because inventory, dialogue guards, status, and rewind would show different worlds.
- Give Darko a proof-local arena selector: rejected because every temporal host needs the same lifecycle boundary.
**Consequences:** Darko's inventory actions, cue execution, dialogue effects, and loop-closure facts share the arena the hypervisor evaluates. Timeline scrub, rewind, and save/load replace and rebind the branch without leaving a stale VM pointer. Hosts that advance a hypervisor outside `Session.advance` call `Session.sync_active_world` before using the VM; `Session.refresh` does this automatically.

## D-050 Script-Declared Fact-Backed Container Degradation (2026-11-10, status: accepted)
**Context:** Phase 23 originally named proof-specific mug states inside `World` and placed its proof in `src/`, which conflicts with D-031. The maintainer accepted a generic engine subsystem, temporary stage overrides rather than entity replacement, complete rewind state, script authority, and an engine-owned lifecycle before implementation.
**Decision:**
1. `src/container.zig` defines generic degradation profiles. A vessel retains one stable entity; ordered stage entities express its current physical condition. The final stage has zero duration and represents terminal failure.
2. Contents, volume, stage, exposure deadline, and failure waypoint are World facts. Terminal failure removes the configured substance, sets volume to zero, and records the vessel's current waypoint when available. Reconstructing `ContainerSystem` around restored facts does not reseed or repair them.
3. A top-level `degradation Name:` declaration owns the substance, stages, vessels, initial volume and stage, capacity, and optional five-name fact vocabulary. `CompiledProgram` owns any number of declarations; proof names and themes do not enter `src/`.
4. `host.initialize_subsystems` seeds declared profiles before the initial snapshot. `host.tick` initializes idempotently before `VM.step_tick`, then advances degradation before dispatching pending weaves. The stock runner uses the same lifecycle.
5. Advancement scans the declaration's governed vessels for an absent current-stage exposure fact. It does not consume `World.recently_expired`, whose fixed 16-entry diagnostic ring cannot safely govern simultaneous transitions.
6. `.bspk` format version 5 appends degradation declarations. The loader bounds counts and validates entity references, capacities, stage order, durations, initial values, and relation text. Versions 1 through 4 remain readable with an empty degradation table.
7. P23-02 adds atomic pouring and movement spill rules. P23-03 belongs in `proofs/grog_puzzle.zig`; the native proof receives headless, interactive, golden, save, and rewind coverage before any separate browser deck.
**Alternatives:**
- Replace the vessel entity at every stage: rejected because inventory and spatial identity would need transfer bookkeeping and a rewind could observe discontinuous ownership.
- Store timers or volume in a host struct: rejected because World is the ordinary snapshot boundary and the maintainer requires full rewind.
- Drive degradation through `on_expire` or `recently_expired`: rejected because the expiration ring is bounded and reactive expiration matching does not provide a lossless multi-profile lifecycle.
- Configure profiles only in proof Zig: rejected because distributable scripts and packages must own game-facing mechanic data.
**Consequences:** Container degradation is reusable across themes and multiple declarations. Hosts using `host.tick` receive the lifecycle automatically. Direct callers of bare `VM.step_tick` do not advance declared subsystems and remain outside the supported host lifecycle. Package v5 is required to distribute degradation declarations.

## D-051 Atomic Pouring, Persistent Damage, and Movement Spill (2026-11-10, status: accepted)
**Context:** P23-02 needs rapid transfers to preserve liquid as matter while damage belongs to physical vessels. The maintainer accepted full-volume atomic pouring, no magical repair, exposure reset at the destination's current stage, empty-vessel suspension, movement-based spill, and a delivered-volume threshold.
**Decision:**
1. `ContainerSystem.pour(source, target)` transfers the complete source volume or returns an error before mutation. Both vessels must belong to the same profile; the target must be empty, nonterminal, and large enough. Profile membership is compatibility.
2. Vessel stages never transfer or reset. The emptied source retains its damage and loses its contents and exposure fact. The destination retains its damage and receives a new exposure deadline for that stage.
3. `spill_per_moving_tick` removes bounded volume before degradation evaluation. A vessel spills while it is a moving motor agent or is held by a moving subject through the canonical `Carries` relation. Reaching zero removes contents and exposure, so an expiry on the same tick cannot degrade an empty vessel.
4. `has_volume_at_least` exposes a generic delivery-threshold query; lock identity and required volume remain proof data.
5. A `spill N` directive supplies the rate. `.bspk` version 6 adds the field; version 5 declarations load with zero spill.
**Alternatives:**
- Partial pours into smaller vessels: rejected because a failed rapid transfer would become a hidden lossy mutation and complicate atomic interaction feedback.
- Restore the destination to its first stage: rejected because pouring liquid cannot repair physical damage.
- Reset the source timer or keep empty vessels degrading: rejected because exposure belongs to the vessel currently holding the substance.
- Store a lock threshold in the engine profile: rejected because delivery goals are game rules, while the engine only needs a volume predicate.
**Consequences:** Games can build transfer chains without duplicating or silently destroying liquid. The only modeled loss is the declared movement spill. Callers surface pour errors as interaction feedback and decide which volume threshold satisfies their goal.

## D-052 Stageplay Paths as World Facts and Guarded Routines (2026-11-10, status: accepted)
**Context:** Phase 24 needs operational approaches whose incompatible facts and routines cannot both run. The DSL had fact-guarded dialogue pruning but no declaration of a route, no active-route state, and no way to mute a routine that belonged to another approach. The roadmap specifies `path Wits:`, `path Fists:`, and `path Team:` declarations with path-locked facts and muted alternative routines.
**Decision:**
1. A top-level `path <Name>:` block owns fact statements (`remember`, `forget`, `now`) and nested routines. Path names are entities; `PathActive(<Name>)` is the single active-route predicate.
2. `VM.select_path(compiled, name)` may select one path. It asserts `PathActive(Name)` immediately, then spawns the path's fact initializer, which runs on the next tick. Selecting the same path again is a no-op; selecting a different path returns `error.PathAlreadyChosen`. Switching paths is deliberately deferred.
3. Path initializer bytecode is stored under the reserved routine key `#path:<Name>`. The `#` prefix is not a DSL identifier, so it cannot collide. No `.bspk` version bump is needed: the existing routine table carries the initializer and the relation table carries `PathActive`.
4. Every path-owned routine starts with a `PathActive(<Name>)` guard. If the path is not active, the guard jumps to the routine's trailing halt before any body instruction. Inactive route routines are muted even when a host spawns them directly.
5. Path routine names share the top-level routine namespace; a collision is a compile error. `CompiledProgram.find_path` resolves an initializer, and scripts query the route with `if PathActive(Wits):`.
6. Path facts are ordinary World facts after selection. Save, rewind, and temporal restore capture them without VM state.
**Alternatives:**
- Keep route selection in a VM field: rejected because save and rewind would need a new serialized state channel.
- Compile alternative paths out of the program entirely: rejected because the host chooses at runtime and a loaded package must retain every route.
- Put guards only in cue dispatch: rejected because hosts also spawn routines directly; a routine-local guard covers both paths.
**Consequences:** P24-01 provides the route-selection and muting primitive. P24-02 can layer topology and dialogue mutation on `PathActive` facts. P24-03 supplies the player-facing selector. Switching an active path is not supported yet; a later change must decide how to retract the previous path's facts and fibers.
**Update, 2026-11-15 (P35-10):** `host.start_script`, which the browser decks use, spawned every routine, path initializers and path routines included. Every initializer ran at load and locked every gate, and a muted routine whose guard had not run before its path was chosen ran its body afterwards. `start_script` now skips path-owned routines (every entry at or past the first `#path:` initializer, since paths compile after top-level routines); `select_path` runs the initializer and the host starts the routine, as the desktop hosts already did.

## D-053 Fact-Backed Waypoint Locks and Route-Scoped Repertoires (2026-11-10, status: accepted)
**Context:** P24-02 must alter spatial topology and dialogue when a path is selected. The graph is static engine data and `SpatialSystem.walk_to` had no World, so scripts could not lock a route's waypoint. Dialogue already pruned from facts, but no documented route pattern existed.
**Decision:**
1. `WaypointBlocked(<Mark>)` is the single waypoint-lock predicate. The waypoint is matched to its mark entity by name, the same convention as arrival marks and hotspots.
2. `SpatialGraph.find_path_avoiding` excludes blocked waypoints during A*. A blocked goal yields no path; a blocked start may still be left. `SpatialSystem.walk_to_with_world` builds the blocked set from World facts and plans the path. `walk_to` remains a lock-free graph-only convenience for hosts; the VM's `walk_to` opcode calls the world-aware form.
3. Locks apply when a walk is planned. An agent already in transit keeps its path; this change does not interrupt or reroute fibers mid-edge.
4. Existing obstacle rules (`Trapped`, `PortalBlocked`, `Guarded`, `Detained`, `PassesGuard`, `DoingBusiness`, `InYard`) remain fact predicates. Path initializers may assert or clear them, and `SpatialSystem.can_access_portal` reads current World state.
5. NPC repertoires use the existing choice guard: a top-level handler offers route-specific options with `if PathActive(<Name>):`; `VM.prune_dialogue_choices` removes the others. No dialogue state is added.
6. Locks and path facts are ordinary World facts. No `.bspk` bump is needed; save and rewind restore the route and its topology effects together.
**Alternatives:**
- Store locks on `SpatialGraph`: rejected because graph mutation would need a save format and path facts would duplicate state.
- Add a path argument to `walk_to`: rejected because path selection is already represented by active facts; the engine can read the World instead of naming routes in call sites.
- Interrupt in-flight walks when a lock appears: deferred because it needs a route-change policy and fiber resumption semantics; P24-02 shapes the next walk intent only.
**Consequences:** P24-03 can select a route, lock its incompatible waypoints, and prune its dialogue. Switching paths still requires retracting the previous path's facts and fibers (D-052).
**Update, 2026-11-15 (P35-10):** The browser runtime planned the player's walks with the lock-free `walk_to`, so a deck walked through locked gates. It now plans them with `walk_to_with_world` in the active world, as the desktop hosts that lock routes do, and a click on a blocked mark says "That way is blocked." Decks with no `WaypointBlocked` facts or blocking cells walk as before.

## D-054 Discrete Grid Overlay With Sparse Fact-Backed Cell Attributes (2026-11-10, status: accepted)
**Context:** P25-01 adds the discrete 2D grid that D-005 and Q-001 deferred, as an optional overlay that complements the waypoint graph rather than replacing it. Phase 25's automata (P25-02) will mutate cells every tick, and the maintainer requires full save, rewind, and branch restore. The maintainer accepted static geometry on the grid, mutable attributes as facts, a script declaration with `.bspk` version 7, one grid per room with waypoints mapped by position, blocking cells honored at walk planning, and a fixed attribute set.
**Decision:**
1. `src/grid.zig` defines `Grid` geometry: entity, room, width, height, cell size, and origin in room coordinates. `SpatialSystem.grids` holds at most one overlay per room; geometry is program data and is never written to `.sav`.
2. Cell attributes are the fixed set `flammable`, `liquid`, `blocking`. Each set attribute is one World fact on the grid entity (`CellFlammable`, `CellLiquid`, `CellBlocking`, set relations) whose value is the row-major cell index. An unset attribute has no fact, so the fact table grows with populated cells, not grid area. A grid holds at most 4096 cells.
3. A top-level `grid <Name> in <Room>:` declaration owns size, cell size, origin, attribute cells or rectangles, and `place <Mark> x y`, which moves a mark of that room to a cell centre and refreshes its edge costs. `host.initialize_subsystems` seeds the initial layout once and asserts `GridSeeded(Grid)`; later calls, including after a restore, leave runtime changes in place.
4. A waypoint maps to the cell containing its position in its room's grid. `SpatialSystem.waypoint_blocked` treats a `blocking` cell like `WaypointBlocked`: world-aware walks plan around it, a blocking destination refuses the walk, and an in-flight walk keeps its path (D-053). The lock-free `walk_to` ignores cells.
5. `.bspk` version 7 appends the grid table. The loader bounds grid and cell counts and validates entity references, geometry, cell indexes, attribute bytes, duplicates, and one grid per room. Versions 1 through 6 load with no grids.
**Alternatives:**
- A dense cell array owned by the grid, saved in a new `.sav` section: rejected because World is the snapshot boundary, and a second state channel would need its own rewind and hypervisor-branch handling.
- One World entity per cell: rejected because interning an entity per cell spends names and entity slots on empty cells and gives scripts no way to address a cell by coordinate.
- Script-declared attribute names: deferred; P25-02's rules need a known vocabulary, and a fixed enum keeps package validation exact.
- Grid as the primary topology: rejected by D-005; adventure scenes stay waypoint-first.
**Consequences:** Grid cell state is saved, rewound, and branched for free. `host.tick` reseeds nothing after the first tick, but calls the seed check each tick (one fact scan per grid). Scripts address cells only through their index value; DSL coordinate queries and automata rules arrive with P25-02. Liquid is a presence flag with no depth; flow volume, if needed, is a P25-02 decision.

## D-055 Grid Automata as Synchronous Rules Over Fact Lifetimes (2026-11-10, status: accepted)
**Context:** P25-02 adds fire spreading, smoke dissipation, water flow, and reactive interrupts on actors in hazardous cells. The rules mutate cells every tick and must survive save, rewind, and branch restore exactly. The maintainer accepted script-owned rates with `.bspk` version 8, fact lifetimes as timers, synchronous deterministic updates, flow without depth, hazard presence facts on agents, and a step after the VM tick.
**Decision:**
1. Two attributes join the fixed set: `burning` (`CellBurning`) and `smoke` (`CellSmoke`). A grid declaration may set four rates, each zero (off) by default: `burn N` (ticks a fire lasts), `spread N` (ticks a fire burns before it ignites neighbours), `dissipate N` (ticks smoke lingers after its fire last fed it), and `flow N` (liquid floods on ticks divisible by N).
2. Timers are fact lifetimes. Ignition removes `flammable` and remembers `CellBurning` with a TTL of `burn`; World pruning ends the fire, leaving a spent cell that cannot relight. A fire's age is `burn` minus its remaining lifetime. A permanent fire (no `burn`) counts as old enough to spread. Each fire refreshes its cell's `CellSmoke` lifetime; declared permanent smoke stays permanent.
3. `grid.step` reads every cell once, decides all ignitions (flammable, dry, unlit 4-neighbours of fires old enough) and floods (non-blocking dry 4-neighbours of liquid, on the flow cadence) from that start-of-step state, then applies them. Liquid then douses any fire in its cell, and remaining fires refresh smoke. No randomness; results do not depend on cell order.
4. `SpatialSystem.update_grid_hazards` mirrors the agent's cell as unary states `InBurningCell`, `InSmokeCell`, and `InLiquidCell` (D-043). Scripts react with existing edge-triggered rules (`when Hero is InBurningCell:`), which can interrupt fibers. An agent outside every grid has none.
5. `host.tick` runs each grid's step after the VM tick and container step, then the hazard update, before weave dispatch. Rules therefore see a hazard on the tick after it appears. Programs without grids skip both, so their relation tables and goldens are unchanged. Temporal sessions tick the active branch world the same way.
6. `grid.ignite` is the host action for a torch or spell: it lights a flammable, dry, unlit cell with the declared lifetime.
7. `.bspk` version 8 adds the two attribute bytes and four rates per grid. Version 7 grids load with every rule off and reject attribute bytes above `blocking`.
**Alternatives:**
- A per-cell ignition-tick fact or a deadline relation like D-050: rejected because the fact's own expiry already carries the deadline and pruning ends the fire with no extra scan.
- In-place updates in scan order: rejected because fire would race along the scan direction and rewinds would depend on iteration order.
- Random ignition chances: rejected for now; deterministic spread is easier to author and verify, and a seeded roll can be added as a rate later.
- Liquid depth and source cells: deferred; a presence flag with a flow cadence covers dousing and flooding, and depth would need a property relation per cell.
- Cue dispatch on entering a hazard: rejected in favour of state facts, which give rising and falling edges, survive rewinds, and need no new dispatch path.
- Interrupting an in-flight walk when its path catches fire: deferred, as in D-053; the hazard state lets a script interrupt the walker instead.
**Consequences:** Hazard state is ordinary World state, so saving, rewinding, and branching need nothing new. Each grid step costs one pass over the fact table plus fixed work per cell (bounded by 4096 cells). Flooding is unbounded within a room unless blocking cells contain it. Hazard reactions lag one tick behind the cell change.

## D-056 Script-Declared Agendas, Owned Trigger Clauses, and Per-Agenda State (2026-11-10, status: accepted)
**Context:** P33-01 begins D-038's agency subsystem. D-038 predates D-043 (unary states as presence), D-045 (mechanic configuration owned by scripts), and D-055 (timers as fact lifetimes), and its state shape `AgendaState(NPC, Pursuing)` cannot hold two agendas for one NPC. `when` rule clauses cannot be negated, so omission triggers need a home. The maintainer accepted the defaults below; this decision refines D-038 without reversing it.
**Decision:**
1. A top-level `agenda <Name>:` declaration owns its actor, target, priority, optional `cooldown N`, optional `once`, and trigger lines. `CompiledProgram.agendas` holds them; `.bspk` version 9 stores them.
2. Trigger lines are `requires Rel(A, B)` (must hold) and `unless Rel(A, B)` (must not hold), with constant names or `_` wildcards and no variables; a one-argument line matches any object. An agenda is triggered when every line holds. Omission windows use expiring prerequisite facts (D-038 point 3). The `when` rule engine is unchanged.
3. Each agenda is an entity. Its stage is the property `AgendaState(Agenda, Idle | Pursuing | Done)`; `Done` is reached only by `once` agendas. A cooldown is the presence fact `AgendaCooldown(Agenda)` expiring after N ticks.
4. `agency.step` runs in `host.tick` after the grid step when a program declares agendas. A pursuing agenda whose trigger stops holding returns to `Idle` without a cooldown. Each idle, triggered, cooled-down agenda is a candidate; per target, one agenda pursues at a time, chosen by highest priority, then shortest route cost from actor to target, then declaration order. An existing pursuit is not preempted, and an actor pursues one agenda at a time.
5. `agency.resolve` ends a pursuit: a `once` agenda becomes `Done`; any other returns to `Idle` and starts its cooldown. P33-02 calls it after the interception cue; until then hosts may call it directly.
6. P33-02 will add a `Pursuing(NPC)` unary state that `Society.step` honours by not moving that NPC, so society routines and pursuit do not issue competing walks.
**Alternatives:**
- Configure agendas in host Zig only: rejected; distributable games own mechanic data in scripts since D-045.
- Add negation to `when` clauses: deferred; it would change reactive rule matching, codegen, and package layout for every script, while agendas need only constant clauses.
- `AgendaState(NPC, Stage)` as D-038 wrote it: rejected because one NPC may hold several agendas.
- Preempt a lower-priority pursuit when a higher one triggers: deferred; without interception (P33-02) there is no observable cost to waiting, and preemption needs a policy for the abandoned agenda.
**Consequences:** Agenda state saves, rewinds, and branches with the World. Script clauses cannot bind variables, so an agenda names its own actor and target. The P33-03 slice will use an original cast and setting; the planned homage would recreate an existing game's characters.

## D-057 Typed Commands: Engine Default Frames, Script Commands and Aliases, Scoped Nouns, a Focused Command Bar (2026-11-10, status: accepted)
**Context:** Phase 26 adds Infocom-style typed commands that fire the same cues as mouse verbs. The engine has no fixed verb-to-cue table (each proof chooses cue names), `verb X(...)` is only another spelling of `on cue X(...)`, the window already owns one text field (the REPL), and letter keys are bound by the engine, the distaff, and proofs. The maintainer accepted the defaults below.
**Decision:**
1. `src/command.zig` is an engine module naming no proof content. It lowercases input, splits words, drops the articles `a`, `an`, `the`, and tags the prepositions `with`, `on`, `to`, `about`, `into`, `in`, `at`, `from`.
2. A frame is a sentence shape: literal words and up to two `<thing>` slots, mapped to a cue (`pour <thing> into <thing>` to `Pours`). The engine ships default frames for `LooksAt` (`look at`, `examine`, `x`), `Uses` (`use <thing> with/on <thing>`, `use <thing>`), `TalksTo` (`talk to`, `ask <thing> about <thing>`), and `WalksTo` (`go to`, `walk to`). A script `command <Cue>: <frame>` declaration adds a frame, tried before the defaults.
3. Nouns: an entity answers to the words of its name, split at case changes, spaces, and underscores (`ExposureSlip` answers to "exposure slip" and "slip"), plus words from script `alias <Entity>: phrase, phrase` declarations. A noun phrase matches an entity when every word of the phrase is one of the entity's words. Only entities in scope resolve: agents, hotspots, and marks in the actor's room, and entities the actor holds through `Carries` or `InInventory`.
4. One match resolves; several matches produce no cue and a "Which do you mean" question that a following bare noun answers; none produces "I don't know" for an unknown word. A sentence whose cue has no handler produces "Nothing happens" (P26-02).
5. `go to <mark>` starts a world-aware walk and also fires `WalksTo` when the script handles it (P26-02).
6. The command bar (P26-03) is separate from the REPL and enabled per host. Enter focuses it; while focused every key is text, so no engine or proof binding fires; Enter submits and Esc leaves; Up/Down walk the history; Tab completes from frame words and nouns in scope.
7. Script commands and aliases are program data: `CompiledProgram.commands` and `.aliases`, stored by `.bspk` version 10. The Larkspur Observatory verifies the phase in its transcript and window.
**Alternatives:**
- A fixed engine verb table only: rejected; proofs and games name their own cues (`Takes`, `Pours`).
- Script-only frames with no defaults: rejected; every game would redeclare looking, using, talking, and walking.
- Typing into the REPL console: rejected; the REPL evaluates engine commands for developers and must not run game commands.
- Resolving nouns against the whole World: rejected; typed commands would reach entities the player cannot see.
**Consequences:** Typed and clicked actions meet at the same cue handlers. Matching is word-subset, not fuzzy, so misspellings fail with "I don't know the word". A noun such as "key" is ambiguous whenever two keys are in scope, by design.
**Update, 2026-11-15 (P34-04):** The browser runtime has the same bar. A deck opts in with `command_bar` and may supply `on_typed`; without one, the line goes to `host.interpret_command` and `host.dispatch_command` for the player. Pages forward characters with `wasm_on_char` and read `wasm_command_bar_focused` to keep their own shortcuts quiet while it has the keyboard. The window's key handler reads the browser-safe `Keys` table, so both surfaces share it.

**Update, 2026-11-21 (D-142):** an empty focused bar lets a number key answer an open choice set; every other key, and a digit typed after text, is still text.

**Update, 2026-12-06 (D-296):** a click on the drawn bar focuses it too, and is no WALK to the ground beneath.

## D-058 State Inspector: a Drawer Tab, 128 Captured Facts, a Fixed Ego Layout, and a Next-to-Happen List (2026-11-10, status: accepted)
**Context:** Phase 27 adds a live view of world state. The `D` overlay lists 10 of the 32 facts each frame copies, as text; the `P` drawer holds save and load. The maintainer accepted the defaults below.
**Decision:**
1. The inspector is a third "State" tab of the `P` drawer (Tab cycles Save, Load, State), so the game is paused while it is read. The `D` overlay is unchanged.
2. Each frame copies up to 128 facts (was 32), adding the subject and object ids, whether the object names an entity, and a flag for facts in `World.recently_expired`.
3. Entities are nodes. A fact whose object names an entity is a directed edge labelled with its relation; value and state facts are listed under their subject. `Believes`, `Knows`, and `Rejects` edges use a belief colour. Fact colours: permanent white; green, amber, then red as the remaining ticks fall below 60 and 20; grey for just-expired.
4. The layout is fixed and deterministic: the focused entity in the centre, its neighbours on a ring in entity-id order. The default focus is the entity with the most edges (lowest id on ties). Every redraw of the same state draws the same picture.
5. P27-02 shows the open dialogue's options in source order with pruned ones and their first failed guard. Newly compiled scripts use `offer_choice_inspected` and `reject_choice` opcodes to write `DialogueBranchCount`, `DialogueBranchText`, `DialogueBranchActive`, and `DialogueBranchFailure` World facts beside the selectable set. These facts save, rewind, and branch with the dialogue. Generated and pre-P27-02 sets have no diagnostic facts and present every offered option as active.
6. The "next to happen" list shows the next six live fact expirations ordered by absolute tick, then stable fact identity. It projects only deadlines already present in the captured frame; it does not clone the World or speculatively execute reactive rules. P27-03 adds keyboard navigation (move, recentre) and relation filters. The browser simulator part of P27-03 moves to Phase 30, because the wasm runtime keeps no VM state of this kind.
**Alternatives:**
- A force-directed layout of the whole world: rejected; it is unreadable past a few dozen facts and changes between runs, so no golden can pin it.
- A separate overlay key: rejected; free letters are scarce and an inspector belongs with pause.
- Capturing every fact: rejected; the frame is copied by value twice per tick.
- Keeping rejected branches only in a VM or render cache: rejected because restoring a World snapshot would show an open dialogue without the pruning evidence that produced it.
- Predicting future reactive cascades by cloning and ticking the World: rejected for P27-02 because the inspector is read-only and an expiry deadline is the only future event the current frame can state without executing game logic.
**Consequences:** The frame grows by about 16 KB after both P27-01 and P27-02. Facts carry no type for their object, so a numeric value equal to an entity id is drawn as an edge, as the text inspector already shows it; the engine's known numeric cell, volume, and dialogue lifecycle relations are always treated as values. Worlds with more than 128 facts show the first 128 in fact-table order. The first failed guard is diagnostic text interned at compile time; later guards are not evaluated after that failure.

## D-059 State Inspector Navigation: Window-Owned Focus, a Ring Selection, Eight-Step History, and a Cycling Relation Filter (2026-11-10, status: accepted)
**Context:** D-058 point 6 leaves P27-03 to add keyboard navigation (move, recentre) and relation filters to the State tab. The maintainer accepted the defaults below.
**Decision:**
1. Navigation is window state (`inspector_focus`, `inspector_selected`, `inspector_history`, `inspector_filter` on `DisplayWindow`), never World state. It survives closing the drawer and is not saved, rewound, or branched.
2. Left and Right move a selection around the ring in ring order (clockwise from the top), wrapping. The selected node has an accent outline. Enter centres on the selected node and pushes the old centre onto a history of eight; the oldest drops off when full. Backspace pops the history. Home clears the focus and the history, returning to the default focus. A left click on a ring node recentres as Enter does.
3. F cycles the filter: all, beliefs (`Believes`, `Knows`, `Rejects`), then each relation in the frame in byte order, then all. The filter limits edges, ring neighbours, and the states list, and the default focus counts only matching edges; when nothing matches, the default falls back to the unfiltered one. The dialogue panel and the "Next to Happen" list ignore the filter, because they describe the whole paused moment. A relation that left the frame advances to the next name after it.
4. A focus the frame no longer mentions (after a rewind, a load, or an expiry) is dropped with its history, and the default focus returns. The selection is clamped to the ring each frame.
5. The filter copies its relation name into a 24-byte buffer, the width of a captured relation, because each capture overwrites the frame it came from.
**Alternatives:**
- A free text filter typed into the tab: rejected; the drawer has no text field, and the command bar owns typing (D-057).
- Selecting by number keys: rejected; digits mean slots in the Save and Load tabs, and the ring holds up to 16 nodes.
- Filtering the "Next to Happen" list too: rejected; a deadline outside the filter is still about to happen, and hiding it misstates the moment.
- Keeping navigation in World facts so it rewinds: rejected; the inspector is read-only (D-058), and a debugging view must not change a save.
**Consequences:** Neighbours beyond the ring's 16 slots stay unreachable by keys until a filter narrows the ring. The relation filter is exact and case-sensitive. The State tab footer now names the filter and the keys, which moved the `inspector/` render golden.

## D-060 MML Scores: a Std-Only Parser, Integer Ticks, Re-Read Repeats, Drum Letters, and Coexistence With Grid Patterns (2026-11-11, status: accepted)
**Context:** Phase 28 lets scripts compose music in Music Macro Language. The engine's music is a `BgmPattern`: 32 sixteenth steps, one note per step on four fixed channels, with no note lengths, volumes, or loop points, used by the proofs' 11 tracks. The maintainer chose the four defaults below (2026-11-11).
**Decision:**
1. **Command set (core plus loops).** `t` tempo (32 to 255), `o` octave (0 to 8), `>` up and `<` down an octave, `l` default length, notes `a` to `g` with `+`/`#` sharp or `-` flat, lengths 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64 with dots, `r` rest, `&` tie, `v` volume (0 to 15), `[ ]n` repeat (n 1 to 99, default 2, four deep), `L` loop point, `@` envelope preset (0 to 7, defined by P28-02). Commands are case-sensitive (`l` length, `L` loop); o4 `c` is MIDI 60.
2. **Integer time.** 192 ticks per whole note. A length that does not divide 192, or a dot that would halve an odd tick count, is an error rather than a rounded value.
3. **"Synthesizer bytecode" is an event list.** `mml.parse` turns one track's text into a slice of `Event`s (note, rest, hit, tempo, volume, envelope) with a loop-start index and total ticks. It is data, as effects are data (D-040), not VM opcodes. The module is `src/mml.zig` and imports only `std`, so the audio thread (P28-02) and the compiler (P28-03) can both use it without importing each other.
4. **Repeats are re-read, not copied.** Each pass of `[ ]n` parses the body again, so relative commands (`>`, `<`, `l`) apply on every pass as in an MML player. The work of re-reading is bounded (262,144 characters) along with events (4,096) and depth (4), because score text comes from scripts.
5. **Percussion uses drum letters.** A track is melodic or percussion. A percussion track plays `k` kick, `s` snare, and `h` hat (the engine's three drum voices) and refuses notes and octaves; a melodic track refuses drum letters.
6. **Ties and loop points are checked.** `&` must follow a note, rest, or hit and may repeat only the same symbol. One `L` per track, outside repeats, followed by at least one tick of time, so a looping track always advances.
7. **MML coexists with grid patterns.** P28-02 adds MML scores beside `BgmPattern`; the proofs' tracks and `proofs/golden/audio.txt` stay as they are.
**Alternatives:**
- The minimal set without repeats or envelopes, or a full MCK-style set with detune, sweep, and duty macros: not chosen by the maintainer.
- Copying a repeat's events: rejected; `[c >]2` would replay one pitch where MML players climb.
- Noise-coloured percussion notes: not chosen; it cannot reproduce the engine's kick and snare.
- Converting the proofs' grid tracks to MML: not chosen; it would change every music golden for no new capability.
- Parsing inside `src/compiler/`: rejected; the audio thread would then import compiler code.
**Consequences:** Tempo is a per-track event; how four tracks with different tempo events stay in step is decided in P28-02. `@` presets parse but mean nothing until P28-02 defines them. Errors carry offset, line, and column within the score text; P28-03 maps them to the script position.

## D-061 MML Playback: One Integer Clock, a Whole-Score Loop, an Envelope Table, and the Grid Voices (2026-11-11, status: accepted)
**Context:** P28-02 plays the event lists P28-01 parses (D-060) as four simultaneous parts. D-060 left open how parts share tempo and what `@0` to `@7` mean; the roadmap asks for cross-channel synchronization and loop points. The maintainer chose the defaults below (2026-11-11).
**Decision:**
1. **A score is four borrowed parts.** `MmlScore` holds lead, bass, chords, and percussion `MmlTrack`s (event slices with a loop start). `Music` gains an optional `score`; when set it plays and `pattern` is ignored, and `pattern` now defaults to `SILENT_PATTERN`. Grid tracks are unchanged.
2. **One integer clock.** A `t` in any part sets the tempo for every part from that tick. The clock gains `tempo * 48` per sample and spends `sample_rate * 60` per tick, so ticks never drift and no floating point enters MML timing. Each tick, parts count down and read events in fixed order (lead, bass, chords, percussion); within one tick the last tempo read wins.
3. **Whole-score loop.** A part that reaches its end waits. When every part has ended, each part with an `L` restarts there, all on the same tick, and parts without `L` stay silent; with no `L` anywhere the music ends. Parts of unequal length therefore re-align on every pass.
4. **Envelopes are a fixed table.** `@0` is the grid voice's own sound (fixed peak and decay, no note-off). `@1` organ, `@2` pluck, `@3` long fade, `@4` swell, `@5` staccato, `@6` tremolo (about 6 Hz, half to full level), and `@7` soft pad have an attack, decay, sustain level, and release, and release when the note's written length ends. Envelopes do not apply to drums.
5. **Parts play the grid voices.** Lead, bass, and chords drive the existing pulse-with-vibrato, triangle, and pad voices; the MML envelope overwrites the voice's level every sample. Percussion triggers the existing kick, snare, and hat. `v` scales a note's peak or a hit's level by n/15.
6. **The audio thread trusts nothing.** Tempo, volume, and envelope values are clamped at playback; a drum hit on a melodic part or a note on percussion keeps its time but makes no sound; a loop restart happens at most once per tick, so a hand-built score with a zero-length loop cannot stall the thread.
**Alternatives:**
- Per-part tempo: not chosen; parts drift apart unless tempos match.
- Independent per-part loops, as classic MML players do: not chosen; unequal loop lengths slide out of phase.
- Eight decay speeds with no note-off: not chosen; written lengths would only set when the next note starts.
- New MML-only voices: rejected for now; the grid voices give scores the engine's existing timbre and keep one set of synthesis code.
**Consequences:** Every grid golden line is unchanged; `proofs/golden/audio.txt` gains `mml/demo`. A part rests at its end until the longest part finishes, so an author who wants a short phrase to repeat under a long one writes the repeat (`[ ]n`) rather than relying on independent loops. Scripts still cannot declare scores; P28-03 adds `score` and scene triggering.

## D-062 Script Scores: Block Declarations, Scene Defaults and Overrides as World Facts, and Name-Matched Tracks (2026-11-11, status: accepted)
**Context:** P28-03 lets scripts declare MML scores (D-060) and choose when they play (D-061 plays them). Scene music has come from a host `track_for_scene` callback, which cannot see compiled script data. The maintainer chose the defaults below (2026-11-11).
**Decision:**
1. **Syntax.** `score <Name>:` opens a block of `lead`, `bass`, `chords`, and `drums` lines, each with one MML string, and `scene <Scene>` lines (up to 16). The roadmap's one-line `score <Name>: "<MML>"` is a lead-only score with no scenes. Each part is parsed at compile time; an MML error reports the script line and the column inside the string. A score name is declared once, and a scene has at most one score.
2. **Choosing music is World state.** `scene` lines seed `SceneScore(Scene, Score)` facts before the script's own top-level statements. `play score <Name>` sets the `PlayingScore` property of the `Music` entity, and `stop score` removes it; both work in routines, cue handlers, `when` rules, and at top level, and `play score` must name a declared score. Saves, rewinds, and temporal branches therefore restore the music with the World.
3. **The override persists.** While `PlayingScore` is set it plays in every scene; scene defaults return only after `stop score`. A scene with no score and no override is silent.
4. **The frame names the score.** `DisplayBridge.capture_frame` resolves the override, else the current scene's `SceneScore`, into `RenderFrame.current_score` from World facts alone (`display.current_score_entity`). `AudioBridge.process_scene_and_cues` takes the scene and score names; `track_for` plays the soundtrack track whose `Music.name` equals the score, else the soundtrack's scene rule.
5. **Hosts register script music.** `host.ScriptSoundtrack` parses a program's scores into one `Music` per score, named after it, in declaration order. `bespoke run` registers it with its window, and its headless mode prints each change of music.
6. **Packages store text.** `.bspk` version 11 appends each score's name, scenes, and four MML strings; loading re-parses every part and rejects the package if one fails, because a package is untrusted. Versions 1 to 10 load with no scores.
**Alternatives:**
- One-line scores split by `|`: not chosen; long scores become unreadable lines.
- Statements only, without scene binding: not chosen; every scene change would need its own `play score`.
- Clearing the override on a scene transition: not chosen; chase music would stop at every door.
- Keeping the selection in the VM or the host: rejected; a rewind would restore the World without its music.
- A new opcode for `play score`: rejected; `remember` and `forget` of an engine relation already express it.
**Consequences:** `score` and `play` are now keywords. `Music`, `PlayingScore`, and `SceneScore` are engine names in a script's World; a script entity named `Music` shares that entity. Proof soundtracks are unchanged: proofs declare no scores, so `current_score` is empty and their scene rule still chooses. The stock runner, which played nothing since D-040, now plays a script's own scores.

## D-063 Project Scaffolding: Embedded Templates, a Relative Path Dependency, and a Script-Only Starter (2026-11-11, status: accepted)
**Context:** P29-01 adds `bespoke init <name>` so an author can start a standalone game on the engine. The maintainer chose a local path dependency over a git URL or a vendored copy, and script declarations over a separate actor data file (2026-11-11).
**Decision:**
1. **Templates are embedded.** `src/scaffold/*.tmpl` are compiled into the `bespoke` binary with `@embedFile`; `src/scaffold.zig` fills in the project name and the engine path and writes seven files: `build.zig`, `build.zig.zon`, `src/main.zig`, `src/game_test.zig`, `scripts/main.bespoke`, `README.md`, `.gitignore`.
2. **The engine is a relative path dependency.** The binary records its own checkout (`build_options.engine_root`, set by the engine's `build.zig`); `--engine <dir>` overrides it. `build.zig.zon` stores the engine's path relative to the new project, because Zig 0.13 rejects absolute `.path` dependencies. The project uses the engine's exported `bespoke` module (with SDL2) through `b.dependency("bespoke", ...)`.
3. **Names are lowercase identifiers.** A project name is a lowercase letter followed by lowercase letters, digits, or underscores, at most 32 characters, because it becomes a directory, a package name, and an executable name. `init` refuses a name whose path already exists and creates files exclusively, so it never overwrites work.
4. **The starter is one script and a thin host.** `scripts/main.bespoke` configures its actors the engine's own way: a scene with cast, props, and marks; routines; an agenda; an interception cue with a dialogue choice; a scene score and a `when` rule that plays another. `src/main.zig` calls `bespoke.run_file` (window, or `--headless --ticks N`), reading the script at run time so edits need no rebuild. `src/game_test.zig` compiles the script and checks the interception and music by World facts; `zig build test` and `zig build run` run from the project root.
**Alternatives:**
- A git URL and hash dependency: not chosen now; it needs a tagged release. P29-03 can switch the template.
- Copying the engine's `src/` into each project: not chosen; copies drift from the engine.
- An `actors.zon` read by the host: not chosen; it would add a second configuration format beside the DSL.
- Templates as a directory read at run time: rejected; the binary would need to find its own install tree.
**Consequences:** A generated project builds only beside the engine checkout it names; moving either means editing `.path`. On Windows, an engine on another drive than the project cannot be expressed and `init` refuses. The starter's whole-line comments avoid language keywords until the comment-lexing fix lands. The starter's names (Hero, Keeper, Lighthouse) live in `src/` as template text, not as engine code paths.

## D-064 Authoring Guide: Tested Examples and an Interactive Stock Runner (2026-11-12, status: accepted)
**Context:** P29-02 asks for an authoring guide that walks through scenes, dialogues, and reactive puzzles. The stock runner (`bespoke run`, and every project `bespoke init` writes) drew dialogue choices but ignored them, had no command bar, and printed no speech headless, so a reader could not play the guide's dialogue or puzzle. The maintainer chose to wire the runner and to compile every guide example in the test suite (2026-11-12).
**Decision:**
1. **The guide lives in `docs/AUTHORING.md`.** It teaches in order: start a project, the model, three walkthroughs (a scene, a dialogue, a reactive puzzle), more mechanics, testing, the host API, and known limits. `script_spec.md` stays the syntax reference. The manual gains an "Authoring Games" section that points to it.
2. **Every `bespoke` block is a whole script and is compiled.** `src/authoring_guide_test.zig`, run with the CLI's tests, reads the guide from the engine checkout the build records and compiles each block in a fresh World. Fragments are fenced as `text`. The walkthroughs carry `<!-- example: scene|dialogue|puzzle -->` markers and are played headless; the test checks the facts, speech, scene, and music the guide describes. `build.zig` declares the guide as an input of the test run, so editing it re-runs the tests.
3. **The window acts for one player, chosen from the script.** The player is the actor of the first top-level routine in source order (the routine with the lowest entry address, which packages keep); path initializers are skipped. Before, the runner took whichever routine a hash map listed first. With no routine the player is `Player`, as before.
4. **The window answers dialogue and typed commands.** A click or number key on an offered choice calls `VM.choose`, and a scripted choice ticks at once so its body runs. The command bar is enabled; a submitted line runs through `host.run_command` for the player, shows any reply as a banner, and ticks when a cue fired. Completion words refresh after every tick, and each tick's `say` lines show as the window's banner, because the window draws script speech only from a banner.
5. **Headless runs print the story.** After each tick the runner prints `say` lines, a change of scene, and each newly offered set of choices, with the tick. Headless runs cannot answer choices.
**Alternatives:**
- Documentation only, driving dialogue from tests: not chosen; the program every project starts from would contradict the guide.
- Scenario files quoted by the guide and checked for equality: not chosen; reference snippets would stay unchecked.
- A `player` declaration in the language: not chosen now; source order already gives a stable rule without a new keyword.
- Clicking a person to talk: not chosen in this change; typing `talk to <name>` covers it.
- Placing cast members that have no routine: out of scope; recorded under Claims vs. code.
**Consequences:** `bespoke run` output gains `Scene:`, speech, and `Choices for` lines; tools that parse it must allow them. A script whose first routine belongs to a non-player character now gives that character the player's clicks; reorder the routines to choose. The engine tests read a file outside `src/`, so they run from a checkout, as they already do.

## D-065 Cast Members Start on Their Scene's First Mark, Placed by the Host Kit (2026-11-12, status: accepted)
**Context:** A `scene` block's `cast` names were only interned. Hosts registered an actor on a mark only when one of its routines started, and the stock runner used the script's first mark whatever the actor's scene. A cast member with no routine could not be seen, named in a typed command, or talked to (found writing the P29-02 dialogue walkthrough; recorded under Claims vs. code). Registering cast members inside compilation changed 103 render goldens across 12 of the 13 proofs, because proofs place their own actors and the extra early registrations changed what they draw. The maintainer chose placement through the host kit (2026-11-12).
**Decision:**
1. **Compilation records, it does not place.** For each scene with marks, every cast member not already recorded gets a `CastPlace { actor, mark }` with that scene's first mark, in source order; a scene without marks records nothing. `CompiledProgram.cast` holds them. Compilation without a SpatialSystem records none.
2. **`host.place_cast(spatial, compiled)` places them.** It registers each recorded actor at its mark with `host.CAST_SPEED` unless the SpatialSystem already has that actor, so a host's own placement wins and repeated calls change nothing. Hosts call it after placing actors by hand and before starting routines.
3. **The stock hosts call it.** `bespoke run` calls it before spawning routines; routine actors no scene lists still start on the script's first mark. The `bespoke init` test template and the authoring guide test call it too. Proofs do not, so their goldens are unchanged.
4. **Packages carry the table.** `.bspk` version 12 appends a count and, per place, the actor's entity id and the waypoint id. Loading checks both references and caps the count at 4,096. Versions 1 to 11 load with no places, so a host places nobody for them.
**Alternatives:**
- Register cast members during compilation: not chosen; every host would get it, but 103 proof render goldens change and proofs lose control of their opening layout.
- Place cast in `host.initialize_subsystems`: not chosen; that function takes no SpatialSystem and runs on every tick, and proofs call it.
- A per-actor `at <Mark>` clause in `cast:` lines: deferred; first-mark placement needs no syntax, and a later clause can extend `CastPlace`.
**Consequences:** In the stock runner a routine actor that is in a cast now starts in its own scene rather than on the script's first mark; scripts whose routines walk between scenes may start differently. Old packages run as before. The guide's dialogue walkthrough drops its workaround routine and serves as the end-to-end check.

## D-066 Reference Starter Template: Bundled Packages, Browser Script Decks, and CI Across Platforms (2026-11-12, status: accepted)
**Context:** P29-03 asks for a reference starter template with verified tests, asset bundling, and reproducible builds on Linux, Windows, macOS, and WebAssembly. The browser runtime ran only decks built in Zig and could not run a script. Only Linux is available to verify on, and SDL2 for the other platforms is not installed. The maintainer chose (2026-11-12): script decks in wasm, a GitHub Actions workflow in the template, an embedded compiled package for releases, and `bespoke init` output as the template, checked by a separate build step.
**Decision:**
1. **The template is what `bespoke init` writes.** It gains `src/web.zig`, `web/index.html`, `web/smoke.js`, and `.github/workflows/build.yml`. `zig build test-template` in the engine generates a project into `.zig-cache/tmp/template_check` and runs its `zig build test`, `zig build -Dbundle -Doptimize=ReleaseSafe`, and `zig build web`; `zig build test` does not run it, because it takes about a minute.
2. **Releases embed a compiled package.** With `-Dbundle`, the game's build runs the engine's own `bespoke compile` (built for the build machine) on `scripts/main.bespoke` and embeds the `.bspk`; `src/main.zig` then calls `bespoke.run_bytes`. Without it, `zig build run` reads the script live. A script error fails the build. The option is `-Dbundle`, not `-Drelease`, because `-Drelease` belongs to Zig's own optimize option.
3. **The browser runs scripts.** `wasm.script_deck(title, program)` makes a deck from an embedded package or source; `WasmRuntime.load_program` loads it, starts it with `host.start_script`, and ticks through `host.tick`. Speech and offered choices show in the banner, and while a dialogue is open the number keys answer it instead of switching decks. The engine's `bespoke.wasm` gains a script deck so its own build and smoke check exercise this. Typed commands are not bridged to the browser.
4. **One start-up sequence.** `host.start_script` runs top-level statements (bounded, as `run_initial_statements` was), places the cast, starts every routine, and returns the player; `host.player_actor` moves from the runner. The runner, the guide test, and the wasm runtime use it.
5. **The exported module builds for wasm.** For a wasm target the `bespoke` module links neither libc nor SDL2, so a game can depend on the engine for its browser build.
6. **CI lives in the template.** The workflow builds and tests on `ubuntu-latest`, `macos-latest`, and `windows-latest` (SDL2 from apt, Homebrew, and MSYS2 with `-Dtarget=x86_64-windows-gnu`), runs the bundled release headless, and builds and smoke-tests the browser version. It fetches the engine from `aedmark/bespoke-engine` at `BESPOKE_ENGINE_REF` (default `main`) and rewrites `.path` to it.
7. **The static library is `bespoke-core`.** `Dependency.artifact` refuses a name two installed artifacts share, and the game's build fetches the `bespoke` CLI by name.
**Alternatives:**
- A dist folder that copies `scripts/`: not chosen; the executable would still depend on files beside it.
- Deferring wasm: not chosen; the roadmap item names WebAssembly.
- Cross-compiling Windows and macOS from Linux: not possible without their SDL2 libraries.
- A committed example project: not chosen; it would drift from the templates.
**Consequences:** Windows and macOS builds are verified only when a generated project is pushed to GitHub; the Windows SDL2 setup is the least certain. The browser runtime's 2 MiB heap bounds how large a game can be in the browser. The runner's top-level statements now stop after 64 ticks, as every other host's did. `zig-out/lib/libbespoke.a` is now `libbespoke-core.a`.
**Update, 2026-11-21 (D-143):** the template's CI drops `windows-latest` and its MSYS2 steps; Windows is deferred until a Windows contributor maintains it. Zig is installed from ziglang.org against pinned checksums rather than by a setup action.

## D-067 Showcase Deployment: Static Export, Neocities Upload by Hash, and a Small Wasm Module (2026-11-12, status: accepted; upload superseded by D-074)
**Context:** P30-02 asks for a Neocities deployment pipeline that optimizes the wasm asset size, adds metadata, and caches the site offline. The showcase page embedded a 1.28 MB `bespoke-proofs.wasm` as base64 (a 1.78 MB page), of which 1.18 MB was zero bytes: the browser runtime's state was a global `?WasmRuntime = null`, which the compiler emitted as initialised data. Neocities allows no custom response headers. The maintainer chose (2026-11-12): API upload with a dry run by default, the module kept embedded, the public URL passed as an option, and a service worker.
**Decision:**
1. **The runtime's state is uninitialised.** `export_runtime` holds the runtime as `undefined` with a ready flag, so the module carries no zero data: `bespoke-proofs.wasm` is 97 KB and `bespoke.wasm` 324 KB, and the page 200 KB. `tools/wasm_smoke.js` fails a module over 1 MiB.
2. **The page stays one file.** The module stays embedded as base64 in `site/index.html`, which still opens from `file://` and needs no `.wasm` file type on the host.
3. **`tools/deploy_site.py export` writes `dist/site/`.** It refuses a stale page (the same rendering `build_site.py --check` compares), then adds sharing metadata built from the page's own title and description (OpenGraph, Twitter, theme colour; canonical and `og:url` only with `--site-url https://...`), and a service-worker registration guarded to http(s). The repository page is not changed. `dist/` is ignored by git.
4. **`sw.js` caches by content.** Its cache name carries a hash of the exported page, so each deploy installs a new cache and deletes the old ones. Fetches go to the network first and fall back to the cache, so online visitors always get the deployed page.
5. **`upload` sends only changed files.** It reads `NEOCITIES_API_KEY` from the environment, lists the site through the API, compares SHA-1 hashes, and uploads files that differ in one request. Without `--yes` it only lists them. It never deletes remote files and never prints the key. `NEOCITIES_API_URL` points it at a test server.
**Alternatives:**
- A separate `.wasm` file with streaming compilation: not chosen; after the fix the gain is small, and Neocities' free plan restricts file types.
- Stripping or `wasm-opt`: not needed; the zero data was the whole problem, and neither tool is a dependency.
- Export only, with manual upload: not chosen; re-uploading unchanged files by hand invites mistakes.
- Cache-first service worker: rejected; visitors would see the previous deploy until a second visit.
**Consequences:** The service worker has not run in a real browser: the desktop app's browser pane refuses service workers, so it was checked by syntax only. Uploads are tested against a local mock of the API, not Neocities. Removing a file from the site is still done in the Neocities dashboard.

## D-068 Showcase Gallery, Script Viewer, and Architecture Diagrams (2026-11-12, status: accepted)
**Context:** P30-03 asks for an interactive scenario gallery, architecture diagram embeds, and a live script source viewer beside each playable slice. The page's five scenario cards carried hand-written script snippets that had drifted from the proofs (one named a scene the proof does not have), and covered ten of thirteen proofs. The seven browser decks rebuild their stages in Zig (`proofs/wasm_deck.zig`) and do not run the proofs' scripts. The maintainer chose (2026-11-12): show each proof's real script, labelled as the desktop proof's source; a generated gallery whose viewer follows the active deck; and hand-drawn inline SVG diagrams.
**Decision:**
1. **The gallery is generated.** `tools/site_gallery.json` lists all thirteen proofs with a title, tag, blurb, playground deck (or none), page, and `bespoke-proofs` flag. `tools/build_site.py` renders a second generated region (`SITE_GALLERY_START`/`END`) with one card per proof: Play here switches the viewport to its deck, desktop-only proofs show their `zig build run-proof` command, and View script opens the viewer.

**Update, 2026-11-18 (D-122):** the Proof Lab and its script viewer are retired. Each card now links `Play this proof` to that proof's own page (`site/<name>.html`), and the script source and View script links are gone. The gallery data, the generated region, and the deck cross-check stand.
2. **Scripts come from their sources.** A source is a `.bespoke` file or `file.zig#CONSTANT`, a Zig multiline string read line by line. The Tavern Heist proof builds its stage in Zig, so its card shows `scenarios/tavern_heist.bespoke` and says so. Scripts are highlighted at build time with the keyword list read from `src/compiler/lexer.zig`, escaped, and embedded as JSON whose `</` is escaped so it cannot close its element.
3. **The viewer follows the deck.** A panel under the viewport shows the active deck's script with line numbers and a note that the browser deck is a Zig reconstruction. It fills before the module loads, so it works even if WebAssembly fails.
4. **Diagrams are inline SVG.** A How It Works section draws Engine-as-Spine, the cue-to-story-beat cycle, and the script-to-platform build, styled by CSS classes on the page's theme variables. No external files; the page still opens from `file://`.
5. **Staleness is one check.** `build_site.py --check` and `deploy_site.py export` compare the whole page, gallery included, with a fresh render, so a changed proof script or gallery entry makes the page stale.
**Alternatives:**
- Converting the browser decks to script decks (D-066) so what plays is what is shown: not chosen now; proof catalysts and after-tick rules would move into scripts and every wasm golden would change. A candidate roadmap item.
- Keeping static cards with real code: not chosen; nothing would connect the code to the viewport.
- Reusing manual figures: the manual has no diagrams of these flows.
**Consequences:** The page grew from 200 KB to 360 KB with thirteen scripts. Blurbs are prose in the JSON and are checked only for presence; the scripts, decks, and flags are checked by tests.

## D-069 Browser Decks Run the Proofs' Scripts (2026-11-12, status: accepted)
**Context:** P30-05 (from D-068) asks that the showcase play the script its viewer shows. The seven browser decks were hand-built Zig stages whose `[S]` catalyst wrote the solved facts directly, and the Living Village faked its society with a Zig rule. Running the real scripts showed four gaps: proof scripts do not name the player, the browser's verbs fired nothing, multi-scene scripts drew every scene's marks on top of each other and wide scenes ran off the canvas, and the village's society needs a host to start it. The maintainer chose (2026-11-12): verbs fire cues and `[S]` plays the desktop proof's solution; a per-deck player option; draw the current scene fitted to the stage; and the real society.
**Decision:**
1. **Each proof deck is a script deck.** `wasm.script_deck_with(title, script, options)` compiles the proof's own script in the browser and starts it with `host.start_script`. Options name the `player`, an `intro` banner, a `setup` hook for host work the desktop proof does in Zig (the opening scene, the goat at its tether, DOTT's starting inventory), the `catalyst`, and an `after_tick` rule. The Tavern Heist deck runs `scenarios/tavern_heist.bespoke`, passed in as an anonymous import because the proof builds its stage in Zig.
2. **Verbs fire cues.** In a script deck, LOOK, TALK, TAKE, and USE on a person or prop fire `LooksAt`, `TalksTo`, `Takes`, or `Uses` for the player and run the tick that answers. Without a handler the banner says "Nothing happens.", and LOOK at a prop falls back to its examine text. WALK still walks.
3. **`[S]` plays the desktop proof's solution.** Each deck lists beats in `proofs/wasm_deck.zig`; a beat is a short list of actions: a cue, ticks (answering an open dialogue with its first option, as the proofs do), a walk, a scene change, a fact the desktop host sets directly, an item transfer, or a container pour. Progress is the `SolveBeat` property of a `SolveKey` entity, so a rewind rewinds it. The grog sprint is one beat, because the cups fail about nine ticks after the scene opens.
4. **The Living Village runs the engine society.** Its setup starts `society.Society` from the script's declaration, its after-tick rule steps it, and `[S]` is the desktop proof's desperation catalyst. The fake Zig rule is gone.
5. **The stage shows one room, fitted.** The room is the VM's current scene, else the first mark's room. Its marks and props set the bounds; the scale is at most the old fixed 10 by 7 pixels per unit. Drawing and click tests use the same `Projection`, and people, props, and marks of other rooms are hidden.
6. **The VM is re-bound at every entry point.** `WasmRuntime.init` returns by value, so `bind` points the VM at the runtime's World, SpatialSystem, and chunk before a tick, a catalyst, a verb, or a dialogue answer; firing a cue before re-binding read a stale World.
7. **The page sends number keys to an open dialogue.** `wasm_dialogue_open` is exported; the site sends 1 to 9 to the runtime while a dialogue is open, and switches decks otherwise.
**Alternatives:**
- A `player` line in the language: deferred; a deck option needed no language change.
- Keeping each deck's hand-made layout over the script: rejected; the stage would not match the script's scenes.
- Running the whole solution on one key press: not chosen; a beat per press lets a visitor watch each step.
**Consequences:** `bespoke-proofs.wasm` now carries the compiler and grew from 97 KB to 383 KB, under the 1 MiB guard; the page is about 722 KB. Every wasm golden line changed; the desktop transcript and render goldens did not. DOTT's solution is mostly host facts, as on desktop, so its browser beats set those facts rather than fire cues. Typed commands are still desktop only. The engine's own Zig deck also renders through the fitted projection.

## D-070 Browser State Inspector: the Desktop Inspector Drawn in the Canvas (2026-11-12, status: accepted)
**Context:** P30-04 (moved from P27-03 by D-058) waited for the browser runtime to hold fact and dialogue state, which D-069 provided. The desktop State tab (D-058, D-059) is drawn by the SDL renderer, but its fact capture (`display.zig`) and its layout, filter, and expiry logic (`display/state_graph.zig`) use no SDL. The maintainer chose (2026-11-12) to draw the inspector in the wasm canvas and to pause while it is open.
**Decision:**
1. **One capture, one layout.** `display.capture_debug_facts` is the desktop frame's 128-fact capture, made a public function; the desktop frame and the browser both call it. `src/wasm_inspector.zig` lays out the graph with `state_graph.build`, cycles filters with `next_filter`, and lists deadlines with `next_expiring`, so both inspectors draw the same state the same way.
2. **The overlay replaces the stage.** `I` toggles it. It draws the focus in the centre with neighbours on a ring and labelled edges (labels of several facts between the same pair stack), the focus's values and states, the open dialogue's branches with pruned ones in red, and the next six expirations, in the desktop's colours. The HUD, timeline, banner, and verb bar stay visible.
3. **It pauses.** Opening pauses the clock and remembers the run state; closing restores it. While open, clock, deck, and solve keys wait; R and the timeline still rewind and scrub, and a focus the World no longer mentions is dropped with its history.
4. **The desktop's keys, as DOM key codes.** The runtime's key event is one byte, so the page sends the DOM `keyCode` for Left (37), Right (39), Enter (13), Backspace (8), and Home (36); F filters. A click on a ring node recentres. Navigation lives in the runtime, not the World, and is never saved.
5. **Pages forward the keys.** The showcase and the `bespoke init` page send `I` and the named keys; `wasm_inspector_open` lets the showcase stop deck and clock keys while it is open and label the state INSPECTING.
**Alternatives:**
- An HTML panel fed by a JSON export: not chosen; only the showcase would have it, and the layout logic would be redone in JavaScript.
- A live inspector that keeps ticking: not chosen; the desktop pauses, and a moving graph is hard to read.
**Consequences:** Every wasm build, including generated projects' web builds, has the inspector. The canvas is 640 by 360, so long names are clipped. The wasm golden records the overlay for every deck. The proofs module grew to 412 KB.

## D-071 The Last Four Browser Decks: Generated Choices, Notes, Engine Audio, and Tangent Worlds (2026-11-13, status: accepted)
**Context:** P30-01 left four proofs desktop-only and the browser silent. Each needed something the browser runtime lacked: Insult Sword Fighting and Algiers resolve host-generated dialogue choices; the Bell Tower is played with notes on a distaff; the Middlesex Anomaly runs on the `TemporalHypervisor`. All four scripts compile and run in the browser in under 300 KB. The engine synthesizer (`AudioBridge.render_samples`) uses no SDL. The maintainer chose (2026-11-12): the hypervisor in the runtime, the engine synthesizer streamed to Web Audio, and letter keys C to B for notes.
**Decision:**
1. **Generated choices go to the deck.** `WasmRuntime.answer` answers the open dialogue; a scripted choice resumes its fiber, a host-generated one passes its action id to the deck's `on_choice`. Sword Fighting runs the engine `Duel` configured by its script; Algiers reuses its proof's own `configure` and path table.
2. **Verbs name their cues per deck.** `VerbCues` replaces the fixed verb-to-cue map, so a script that answers `Talk` or `PicksUp` names them.
3. **Notes play on a distaff.** In a deck whose script declares drafts, C D E F G A B add notes up to the player's `DistaffReach`, and the fourth weaves the phrase on the last person or prop acted on, then ticks twice so in-script weaves dispatch, as on desktop. `[S]` is the only solve key; F and G no longer trigger it. A distaff line on the stage shows the notes, the reach, and the target.
4. **The engine synthesizer plays in the browser.** The runtime owns an `AudioBridge`, gives it the script's scores (or a deck's `soundtrack`, such as a proof's desktop music), tells it the scene and score after every tick, and sends clicks, dialogue blips, notes, and weave results. `wasm_audio_render` fills a stereo buffer at `wasm_audio_sample_rate` (44.1 kHz); the showcase and `bespoke init` pages play it through a Web Audio ScriptProcessor once the visitor turns sound on. A script deck that never names its opening scene opens in its first mark's room, so music has a scene.
5. **A deck can own a temporal hypervisor.** `attach_hypervisor` creates it over the primary world. While a branch is live the VM, story, dialogue, inspector, distaff, and audio follow the branch (`active_world`); the deck's after-tick rule steps the hypervisor, as the desktop host does. Snapshots carry the branch world, countdown, and collapse state, and a rewind restores them in place, re-creating a branch a collapse had dropped.
6. **One clock.** The runtime's clock is the active world's tick; when a branch collapses, the primary world takes up the branch's tick so the timeline never runs backwards.
7. **A capped general allocator.** The browser heap is `std.heap.wasm_allocator` behind `CappedAllocator` (16 MiB). The fixed 2 MiB bump allocator never reused freed memory, so each branch re-created by a rewind would have leaked 256 KiB; the cap keeps memory bounded.
**Alternatives:**
- Splitting the Middlesex deck into its own item: not chosen.
- Page-only beeps instead of the engine synthesizer: not chosen; scores and effects would differ from desktop.
- On-screen note buttons: not chosen; letters match the desktop distaff keys.
- A larger fixed buffer instead of a reusing allocator: rejected; a repeated rewind across a collapse would still exhaust it.
**Consequences:** `bespoke-proofs.wasm` is 475 KB. Typed commands remain desktop-only, as do The Castle Fire Escape and The Larkspur Observatory. Audio has not been heard by a person; the tests measure non-silent samples. The page's ScriptProcessor is a deprecated API that browsers still ship; an AudioWorklet would need a second file or a Blob URL.
**Update, 2026-11-15 (P34-05):** The pages no longer use a ScriptProcessorNode. The module still renders on the main thread; `tools/engine_audio.js` posts its samples to an AudioWorklet loaded from a `data:` URL (a Blob URL is refused from `file://`), keeping about 0.2 s queued.

## D-072 Cue `where` Guards Bind the Handler's Parameters and Fall Through When They Fail (2026-11-13, status: accepted)
**Context:** Since the first parser, `on cue X(...) where ...:` compiled, and the handler ran whether or not the guard held, with no warning (Claims vs. code since 2026-11-08). `script_spec.md` opens with this form. Q-006 asked whether to reject, warn, or implement; the maintainer chose to implement.
**Decision:**
1. Codegen compiles a guard into join clauses (`CueGuard`) over the existing multi-clause matcher. The handler's variable parameters take the first variable slots in parameter order; a variable that appears only in the guard (`loot`) is an existential join variable. A pattern has one argument (a state) or two (a fact); eight variables in all. Anything else is a compile error.
2. `CompiledProgram.select_cue_handler` walks the same signature forms as before, most specific first. A handler whose guard fails is skipped and the search continues with the next form, so an unguarded `on cue Steal(thief, victim):` serves as the default. When every candidate declines, the cue runs nothing and records no emission, as an unmatched cue does (D-037). A form matched with two targets swapped binds the parameters in the order the handler declares them.
3. `VM.fire_cue` evaluates the guard at the cue, before spawning, so a save between the cue and the handler's first tick cannot change the outcome.
4. `.bspk` version 13 carries guards; versions 1 to 12 load with none, which is exactly how they behaved. The loader checks that each guard names a cue handler entry, slot bytes, and clause counts, and now rejects pattern variable indexes of 8 or more in reactive rules too (before, an index over 255 would panic when narrowed).
**Alternatives:**
- Reject or warn on the guard: rejected by the maintainer in favour of implementing it.
- Evaluate the guard as bytecode at the start of the handler fiber: rejected because the fiber has no access to the cue's arguments, and a save before the first tick would re-decide the guard against a different world.
- Allow several handlers with one signature, told apart by guards: deferred; a signature still maps to one handler, and the fall-through goes to less specific signatures.
**Consequences:** Guards behave as `script_spec.md` describes. Handler bodies still read lowercase parameters as entity names (Claims vs. code). `find_cue_handler` stays as the name-only lookup and ignores guards.

## D-073 Time-Branch Helpers Do What Their Names Say; the Proof's Relation Name Leaves the Engine (2026-11-13, status: accepted)
**Context:** Q-004: `validate_novikov_consistency` discarded its `candidate_action`; `is_teleologically_justified` recursed without a bound, so a cycle in the declared dependencies never returned; `check_loop_closure` looked up `VortexReady`, the Middlesex Anomaly's name, in engine code (against D-031 and D-044); and `CausalDecayTracker` returned an `f32`. The maintainer chose to implement them.
**Decision:**
1. `hypervisor.leads_to` follows registered prerequisite-to-goal edges with a search bounded by the edge count; `is_teleologically_justified` uses it.
2. Novikov self-consistency moves to `src/hypervisor.zig` and takes the declared consequences: a candidate action is inconsistent when the actor holds the paradox fact, when the action is the paradox, or when the consequences lead from the action to the paradox. `TemporalHypervisor.is_novikov_consistent` applies the hypervisor's own dependencies in the active world. `bespoke.validate_novikov_consistency` keeps its export name with a new `consequences` parameter.
3. Loop closure reads `ConvergenceReady` or `LoopClosed` only.
4. `CausalDecayTracker.existence_permille` returns integer per mille; `is_erased` is decided from ticks so rounding cannot erase early.
**Alternatives:**
- Keep the functions as documented stubs, or remove them: rejected by the maintainer.
- A paradox table keyed by action: rejected because the cause-to-effect edges the hypervisor already holds express "this action brings that about" with no new data.
**Consequences:** The Middlesex Anomaly's transcript and goldens are unchanged (its paradox is not reachable from its candidate action). The proof's art still reads `VortexReady` for its status; P35-07 renames the proof's vocabulary.

## D-074 The Showcase Is Exported by Tool and Uploaded by Hand (2026-11-13, status: accepted)
**Context:** D-067 added `tools/deploy_site.py upload`, which read a Neocities API key from the environment and uploaded changed files by hash. The maintainer did not ask for an upload tool and uploads the site by hand (Q-007, answered 2026-11-13).
**Decision:** Keep `export` (sharing metadata, the service worker, the stale-page refusal). Remove `upload`, the Neocities API client, its mock-API tests, and the API key from the security model. A test asserts the tool has no upload command.
**Alternatives:**
- Remove the whole tool: rejected by the maintainer; the export still prepares the page for any static host.
- Keep upload as an option: rejected; it put a credential path in the repository that nobody uses.
**Consequences:** Publishing is a manual step outside the repository. The release hand-test checks the live site after the maintainer's upload. The page links the manual at `docs/manual.html`, the path the maintainer uploads it to (Q-007); the export does not copy the manual, so it is uploaded separately.
**Update, 2026-11-21 (maintainer):** the upload and the live-site check are wholly the maintainer's. Agents do not run, track, ask about, or block a release on them: the release hand-test's section 8 is outside an agent's pass, and HANDOFF does not list it as open work.

## D-075 Third-Party Name Lint: Counted Terms, Digested Lines, a Shrink-Only Baseline (2026-11-13, status: accepted; tag stripping corrected by D-087; all-caps names added by D-091)
**Context:** Phase 35 (Q-005) rewrites the proofs that borrow from commercial games and a film. Without a count, a rename can miss a file, and a later change can bring a name back.
**Decision:**
1. `tools/third_party_terms.json` lists names per source; `tools/check_third_party.py` counts them in `src/`, `proofs/` (goldens included), `scenarios/`, `scheme/`, the site, the gallery data, `README.md`, and `docs/state.html`, and compares with `tools/third_party_baseline.json`, which only shrinks (the separation lint's pattern, D-031).
2. Names match case-sensitively as whole words, also as CamelCase parts and identifier parts (`BillyGoat`, `darko_puzzle`).
3. Quoted lines are stored as SHA-256 digests of their lowercased, whitespace-collapsed text, so the term list does not copy the text it exists to remove. Matching strips HTML tags and JSON escapes first, so the site's highlighted script viewer counts.
4. History is not scanned: DECISIONS, CHANGELOG, the archive, and finished roadmap items record what was true. `docs/manual.html` is built from `scheme/` and is not counted twice. Naming an engine as an inspiration (SCUMM, SCI) is attribution and is not listed.
**Alternatives:**
- Fold into `check_separation.py`: rejected; that lint asks whether engine code names a proof, which is a different question with a different scope.
- Store quoted lines as text: rejected; it would add another copy of the material.
**Consequences:** `check_docs.py` fails if a listed term rises in any file. Each P35 item ends by lowering the baseline. The list holds what a review found; a term nobody listed is not counted.

## D-076 A Duel Rotates Through Several Fallback Lines, Picked by a Fumble Count (2026-11-13, status: accepted)
**Context:** P35-02's approved duel gives the player three lines to stammer when they know no comeback. `duel.Config` held one optional fallback line, and `.bspk` stored it as a 0 or 1 flag. The maintainer chose rotation: one line per fumbled round, in order.
**Decision:**
1. A duel declares any number of `fallback "..."` lines, up to `duel.MAX_FALLBACKS` (8); `Config.fallbacks` is the list.
2. `Duel.replies` offers `fallbacks[fumbles % len]`, where `fumbles` is the fighter's `DuelFumbles` property. `resolve_round` raises it by one when the reply is the fallback (`.none`). The rotation is a fact, so it saves, rewinds, and replays with the world, and each fighter rotates separately.
3. `DuelFumbles` is a field of `duel.Relations` with a default; the script's `relations` line still names seven relations, so existing scripts compile unchanged.
4. `.bspk` version 14 reads the old flag byte as a line count. Versions 1 to 13 wrote 0 or 1, which reads the same, so they load unchanged; a count above 1 in a pre-14 package, or above 8 in any, is rejected as `InvalidDuelConfig`.
**Alternatives:**
- Offer all three lines as choices at once: rejected by the maintainer in favour of one line per round.
- Pick by tick or a random draw: rejected; the line would change with timing, and the engine's simulation keeps no unseeded randomness.
- Add `DuelFumbles` as an eighth name on the `relations` line: rejected; it would break every script that themes the vocabulary.
**Consequences:** One more property fact per fighter who has fumbled. The relation name is not themeable from a script; a host can still set it in `duel.Relations`.

## D-077 Dialogue Shows in a Wrapped Panel Along the Bottom, on Desktop and in the Browser (2026-11-13, status: accepted)
**Context:** The maintainer's hand test of Brackwater Barbs found the dialogue unreadable. The desktop balloon never wrapped: the speaker's name and line shared one row, the width ignored the name so text ran past the edge, and choices were cut at 80 bytes. The browser had no dialogue view; it wrote the choices into a one-row, 96-byte banner and never showed the prompt. Speaker labels were raw entity names (`BosunPike`).
**Decision:**
1. One layout, `src/display/dialogue_panel.zig`, word-wraps the speaker, the prompt, and numbered choices into a panel of fixed width. It is pure (no SDL, no drawing) so the window and the browser draw the same rows, and it reports each choice's vertical span for clicks.
2. The panel spans the stage along the bottom, above the action sentence and verb bar on desktop (and above the command bar when shown) and above the banner in the browser, and grows upward. It replaces the balloon anchored over the speaker; the `show_dialogue` signature keeps its speaker position so callers are unchanged.
3. Speaker names are shown through `display_name`, which splits CamelCase (`BosunPike` reads `Bosun Pike`, `NPCGuard` reads `NPC Guard`). Scripts do not change.
4. The browser answers a click on a choice row, keeps number keys, and wraps its banner (now 256 bytes) over two rows. Choice text holds 160 bytes in `RenderDialogue` and the balloon.
**Alternatives:**
- A wrapped balloon over the speaker: rejected by the maintainer; it covers other characters and moves with the speaker.
- Balloons for speech and a panel for choices: rejected; two layouts to keep in step.
- A script-declared display name: rejected for now; it is a language and `.bspk` change, and CamelCase covers today's names.
**Consequences:** A name with an inner capital (`McAllister`) splits wrongly until a script gives it a space. The panel names the dialogue's display speaker, which for a choice in the player's own cue handler is the player. Every browser frame hash and the two desktop renders with dialogue open changed once.

## D-078 Duel Fighters Learn What They Hear, and the Duel Proof Takes Turns (2026-11-13, status: accepted; fixed knowledge split superseded by D-082)
**Context:** D-035's duel taught the defender the correct reply whenever a round was lost, "from the attacker's taunt". The maintainer's hand test showed the result: the opponent answered his own barb, which no fencer would do. An attacker presses on with another barb or claims victory.
**Decision:**
1. `Duel.resolve_round` teaches each fighter what it hears: the defender the challenge, the attacker the reply it got back (when the reply is a real one). Losing a round teaches the defender nothing more.
2. `Duel.answer(fighter, challenge)` gives a host-driven opponent's reply: the countering comeback if the fighter has mastered it, else the fallback.
3. The duel proof takes turns in a shared `Bout`: whoever wins a round attacks next; an attacking opponent moves to `Duel.next_challenge`. A fencing master (tier 1 or above) always attacks: she knows every comeback, so a parried attack would only trade the lead back and forth and no one would reach three. The player leads a duel when she has a barb to throw at a non-master.
4. What each opponent knows is game content in the script, as top-level `remember MasteredComeback(...)` lines: Bosun Pike knows comebacks 1 to 8, Old Gannet 1 and 9 to 15, Mistress Vell all fifteen. Victory lines are `on cue WinsDuel(winner, loser):` handlers the host fires when a duel ends.
**Alternatives:**
- Keep the engine rule and hide the comeback (silent learning): rejected by the maintainer; the player would learn a line they never heard.
- Let a master defend too: rejected; with full knowledge she cannot lose a defence, so the duel would never end.
**Consequences:** The duel needs opponents who know some comebacks; a script that declares none gives the player no way to learn them. The window gains a G key for Old Gannet. The proof transcript, the browser deck, and its tests changed with the rule.

## D-079 Duel Rounds Score Points, and Each Barb Is Thrown Once per Duel (2026-11-13, status: accepted)
**Context:** The maintainer felt the player should win sometimes. A simulation of the Brackwater Barbs duel found Bosun Pike unbeatable and Old Gannet beaten only by repeating one barb he could not answer. D-035's round rule moved a point of advantage: the round's winner gained one and the loser lost one. A defender who parried then had to attack, and against an opponent who knew every barb she had, the next parried barb took the point back, so she could never reach three.
**Decision:** (maintainer's choice, 2026-11-13)
1. `Duel.resolve_round` adds a point for the round's winner and takes nothing from the loser. The first fighter to `win_at` points wins; both reset, as before.
2. The duel proof's `Bout` lets the player throw each barb once per duel (`ThrownThisDuel` facts, cleared when a duel starts or ends). A player who wins a round with no barb left to throw defends instead.
3. The opponents' knowledge from D-078 is unchanged. Simulated over 40 players who try barbs an opponent failed to answer before, Tamsin beats Gannet from their second duel and Pike from about their sixth; a player who always picks the first barb never wins.
**Alternatives:**
- Keep the tug of war: rejected by the maintainer; parries would not count.
- Allow repeats: rejected by the maintainer; one unanswerable barb would win three rounds.
- Thin the opponents' knowledge (Pike odd comebacks, Gannet even): simulated and not taken; it made both opponents slower to beat, and the split is approved game content.
**Consequences:** Every duel built on `src/duel.zig` scores this way. No golden changed. Vell, a master, still always attacks (D-078), so beating her means parrying three of her barbs before she lands three.

## D-080 Click-Through Messages Show One Piece at a Time (2026-11-13, status: accepted)
**Context:** After a duel round the desktop showed one banner: the opponent's line, who took the round, and the points. It was too long for the banner's scale-2 font, so the banner fell back to scale 1, which was hard to read, and it disappeared on a timer whether or not the player had read it. The maintainer asked that each piece be its own window, in succession, clicked through before play continues.
**Decision:**
1. `src/display/beats.zig` holds a queue of up to eight messages, each a speaker (stored as a display name, D-077) and a line, copied in. It is pure data, shared by the window and the browser.
2. `dialogue_panel.layout_message` lays out a message in the dialogue panel's place and width: the speaker, the wrapped line, and a continue hint on the last row.
3. While a message waits, it covers the dialogue panel. A left click anywhere, Enter, or Space dismisses it (in the browser, also the solve key). The number keys cannot answer the choices it hides, and the hint and choices stay hidden until the queue is empty. Hosts queue with `DisplayWindow.queue_message` or `WasmRuntime.queue_message`.
4. `host.speech_lines` gives each `say` line of the most recent tick on its own, so a host can queue them one by one instead of joining them as `SpeechLog` does.
5. Brackwater Barbs queues each round as up to four messages, in the order an adventure game shows an exchange (maintainer, 2026-11-13): the line the player chose, echoed in Tamsin's voice; the opponent's reply, when she attacked; "Your point." or "Their point."; and the points; a duel's end queues the opponent's line and the script's victory line. Points are worded "Points", since "score" is the glossary's word for music.
**Alternatives:**
- A larger banner that waits for a click: rejected; one box still holds every piece at once.
- Messages that time out: rejected; the maintainer wants the player to have time to read.
- Script-level syntax for pauses: not needed yet; hosts queue messages, and other proofs keep their banners.
**Consequences:** The clock keeps running while a message waits. Timed banners remain for short notices. No golden changed.

## D-081 Tamsin Can Answer with a Joke in Every Defence (2026-11-13, status: accepted)
**Context:** A defending player saw only her known comebacks, or one stammered fallback line when she knew none. The maintainer asked for joke answers she can pick when she lacks the real one, and wrote five (2026-11-13).
**Decision:**
1. The script's duel declares eight `fallback` lines: the three stammers from P35-02 and the maintainer's five jokes, as written. Eight is the declaration's limit (`DUEL_MAX_FALLBACKS`).
2. In every defence the proof's `Bout` offers two of them after the player's known comebacks (maintainer's choice), so their presence never shows whether she knows the answer. The player's fumble count picks the pair, so each defence offers new ones and the rotation rewinds with the world (D-076). A joke always loses the round and is echoed in Tamsin's voice (D-080).
3. A joke's action id is `Bout.JOKE_ACTION` plus its line index, far above any entity id. The engine is unchanged: `Duel.replies` still offers its single fallback, which the proof replaces with the pair.
**Alternatives:**
- Jokes only when no known comeback counters the barb: rejected by the maintainer; seeing jokes would tell the player she lacks the answer.
- An engine option for how many fallbacks to offer: not needed yet; it would touch the grammar and the package format for one proof.
**Consequences:** Opponents fumble with the same eight lines. With nine choices at most, a player who knows more than seven comebacks sees the first seven in table order. The browser golden's two deck 7 frames changed (the panel shows two choices; three more text entities).

## D-082 Three Tidewalk Fencers with Dealt Knowledge, and the Player Can Flub an Attack (2026-11-13, status: accepted; attack order superseded by D-083)
**Context:** The maintainer's hand test found the duel loop stale with two fencers whose knowledge was fixed in the script (D-078: Pike 1 to 8, Gannet 1 and 9 to 15), and an attacking player had no way to hand the turn back to hear a new barb. They asked for at least three fencers, random knowledge with some barbs exclusive to one fencer, and a way to flub. They chose (2026-11-13): a third fencer, Dory Quill, with drafted victory lines; a new deal each launch; and a joke from the existing pool as the flub.
**Decision:**
1. Dory Quill joins the Tidewalk cast (key H), with a patrol and two `WinsDuel` lines in the script.
2. `deal_knowledge(duel, fencers, seed)` deals each barb to one fencer, shares it with each other fencer at 35 percent, and gives each fencer each comeback at 45 percent; a comeback nobody drew goes to a random fencer. Every barb is thrown and every comeback known by someone. Knowledge is the duel's `HeardBarb` and `MasteredComeback` facts, dealt before the first snapshot. The window seeds it from the clock; the browser deck uses a fixed seed; the console run and older tests use `fixed_knowledge`, D-078's split, so the transcript is unchanged. Mistress Vell still knows every comeback from the script.
3. A Tidewalk fencer throws only barbs it has heard, in table order after the last one it threw (`Bout.next_barb`, `LastBarbThrown` facts), so each fencer has its own repertoire, continues it across duels, and adds Tamsin's barbs by hearing them. A master still throws every barb at its tier.
4. While Tamsin attacks, one joke follows her barbs. Picking it calls `Duel.concede`, a new engine call: the fencer scores, the joke advances her fallback rotation, nobody learns anything, and the fencer attacks next.
**Alternatives:**
- The same deal every launch: rejected by the maintainer; repeated play would learn one answer key.
- Separate flub lines: rejected; the joke pool serves, and the pool is at its limit of eight.
- Fencers who throw every barb (D-078): replaced; a fencer with its own repertoire makes some barbs exclusive and worth hunting.
**Consequences:** Simulated over 40 deals with a player who tries untested barbs and flubs when nothing new is left, every player won a duel by the twelfth, and from the fourth duel on Tamsin won roughly 40 to 80 percent of them; no duel stalled. The render golden's four Tidewalk lines and the browser golden's deck 7 lines changed (Dory on the Tidewalk; the dealt facts raise deck 7 from 62 to 101 facts).

## D-083 Duel Offers and Attacks Are Drawn at Random Each Turn (2026-11-13, status: accepted)
**Context:** The maintainer found two dead ends in the duel. The panel holds nine choices, and offers came in table order, so a player who knew more than eight barbs never saw the later ones and could not learn their comebacks. Every fencer, Mistress Vell above all, attacked in the same order every time. They asked that each encounter be randomized, so nobody stays stuck without a barb and comeback pair.
**Decision:**
1. `Bout` draws every random pick from a seed and a draw count, both facts on the player (`DuelSeed`, `DuelDraws`), so a rewind replays the same picks. The window seeds it from the launch clock with the knowledge deal (D-082); the browser deck uses its fixed seed; an unseeded `Bout` uses 0.
2. Each attacking turn offers a fresh random handful of up to eight usable barbs, then the flub. Each defence offers up to seven known comebacks in random order, then two jokes, and a comeback that counters the barb is always among them, at a random place.
3. An opponent's next barb is a random draw from the barbs it may throw that it has not thrown this duel (`OpponentThrewThisDuel`), or from all of them once it has thrown each. This replaces D-082's table order and covers Vell, whose opening is drawn too.
**Alternatives:**
- Raise the engine's nine-choice limit: rejected for now; the number keys stop at nine, and the limit runs through the dialogue facts, the render frame, and the browser.
- Scroll through every barb: the window scrolls past six, but the dialogue still holds nine.
**Consequences:** Simulated over 40 deals and seeds with a player who tries untested barbs and flubs when nothing new is left, every player won a duel and none stalled; from the seventh duel on Tamsin won roughly 65 to 90 percent. The console run calls the duel directly and is unchanged. The browser golden's deck 7 lines changed.

## D-084 The Dialogue Panel Fits Its Text, Centred, with a 60-Character Line Limit and a Scroll Bar (2026-11-13, status: accepted)
**Context:** D-077's panel spanned the stage's whole width, so short lines sat in a wide empty box, and past six choices it printed a hint row ("Scroll: 4-9 of 9 | Wheel/Arrows") in small text. The maintainer asked for a panel centred and fitted to its text, with writers held to a line length, and a visual scroll cue in place of the hint.
**Decision:**
1. `dialogue_panel.MAX_COLUMNS` is 60: no row holds more, a choice's `[n] ` number included. Longer lines wrap. The script reference asks writers to stay within it.
2. `Layout.width` is the widest row plus padding, capped at the metrics' width. The window and the browser centre the panel on it; the window sizes it from every choice, not only the six in view, so scrolling never resizes it. Messages (D-080) fit the same way.
3. Past six choices the window draws a scroll bar along the panel's right edge: a track beside the visible choices and a thumb whose size and place show which choices are in view. The hint row is gone; the wheel and arrow keys still scroll.
**Alternatives:**
- A fixed narrower panel: rejected; one-word choices would still sit in a wide box.
- A lint that fails scripts with long lines: not done; wrapping keeps long lines readable, and the limit is in the reference. A lint can follow if lines creep past it.
**Consequences:** Lines over 60 characters (one Brackwater comeback is 73) wrap to two rows. The render golden's two inspector lines and the browser golden's deck 7 and deck 8 lines changed.

## D-085 Each Tidewalk Fencer Has Its Own Stumped Lines (2026-11-13, status: accepted)
**Context:** A fencer with no comeback for Tamsin's barb spoke a line from the duel's shared fallback pool, the same jokes Tamsin uses. The maintainer asked for three lines of each fencer's own, and approved drafted lines (2026-11-13).
**Decision:**
1. `STUMPED_LINES` in the proof holds three lines per Tidewalk fencer, in `FENCERS` order. `Bout.stumped_line` picks one by the fencer's fumble count, so each fencer rotates through its own three and the rotation rewinds with the world. Anyone without lines falls back to the shared pool; Mistress Vell knows every comeback and never needs one.
2. The lines live in the proof, not the script: the duel declaration holds one shared fallback pool, already at its limit of eight, and per-fighter lines would need new syntax and a package change.
**Alternatives:**
- Script cue handlers that speak the lines: rejected for now; the host would have to fire a cue and tick inside a round to read one line.
- Per-fighter `fallback` lines in the duel declaration: deferred; a language and `.bspk` change for one proof.
**Consequences:** Moving the lines into the script later means a grammar change. No golden changed; the console run calls the duel directly.

## D-086 A Standalone Brackwater Barbs Page, and Decks Can Answer a Verb on a Person (2026-11-13, status: accepted)
**Context:** The maintainer asked for a static page of the duel proof alone, to share on the project's Discord. The browser deck could only duel Bosun Pike and then Mistress Vell through `[S]`; the three Tidewalk fencers of D-082 were out of reach, and a deck had no way to run host code when a person was clicked.
**Decision:**
1. `site/barbs.html` is a checked-in page with the showcase's generated-region markers. `tools/build_site.py` fills it from `tools/barbs_page.js` and the same `bespoke-proofs.wasm`, and `--check` covers both pages. The page plays deck 7 only: no deck switching, Talk selected at start, a Next duel button, Sound, and Restart. `tools/deploy_site.py export` copies it beside `index.html`; the page carries its own sharing tags.
2. A deck's `on_act(rt, verb, target)` hook runs before a verb's cue and may take it over. The duel deck uses it: TALK on any fencer starts a duel with it, walking Tamsin into Vell's yard when needed. `[S]` with no duel open duels the next fencer in turn (Pike, Gannet, Dory, Vell), counted by duels decided.
3. The page's wrapper never sends `[S]` while a duel is open, since in the deck `[S]` answers with the first line.
**Alternatives:**
- A link into the full showcase: rejected; the maintainer wanted the duel alone.
- The desktop's D, G, H, and C keys in the browser: rejected; the browser already binds C, D, G, and the other note names to the distaff.
- Publishing as a claude.ai artifact: not done; the page belongs with the release export.
**Consequences:** Discord does not run an attached HTML file; the page works when hosted (the export) or opened locally after download. The deck's opening banner changed, so one browser golden line changed.

## D-087 The Third-Party Lint Strips Tags Only from Markup, and Its Baseline Is Corrected (2026-11-13, status: accepted)
**Context:** D-075's lint removed anything matching `<[^>]+>` from every scanned file, so in Zig code a comparison such as `wins(tamsin) < 2` and a later `>` read as one tag and hid every line between them. Rewriting the duel deck removed one such `<`, and seven Atlantis names that had always been there became visible, which the shrink-only baseline reported as an increase. Measured across the repository the lint had missed about 250 names (2,365 counted, 2,612 present), two of them in `src/display/renderer.zig`.
**Decision:** (maintainer's choice, 2026-11-13) Tags and entities are removed only from `.html` and `.json` files, and a tag must close on its own line. The baseline was raised once, with `--accept-increase`, to the true count of 2,612, so the shrink-only rule starts from honest numbers. `site/barbs.html` is scanned too. A test puts a name between a code `<` and `>` and expects it counted.
**Alternatives:**
- Accept only the duel deck's count and fix the lint later: rejected by the maintainer; every other file's count would stay low.
**Consequences:** Phase 35 items now see their real counts. The renderer's P13-03 test names Madame Buthane, a Gabriel Knight 3 name inside the engine; P35-04 should replace it.

## D-088 The Browser Draws, Clicks, and Highlights People in One Place (2026-11-13, status: accepted)
**Context:** On the Brackwater Barbs page the maintainer could not tell where to click to talk to someone. The browser drew people who shared a spot fanned out by a running count across the whole stage, but the click test used each person's unshifted spot, so clicking the circle you saw often missed or hit someone else. Names drew on top of one another, and neither page sent pointer movement, so nothing showed what a click would do.
**Decision:**
1. `WasmRuntime.actor_slots` computes where each person in the shown room is drawn: people within a few pixels of each other fan out 24 pixels apart, ordered by entity id, and their names stack on separate rows. Drawing, clicks (`actor_at`), and hover all use it.
2. The person under the pointer gets a gold ring, and its name reads as the action a click would take, such as "TALK Old Gannet". Names show as display names (D-077).
3. The showcase and the Barbs page forward `pointermove` to `wasm_on_pointer_move`.
**Alternatives:**
- A larger click radius around the unshifted spot: rejected; the circle you see would still not be what you click.
**Consequences:** Every browser golden frame hash changed; fact counts, ticks, and banners did not.

## D-089 Longer Music: Grid Tracks Play Arranged Sections (2026-11-14, status: accepted)
**Context:** P34-08. Each proof track was one two-bar, 32-step grid pattern (3 to 5 seconds) that repeated for as long as a scene lasted; the maintainer found the loops catchy but wearing. The maintainer chose the form (2026-11-14): written sections and an arrangement, piloted on the three Brackwater Barbs tracks, then the other eight the same day.
**Decision:**
1. **Sections and an order.** `audio.Music` gains `sections` (grid patterns) and `arrangement` (`SectionPlay` entries). A non-empty arrangement plays one section per entry, in order, and starts over after the last; `pattern` is then unused. A track without one plays its pattern as before, so no other track changes.
2. **Passes vary their section.** A `SectionPlay` may transpose the pitched parts by semitones and mute any of bass, lead, chords, and drums (`PartMask`). A few written sections then give minutes of material: a theme with its lead dropped is an intro, a bridge without drums is a breakdown, and a chorus up a fourth is a key change. `audio.arranged_pattern` builds the pass; a section index past the list plays silence and a note shifted outside MIDI 1 to 127 rests.
3. **The synth swaps at the section boundary.** When the step counter wraps, `ChiptuneSynth` loads the next entry before triggering its first step, so sections join without a gap, and a section's own `bpm` and `step_count` apply (the Drowned Lantern's waltz sections are 24 steps). A new track or a crossfade starts at the first entry.
4. **Proof music lives in `proofs/music.zig`,** written as note names, drums, and rests per step, and arrangements as a line of passes (`a/ld` mutes lead and drums, `b+5` is up a fourth); both are checked at compile time. Every proof track has eight sections named `a`, `a2`, `b`, `b2`, `c`, `c2`, `d`, `d2`, the original pattern kept as `a`, and runs 125 s to 147 s before its first exact repeat. A test computes the shortest period of each track's full step stream and requires two minutes. `art.zig` no longer holds single-pattern tracks.
**Alternatives:**
- MML scores with parts looping on independent lengths: rejected for now; it would change the tracks' sound and D-061's whole-score loop.
- Seeded variation of one pattern each pass: rejected; it adds no verses or bridges and can sound aimless.
**Consequences:** In `proofs/golden/audio.txt` every `track/` line and the tavern-to-cellar fade changed, and eleven `arrangement/` lines were added; no effect, note, scene, or MML line changed. The module grew by about 10 KB. Removing the old pattern comments lowered the third-party lint baseline from 2,612 to 2,604. The maintainer has not yet given the listening pass on speakers.
**Provenance:** The maintainer orchestrated the design: the form, the pilot-then-rest scope, and the alternatives rejected, with approval by listening. An LLM (Claude, an Anthropic model) wrote the code (`audio.Music` sections and arrangements, `proofs/music.zig`, its notation and checks) and the music: every section's chord progression, melody, bass line, and drum part, and every arrangement. Each track's section A keeps its earlier two-bar loop from `6bfe0ce`, which Claude also wrote in an earlier session (per the maintainer, 2026-11-14; the commit carries no trailer saying so). No generative audio model, recording, or sample is used; `src/audio.zig` synthesizes the notes deterministically. Recorded at the maintainer's request (2026-11-14) so the split stays visible outside commit trailers.

## D-090 Banners Last Their Reading Time on the Wall Clock; the Pip-Spitting Green Slows Down (2026-11-14, status: accepted)
**Context:** Hand-testing The Pip-Spitting Green (P35-03), the maintainer found the tailwind never came, messages vanished before they could be read, and the distraction barely lasted. Three causes: the wind was calm for 150 ticks before its first 50-tick gust, with no notice; the judge's crowd routine resumed after the conch's interrupt and walked him back from the Harbour Wall about 8 ticks into a 100-tick distraction; and `DisplayWindow.set_cue_banner` counted its duration in redrawn frames, which follow vsync, so a "two-second" banner lasted 0.8 s on a 144 Hz display, whatever its length. The maintainer chose the fixes below (2026-11-14).
**Decision:**
1. **Banners keep wall-clock time.** `set_cue_banner` sets a deadline in milliseconds. Its duration argument still means sixtieths of a second, and the banner stays at least its reading time, `banner_reading_ms`: 2 s plus 80 ms a character, capped at 15 s. This applies to every proof's window. The browser's banner already stays until it is replaced.
2. **The contest's spoken lines are click-through messages.** The proof queues every `say` line of each tick it advances as a D-080 message, so the judge's, narrator's, and Tamsin's lines wait to be read. Its clock holds while a message is open, so reading never costs contest time. Banners keep only the outcome and hints, not copies of speech.
3. **The distraction holds the judge.** The conch lasts 45 ticks, and its interrupt ends with `wait 45 ticks`, so the judge watches the harbour until the expiry rule walks him back. The expiry and falling-edge rules are unchanged.
4. **The breeze is announced.** It is calm for 45 ticks and blows for 20, and the rising and falling edge rules have the narrator say "A sea breeze picks up off the harbour." and "The breeze dies down."
5. **The judge's chatter is real, and it passes.** Surfacing script speech exposed two stage notes the judge's routine had always said literally ("(something at random from list of ... Quips)"); the language has no random-line form. The maintainer chose fixed lines in turn: the routine cycles three quips and three encouragements (`QUIPS`, `ENCOURAGEMENTS`, which a compile-time check keeps identical to the script's `say` lines). The window shows those lines as passing banners that never hold the clock; every other line waits for a click.
**Alternatives:**
- Click-through messages only, or longer fixed banner durations in this proof: rejected; every proof's window had the same refresh-rate bug.
- Keeping the 100-tick distraction or a 30-tick one: rejected for 45, long enough to move the pegs and wait a little for the breeze.
- A seeded random-line form (`say X: one of ...`) for the chatter, or dropping it: not chosen; fixed lines needed no engine change. A random-line form remains possible later.
**Consequences:** In `proofs/golden/spitting_contest.txt`, two lines changed: the distraction is 45 ticks and expires at tick 54. No render or wasm line changed. A new test holds the judge at the wall for the whole distraction and the breeze to its schedule; restoring the old interrupt body fails it. Using the treacle cider from the inventory now works; the window looked for "Drink" in its name. Later: the distraction and breeze timings chosen here are superseded by D-130, which shortens both.

## D-091 Bar Text Fits Its Bar; the Third-Party Lint Counts Names Written in Capitals (2026-11-14, status: accepted)
**Context:** Hand-testing The Pip-Spitting Green, the maintainer found the footer hint cut off at the right edge, the timeline text hidden, and the stage still titled "BOOTY ISLAND - SPITTING COMPETITION" after P35-03. The footer drew one line at scale 2 whatever its length, and the contest's 106-character hint needs 1,284 pixels. Banners were drawn at y=60, on top of the timeline bar (y=50 to 72), so the judge's chatter banners (D-090) hid it. The title survived because the third-party lint matches names case-sensitively (D-075), so all-caps copies passed both the lint and the rename's search. The maintainer asked for both fixes (2026-11-14).
**Decision:**
1. **Bar text fits.** `DisplayWindow.draw_text_fit` draws text at its scale if it fits, else one size smaller, else cut with "...". `draw_footer_text` draws a footer hint on one line at scale 2 when it fits, else on two lines split at the " | " nearest the middle. The timeline label is centred in its bar at scale 2 (it sat 1 px under the fill's top edge at scale 1 and read as cut off), fitted with `draw_text_fit`, and its last tick is never below the current one (it showed "29/28"). Banners start at y=80, below the timeline bar.
2. **Names in capitals count.** Each listed name also matches written in capitals (`BOOTY ISLAND`), with any letter or digit after it continuing the word. Other case changes still do not count, so ordinary words such as "melee" and "frank" stay out. A name whose capitals are listed on their own (`dott` and `DOTT`) is counted once.
3. **The baseline records the true count.** The capitals rule found 73 more terms, all genuine leftovers such as "DONNIE * FRANK THE DEMONIC RABBIT" on a stage label. At the maintainer's request the baseline rose from 2,444 to 2,517 with `--accept-increase`, as D-087 did.
**Alternatives:**
- Fully case-insensitive matching: rejected; listed names that are ordinary words in lower case would count.
- A smaller footer font: rejected for two lines at the readable size.
**Consequences:** Every window render line in `proofs/golden/render.txt` changed (120 of 143), because every frame draws the timeline; the 23 save thumbnails did not. No other footer was too wide. The contest's harbour label became "HARBOUR"; "BRACKWATER HARBOUR" overflowed its box. Later P35 items lower the larger baseline as before.

## D-092 The Player Walks to What It Acts On Before Acting (2026-11-14, status: accepted)
**Context:** Playing The Borrowed Beard, the maintainer noticed that in every proof the player acts on a person or prop from anywhere on stage: Tamsin borrows papers across the landing and talks to the purser from the doorway. The maintainer chose to fix this in the engine, for the desktop window and the browser decks, with LOOK still acting from where the player stands (2026-11-14).
**Decision:**
1. **The frame names the player.** `RenderFrame.player` is the host's active character (`set_active_character` or the party's active member).
2. **The window holds the action.** TALK, TAKE, USE, and an item used on a person or prop go through `DisplayWindow.approach_then`: if the player is on stage and not already standing still at the target's mark (a person's current mark, else the mark nearest the prop), the window returns `walk_player` to that mark and keeps the action as `approach`. `poll_events` hands it to the host once the player has stopped there. The host code is unchanged; every proof window already walks the player on `walk_player`.
3. **Nothing is lost or acted in the wrong place.** A walk that stops at another mark drops the action with "You can't get there from here."; a host that never starts the walk gets the action after `APPROACH_GRACE_TICKS` (two ticks), acted where the player stands. Choosing another walk or action, rewinding, or scrubbing drops the held one. LOOK, acting on the player itself, and a frame with no player on stage act at once.
4. **The browser does the same.** `WasmRuntime.act_on` walks the player to the target's mark and holds the verb in `approach`; `step_tick` releases it at the start of the tick after arrival, so that tick answers the cue, with the same grace and drop rules. A deck's `on_act` hook also waits for the arrival. Loading a deck or scrubbing drops a held verb.
**Alternatives:**
- Each proof walking its player in its own handlers: rejected; the same code in fourteen loops (D-033).
- LOOK walking over too: rejected by the maintainer; looking works from across the room.
**Consequences:** A step key or solve key still acts at once, since it fires cues itself. No golden changed: the scripted browser clicks use LOOK or targets the player already stands by. New tests in `src/display/renderer.zig` and `src/wasm.zig`; disabling the browser approach fails its test.

## D-093 Names Read as Words, and a Mark Says "Walk to" Only When a Click Walks (2026-11-14, status: accepted)
**Context:** In The Borrowed Beard the maintainer could not tell what a click on Bramble would do: with Tamsin and the dog sharing the dog bed's mark, the window drew "[Walk to DogBed]" under the mark whatever verb was selected, and the label stayed after every walk, because the walk target was never cleared. The maintainer also asked why names had no spaces ("DogBed", not "Dog Bed"): script names inside cues such as `Uses(Tamsin, RainBarrel)` are single words, and the window showed them as written; only people's names were spaced (D-077).
**Decision:**
1. **"Walk to" means a click walks.** A hovered mark is highlighted and labelled "[Walk to ...]" only with WALK, or when no person or prop is under the pointer (`DisplayWindow.mark_hover_walks`), since a click with another verb goes to people and props first. The walk target clears once the player stands on it.
2. **Displayed names are words.** The window shows marks, props, items, party members, and action sentences through `renderer.words`, and the browser its mark and prop labels, unnamed props' LOOK banners, and "Walking to" banners through `dialogue_panel.display_name`: `CargoHold` reads "Cargo Hold". A number after a word starts a word (`Berth12` reads "Berth 12"). Names in the World, cues, and host code are unchanged.
3. **The highlight follows the click.** `DisplayWindow.hover_target` picks the one thing a click would act on, in the click handler's order (with WALK and nothing in hand: marks, props, people; otherwise people, props, marks), and only that is highlighted. A person under the pointer gets a ring and a label such as "[Take Bramble]" or "[Use Watering Can on Bramble]"; before, people had no hover feedback on the desktop at all (the browser has had one since D-088), so only marks and props appeared to respond.
4. **Bramble no longer looks like a mark.** His token is dark with a pale muzzle and no white ring, where marks are grey circles with a white ring.
**Consequences:** Every render line with a multi-word mark label changed, and every browser frame whose labels or banners carry such a name; no tick or fact count changed. Tests cover the label rule, the target clearing, and the spaced names.

## D-094 Standalone Pages for the Pip-Spitting Green and the Borrowed Beard, and the Browser Plays Items and Exits (2026-11-14, status: accepted)
**Context:** The maintainer asked for working standalone pages for the Pip-Spitting Green and the Borrowed Beard, like `site/barbs.html` (D-086). The browser runtime had no item tray: USE fired only `Uses(player, target)`, and the Beard needs item cues such as `Uses(Tamsin, SailTape, GateGap)` and `Uses(Tamsin, DogFur, HoneyPot)`, so both decks could be finished only with `[S]`. The Beard's rooms were reached by keys on desktop, and the browser had none free. Spitting itself was a desktop dialogue. A routine on `Scene` (the Green's weather) was drawn as a person on the first mark.
**Decision:**
1. **An item tray in the browser.** The runtime draws what the player carries (`Carries` or `InInventory`, as the desktop frame reads them) right of the verb bar, in the order the items were first named, on one row or two, with the full name over the item under the pointer. A click with LOOK fires the look cue on the item or reads its name. Any other verb uses it: an item the script answers alone (`Uses(player, item)`) is used at once, and any other goes in hand (the verb becomes USE). With an item in hand, a click on a person or prop fires `Uses(player, item, target)` after the walk (D-092), a click on the player fires `Uses(player, item, player)`, and a click on another item fires `Uses(player, held, clicked)`, then the reverse order, since a script names a pair one way round. A right-click or a verb button puts the item away. The item in hand is peripheral input, never saved or rewound.
2. **Exits.** A deck may list `Exit`s: when a plain walk ends on an exit mark, the stage changes scene and the player stands on the exit's arrival mark. A walk to act on something never exits, and a WALK click on the exit mark underfoot leaves at once. The Beard deck adds a "To Harbour Office" mark to the yard and lists the stairs, the yard path, that mark, and the office door.
3. **Narration.** When a verb or item fires a cue, the banner first says what the player did ("Tamsin uses Treacle Cider."); a line the script speaks that tick replaces it.
4. **The Scene has no body.** `host.start_script` does not place a routine's actor named `Scene` (`host.STAGE_ACTOR`) on a mark.
5. **Pages.** `site/pips.html` (deck 1) and `site/beard.html` (deck 2) join `site/barbs.html`; all three use one wrapper, `tools/proof_page.js` (formerly `barbs_page.js`), which reads the deck and starting verb from the canvas and follows the runtime's verb through a new `wasm_active_verb` export. `build_site.py`, `deploy_site.py export`, and the third-party lint cover all three. On the Green, TALK on Judge Marrow offers the spit, the rules, or leaving, as on desktop. The Beard's `[S]` beat for the papers counts only once Tamsin carries them, so a press before Rook first reaches his door is retried.
**Alternatives:**
- Pages driven by `[S]` alone: rejected; the maintainer asked for working pages, and a puzzle played only by a key is not one.
- Scene changes on page buttons: rejected; walking onto a door is how the desktop window already moves between the Beard's rooms.
- Adding the office mark to the script: not done; it would move the desktop window's yard layout and goldens for a browser-only need.
**Consequences:** Every browser deck whose player carries something shows the tray instead of the key hints. Browser golden: frame hashes for decks 1, 2, 5, and 6, and deck 2's walk lines, since the golden's walk across every mark now passes through the Stairs and Yard Path exits; no fact count changed. Tests in `proofs/wasm_deck.zig` play both puzzles to their endings with clicks alone.

## D-095 A Page Button for a Deck's One-Off Action: Spit (2026-11-14, status: accepted)
**Context:** The maintainer asked for a spit button on `site/pips.html`. Spitting was reachable only by walking to Judge Marrow and choosing a line (D-094), which uses up most of the 20-second breeze; the desktop window spits with a key.
**Decision:** A deck may define `on_action(rt, id)`, run by a new `wasm_deck_action(id)` export. `tools/proof_page.js` sends it from any page button with `data-action`, and from that button's `data-key`. The Green's action 1 spits from where Tamsin stands, closing the judge's offer if it is open; the page has a Spit button on `P`. The judge's dialogue still offers the spit.
**Alternatives:** Binding a runtime key: rejected; the runtime's letter keys play distaff notes (D-071) and the showcase shares them.
**Consequences:** No golden changed. A test opens the judge's offer, spits through the action, and expects the offer closed and a placement.

## D-096 A Deck Draws Its Own Art in the Browser: the Green's Wind Sign (2026-11-14, status: accepted)
**Context:** The maintainer asked for a wind indicator on `site/pips.html` like the desktop window's. The desktop sign is proof art in `proofs/art.zig`, drawn through the window's `Theme` hooks with SDL; the browser runtime draws into its own 640x360 framebuffer (`WasmCanvas`, D-022) and never runs that art, so the browser stage shows only marks, props, and people.
**Decision:** A deck may define `draw(rt)`, called by `render_frame` after the people and before the inspector and HUD. It reads state and draws on `rt.canvas` only. The Green's hook draws "WIND: CALM (wait for the sea breeze)" under the title, and while `Wind` is blowing, the desktop's tailwind line and three arrows across the field, placed clear of the marks and labels.
**Alternatives:** Drawing the desktop `Theme` art in the browser: not possible today, since the art is written against `DisplayWindow`'s SDL calls and 1280x720 coordinates. Q-008 asks whether the two should share one renderer.
**Consequences:** Deck 1's browser frame hashes changed (11 lines); no tick or fact changed. A test renders the Green calm and blowing and checks a streak pixel.

## D-097 One Frame for Desktop and Browser: a Shared 1280x720 Canvas (2026-11-14, status: accepted)
**Context:** Q-008: the desktop draws with SDL at 1280x720 and the browser draws its own simpler stage at 640x360, so proof art, layout, and interface exist twice or only on desktop. The maintainer chose (2026-11-14) to run Phase 36 before P35-05, to accept a wasm module over 1 MiB if that is the price, and to be conservative without removing much.
**Decision:**
1. **One canvas, at 1280x720.** `src/display/canvas.zig` holds an RGBA8888 buffer and the drawing calls proof art uses, blending translucent colours as SDL's blend mode does. The desktop's art and layout are already written for 1280x720, so the browser moves to that size and the page scales the canvas element.
2. **SDL presents; it does not draw.** `DisplayWindow` draws every frame into its canvas and SDL uploads it to a streaming texture. SDL keeps the window, input events, the audio device, and BMP export. The offscreen window used by render goldens is a canvas with no SDL at all.
3. **One window struct, compiled for both.** `DisplayWindow` keeps its fields and methods (proofs read about twenty of them). Its SDL handles become opaque pointers, and its drawing path uses no SDL, file, or wall-clock call, so the browser build compiles it; Zig compiles only the functions a build reaches, and the browser never reaches `init`, `poll_events`, or the save calls. The browser runtime owns a window made by `init_canvas`, sets its view state (verb, hover, banner, dialogue, item in hand) from its own input, and calls the same `render_frame`.
4. **Theme hooks draw on the canvas.** Hooks take the canvas, which has the window's width, height, and six drawing calls, so `proofs/art.zig` changes only in its parameter types, and each browser deck uses its proof's theme.
5. **Nothing is removed.** Desktop-only features (typed command bar, REPL, debug overlay, save drawer and State tab) stay desktop-only; the browser never opens them. The browser's top bar, scrubber, verb bar, and item tray give way to the desktop's equivalents, which already exist; its page buttons, item-in-hand rules (D-094), exits, and state inspector overlay (D-070) stay. Each surface keeps its own keys (the browser binds note letters, D-071), and the browser's footer names the browser's keys.
**Alternatives:**
- 640x360 for both, drawn at 2x on desktop: rejected; every art coordinate and layout constant would halve, and text at scale 1 would become unreadable.
- Moving the window's view state into a new SDL-free struct: rejected for now; it touches every proof loop for no gain in the browser.
- Porting SDL2 to the browser with Emscripten: rejected in D-022 and still rejected (an external toolchain).
**Consequences:** Every render golden and every browser golden changes once. The browser framebuffer grows from 0.9 MB to 3.7 MB of wasm memory, and the module grows by the renderer and the proof art. Browser click coordinates change with the canvas size.

## D-098 One Inspector, One Hover, One Timeline; Browser-Only Paths That Stay (2026-11-14, status: accepted)
**Context:** P36-06 asks that where the browser and the desktop did the same thing, one implementation remain. After D-097 the browser drew the desktop frame but kept its own state inspector (`src/wasm_inspector.zig`: focus, selection, history, filter, keys, clicks, and drawing at 640x360, doubled onto the frame), its own timeline hit test, and its own hover update.
**Decision:**
1. **The browser's inspector is the desktop State tab.** Its navigation state lives on the window (D-059); the page's key codes map to the window's keys (`InspectorKey.desktop`, `renderer.Keys`); clicks go to `inspector_click`; `render_state_overlay` draws it in the save drawer's place without the save tabs. `I` still pauses and restores the clock. `src/wasm_inspector.zig` and the 640x360 scratch canvas are gone. The standalone pages now forward `I` and the inspector keys, which the shared footer names.
2. **Shared hit tests.** `renderer.hit_test_timeline` (integer arithmetic), `update_hover`, and the verb bar's click band (`bar_band_top`, `BAR_BAND_H`) serve both surfaces.
3. **What stays apart, and why.** The approach walk (D-092): the desktop hands a held `UserAction` to each proof's host loop, while the browser fires cues itself, so each keeps its own holder. Item use (D-094): the browser uses an item alone when the script answers that, a rule the desktop proofs do not have. Exits (D-094) and page actions (D-095) exist only in the browser, where room keys and proof keys are not bound. `Deck.background` is the neutral stage's colour for decks without a theme.
**Consequences:** The browser golden changed only its 22 inspector frames. The browser inspector test now checks that page keys and clicks reach the desktop navigation and that the overlay draws in the drawer's place; the navigation itself is tested once, by the desktop's P27-03 test. The old canvas primitive test is covered by `canvas.zig`.

## D-099 A Three-Line Message Log Under the Stage, in Place of the Timed Banner (2026-11-15, status: accepted)
**Context:** Hand-testing Phase 36, the maintainer found that browser lines such as "Mind your shoes, front row." never went away (the browser had no wall clock, so its banner stayed until replaced), that the opening lines of the Pips and Barbs pages stayed until something else happened, and that messages felt lost in their place under the timeline. The maintainer chose (2026-11-15) a three-line log in the empty band under the playfield, for the desktop and the browser alike.
**Decision:** `set_cue_banner` adds a line to a log of the last three lines, drawn above the action sentence on a dark band: the newest bright, older ones dimmer. Lines do not time out; a newer line pushes the oldest off, and a line equal to the newest is not repeated. The dialogue and message panels sit above the log. The browser's `set_banner` feeds the same log. Speech lines name their speaker as words (`Judge Marrow:`).
**Alternatives:** One line in the same band, fading after its reading time: offered; the maintainer chose the log so a line is never missed.
**Consequences:** D-090's reading-time rule, `BANNER_*`, `banner_reading_ms`, `wall_ms`, and `now_ms` are gone; `duration_frames` is kept for callers and ignored. The D-090 test is replaced by a D-099 test. Two transcripts changed only in a speaker's name.
**Update, 2026-11-15 (P35-05 page):** A line longer than the band shrank to scale 1 and was cut short, so the anchor and chart lines of the Donkey of Lamp Point were hard to read; the maintainer chose wrapping. Log lines now wrap at spaces into at most four scale-2 rows (`LOG_ROWS`): the newest line always shows (cut with "..." on its last row only if it needs more than four rows, which a 512-byte line does only in a narrow window), and an older line shows only if all its rows fit, so no line shows in part. The band grows to the rows drawn, and the dialogue panel stays above it. Lines are kept up to 512 bytes (was 256) in the window and the browser. Frames changed for the Beard, Lamp Point, Tentacle Trio, and Middlesex decks where a long line now wraps; no fact or tick changed.

## D-100 Doorways on Both Surfaces, Casts Placed Alike, and Every Mark on the Stage (2026-11-15, status: accepted)
**Context:** The maintainer found the Beard's office lane off screen in the browser, the Barbs fencers bunched on Tamsin's mark (two looked frozen), no way to walk to Vell, and names printed over each other. Causes: the lane and exits were browser-only (D-094) and placed by a rule written for the old browser stage; the browser decks never placed casts or laid out marks as the desktop hosts did; script marks sit 20 units apart, so a fourth falls off the 1280x720 stage (on desktop too, in the Goat, Tentacle Trio, and Grog scenes); and the label solver let a crowded name print over another. The maintainer chose (2026-11-15) exits that work on both surfaces.
**Decision:**
1. **Shared doorways.** `host.Exit` (with an optional `add_at` for a doorway mark the script lacks), `host.add_exit_marks`, and `host.take_exit_here`. A plain walk that ends on a doorway, or a walk asked for while standing on one, changes rooms; a walk to act on something (D-092) does not. `Session` carries `exits` and `player` and offers `walk_player`; the browser runtime uses the same functions. Each proof defines its list once: the Beard's stairs, yard path, office lane, and office door; the Tidewalk's doorways to the Fencing Yard and the Drowned Lantern and their doors back. Desktop room keys stay as shortcuts; the Beard's own click-to-change-room code is gone.
2. **One staging per proof.** `borrowed_beard.stage`, `sword_fighting.place_cast`, and `village.lay_out_settlement` place marks and casts for the desktop host and the browser deck alike.
3. **Marks fit the stage.** The compiler spaces a scene's marks and props 20 units apart only up to three; more are spread over the same 40 units (`codegen.stage_x`).
4. **Names never overprint.** A person's name label tries rows upward, each in place and shifted half a label either way, before it may overlap.
**Consequences:** Render goldens changed for the Goat, Tentacle Trio, Grog, Village, and Bell Tower scenes (marks moved) and for crowded labels; the browser golden changed in frames, and in the Village, Goat, Barbs, and Algiers walk lines, since walks now reach marks that were off screen. A test checks every deck's marks are on the stage, another walks Barbs through its doorways, and an engine test covers the shared exits. Two engine tests that wrote fixed `/tmp` paths now use private directories: the library and CLI test binaries ran them at the same time, the intermittent failure noted earlier.

## Held tensions

A tension is two claims that are true and do not fit together yet. It is not an open question. An open question has
an unknown answer; a held tension has two known answers and a price. Hold it only while the price of holding is
lower than the price of choosing badly.

Each tension names an owner, a review trigger, and the cost of holding both. A tension with no owner or no trigger is
deleted at consolidation. A tension that survives review becomes a decision, with the losing claim recorded as an
alternative.

Format:

```
### T-NNN Title  (YYYY-MM-DD, status: held | resolved by D-MMM)
**Owner:** ...
**Claim A:** ...
**Claim B:** ...
**Why both hold:** ...
**Cost of holding both:** ...
**Review trigger:** ...
```

*(None held currently. When two true claims cannot yet be reconciled, record them here as `T-NNN` with owner, claims, cost, and review trigger rather than forcing a premature compromise.)*

---

## D-101 Quoted Names in Scripts (2026-11-15, status: accepted)
**Context:** The approved draft of The Well of Three Tides (P35-06) names a scene "Brine's Boarding House". The parser builds a name from identifier words, so the apostrophe ended it and the scene was never created; the proof shipped first as `Boarding House`. The maintainer chose (2026-11-15) to let a name be quoted.
**Decision:** Wherever the parser reads a name (`parse_name`: scene, cast, props, marks, `transition to scene:`, and the other places that take a name), a double-quoted string is taken whole as the name, without its quotes. Unquoted names are unchanged: words joined by single spaces.
**Alternatives:** Allowing an apostrophe between letters inside an unquoted word: lighter to write, but it changes what a word is everywhere in the language. Keeping `Boarding House`: offered; the maintainer chose quoting.
**Consequences:** Names may now hold any character but a double quote. The package format is unchanged, since names were always stored as strings. The render golden test reads scene headers from script text, so it strips the quotes, and it now fails when a declared scene was not compiled instead of skipping it, which is how the unquoted apostrophe had gone unnoticed. Enforced by: the D-101 parser test.

## D-102 The Draft, Weave, and Distaff Keywords Stay (2026-11-15, status: accepted)
**Context:** P35-08 asked whether the language's musical-draft vocabulary, which comes from the same idea as Loom's (D-029, D-030), should be renamed with the Bell Tower proof. The third-party lint counts "Loom", "loom", and "Bobbin"; none of its hits were the keywords.
**Decision:** `draft`, `reverse`, `weave`, `Weave`, and the distaff keep their names in the parser, codegen, VM, renderer, browser runtime, `src/draft.zig`, and `.bspk`. Only proof-side names change (P35-08).
**Alternatives:** Rename the keywords (for example to tune and play): rejected by the maintainer, because they are ordinary words for weaving and music, not a title, character, or place, and renaming them would change the script language and the package format, so old packages would need a version check.
**Consequences:** The script language and `.bspk` are unchanged. The lint does not list the keywords, and should not.

## D-103 A Chosen Path Is Final (2026-11-15, status: accepted)
**Context:** P34-02 asked whether `VM.select_path` should let a player switch to another path once one is chosen (D-052 refused it and deferred the question). Switching would have to unlock the old path's gates, restore its pruned dialogue, halt its routines, and record the change in `.bspk`.
**Decision:** A chosen path stays chosen. `select_path` keeps refusing a different path with `error.PathAlreadyChosen`, and choosing the same path again changes nothing; a test holds both.
**Alternatives:** Allow a switch that undoes the old path's facts and routines: rejected by the maintainer. The Saltmarket is built around a choice that sticks, and rewind already lets a player go back before the choice and take another way, with every effect undone by the snapshot rather than by new undo rules.
**Consequences:** No `.bspk` change and no undo logic in the VM. A game that wants a change of heart offers it as its own path design (for example a later choice that opens a new path's facts), not as a switch.

## D-104 The Engine Takes Its Io Explicitly (2026-11-16, status: accepted)
**Context:** Zig 0.16 moves files, directories, the clock, sleep, and randomness behind an `std.Io` handle (P37-01). The engine touched them in the save-slot manager, package files, the stock runner, scaffolding, the window's session clock, and its `main` programs.
**Decision:** Code that touches the operating system takes `io: std.Io` the way it takes an allocator. `SaveManager.init`, `save_package_file`, `load_package_file`, `runner.check_file`, `compile_file`, `run_file`, `run_bytes`, `scaffold.generate`, and `DisplayWindow.init` / `init_offscreen` take it; the window keeps it so `host.Session` reads its tick clock through the window without a new parameter. `main` gets it from `std.process.Init`, tests from `std.testing.io`, the build script from `b.graph.io`, and the browser runtime's save list holds `std.Io.failing`. The simulation itself (World, VM, ticks, serialization to `std.Io.Writer`) never sees an `Io`. In-memory checkpoints record a timestamp of 0; `SaveManager` stamps the real time when it writes a slot.
**Alternatives:** One engine-wide `Io` set by `main`: fewer signature changes, rejected by the maintainer as hidden global state every host and test would have to remember to set.
**Consequences:** Hosts pass one more argument to the functions above; P38-03 freezes the result as part of the supported API. The audio bridge guards its queue with a spin on `std.atomic.Mutex`, because SDL's audio thread has no `Io` to lock through.

## D-105 GitHub Releases Host Versioned Releases (2026-11-16, status: accepted)
**Context:** P37-03 needs a durable home for version tags and release notes, and P42-01 needs the same home for Linux binaries and the browser runtime package. The showcase is a hand-uploaded public demonstration site (D-074), not an artifact registry.
**Decision:** The existing GitHub repository hosts version tags, release notes, and downloadable artifacts through GitHub Releases. Tags point at the release commit; notes are cut from `docs/CHANGELOG.md`'s Unreleased section. The showcase remains a separate hand upload.
**Alternatives:** Put binaries on the showcase: rejected because its hand-upload workflow is for site content and provides no release record. Commit binaries to the repository: rejected because generated artifacts would enlarge history. Operate a separate package server: rejected because the project does not need the additional service or credentials.
**Consequences:** Q-010 is answered. P37-03 publishes `v0.1.0` and its notes through GitHub Releases; P42-01 attaches its static Linux binaries and browser runtime package to the corresponding release.

## D-106 Released File Formats Stay Readable Through 1.x (2026-11-17, status: accepted)
**Context:** `.bspk` packages have advanced from format 1 to 14 through additive sections and defaults. `.sav` format 2 adds the temporal envelope while the plain-world writer deliberately remains on format 1. The loaders returned typed unsupported-version errors, but only the package CLI had a place to show a message, and no released bytes pinned the compatibility claim.
**Decision:** Package and save format versions are independent of the engine's semantic version and of each other. Through the 1.x release line, readers retain every format version previously accepted: `.bspk` 1 through 14 and `.sav` 1 through 2 today. Package writers emit the latest format. Plain saves emit format 1; temporal saves emit format 2, because the version identifies the required capability rather than merely the newest writer. An additive, defaultable change increments only its affected format and defines the old-file default. Version numbers are never reused. An incompatible reinterpretation requires a new magic or format generation, an explicit migration path, and a semantic major release unless the old reader remains available beside it. A version outside the supported range is rejected before payload allocation or state mutation; its user-facing diagnostic names the found version and the supported range. Corruption within a supported version keeps its specific validation error.
**Alternatives:** Support only the latest format: rejected because released games and saves would expire inside 1.x. Tie formats to semantic versions: rejected because packages and saves evolve independently. Rewrite every plain save as version 2 with an empty temporal envelope: rejected because format 1 is still the complete current representation for a plain world and D-048 gave version 2 a capability meaning.
**Consequences:** `docs/COMPATIBILITY.md` is the policy. Release-produced fixtures under `tests/fixtures/compat/` are immutable inputs; a writer change adds a new fixture rather than replacing one still supported. Package and save loaders keep typed errors for hosts, and their diagnostic helpers expose the found and supported versions. A temporal loader's `MissingTemporalState` remains a capability mismatch, not an unsupported-format error. P38-04 defines how language and API names deprecate before a serialized meaning can disappear.

## D-107 Curated Supported Zig Host API (2026-11-17, status: accepted)
**Context:** `src/root.zig` exported every engine module plus dozens of aliases accumulated by proofs. Generated games reached into `CompiledProgram.chunk`, routine maps, `SpatialSystem.graph`, and VM fields to assemble a host. `wasm.Deck` callbacks received a `WasmRuntime` whose fields were the only way to reach the active systems. Any refactor therefore looked like an API break, while no document said which public names a game could rely on. P38-03 must define that contract before a larger reference game uses it.
**Decision:** `docs/API.md` is the exact supported-symbol list. Supported namespaces are `compiler`, `package`, `runner`, `world`, `spatial`, `vm`, `host`, `dialogue`, `command`, `display`, `audio`, `save`, `hypervisor`, and `wasm`; only declarations listed on the page are stable. The root convenience set is `World`, `EntityId`, `SpatialSystem`, `VM`, `CompiledProgram`, `DisplayBridge`, and `compile_source`. `host.Session` is the preferred orchestration tier. Direct World queries and mutations, spatial actions, selected VM actions, compilation and package loading, display integration, saves, and branch worlds are the supported lower tier. Struct storage fields are internal unless listed. `host.init_vm` and `host.start_routine` replace reads of compiled bytecode and routine maps. `wasm.Deck` keeps its callback signature; callbacks use the documented `WasmRuntime` method subset, including new accessors for the world, spatial system, VM, compiled program, and player, rather than fields. D-044's deprecated aliases are removed now, before this contract is frozen.
**Alternatives:** Treat every `pub` declaration as supported: rejected because proofs need implementation access and Zig has no per-consumer visibility. Expose only `Session`: rejected because custom interfaces, headless tests, package tools, and browser decks need lower-level building blocks. Add a second browser facade object: rejected because method accessors on the existing callback type enforce the same documented boundary without another lifetime-bearing wrapper. Keep all root aliases: rejected because duplicated spellings obscure the namespace that owns each contract.
**Consequences:** `tests/supported_host.zig` compiles outside `src/` using only the list and is part of `zig build test-engine`. Generated projects use `runner` and `compiler` namespaces and host constructors instead of internal program and spatial fields. Reachable but unlisted declarations may move without deprecation. P38-04 supplies the warning-and-removal schedule for listed names.

## D-108 Warn in a Released Version Before Removing Supported Names (2026-11-17, status: accepted)

**Context.** P38-04 defines how documented script syntax and the supported Zig host API can change once authors rely on them. D-106 independently governs packages and saves.

**Decision.** Ship a tagged warning release that preserves behavior and tells authors how to migrate. Require a later breaking release for removal. Before 1.0 this can be a minor release or 1.0. From 1.0 onward it takes a major release. Use source-located script warnings and document Zig deprecations in the API reference, source, and release notes.

**Rationale.** A release users can install gives authors a chance to migrate while their existing code still works. A fixed release boundary makes it possible to tell from a changelog whether a removal is eligible.

**Consequences.** [CONTRIBUTING.md](CONTRIBUTING.md#deprecation-policy) owns the release procedure. Retiring source names preserves the D-106 reader guarantees. The D-044 cleanup in P38-03 predates this policy.

## D-109 Limit New Fiber Spawns While Preserving Save Restore (2026-11-17, status: accepted)

**Context.** P39-02 requires resource limits with predictable failure. The VM historically retained completed fibers and stored them in saves. D-106 preserves previously readable saves.

**Decision.** Cap new fiber spawns at 4,096 slots. When a spawn reaches the cap and enough fibers have halted, reclaim the halted slots in a stable pass. Keep survivor IDs and execution order. Save restore retains the existing payload and allocator limits. A restored VM with at least 4,096 live fibers refuses new spawns until enough finish.

**Rationale.** Reclamation bounds normal VM growth without imposing a lifetime limit on routine launches. Keeping the new count limit at spawn preserves earlier save semantics and the wire format.

## D-110 Pin Generated CI to a Published Engine Release (2026-11-17, status: accepted)

**Context.** Generated CI fetched `main`, so upstream changes could affect a game's build without a game-side change. As of 2026-11-17, the published `v0.1.0` release predates D-107's `host.init_vm` and `host.start_routine`.

**Decision.** Both generated CI jobs fetch the fully qualified `refs/tags/v0.1.0` tag. Local builds still point to the engine checkout selected during generation. The generated game tests use D-107 helpers when present and retain the v0.1.0 setup path until the CI pin advances to a release that includes those helpers.

**Rationale.** A published tag gives game authors an explicit engine upgrade point. A small compatibility path lets the current template use the existing release without requiring a new release for this change.

## D-111 Keep Compiler Suggestions Advisory and Unambiguous (2026-11-17, status: accepted)

**Context.** P40-01 needs useful hints where an author mistypes a keyword or declared name. The compiler also accepts implicit entity names, so a spelling hint must preserve existing language rules.

**Decision.** Report the first failure. Suggest a keyword valid in that parser context or a name from the namespace already being checked, only when there is a unique candidate within one edit (including an adjacent swap). Do not diagnose implicitly interned names as undeclared. `check_source` owns the message and hint; the runner adds the file and renders the caret from a one-based byte column. It clips long lines and escapes non-printable and non-ASCII bytes so script text cannot control the terminal or shift the caret.

**Consequences.** No syntax, bytecode, save, or supported Zig API change. The compiler may omit a hint when spelling is ambiguous or a name is too long for the bounded comparison.

## D-112 Run the First-Game Tutorial in CI and Publish by Hand (2026-11-17, status: accepted)

**Context.** P40-02 needs a tutorial that stays in sync with the generated game. The maintainer publishes to Neocities by hand and needs only the upload artifact. The free upload list omits the `.wasm` extension.

**Decision.** CI executes the marked Bash blocks directly from the tutorial. Keep the starter's regular HTML and Wasm build unchanged. A local pack command embeds the module and engine license in one HTML file. The browser smoke test serves only that file on loopback and checks its rendered canvas. Upload and live-site verification remain manual, consistent with D-074.

**Consequences.** There is no separate example project to maintain, no duplicated CI recipe, and no publishing credential in the workflow. Changes to the starter or its browser bootstrap can fail the tutorial check.

## D-113 Generate Editor Highlighting from the Lexer (2026-11-17, status: accepted)

**Context.** P40-03 needs editor support without maintaining a second list of reserved words or adding a runtime editor integration.

**Decision.** Check in a TextMate grammar and a declarative VS Code manifest. The generator reads the lexer's keyword map, including aliases, and fails if it encounters an unrecognized row instead of omitting it. CI verifies the generated bytes and tests each spelling. The editor colors tokens; the compiler remains responsible for validation.

**Consequences.** The grammar works without running engine or extension code. A lexer keyword change requires regeneration. Installation is local; no Marketplace publication is required.

## D-114 Make Lantern Watch Text-First (2026-11-17, status: accepted)

**Context.** Lantern Watch is solvable by parser commands alone. A canvas banner is transient and can obscure where the player went or how the parser answered.

**Decision.** The page presents a transcript and text field by default, with the interactive map opt-in. The scenario host forwards lines through the supported BeSpoke command API and collects speech with `host.speech_lines`. The script owns command aliases and narrates movement on arrival. The text view does not advance movement itself or infer outcomes from input strings.

**Consequences.** The map is a second view of the same watch. Parser-only play and the arrival transcript can be tested in a browser with the map closed. The starter project and other proofs keep their existing presentation. P66-02 (2026-12-08) adds the packed parser page to the public showcase export.

## D-115 Measure Simulation Throughput and Gate Browser Artifact Size (2026-11-17, status: accepted)

**Context.** P41-01 needs a comparable native and browser baseline before the reference game revisits fact indexing. Timing on a shared CI runner varies, but the built artifact's size is a reproducible constraint.

**Decision.** Run one fixed headless workload on native Linux and in real Chrome using the same optimization mode. Vary one workload dimension at a time, then combine the heavy cases. Verify the simulated state and report median ticks per second without a throughput threshold. CI keeps D-067's 1 MiB limit for each shipped Wasm module and adds a 1.25 MiB cap for the showcase and a 1 MiB cap for each standalone proof or Lantern Watch page. The size checker counts raw bytes, including the embedded Wasm.

**Consequences.** The page limits allow modest headroom above current outputs. Growth requires a smaller build or a reviewed budget change. The measurements isolate core simulation cost; they neither imply rendered frame rates nor settle Q-002.

## D-116 Expose Script-Declared Societies Through the Host Kit (2026-11-17, status: accepted)

**Context.** P41-02 requires a society without reading compiled program storage or private engine modules. Existing proof hosts select and step a society directly. Changing the default tick would risk stepping those societies twice.

**Decision.** Add `host.ScriptSociety`. A host selects a declaration by source order, initializes it once in the world's registries, and steps it after `host.tick`. The wrapper refuses a VM bound to a different World. Restore a matching save into the same initialized game without reseeding the society. The reference game tests file saves on Linux; browser save slots remain out of scope.

**Consequences.** Existing hosts and proofs keep their tick order. The reference game uses only the supported API; the society implementation and its chronicle remain internal. The save format does not change.

## D-117 Keep Linear Fact Scans for 1.0 (2026-11-17, status: accepted)

**Context.** Q-002 asks when linear scans justify a secondary index. On Linux x86_64 with a Ryzen 9 7900X and Chrome 157.0.8103.78, P41-02 measures 1,614,373 native and 655,360 Chrome ticks/s at 33 live facts in the Harbour reference game. Adding 4,096 unrelated facts brings rates to 44,220 and 25,144. P41-01's synthetic worst case measures 967 and 523 ticks/s with 7,170 facts and 256 fibers.

**Decision.** Retain D-006 linear scans for 1.0. The measured slowdown with extra facts is real, but neither workload establishes a simulation bottleneck at the supported interactive cadence. Revisit if profiling a representative game or supported device attributes a material tick-budget problem to fact queries. Compare mixed reads, mutations, expiry, and restore on that workload before choosing an index. Preserve deterministic query order and save compatibility.

**Consequences.** No new persistent structures or write overhead. These are headless simulation measurements, not guarantees about rendering cost or low-end hardware. The benchmark stays available to quantify future changes.

## D-118 Target 0.2.0 Before 1.0 (2026-11-17, status: accepted)

**Decision.** Prepare P42-01 artifacts for 0.2.0. Keep 1.0 and its stability milestone deferred; building candidates does not authorize a version tag or publication.

**Consequences.** The build reports the candidate version. The last published release and starter CI pin stay at 0.1.0 until separately advanced. File-format versions and existing reader tests are unchanged.

## D-119 Split the Linux Downloads (2026-11-18, status: accepted)

**Context.** The existing desktop runner links the system SDL2 and glibc. P42-01 needs a Linux download that can play a script and scaffold a project without installing Zig.

**Decision.** Ship two Linux x86_64 downloads. The static CLI compiles only the batch runner and needs no SDL2 or system libc. The desktop archive uses SDL2 and glibc for interactive play and keeps the same CLI commands. Both are built for baseline x86_64. Both downloads require an explicit `--engine` for `init`; a portable binary cannot name the author's checkout in advance (D-063). The default source build keeps its checkout default.

**Consequences.** The archives identify their runtime prerequisites and include the Night Watch sample, license, and checksums. The packager checks version and linkage before writing them. Zig and SDL2 development headers remain authoring prerequisites for native generated projects. Local artifact generation does not publish a release (D-118).

## D-120 Leave the Game License to Its Author (2026-11-18, status: accepted)

**Decision.** `bespoke init` does not grant a project-wide license. It copies the engine's root `LICENSE` verbatim into `LICENSE-BeSpoke` for the engine and the copied starter files. The generated README explains the distinction, asks authors to retain the notice when they distribute copies or substantial portions of BeSpoke, and describes agentic-use disclosure as voluntary (Q-009).

**Consequences.** Authors can license their own contributions separately. The CLI embeds the canonical notice at build time, so all scaffold variants can write it without reading the engine checkout at run time. The engine license and the native and browser build layouts are unchanged.

## D-121 Feature The Harbour on the Showcase (2026-11-18, status: accepted; Proof Lab clause superseded by D-122)

**Decision.** Feature the text-first Lantern Watch: The Harbour as the homepage's only live game. Use the same verified Harbour page standalone and in the homepage frame. The player starts the clock, and embedding the page does not take focus from the homepage. Link the gallery's seven standalone pages directly. Keep all thirteen decks and their script viewer on the separate Proof Lab page, with gallery links selecting the relevant deck.

**Consequences.** The homepage does not load the proof runtime. The local export includes the Harbour page and Proof Lab. Cache the home and Harbour together for offline return visits; a change to either updates the cache. The engine and proof rules are unchanged.

## D-122 Every Proof Gets Its Own Page; the Proof Lab Is Retired (2026-11-18, status: accepted)

**Context.** D-121 put all thirteen browser decks and a script viewer on one Proof Lab page reached from the gallery, while seven proofs already had standalone pages to share. The maintainer found the two arrangements redundant and the lab cluttered (2026-11-18).

**Decision.**
1. **One page per proof.** `site/` holds thirteen pages, one per deck: tavern, pips, beard, village, donkey, tides, grog, barbs, saltmarket, weathercock, bell-tower, fire-escape, observatory. Each is checked-in HTML with the generated-region markers and its deck named on the canvas.
2. **The lab and its script viewer are gone.** `site/proof-lab.html` and `tools/site_simulator.js` are deleted. A gallery card links `Play this proof` to its page and carries no view-script link; the proof scripts remain in the repository.
3. **One wrapper.** Every page embeds `tools/engine_audio.js`, `tools/proof_page.js`, and `bespoke-proofs.wasm`. The wrapper forwards distaff notes on C to B so the Bell Tower can play drafts; other decks ignore them.
4. **The gallery keeps deck data as a check.** `tools/site_gallery.json` still names each proof's deck, page, and CLI flag, and `tests/test_site.py` holds each page's `data-deck` to it.

**Alternatives.**
- Keeping the lab as a fallback: rejected; the pages carry everything it had except the script viewer.
- A script viewer on each page: not done; the pages are for playing, and publishing proof scripts is a separate question under Q-005.

**Consequences.** `python3 tools/build_site.py` writes the homepage, thirteen proof pages, and the Harbour page into the export. Each proof page is one file of about 946 KB with the module embedded, inside the 1 MB budget. The homepage loads no proof runtime. D-068's gallery data and the page mechanics of D-086, D-094, and D-095 stand.

## D-123 The Observatory's Floors Sit Above the Message Band, and Proof Pages Fit the Window (2026-11-18, status: accepted)

**Context.** On the new standalone pages the maintainer found the Larkspur Observatory's working-floor room names missing and the frame's bottom status area below the fold (2026-11-18). The proof's art mapped its two floors to world y 0 to 16, which put the lower row's names at 550 pixels, inside the message band that grows upward from 582 with up to four rows (D-099); any log line covered them. The pages drew the canvas at its full width, about 680 pixels tall, so a 790-pixel window cut off the log, command bar, and footer.

**Decision.**
1. **The observatory plan is shorter.** `LarkspurPlan` uses `cell 6`, so the two floors sit at world y 3 and 9, and `render_observatory` draws its bands and the dome column to the same 36 by 12 extent. The working row's names print at 500 pixels, above the band's highest top.
2. **The floor names are a legend beside the plan.** At 72-pixel bands a person's name would print over a caption inside the band, so "PUBLIC FLOOR" and "WORKING FLOOR" sit right of the plan, centred on their floor.
3. **Pages fit the window.** Each proof page caps the canvas at `max(320px, (100vh - 250px) * 16/9)`, keeps 16:9, and centres a narrower stage, so the log, command bar, verb bar, and footer are visible without scrolling in a 790-pixel-tall window.

**Alternatives.**
- Keeping 8-unit cells and drawing under the band: rejected; the names were hidden by any message.
- Moving the plan without moving its marks: rejected; the renderer draws marks from their world coordinates, so each floor box would no longer contain its rooms.
- Shrinking the log band or its row count: rejected; it would change every proof's messages to rescue one scene's layout.

**Consequences.** In `proofs/golden/render.txt` seven observatory lines changed and in `proofs/golden/wasm.txt` thirteen; five lines of `proofs/golden/observatory_puzzle.txt` changed their tick stamps only, because the nearer marks shorten walks. `bespoke-proofs.wasm` and all thirteen pages were rebuilt. The desktop window shows the lifted plan too, since both surfaces draw one frame (D-097). D-124 later measured these names at 510, six inside the band's tallest top, and moved them above their marks.

## D-124 A Mark's Name Above the Mark, and Proof Scenery Above the Band (2026-11-18, status: accepted)

**Context.** An audit of every proof scene for art under the message band (D-099, D-123) found three things the band covers. The Larkspur Observatory's working-floor room names printed at 510 pixels, six inside the band's tallest top of 504, because a name sits 22 pixels under its mark and those marks stand at 488. The Drowned Lantern's bar counter and its "CIDER BAR" and "CIDER" signs were drawn at 480 to 540, inside the band. The Observatory's three props stood at 512.

**Decision.**
1. **A mark's name flips above the mark when the band would cover it.** The renderer asks `mark_label_needs_air` before placing an idle name or a hover prompt: if the label would reach the tallest band, four rows over a command bar, it is placed above its mark instead. The rule counts the command bar whether or not the window shows one, so a name does not jump when the bar or a page turns it on. A label asked to sit above stays above: when another label already holds the air above its mark, the layout resolver climbs a tier rather than drop it back to the other side of the mark, where the band is.
2. **The Drowned Lantern's counter and signs move up 50 pixels,** onto the wall between the cast's marks and the band.
3. **The Observatory's props move from world y 11 to y 9,** inside the working floor. The renderer draws a prop without art as a 32-pixel marker centred on its hotspot, so only y 9 puts the marker's last row at 503, above the band's tallest top of 504.

**Alternatives.**
- Shortening the Observatory's plan again: rejected; 6-unit cells already give the room names only 72 pixels each, and a narrower plan makes "Telescope Floor" collide with its neighbours.
- Shrinking the log: rejected for the same reason as D-123; it changes every proof's messages to rescue one layout.
- Raising each proof's art by hand: rejected; the flip fixes the cause for every current and future proof, including ones drawn at other window sizes.

**Consequences.** The Observatory's working-floor names now print above their marks, the only row on any page that does. In `proofs/golden/render.txt` seven Observatory frames and four Drowned Lantern frames changed, for the flipped labels and the raised counter; in `proofs/golden/wasm.txt` every frame of decks 3, 4, 8, and 12 changed, forty-seven hashes counting the thirteen D-123 had already moved, because their labels flip at the browser's size. The Observatory transcript's five tick stamps are D-123's: the props' row changes no walk. The render golden stages the Observatory's props through the proof's own `configure`, as the browser deck does, so its frames show the real scene and pin the prop row. Scenery that merely extends below the log, such as a village roof or the Beacon Hill light string, stays where it is: D-123 covers room names, signs, and puzzle items, not backdrops.

**Enforcement.** The proof render test now measures the rule for every scene and progress state: it clears the log, records every string the frame draws (`Canvas.TextProbe`), and fails when a mark's circle, a prop's default marker, or a drawn string reaches `message_band_top` to `message_band_bottom`. Its first run found a case the audit missed, the Wreckers Cellar's "STEPS UP" sign at 580, which moved under its lowest step, and staging the Observatory's props (four frames and a thumbnail) brought the prop row under it; the two together changed eight `proofs/golden/render.txt` hashes. Moving the props back to y 10 reproduces the original report, a prop marker ending at 516.

P43-01 widens that staging. The test calls each proof's own layout function wherever the host places marks, props, exit marks, or cast starts in Zig (`stage_host` in `proofs/render_golden_test.zig`), so the hashes and the band rule cover the stage a player sees for every proof but The Well of Three Tides, whose script declares every mark and prop. Staging them changed 97 lines of `proofs/golden/render.txt` and 11 lines of deck 3 in `proofs/golden/wasm.txt`, with no transcript change. The check then found The Living Village's cottages marker ending at 540 pixels; the prop moved onto its mark's row at world y 9, where that marker ends at 504.

P43-02 replaces the prop measurement. `Canvas.RectProbe` records every rectangle, line, circle, and sprite a frame draws, with a `RectKind` naming the layer (`prop`, `mark`, `actor`, `walkway`, `backdrop`, `chrome`, `overlay`) and, for props and people, the name the renderer was drawing. The check fails on a `prop` draw that reaches `message_band_top` to `message_band_bottom`, so a fireplace 48 pixels tall or a packet boat 26 pixels above its hotspot is measured as drawn rather than as the 32-pixel marker a prop without art would get. The backdrop exemption becomes the `.backdrop` layer: the village roof and the Beacon Hill lights are many rectangles, so a list of shapes would be unreadable and would drift. Text, chrome, and overlays keep their own layers and checks. A frame that draws more rectangles than the probe holds fails on `RectProbeOverflow` rather than passing on a partial measurement.

Q-013 closes the gap P43-02 left. The check measures `.mark` and `.actor` draws as well as prop art, and the two scenes that painted the band's first rows moved their marks up one world unit: the Observatory's six working-floor marks and The Living Village's cottages mark now sit at world y 8, above their grid row, while their props stay on y 9. That changed 12 lines of `proofs/golden/render.txt` and 22 lines of decks 3 and 12 in `proofs/golden/wasm.txt`, with no transcript change.

P43-03 draws every staged frame a second time at 1920x1080 in its own window and runs the same band check there against that render's probes; the pixels are thrown away, so no golden grows. A mutation that lowered the second window to 360 rows failed at rows 144 to 222, which proves the second window is measured. A 640x360 window gets no pass of its own. It draws the same 1280x720 frame, because a native layout cannot fit: the tallest band starts at row 144 there while world y 0 draws at row 200. Since its probes are the 1280x720 frame's probes, a 640x360 band check would repeat the check already made, at a smaller sample grid. The guard test instead pins the drawing size, the window size, and the band's rows 252 to 291 in the shown image.

## D-125 A Resized Desktop Window Shows the Whole Logical Frame (2026-11-18, status: accepted)

**Context.** The desktop window opened at 1280x720 and was not resizable. Every layout below it, the message band and proof stages included, assumes 720 rows; a native shorter layout cannot fit (Q-014), and the standalone pages already scale a 1280x720 canvas in CSS (D-123). Players on small or tiled screens had only the fixed size.

**Decision.** The desktop window is resizable. The canvas, the band, every mark, and every hit test stay at 1280x720. The renderer gets that size as its SDL logical size (`SDL_RenderSetLogicalSize`), so SDL centres the frame in the window and scales both axes by one factor, with bars wherever the window's shape differs; the frame is never stretched axis by axis. SDL also filters and scales mouse and touch events into the logical resolution, so motion and button coordinates reach every hit test as frame coordinates whatever the letterbox. No window-size query and no mapping of the engine's own are needed. Each present clears the target first, because the bars lie outside the texture.

**Consequences.** Resizing changes presentation and input mapping only; nothing in the simulation, the drawing, or the probes sees the window size. The frame keeps its aspect ratio at every window shape, and a click on a bar arrives outside the frame's coordinates and hits nothing. A unit test draws the frame through a software renderer with the logical size set and checks the bar rows and the frame's centre, so a stretch would fail it. A real resize through a window manager and a click at a scaled size are not exercised here, so the hand-test still carries that check.

## D-126 Hints Speak From Inside the Story First (2026-11-18, status: accepted)

**Context.** P44-01 derives hints from what the player does not know. A hint can speak from the author's side, searching the whole goal graph (Doylian), or from inside the story, using only what the player character knows (Holmesian). Q-016 records the trade: the first always unsticks the player and can leak, the second never names what the character could not know and can run dry.

**Decision.** The hint search is Holmesian first. It considers frontier needs only, those whose prerequisites the player already holds, and phrases each from facts the player character knows. When the frontier holds no unmet need, the search falls back to the Doylian tiers over the whole goal graph. Authored hint text overrides either path per need.

**Consequences.** Hints stay in-world until the player is stuck and speak as the author only then. The Holmesian path needs per-character knowledge, so P44-01's full form depends on P44-05; until that lands, the player's known facts are the world's facts the player has been shown, and the fallback carries the rest. Each hint records which path produced it, so a transcript shows when the fallback fired.

## D-127 Hover Prompts Clear the Band; the Dialogue Panel May Cover Its Air (2026-11-19, status: accepted)

**Context.** P43-04 names two gaps the band check left. Every staged frame drew without a pointer, so no hover prompt ever faced the check; drawing one found The Living Village's "[Talk to Innkeeper]" at row 512, under the log. The dialogue panel had no recorded rule either, and it occupies the band: `lift_panel` moves it above the log's own rows, while its lower rows still cover the band's reserved air.

**Decision.** A hover prompt is world text and obeys the band rule: it stays out of `message_band_top` to `message_band_bottom`. A person's prompt therefore sits under them only when that space clears the band and goes above them otherwise, where the resolver keeps it above (D-124); marks and props already place theirs that way. The dialogue panel may cover the band's air: it is lifted clear of the log's own rows (D-099), the player opened it, and it draws after the log. Its rows are the one text layer the check skips, by the `.overlay` layer its text records; the suppression mechanism named here is superseded by D-128.

**Consequences.** The proof render test draws the lowest mark, prop, and person of every scene hovered, the person with an item in hand when the frame has one, and one frame with a dialogue open; all of them after the scene's hashes are recorded, so no render golden moved. The prompt placement changed three Observatory beats in the browser deck golden, where Ines's prompt now reads above her. A renderer test pins the rule without a proof scene: a person drawn at row 476 draws their prompt above the band, and one at row 380 keeps it below them and clear. Reverting the person prompt to `.below` fails both the renderer test and the hover pass, the pass with `text "[Talk to Innkeeper]" at (436, 512)`. The talking pass fails when its panel does not reach the band, so it cannot pass on a small panel.

## D-128 One Band Check Serves Both Goldens (2026-11-19, status: accepted)

**Context.** P43-04's rule held in the render golden only. The browser decks draw the same frame through the same renderer (D-097) and stage their own scenes, so a deck could stand a mark, a person, or a badge in the band while every proof scene passed. The check lived in `proofs/render_golden_test.zig`, and its text probe could not tell the window's own strings from world text without `Canvas.suppress_text`, which the renderer had to switch around the dialogue panel. The decks also had no seam to hand a frame's probes to a check, because `WasmRuntime.screen` rebuilds the canvas on every draw.

**Decision.** `src/display/band.zig` owns the band's rows (`top`, `bottom`), the measurement over a frame's text and rectangle probes, and the report, and both goldens call it; each keeps its own error names. `message_band_top` and `message_band_bottom` delegate to the module, so the drawing, the text layout, and the check share one arithmetic. Text records the layer it was drawn on (`TextDraw.kind`, from `Canvas.rect_kind`), and the check skips `.chrome` and `.overlay` text rather than the renderer suppressing the panel's strings. The text layout treats the band as unplaceable: a label that would sit there lifts to the band's top row, and a status tier that would reach it is not used. `WasmRuntime.render_frame_probed` takes the probes for one frame, and `render_frame` delegates to it with none.

**Consequences.** `Canvas.suppress_text` and the renderer's suppression block are gone, and a drawn string that lands in the band fails whichever layer draws it except the window's own. The deck golden measures every beat of every deck before hashing it, which found two scenes the render golden never drew: The Living Village's Drifter badge, `[Hungry]` at row 498 to 505, and The Saltmarket's near row at world y 10, where a mark's disc ended at 517 and Quince at 518. Badges lift, and the near row moved to world y 8, where a mark ends at 492 and a person on it at 494. Fourteen `wasm.txt` lines moved and no render hash did. A text_layout test pins the badge rule without a proof scene, and the band module's test pins the rows and the layers the check skips.

## D-129 A Distracted Judge Marks No Spit (2026-11-19, status: accepted)

**Context.** The maintainer found that a spit still won The Pip-Spitting Green while Judge Marrow stood at the Harbour Wall: the script's `Spits` handler judged every throw, whatever the judge was doing. A judge looking for the herring fleet cannot call a placing, and the conch skipped the contest's timing, since the distraction and the breeze are the two things the player lines up.

**Decision.** The script judges a spit only while Judge Marrow is not `Distracted`. The handler clears the previous placing, checks the fact, says through the Narrator that nobody marks the throw, and records `Placed(Tamsin, Unjudged)`; the thick spit, moved pegs, and wind rules are unchanged. The judge's rules line names the condition, and the page's how-to and walkthrough say it too.

**Consequences.** First place needs three things at once: thick spit, moved pegs, and a breeze while he watches. A distracted throw still replaces her placing, as every throw does, so spitting while he is away after a win loses the win. The distraction lasts 45 ticks and the breeze comes on a 65-tick cycle, so a player who blows the conch waits for him to walk back and then for the next gust, which arrives within 45 ticks. The headless run spits while he is away, shows it unmarked, waits out the distraction, and spits again to win; `spitting_contest.txt` changed in steps 5 to 9, and the deck's `[S]` solution gained a beat that waits for him. No `wasm.txt` or `render.txt` line moved, because the deck golden records only the first `[S]` press. Two tests hold the rule: one makes the whole winning throw while he is distracted, sees it unjudged, waits for him to turn back, and makes the same throw to win; the other plays the deck's `[S]` solution to first place. D-130 shortens the distraction to 15 ticks and the breeze to a 30-tick cycle, so the waits named above are no longer the current ones.

## D-130 The Conch and the Breeze Come Sooner (2026-11-19, status: accepted)

**Context.** D-129 makes a spit count only while Judge Marrow watches, so the player waits for his return and for the breeze one after the other. Under D-090's timings that wait ran to 90 seconds at worst: a 45-tick distraction, then a 65-tick breeze cycle whose calm phase lasts 45. The maintainer's hand test found both waits too long.

**Decision.** The conch holds the judge for 15 ticks, and the breeze is calm for 15 and blows for 15, a 30-tick cycle. The rising and falling edges, the narrator's announcement, and the judge's walk back are unchanged. These numbers supersede D-090's distraction and breeze timings.

**Consequences.** From the conch, the judge is back within 15 ticks and the next breeze starts within 15 more, so the worst wait is 30 seconds; the breeze then blows for 15, enough to walk to the chalk line and spit. The distraction still covers the walk to the pegs and the move: the proof's walkers travel at 10 units a tick over a 22-unit field, and the deck test that plays the puzzle with clicks alone passes. `spitting_contest.txt` moves two lines, the stated TTL and the expiry at tick 24, and no `wasm.txt` or `render.txt` line moves. The P35-03 test counts the judge's stay from his arrival now, because the stay is shorter than the tick filter it used before, and it checks a breeze within 20 ticks that lasts 15.

## D-131 The Band Check Counts What It Checks (2026-11-19, status: accepted)

**Context.** P43-06: the band check is a side effect beside the hash a golden records. Deleting the call leaves every pixel, fact, and tick identical, so a run stays green while the rule is no longer applied. A test that reads its own source is weaker than one whose subject has to run.

**Decision.** `display.band.measure` counts its own calls, and each golden compares the growth of that count with the frames it recorded. The deck golden wants one measurement per `wasm.txt` line. The render golden wants one at 1280x720 and one at 1920x1080 per line, with the State drawer's frames exempt because the drawer covers the stage. A short count fails with `BandCheckMissing`, naming the label and both numbers.

**Consequences.** Removing the measurement, or skipping one frame's check, fails the run even though no hash moves. The count is process-wide, so each golden takes a baseline before it draws; the proof tests share one process and run in order. A new golden that draws frames ties them to this count the same way, or it applies the rule only by habit. The counter is a few bytes of module data in the browser runtime, where nothing reads it.

## D-132 The Documentation Check Derives the Band's Rows (2026-11-19, status: accepted)

**Context.** P43-07: the band's rows, 504 and 582 at 1280x720, are quoted in ARCHITECTURE, DECISIONS, and HANDOFF to explain where proof art stops and which world row clears the band. `src/display/band.zig` computes them from four log rows, a row height, and three offsets, so a change there makes every quoted sentence wrong while every test still passes.

**Decision.** `check_docs.py` reads `LOG_ROWS` and `LOG_ROW` and the single-line return expressions of `top` and `bottom` from `src/display/band.zig`, substitutes the constants into the expression, and evaluates it at 1280x720. A parse it does not recognise is an error rather than a silent skip. It then checks the phrasings that quote a band row in a line naming the band, and the `in rows N to M` pair. Numbers in archive files are history and are not checked.

**Consequences.** A stale quoted row fails with the file, line, derived value, and quoted value. The check knows the sentences that exist today, so a rephrased claim needs its pattern added; that is the cost of leaving the prose untemplated. Because it evaluates the engine's own expression, the checker cannot disagree with the engine by holding a second copy of the formula. Seven unit tests in `tests/test_check_docs_band.py` cover the derivation, the current phrasings, a stale top, a stale bottom, a stale pair, a number outside a band sentence, and the archive skip.

## D-133 A Recorded Scene Leaves Eight Pixels Above the Band (2026-11-19, status: accepted)

**Context.** Q-017 and P43-08: the band check failed only on an overlap. A scene whose lowest draw ended one or two pixels above the band's top passed, yet a name that has to flip above its mark had nowhere to go and a hover prompt on a low person crowded the row. The check could not tell a room with air from one pressed against the line.

**Decision.** `band.Check` reports `clearance`, the smallest gap between a stage draw's lowest row and the band's top row, over prop art, marks, people, and stage strings, and keeps the draw that set it. A draw that starts at or below the band does not count: one drawn from the band down already fails the overlap rule, and one behind the log has no air above the band to leave. The render golden writes one `clearance/<label>: N` line per recorded frame from the 1280x720 pass, which stands for the 1920x1080 pass as well, after that frame's hash line, and a run that leaves fewer than 8 pixels lists every crowded scene and the draw that set its number before it fails.

**Consequences.** The first run named eight frames: the Wreckers Cellar's "SEA CHEST" label ending on row 496, seven short, and four Observatory frames with "Stained Glove" ending on row 503. The label moved 12 pixels up the chest lid to leave 19, and the three Observatory props moved from world y 9 to y 8, where their markers end on row 491 and leave 13. Twelve recorded frames now leave 9, so the floor can rise as layouts settle. A new scene adds a clearance line, and a layout that crowds a room fails with the draw's name and last row rather than a bare number. The split between the 1280x720 and 1920x1080 passes is deliberate: the band's rows scale with height while the art is laid out once, so the floor is stated where the layout is chosen.

## D-134 Hints Come From a Declared Goal Graph, Holmesian First (2026-11-19, status: accepted)

**Context.** P44-01 and D-126. A hint engine needs three things the language did not have: a declared goal, the fact pattern each need requires, and a search order that keeps hints inside the story until the player is stuck. D-126 fixed the order and left the surface, the tier text, and the fallback's reach to this item. It also recorded that the Holmesian path depends on per-character knowledge (P44-05), and that until then the player's known facts are the facts the player has been shown.

**Decision.** A `goal` block declares `need` blocks. Each need names the fact pattern that satisfies it (`met`), optional `after` prerequisites (the goal graph), the room the room tier names (`room`), and optional `hint <tier> "text"` lines that replace a generated tier. A need without `room` inherits the scene that declares the prop or mark it names, so a one-room proof needs no `room` line. `src/hint.zig` owns the declaration, the validation, and the query. The query is a pure read of World facts: it takes the first unmet need in declaration order whose prerequisites hold (the frontier) and returns that need's requested tier when the player character knows every entity the tier names; when no frontier need is one the character could reason about, it returns the first unmet need in declaration order as the author. Knowledge is `Knows` or `Believes` about the player, with `Rejects` beating either, so a script asserts it when a scene shows the character something (D-015, D-126). Each result records `holmesian` or `doylian` and whether its text was authored. Hints are never stored: no new fact and no save change. `.bspk` version 15 carries goals; versions 1 through 14 load none.

**Consequences.** The maintainer chose declaration order for "nearest", script-asserted knowledge for the player, and the Larkspur Observatory for the transcript. D-126's literal fallback, "when the frontier holds no unmet need", cannot occur in a finite acyclic goal graph: an unmet need is either unblocked and so on the frontier, or waits on an unmet prerequisite that leads to one. The fallback therefore fires when the frontier holds no need the character could reason about, which keeps D-126's guarantee (never name what the character could not know) and still leaves a way out. A cycle in `after` is refused at compile time, because every need in it would be forever unready. The Observatory's opening adds three `Knows` facts, and a script with top-level statements runs an initializer fiber, so its browser deck's clock starts at 1 and its fixed click script lands one tick later; the deck still reaches its ending. Generated text is short and plain: `Look in the <room>.`, `You need the <thing>.`, and `You need <relation>(<subject>, <object>).`

## D-135 Presenting Evidence Is a Cue with a Recorded Set Fact (2026-11-19, status: accepted)

**Context.** P44-03 generalizes the Observatory's evidence-guarded rebuttals (P33-03). The proof overloaded `TalksTo` with a third argument, the exposure slip, so there was no conventional presentation action and no state a reaction or readout could observe. The maintainer chose an automatic record, the Observatory as the proof, person second in the cue, and a deferred sixth verb bar slot.

**Decision.** `Presents(actor, person, evidence)` is a conventional three-argument cue, and `host.present(vm, compiled, actor, evidence, person)` records `Presented(person, evidence)` as a set fact before dispatch. The typed frames `present <thing> to <thing>` and `show <thing> to <thing>` use the same action. A script branches on `Knows`, `Believes`, or `Rejects` to decide what the character reveals; the engine names no emotion and supplies no composure declaration. The person is the second cue argument and the evidence the third, matching `TalksTo`'s person-then-topic order. `host.present` takes the evidence before the person, the reverse of the cue. Cue dispatch still tries the two target arguments in either order, as it does for `Uses`, so the typed frames and `host.present` fix the person-second convention; handlers should declare that order. P44-03 adds no statement and no opcode, so `.bspk` stays version 16. The desktop and browser verb bars keep five verbs for now; the typed command and the Observatory's `[4]` key open the action.

**Consequences.** `Presented` keeps one row per distinct piece of evidence, because World set relations reject duplicates. `1 of Presented(Pell, _)` therefore counts what the character has been shown, not how many times; showing the same thing again runs the handler and leaves the record unchanged. The engine still records a presentation no handler answers, so the action is observable system state. The Observatory presents the glove and the slip to Pell, moving him from rattled to broken, and presents the slip to Moss, who does not know it, for no reveal. P45-03 can add the neutral tier's request and gate the UI without changing this action. A sixth verb bar slot would touch the renderer's verb enum, prompts, hit tests, browser runtime, and deck goldens, so it is a separate presentation change.

## D-136 A Spell Is a Named Combination of Discovered Words (2026-11-19, status: accepted)

**Context.** P44-04 adds combinable spell vocabularies beside drafts and weaving (D-029). The design conversation proposed tiered word sets (power, element, form) whose combinations resolve to actions, with invalid combinations rejected and each word gated by discovery. Three questions needed answers: whether a cast is a cue of its own or an argument to a generic cue, whether a tier gates resolution, and where discovery lives.

**Decision.** A script declares one `spellbook` with `power`, `element`, and `form` word lines and `spell <Name>: <Power>, <Element>, <Form>` rows. A row's name is its own cue, so `on cue Kindle(Maren, Crucible):` is the effect; the engine supplies no generic `Casts` cue and no spell-versus-target argument order. A word's tier is its position within its kind. It orders the author's vocabulary and appears in a readout, and it does not gate a cast. Discovery is per word, read from `Knows` or `Believes` about the caster with `Rejects` overriding, the same knowledge model as hints (D-134) and presentation (D-135). `spell.cast` and `spell.combine` in `src/spell.zig` resolve and refuse without writing a fact; `host.cast` fires the cue only for an accepted combination. `.bspk` version 17 appends the book, and no `.sav` field changes.

**Consequences.** An invalid triple and an unknown word are indistinguishable to the world: neither fires a cue, so a wrong guess leaks no state. The engine names no element, power, or form, so a book can be about words rather than magic. A tier cannot hide a word from a caster who knows it; hiding is a knowledge fact, not vocabulary data. Drafts and weaving keep their note lookup and `Weave` cue, and a spell may name a draft as its effect without a shared resolver. One book per script keeps `host.cast` unambiguous; a second book would be a later format change. The Word Foundry demonstrates the model: three clues teach six words, two triples resolve, and a third refuses with the fact count unchanged.

## D-137 A Decision Offers the Options an Actor Knows and Fires the Winner (2026-11-19, status: accepted)

**Context.** P44-05 asks for characters that choose one action from offered options by scoring them against what the character knows, deterministically under replay and rewind. Agendas (D-056) cover pursuit and interception only, dialogue choices suspend a fiber and open a panel, and `src/spell.zig` already reads discovery from `Knows`/`Believes` with `Rejects` overriding. Four questions needed answers: where options come from, what a score is, when a decision point happens, and how a script learns which option won.

**Decision.** A script declares `decision <Name>:` with `actor`, `fires <Cue>`, trigger lines (`requires`/`unless`, the agenda shape, `_` as a wildcard, no variables), and `option <Name>:` blocks whose `picks N when <clause>` and `drops N when <clause>` lines add and subtract. An option is offered only when its actor knows the option's entity, so a hand is the cards a seat knows and another seat's cards are never candidates. The score is the sum of satisfied lines; the highest wins and an equal score keeps the earlier option, so declaration order breaks ties. A decision point is a rising edge: the engine chooses once while the trigger holds and re-arms when it falls. `DecisionState(Decision, Idle | Done)` is a property and `Chose(Decision, Option)` is a set fact, so save, rewind, and branch restore need no snapshot and a replay makes the same choice because no line draws a random number. The cue fires with the actor and the winning option. Cue bodies cannot read lowercase parameters (D-072), so a handler that needs the option names it as an exact argument, and `Chose` is the fact a later rule reads. `.bspk` version 18 appends decisions; versions 1 through 17 load none. Scoring rules are script data, so a modder writes them in the language rather than in an embedded one (Q-015).

**Consequences.** A decision whose options are all unoffered resolves to nothing, fires nothing, and waits for the trigger to fall, so an actor with an empty hand never acts by accident. Private knowledge needs no new save field: it is the `Knows`/`Believes`/`Rejects` relation the rest of the engine reads. Values, red lines, and the arithmetic that compares them stay in Phase 45: this item supplies options, a score sum, and the tie rule, and P45-02 can add a veto line before scoring without changing the shape. One decision per seat is the expected form because a clause cannot name its own actor; a shared rule for every seat needs variables and is out of scope. A cue name per decision keeps the handler family explicit, and a matching `when` on `Chose` is unnecessary while an exact-argument handler suffices.

## D-138 A Host Captures a Room Without Moving the VM (2026-11-20, status: accepted; routine-pause consequence superseded by D-139)

**Context.** P44-06 asks whether a host can show a room the player is not in. The simulation already steps every room on the tick clock: facts, expiry, motors, reactive rules, agendas, societies, grids, and decisions are global. Scene-owned routine fibers are not: `VM.transition_to_scene` pauses the scene being left (D-014). The display was the actual gap. `DisplayBridge.capture_frame` filtered agents, waypoints, edges, and hotspots by `vm.current_scene` and labelled the frame from it, so showing another room meant changing the VM's scene, which would pause the room the player was in, wake the watched room's routines, and change scene rules and music. That is a simulation change disguised as a view.

**Decision.** `DisplayBridge.capture_scene(world, spatial, vm, scene)` captures a named room into the back buffer, labelled as that room and carrying that room's `SceneScore`; `capture_frame` becomes the same call with `vm.current_scene`, so every existing host keeps its behaviour. Capture is read-only: it does not set `vm.current_scene`, resume or pause a fiber, or fire a cue. A host that shows the watched view keeps interaction off it, since walks and clicks resolve in the room the player is actually in. Nothing about the view enters a save; a rewind restores the world and the host captures again.

**Consequences.** Agendas, motors, cue handlers, and character routines already run in every room, so `routine Patrol(Guard)` keeps patrolling a room the player has left (P44-07). A transition paused only a fiber whose owner is the scene being left, which reached an ambient routine such as `during Locked Studio`; no script declared one, and D-139 retires that pause. The frame's audio follows the room it shows, which is consistent for a view that replaces the stage, but a host that wants the player's track to continue attaches its own audio bridge rather than the window's. Split screen, cameras, and clicking into the watched room stay out: one room fills one frame.
## D-139 Scene Transitions Leave Every Fiber Running (2026-11-20, status: accepted)

**Context.** D-014 scoped routine fibers to scenes: `transition_to_scene` paused fibers owned by the departed scene and woke or resumed those owned by the target. A routine's owner is the actor in its header, so the rule reached only a fiber owned by a scene entity. `host.start_script` spawns every routine ready regardless of `current_scene`, registers each owner in the spatial cast unless the owner is `Scene`, and `step_tick` runs every ready fiber. An ambient fiber therefore ran from boot in rooms the player had not entered, was drawn as a body on the first mark, and paused only when the player left its scene. No proof or scenario declares a scene-owned routine (P44-07).

**Decision.** `VM.transition_to_scene` sets `current_scene` and emits the `SceneTransition` cue; it no longer pauses or wakes a fiber. A routine's owner names an actor or the stage, not a room. Scene identity keeps partitioning waypoints, hotspots, and the view, and ambient behaviour belongs in facts, cues, and reactive rules, which are global and can test a room when a script needs that.

**Alternatives:**
- Keep the pause and make it work: spawn non-current scene fibers paused, keep scene owners out of the spatial cast, and add a script-level `during Locked Studio` test. Rejected because no script declares a scene-owned routine, and a second rule would be needed to say when an ambient routine starts.
- Keep the pause and test only what exists: rejected because the test would pin a fiber that runs before its room is entered and is drawn as a body.

**Consequences.** Character routines keep running in every room, which P44-07 found. `P12-01` now asserts that a fiber owned by the room being left still runs after the transition, and the `P44-07` test keeps the watched-room coverage. `FiberState.paused` stays in the save format for hosts and for the display test that pauses a fiber directly; no save, bytecode, or host API version changes.

## D-140 The during Shorthand Stays for Now (2026-11-20, status: accepted)

**Context.** `during Name` compiles to `routine Name(Name)`. P44-07 gave both headers a multi-word actor, so the shorthand is ordinary sugar: the spec documents it, a codegen test compiles `during Crowd:`, and a host test runs `during Judge Marrow:`. No proof or scenario uses it. It is not replaceable in every case yet, because a routine's own name is still one identifier: `during Judge Marrow:` has no `routine Judge Marrow(Judge Marrow):` equivalent.

**Decision.** Keep `during` and leave it documented as shorthand. D-108 asks for a located warning, a tagged non-prerelease warning release, and a later removal release. The compiler, `check_source`, and the CLI have no warning channel, so deprecating unused sugar means building one first.

**If that changes.** Close the name gap by reading a routine name with `parse_name`, so every `during Name` has a literal replacement. Then ship a minor warning release with a located warning naming `routine Crowd(Crowd):`, and remove the keyword in a later minor before 1.0 with a located error naming the same replacement. The multi-word migration follows the first step: `during Judge Marrow:` becomes `routine Judge Marrow(Judge Marrow):`.

**Update (P44-07, 2026-11-20):** The first step is done. A routine's own name takes a name with spaces the way the actor does, so every `during Name:` form has a literal `routine Name(Name):` replacement. The shorthand still stays for now; a later deprecation needs only the warning release and the removal.

## D-141 Standalone Proof Pages Get a 1.25 MiB Budget (2026-11-20, status: amended by D-157)

**Context.** P41-01 set two independent limits: each Wasm module at 1 MiB and each standalone page at 1 MiB. A page embeds the module as base64, so the module becomes 4/3 its size before the page wrapper. Phase 44 grew `bespoke-proofs.wasm` to 778,064 bytes; its base64 is 1,037,420 bytes, and the thirteen proof pages are 1,057,255 to 1,059,271 bytes, 8,679 to 10,695 over the page limit while both modules and every other page pass. The module is already `ReleaseSmall`, has no custom or name sections to strip, and holds 646 KB of code plus 130 KB of data, so clearing 8 to 11 KB means removing or refactoring shipped behaviour. Serving the module beside each page would break the standalone `file://` design.

**Decision.** Raise `standalonePageBytes` to 1.25 MiB (1,310,720), the same limit as the showcase page. Keep the 1 MiB module limit as D-067's tripwire. The page limit is the binding limit: 1.25 MiB carries a module up to about 820 KB before base64 and the page wrapper exceed it. That is intentional, because page weight is the user-visible cost.

**Alternatives:** shrink the module, rejected because no safe 8 to 11 KB saving exists without dropping Phase 44 behaviour; split the module into a sibling file, rejected because it breaks self-contained pages and `file://` play; compress the embedded module, rejected because it adds a decoder and a second loading path to every page for a one-off limit breach.

**Review.** Revisit when a proof page approaches 1.25 MiB or the module passes about 820 KB. At that point shrink the runtime or change the embedding rather than raise the page limit again.

## D-142 An Empty Command Bar Lets a Number Key Answer the Open Choices (2026-11-21, status: accepted)

**Context.** D-057 keeps the command bar focused after Enter submits a line, and while it is focused every key is text. A typed `talk to pilot` opens a choice set with the bar still focused and empty, so `1` typed into the bar and Enter then reported `I don't know the word "1".`; only Esc first, or a click, answered (Q-018, found in the P42-06 hand-test). `docs/AUTHORING.md` already promised that a number key answers.

**Decision.** The maintainer chose that a number key answers straight after a submitted command (2026-11-21). While the bar is focused and empty and a choice set is open, a digit from 1 to 9 that names an offered option answers it, on desktop and in the browser; the bar keeps focus and stays empty. `DisplayWindow.command_bar_yields_digit` is the one rule both surfaces call. On desktop the key-down answers and the matching `SDL_TEXTINPUT` digit is dropped once by a flag, because the answer has already closed the balloon by the time the text arrives. In the browser the page forwards the digit as a character and the runtime answers it there. A digit with text already in the bar, or past the last option, stays text, so commands that contain numbers still type.

**Alternatives:** leave the bar whenever a choice set opens, rejected because the player loses the bar they were using and must press Enter to type again; keep D-057 and document Esc, rejected by the maintainer as a trap a player meets in the first conversation.

**Review.** Revisit if a command frame or alias starts with a digit, or if choice sets grow past nine options.

## D-143 Windows Is Not a Release Target Until a Windows Contributor Maintains It (2026-11-21, status: accepted)

**Context.** The 1.0 goal already names Linux desktop and the browser, with macOS and Windows outside it (2026-11-15), yet the `bespoke init` template's CI ran a Windows job. P42-06 section 9 pushed a generated project to `aedmark/bespoke-starter-check` and ran that CI for the first time. Every job failed because `mlugg/setup-zig@v1` found no copy of Zig 0.17.1; with Zig downloaded from ziglang.org, Linux, macOS, and the web passed, and Windows failed to translate `SDL2/SDL.h`, because translate-c reads no `--search-prefix` while linking does. A build.zig fix for that could not be reproduced locally, and no maintainer or contributor uses Windows to keep it working.

**Decision.** The maintainer deferred Windows as a release target until a contributor who uses Windows maintains it (2026-11-21). The template's CI builds and tests on `ubuntu-latest` and `macos-latest` and builds the browser version; its Windows job, MSYS2 SDL2 install, and Windows build flags are removed, and a scaffold test rejects any `windows` in the workflow. The engine's `build.zig` gains no Windows-only include handling. The release hand-test's section 9 covers macOS only. P42-07 holds the work for when a Windows contributor arrives.

**Alternatives:** keep the Windows job failing as a known gap, rejected because a generated project's CI would be red from its first push; land the search-prefix fix unverified, rejected because nobody could keep it working.

**Review.** Revisit when a contributor offers to maintain Windows: restore the job from this decision's context, starting with the translate-c include path.

## D-144 Value Axes Are Bounded Properties Named by the Script (2026-11-21, status: accepted)

**Context.** P45-01 asks for author-declared value axes, each a virtue between two failure poles, with every character's value an integer from -10 to +10 "stored as a ternary fact such as `Value(Valerius, Justice, 8)`" with functional overwrite (D-007). A fact row has one object slot (`subject, relation, object_or_value, expires_at_tick`), and `World.remember` overwrites a property by subject and relation only, so a three-argument `Value` row does not fit without widening the row or giving `remember` a second overwrite key. The value slot is unsigned and the lexer silently skipped a `-`, so `-3` compiled as `3`. The item also left open what the number means, how a starting value is set, and what happens to a value outside the range. The maintainer answered all four (2026-11-21).

**Decision.**
1. `axis <Virtue> between <Pole> and <Pole>` declares an axis. The virtue names a property relation, so the fact is `Justice(Valerius, 8)`: one row per character and axis, overwritten by D-007 as written. The engine names no axis.
2. +10 is the virtue held fully, and lower values lean toward failure. The two poles name the ways the virtue fails; they are labels for later lines (P45-03), not the ends of the number line. P45-03's lean (axis value minus counter-axis value) reads this scale directly.
3. A starting value is an ordinary `remember Mercy(Valerius, -3)`. A character with no fact holds no value on that axis; there is no implicit zero.
4. The value slot holds the integer as two's complement. The lexer reads a `-` directly before a digit as part of a number, and the compiler accepts a negative number only as a value on an axis; elsewhere it is an error rather than an entity named `-3`.
5. A literal outside -10 to +10, a non-number, or a missing value on an axis is a compile error, in a `remember` and in a condition. At run time every write is clamped: `World.bound_relation` records a signed range on a property relation, and `remember`, `restore_state`, and `clone` clamp into it, so a host call, a loaded save, or later drift (P45-04) stores the limit. Bounds are program data, declared by the compiler or the package loader; the world snapshot does not carry them, so the save format does not change.
6. The inspector lists a bounded value as a signed number on its character, even where the number equals an entity id.
7. `.bspk` version 19 appends the axes (relation and two pole entities); versions 1 through 18 load none. Decision scoring is unchanged: `picks` and `drops` still read facts, and comparing values is P45-03.

**Alternatives:**
- One `Value` relation with the axis packed into the value slot: rejected, because `remember` would need an overwrite key of subject, relation, and axis, which changes D-007.
- A fifth column in the fact row: rejected, because it changes the arena layout, both save formats, and every fact reader for one feature.
- Storing 0 to 20 with 10 as the midpoint: rejected, because every reader and the inspector would have to undo the offset, and a host writing 3 would mean -7.
- Rejecting an out-of-range write at run time: the maintainer chose clamping, so a running game never fails mid-tick on drift or a host call.

**Consequences.** `axis` and a leading `-` are new lexer tokens; a script that used `axis` as a name, or relied on a stray `-` being skipped, now reads differently. No shipped script did. The bound check is a linear scan of the declared bounds on every `remember`, which is free while a program declares a few axes; `MAX_AXES` is 64. Bounds survive `restore_state` because a save restores facts into the program that is already loaded; a host that restores a save into a world that never loaded the program gets no clamping until it does. Conditions test an exact value only; ranges such as "Justice above 5" wait for P45-03.

**Review trigger:** P45-03 needs comparisons the exact-value condition cannot express, or a program needs a range other than -10 to +10.

## D-145 Red Lines Are Fixed Per Character and Veto Options Before Scoring (2026-11-21, status: accepted)

**Context.** P45-02 asks that a character list actions it never takes, removed before any scoring whatever the values say. D-137 left room for a veto line before scoring without changing the decision's shape. Four points were open: where a red line is declared, whether it can change at run time, what happens when every offered option is vetoed, and what a red line may name. The maintainer answered all four (2026-11-21).

**Decision.**
1. `red lines <Character>: <Option>, <Option>` is a top-level declaration owned by the character, not by a decision. It applies in every decision whose actor is that character. `red lines` is two words matched in place, not keywords, so `red` stays usable as a name.
2. Red lines are program data in `CompiledProgram.red_lines`, not facts. No script, save, rewind, branch, or later value drift (P45-04) can lift one; changing a red line means editing the script.
3. The resolver skips a vetoed option before it checks knowledge or scores it, so no score can bring it back. When every offered option is vetoed, the decision chooses nothing: no `Chose` fact, no cue, and it waits for its trigger to fall, as an empty hand does (D-137).
4. A red line must name an option that some decision offers that character; a misspelled or misplaced name is a compile error. A character's red lines are declared once and name each option once, at most 16. A decision whose every option its actor has vetoed is a compile error, because it could never choose.
5. Red lines veto decision options only. Agendas, cues, and player commands are unchanged.
6. `.bspk` version 20 appends red lines (actor and option entities), and the loader validates them against the loaded decisions as the compiler does; versions 1 through 19 load none.

**Alternatives:**
- A `never <Option>` line inside each decision: rejected by the maintainer, because a red line belongs to the character across every decision it makes.
- `RedLine(Character, Option)` facts that scripts may remember and forget: rejected, because a red line that a script or drift can lift is a preference, which scoring already expresses.
- Firing a refusal cue when everything is vetoed: rejected for now; an empty hand already resolves silently, and a refusal line belongs with P45-03's tiers.

**Consequences.** `decision.step` takes the program's red lines, so the host passes them from `host.tick`. A red line is checked against option entities by identity, so two decisions offering the same option entity share one veto, which is the intent: an action the character never takes is the same action in every decision. Because red lines are not facts, the inspector does not show them; a script that wants to display one remembers a fact of its own.

**Review trigger:** a story needs a red line that an event can break, or P45-03 wants a voiced refusal when every option is vetoed.

## D-146 A Dilemma Weighs Two Axes Into Five Fixed Tiers (2026-11-21, status: accepted)

**Context.** P45-03 asks for dilemma resolution: an axis and a counter-axis, a delta of axis minus counter-axis plus modifiers from world facts, five tiers (strong, moderate, neutral, and the mirrored two), an authored line and an action per tier, a neutral tier that asks for evidence (P44-03), and a compile error for a missing tier line. Open were the tier boundaries, how modifiers are declared, how a dilemma relates to `decision` blocks and red lines, what "asks for evidence" does, and what a missing value counts as. The maintainer answered each (2026-11-21).

**Decision.**
1. `dilemma <Name>:` is its own block with `actor`, `fires`, and `requires`/`unless` trigger lines, the decision shape (D-137): it weighs once when the trigger rises and re-arms when it falls.
2. `weighs <Axis> against <Axis>` names two declared axes (D-144). `leans <N> toward <Axis> when|unless <Fact>` adds N toward the named axis or counter-axis; N is 1 to 10, at most 8 lines.
3. The delta is axis value minus counter-axis value plus the leans that hold. A missing value counts as 0 for weighing only; no fact is written.
4. Tier boundaries are fixed and mirrored: 7 or more is strong toward the axis, 3 to 6 moderate, -2 to 2 neutral, -6 to -3 moderate toward the counter-axis, -7 or less strong toward it. (Update, 2026-11-23: these are now defaults a dilemma's `tiers S and M` line changes, D-183.)
5. Each tier is `strong <Axis>: "line" -> Action` (or `moderate`, or `neutral:`), in any order. All five are required; a missing or repeated tier is a compile error naming it, so no weighing is silent.
6. The actor speaks the tier's line as a `say` would, the engine records `Chose(Dilemma, Action)` (the decision relation), and the cue fires with the actor and the action.
7. Neutral records `DilemmaState(Dilemma, AwaitsEvidence)` and `EvidenceSeen(Dilemma, n)`, the count of `Presented(Actor, _)` facts at that weighing. Each tick the count has grown, the dilemma weighs again, so evidence that turns a lean on can move it out of neutral; a re-weighing replaces the `Chose` row.
8. A tier action on the actor's red lines (D-145) is a compile error; a dilemma may not share a decision's name, since both record `Chose`.
9. `.bspk` version 21 appends dilemmas; versions 1 through 20 load none.

**Alternatives:**
- Author-declared tier boundaries: rejected by the maintainer; authors tune values and leans, and one rule keeps tiers comparable across characters.
- Shared modifier declarations reused across dilemmas: rejected for now; a lean is one line beside the dilemma it moves.
- Scoring a `decision` by delta instead of tiers: rejected, because the tiers carry authored lines, which an option score does not.
- A vetoed tier falling back toward neutral at run time: rejected in favour of a compile error, so an author sees the conflict.
- Re-weighing on every change while neutral: rejected; re-weighing follows evidence presented, which is what "asks for evidence" means to the player.

**Consequences.** The neutral tier answers presentations to the actor from anyone, of anything, since `Presented` has no presenter. The parser's dilemma diagnostics share one message format, so the block costs the browser module one formatting instantiation rather than one per message (D-141). Persuasion (P45-05) adds an appeal as a lean the player chooses, and drift (P45-04) moves the values the delta reads; neither needs a new tier rule.

**Review trigger:** a story needs tier boundaries other than 7 and 3, or a neutral character that answers only one presenter.

## D-147 A Browser Deck Links the Package Loader Only When It Embeds a Package (2026-11-21, status: accepted)

**Context.** P45-03 grew `bespoke-proofs.wasm` from 811,677 to 841,204 bytes, past D-141's review point of about 820 KB. Trimming the dilemma code itself saved 4,478 bytes. Stubbing each part showed the package loader is about 176 KB of the module, yet every proof deck embeds `.bespoke` source and compiles it in the browser (D-069). `WasmRuntime.load_program` chose between source and package by reading the program's magic bytes at run time, so the loader was always linked.

**Decision.** `load_program` takes the deck's program as a compile-time argument and checks the magic bytes at compile time. A module whose decks all embed source links only the compiler; a deck that embeds a package, such as a `-Dbundle` build or Lantern Watch, links only the loader. The maintainer approved the change on the P45-03 branch (2026-11-21). Behaviour is unchanged: a deck plays its program exactly as before.

**Alternatives:** keep the run-time check and accept the size, rejected because the cost was a loader no proof deck calls; split the proof module per proof, rejected as a larger change to the page build; compress the embedded module, rejected for the reasons in D-141.

**Consequences.** `bespoke-proofs.wasm` falls to 668,536 bytes and `bespoke.wasm` to 440,653 at this commit, giving D-141's page limit room for Phase 45 again. `load_program` can no longer load bytes chosen at run time; a future deck that accepts a player's own file needs a separate entry point that links the loader on purpose.

**Review trigger:** a browser feature loads a package chosen at run time, or the proof module nears 820 KB again.

## D-148 Drift Is Integer Points From Dilemma Outcomes, Capped Per Dilemma (2026-11-21, status: accepted)

**Context.** P45-04 asks that outcomes the player brings about shift a character's values over a long game, with integer-only drift (an accumulator per axis that moves the value one step at a threshold), bounded per dilemma, saved, and identical under replay and rewind. Open were what triggers drift, the threshold and bound, what happens at the range and red lines, and what a capped dilemma does with further points. The maintainer answered each (2026-11-21).

**Decision.**
1. A dilemma's `drifts <N> toward|away from <Axis> when|unless <Fact>` line adds N points (signed) to the actor's accumulator on that axis each time the fact rises, once the dilemma has first been weighed. A fact already true at the first weighing is not its outcome. N is 1 to 10, at most 8 lines, and the axis may be any declared axis, not only the two the dilemma weighs.
2. The threshold and bound are fixed: 5 points move the value one step, and one dilemma moves each axis at most 2 steps over the whole game, in either direction. (Update, 2026-11-23: these are now defaults, the axis's `drift step` and the dilemma's `drift cap`, D-183.)
3. A step past -10 or +10 is discarded and spends nothing from the bound; points are never banked past the range. Points from a dilemma whose bound is spent are dropped; between steps the accumulator holds -4 to 4. Red lines stay fixed (D-145): drift never adds or lifts one.
4. State is World facts on generated relations whose names hold a space, which no script name can: `<Axis> drift(Actor, points)`, `<Axis> drift steps(Dilemma, n)`, `DriftHolding(Dilemma, mask)` for the lines' edges, and the `DilemmaWeighed(Dilemma)` state. Save, rewind, branch restore, and replay therefore need nothing new, and the inspector shows them.
5. Drift on an axis the actor holds no value on starts from 0 and writes the value, so drift can give a character a value it did not have.
6. `.bspk` version 22 appends one drift group per dilemma after the version 21 records, so a version 21 package loads its dilemmas without drift.

**Alternatives:**
- An explicit `drift` statement in any routine: rejected by the maintainer; tying drift to the dilemma whose outcome it is makes the bound natural.
- Drift from the tier a dilemma chose, so acting on a value reinforces it: rejected; outcomes are what the player brings about, not the character's own choice.
- Declared thresholds or bounds per dilemma: rejected, for the same reason the tier boundaries are fixed (D-146).
- Banking points past the range: rejected, because a value pushed hard would then resist moving back in a way no player could see.

**Consequences.** The accumulator is shared by every dilemma that drifts the same axis, so points one dilemma leaves can complete another's step; the step is spent from the bound of the dilemma whose line crossed the threshold. A drift line watches its fact every tick, even before the first weighing, so its edge is ready when weighing happens.

**Review trigger:** a story needs drift from something other than a dilemma's outcomes, or a different threshold or bound.

## D-149 Persuasion Is an Appeal to a Learned Value, Spent by One Weighing (2026-11-21, status: accepted)

**Context.** P45-05 asks that the player choose which value to appeal to, adding a modifier to that axis, that a character's values are facts the player learns by watching and asking, and that learned values feed Holmesian hints (P44-01). Open were how an appeal is made, its size and lifetime, whether an appeal to an unknown value works, how a value becomes known, and how hints read it. The maintainer answered each (2026-11-21).

**Decision.**
1. An appeal is the engine frame `appeal to <value>` or `host.appeal(vm, compiled, actor, person, value)`, so a dialogue choice or a button can make the same appeal. A typed appeal addresses the first dilemma actor in the speaker's room whose open dilemma lists that value. Each axis is also an entity of its own name, and the typed-command scope includes every axis, so `appeal to mercy` and `ask Valerius about mercy` resolve anywhere.
2. A dilemma's `appeals <N> to <Axis>` lines, one per weighed axis and 1 to 10, say which values move it and how far. An accepted appeal records `PendingAppeal(Dilemma, Axis)`; the next weighing adds that line's points and forgets it. An appeal made while the dilemma waits in neutral weighs it again, as evidence does. A dilemma that has weighed to a final tier cannot be appealed to.
3. An appeal to a value the actor does not know is refused with "You don't know what moves them." and records nothing. An appeal no open dilemma lists is refused with "Nobody here would be moved by that.".
4. A value is known as `Knows(Player, "<Axis> of <Character>")`, an entity the compiler interns for each dilemma actor and weighed axis. The player learns it by watching (a weighing that lands outside neutral teaches everyone in the actor's room the axis it leaned toward) or by asking (a script's `TalksTo` handler remembers the fact).
5. An accepted appeal also records the set fact `Appealed(Character, Axis)` and fires `Appeals(Actor, Character, Axis)`. A hint need whose object is an axis and whose subject is a character, such as `met Appealed(Valerius, Mercy)`, is Holmesian only once the player knows `Mercy of Valerius`; before that the hint is Doylian.
6. `.bspk` version 23 appends one appeal group per dilemma; versions 1 through 22 load dilemmas that no appeal moves.

**Alternatives:**
- A script `appeal` statement: rejected by the maintainer in favour of a typed frame and a host call, which a script reaches through choices anyway.
- A fixed appeal size for any weighed axis: rejected, so an author can make one value easier to reach than another.
- An appeal that lasts until the dilemma re-arms: rejected; one appeal moves one weighing.
- Allowing appeals to unknown values: rejected, because learning the value is the puzzle.

**Consequences.** Watching needs a spatial system: a host without one teaches nothing by watching, and the script must teach by asking. The typed appeal names no person; two dilemma actors in one room who both list the value are resolved by declaration order. The generated value names (`Mercy of Valerius`) contain spaces, so a script names them quoted.

**Review trigger:** a game needs an appeal aimed at a named person in a crowded room, or appeals that persist.

## D-150 An Appeal May Name Any Value and the Weighed Axis It Moves (2026-11-21, status: accepted; amends D-149)

**Context.** P45-06's story, from the maintainer, has two appeals: to Valerius's Mercy and to his Loyalty to his men and the town. The bread dilemma weighs Justice against Mercy, and D-149 let an appeal name only one of the two weighed axes, so Loyalty could not be appealed to. The maintainer chose to let an appeal name its direction (2026-11-21).

**Decision.** `appeals <N> to <Value> toward <Axis>` lets an appeal to any declared value move the delta toward one of the two weighed axes; without `toward`, the value must be a weighed axis and the appeal leans toward it, as before. Each value has at most one appeal line, and a dilemma holds at most 4. Knowing the value is still `Knows(Player, "<Value> of <Character>")`, which the compiler interns for every appealed value. The `.bspk` version 23 appeal record already stores the appealed axis and signed points, so the package format does not change.

**Alternatives:** weigh Loyalty against Justice, rejected because Mercy could then not be appealed to; two dilemmas for one hearing, rejected as more script for the same choice.

**Consequences.** Watching still teaches only the two weighed axes, so a value outside them, such as Loyalty here, is learned by asking.

## D-151 Pixel Art in the Package Before 1.0, Then a Browser Studio (2026-11-21, status: accepted)

**Context.** Every room, person, and prop is drawn by code (`proofs/art.zig` against `Canvas` primitives), and the engine cannot draw an image. Era 2's goal is other developers making their own games, and they need their own art. The maintainer asked for an authoring studio in the spirit of classic adventure game editors: a place to make sprite sheets and backgrounds, lay out rooms, and map dialogue, not only to edit scripts (2026-11-21).

**Decision.** The maintainer chose, on 2026-11-21:
1. **Pixel art.** Images are low-resolution, indexed-palette pixel art, scaled by a whole-number factor to the 1280x720 frame (D-097).
2. **Images live in the package.** A game stays one self-contained file: image data is carried in `.bspk` like every other declaration, so D-019's reason for rejecting loose asset files (self-contained distribution, instant load) still holds.
3. **Draw and import.** Authors draw in the studio or import PNG files, which are converted to the palette format at build time. The runtime never decodes PNG.
4. **Order.** Image support lands before 1.0, so the 1.0 file format and language include it (Phase 46). The studio follows 1.0 (Phase 47).
5. **The studio is one browser page** on the existing Wasm engine, opening and saving through the browser's file picker.
6. **Scripts stay the source of truth.** Every studio editor reads and writes `.bespoke` text and image data that the CLI compiles unchanged. The Studio's own storage (the last project's handles and bytes, drafts, open tools, the autosave setting, and the last run's snapshot, all inside this browser) is a recoverable workspace, not the project, and nothing reaches a project file without Save (amended 2026-12-01, D-237). This is why the studio does not conflict with D-001's rejection of outside dialogue editors: what it writes is BeSpoke script, so it is still read against the fact table and rewound with the world.

**Alternatives:** a desktop studio on the SDL2 window, rejected because it needs a GUI toolkit written from scratch; true-colour art at 1280x720, rejected for package and page size (D-141) and for the look; import only, rejected because a first game should not need an outside paint program; the studio as part of 1.0, rejected so 1.0 is not held for a large tool.

**Consequences.** `.bspk` gains an image section and a new version with a compatibility fixture; the package loader treats image data as untrusted input. The canvas gains an image blit shared by desktop and browser, and the band check must measure image draws. Animation frames are presentation only and never enter simulation state, so replays and rewinds are unaffected. Palette size, the base resolution and scale, and the animation timing source are open (Q-019). Page budgets (D-141) apply to pages that embed art.

## D-152 Pixel Art Formats: One 256-Colour Palette, 320x180 at 4x, Animation in Display Frames (2026-11-21, status: accepted; answers Q-019)

**Context.** D-151 brings pixel art into the package and left three format choices open (Q-019). The maintainer chose all three on 2026-11-21.

**Decision.**
1. **Palette.** A game has one palette of up to 256 colours. Every image stores one byte per pixel as an index into it; index 0 is transparent. PNG import maps colours onto the game palette and refuses an image that would push it past 256.
2. **Resolution.** Game art is drawn at 320x180 and scaled 4x to the 1280x720 frame (D-097), so one art pixel is a 4x4 block. A backdrop is 320x180 (57,600 bytes before compression); sprites are any size within it. Text, the message band, the command bar, and the inspector stay at full frame resolution and are not part of the art.
3. **Animation clock.** An animation lists its frames and how many 60 Hz display frames each one shows (6 display frames is 10 fps). The host keeps the frame counter; it is never written to the world, saved, or rewound, so a walk cycle runs at the same speed at every tick rate (D-028). Goldens that hash animated frames fix the counter's value.

**Alternatives:** a palette per scene, rejected because a sprite must then fit every scene's palette; 16 colours per image, rejected as too limiting for shading; 640x360 at 2x, rejected for page size (about 230 KB per backdrop against the 1.25 MiB page budget, D-141); a per-game choice of resolution, rejected because it doubles the layouts the hit tests and band check must cover; animation timed in fractions of a tick, rejected because it ties walk speed to the clock setting.

**Consequences.** Art coordinates and world positions meet at the 4x scale, so hotspots and marks placed on art land on 4-pixel boundaries in the frame. A one-byte index fits every image the format allows. A page can carry many backdrops within its own 1.25 MiB budget (D-141); a page of large art still faces that limit, and compression is a later choice made against measured pages.

## D-153 The Package's Art Section: Raw Indexed Sheets With Fixed Limits (2026-11-21, status: accepted; P46-01)

**Context.** P46-01 puts D-152's art into `.bspk`. The package is untrusted input, so every count and size needs a bound the loader can check before it reads or allocates, and the section's shape is frozen at 1.0 (D-151).

**Decision.**
1. **One section, version 24.** `CompiledProgram.art` holds the palette and the images (`src/image.zig`). The section follows the version 23 appeal groups: a u16 colour count and RGB triples, a u32 image count, then each image's name, sheet width and height, frame width and height (u16 each), and one index byte per pixel, row by row. A program with no art writes six zero bytes. Versions 1 through 23 load with no art.
2. **A sheet is a grid of equal frames.** Frames read left to right, then top to bottom. A backdrop is a sheet of one 320x180 frame; the format has no separate kind, and P46-03 decides where a scene requires that size.
3. **Limits.** At most 256 colours and 1,024 images; a frame is 1 to 320 wide and 1 to 180 tall and divides its sheet exactly; a sheet is at most 2,048 on a side and 1,048,576 pixels; a name is 1 to 64 bytes of printable ASCII and unique. An image needs a palette of at least one colour, and every index is below the palette's length. Index 0 is transparent whatever colour the palette stores there.
4. **Names are text, not entities.** Art is presentation and never written to the world (D-151), so interning names would add entities no rule can use. This follows the score section (D-062).
5. **Raw bytes.** No compression in version 24; D-152 leaves compression to measured pages, and adding it later is a new package version.
6. **Named refusals.** The loader names the first field it finds wrong: `InvalidImagePalette`, `InvalidImageCount`, `InvalidImageName`, `InvalidImageSize`, or `InvalidImageIndex`; a short sheet ends the stream (`EndOfStream`). The writer runs the same validation, so a host cannot write a package the loader refuses.

**Alternatives:** a kind byte for backdrop or sprite, rejected as a second source of truth beside the frame size; a palette per image, ruled out by D-152; entity names, rejected under point 4; run-length encoding now, deferred under point 5; UTF-8 names, rejected because diagnostics and the inspector would need escaping for untrusted text.

**Consequences.** A 320x180 backdrop costs 57,600 bytes plus its header in the package and about 77 KB in a base64 page, so a page holds roughly a dozen within D-141's budget beside the current module. Scripts cannot declare art until P46-03; until then hosts and tests build it with `image.Art.dupe`. The checked-in v24 fixture was written through the Zig API for that reason.

## D-154 The Image Blit: One Canvas Call, Measured by What It Paints (2026-11-21, status: accepted; P46-02)

**Context.** P46-02 draws D-152's indexed art into the shared 1280x720 canvas (D-097), and the band check must measure it (D-124, P43-02). Scripts cannot attach art to scenes until P46-03, so something must call the blit in the meantime.

**Decision.**
1. **One call.** `Canvas.draw_image(palette, image, frame, x, y)` draws one frame with its top-left corner at a frame pixel. Each art pixel is a 4x4 block; index 0 writes nothing; palette colours are opaque, so a block replaces what is under it without blending. Clipping happens per block, so a sprite mostly off screen costs only its visible part. Desktop and browser share it because both draw on the canvas.
2. **Placement is the caller's.** The blit takes frame coordinates, not world coordinates or art cells, so a host can anchor a sprite on its hotspot (the image stage stands a lantern on its spot, centred). P46-03 decides the engine's own anchoring for declared art.
3. **Measured by the opaque bounds.** The probe records one rectangle per call: the bounding box of the pixels the frame painted, clipped to the canvas, under the current layer and the caller's `rect_name` (the image's name if none is set). A sprite's transparent margin is not art, so it neither fails the band nor counts against a scene's clearance. A backdrop drawn on the `.backdrop` layer may run behind the log, as drawn scenery does.
4. **Until P46-03, hosts call it from theme hooks.** `proofs/image_stage.zig` is a test fixture that draws its backdrop and prop this way in the render and Wasm goldens; it is not a published deck.
5. **Valid input is a precondition.** The blit asserts the frame index and each palette index rather than skipping them. Every package image has passed `Art.validate` (D-153); a host that builds an image by hand validates it the same way.

**Alternatives:** one probe rectangle per block, rejected because a backdrop alone would overflow the 2,048-entry probe; the sheet frame's full rectangle, rejected because transparent padding would fail sprites that paint clear of the band; blending palette colours with alpha, rejected because D-152's palette has none and index 0 is the only transparency.

**Consequences.** A sprite with one stray opaque pixel low in its frame is measured from that pixel. The blit is not reachable from any published deck yet, so `bespoke-proofs.wasm` did not grow. A scene that draws a backdrop image and the engine's neutral stage shows both, with marks and people on top, until P46-03 decides what declared art replaces.

## D-155 Art Declarations in Scripts: Inline Rows, Bound by Name, Animated by Display Frames (2026-11-21, status: accepted; P46-03)

**Context.** P46-03 lets a script name its images and attach them to scenes, people, and props. PNG import is P46-04, so the pixels need a source before it, and the syntax freezes at 1.0 (D-151). The maintainer chose three points on 2026-11-21: pixels written inline now, with files added in P46-04; walkways and resting mark discs hidden over a backdrop, with hover and target prompts kept; and sprites standing bottom-centre on their spot.

**Decision.**
1. **One palette block.** `palette:` gives each colour a quoted code of one or two characters, all the same width, and three numbers 0 to 255. The first line is `"<code>" transparent`, index 0. Colours are numbers because `#` begins a comment in BeSpoke, which ruled out the `#rrggbb` form first sketched.
2. **Images are rows of codes.** `image <Name> [frames <W>x<H>]:` with one quoted row per line. Without `frames` the image is one frame. Names are one word or a quoted name. Declarations may come in any order; the parser resolves them once the script is read and names the line of the first mistake.
3. **Bindings by name.** `backdrop: <Image>` belongs to the scene above it and must be one 320x180 frame. `sprite <Person or Prop>: <Image>` binds a cast member or prop, one sprite each. The program stores `Backdrop` and `Sprite` entries beside the images in `CompiledProgram.art`; `.bspk` version 25 appends them after the version 24 art section.
4. **Animations.** `idle` and four walks (`up`, `down`, `left`, `right`), each a list of frames with `for N` display frames (default 6, at most 600, at most 64 steps). A person walking toward the next mark on its path takes the walk for that direction by the larger world-axis distance, horizontal on a tie; a missing walk falls back to idle and a missing idle to frame 0. Frames are referred to by number; named frames were left out as surface 1.0 does not need.
5. **Declared art wins.** A scene's backdrop replaces the theme's scenery and hides walkways and resting mark discs; a sprite replaces the theme's or the engine's drawing of that person or prop. Sprites are label obstacles, and a person's name sits above the sprite.
6. **The clock is the host's.** `DisplayWindow.animation_clock` counts shown frames: a window on screen adds one per present, the browser page sets it from elapsed time through `wasm_set_animation_clock`, and offscreen windows leave it where a test puts it. It is never written to the world.
7. **Art words are not keywords.** `palette`, `image`, `sprite`, and `backdrop` start a declaration only when followed by a colon or a name on the same line, so existing scripts that use them as names are unchanged.

**Alternatives:** PNG files read by the compiler now, rejected because the browser and check paths have no file access and P46-04 owns the decoder; a `kind` for backdrops, rejected as in D-153; per-step durations required, rejected because most animations use one rate; animation by tick, ruled out by D-152.

**Consequences.** A 320x180 backdrop is about 58 KB of script text; P46-04's import keeps large art in files. `bespoke-proofs.wasm` grew from 690,109 to 720,304 bytes with the parser and renderer code. The image stage (`proofs/image_stage.zig`) now declares its art in its script, which moved its P46-02 golden lines, and its replay lines pin the walk animation.

## D-156 PNG Import: Exact Colours, Opaque or Transparent, Read Only by the Command Line (2026-11-21, status: accepted; P46-04)

**Context.** D-151 has authors import PNG files, converted at build time, with the runtime never decoding PNG; D-152 maps colours onto the one game palette and refuses an image that would push it past 256; D-008 keeps the core free of outside dependencies. The maintainer chose on 2026-11-21 (in P46-03's questions) inline rows first and files in P46-04, with the importer able to write inline blocks.

**Decision.**
1. **A small decoder on std's inflate.** `src/png.zig` reads indexed and grey PNGs at 1, 2, 4, or 8 bits and grey-alpha, RGB, and RGBA at 8 bits, with `tRNS` transparency. It refuses 16-bit channels and interlacing by name rather than reducing them, since either could change a drawn pixel, and refuses unknown critical chunks. Limits: a 4 MiB file and the sheet limits of D-153, checked from the header before allocation; inflate fills a buffer of exactly the implied size.
2. **Exact colours, binary alpha.** Alpha 0 is index 0; alpha 255 reuses the palette entry of the same colour or appends one; any other alpha is refused with the pixel's position, because the palette has no alpha. No quantizing or nearest-colour matching: art is mapped as drawn or refused.
3. **Two routes.** `bespoke import` prints an inline block with codes (letters and digits first, `.` for transparent, two characters past 94 colours), reusing a script's codes with `--script`. `image X from "file.png"` compiles a file directly; colours it adds have no code.
4. **Files only on the command line.** `compile_source_with` and `check_source_with` take a `FileSource`; the runner passes one reading the script's own folder (relative paths with `/` and no `..`), and every other caller passes none, which turns `from` into a diagnostic naming `bespoke import`. The freestanding build compiles the decode path out, so the browser module carries no PNG code.

**Alternatives:** nearest-colour quantizing, rejected because it changes art silently; treating alpha under 128 as transparent, rejected for the same reason; reading files anywhere the process can, rejected because a script is untrusted input; an outside PNG library, ruled out by D-008.

**Consequences.** `bespoke-proofs.wasm` grew 2 KB (messages), not the 25 KB the decoder costs natively. A browser page cannot compile a script that uses `from`; such a game ships its package or its imported rows. PNG input has two fuzz harnesses, one that re-seals chunk CRCs so mutations reach inflate and the filters.

## D-157 Standalone Pages Get a 2 MiB Budget for Pixel Art (2026-11-21, status: accepted, amended by D-159; amends D-141; P46-05)

**Context.** The Lamplighter's Round (P46-05) is the first published deck that loads a package, and the first with imported art. Its 122,773-byte package and the package loader, which no deck had reached before (about 199 KB), took `bespoke-proofs.wasm` from 722,358 to 1,044,462 bytes and every proof page to about 1.41 MB, past D-141's 1.25 MiB. D-141's review asked to shrink the runtime or change the embedding rather than raise the limit again. The maintainer first chose a separate module for the pixel-art page, then, on 2026-11-21, raised the page budget to 2 MB "now that we have graphics involved", which makes the separate module unnecessary.

**Decision.** `standalonePageBytes` is 2 MiB (2,097,152). Every proof page keeps embedding the one shared proof module, as D-086 and D-141 had it. The showcase page limit (1.25 MiB) and the 1 MiB module limit (D-067's tripwire) are unchanged.

**Alternatives:** a separate module for the pixel-art page, chosen first and set aside once the budget rose, because it adds a second module to build, test, and smoke for one page; inline rows in the shared module, rejected because it drops the package path the proof exists to show; compressing the art now, deferred as D-152 left it, because it would not remove the loader code.

**Consequences.** Every proof page carries the Lamplighter's art and the loader, about 430 KB of base64 the other decks do not use. The module stands 4,114 bytes under its 1 MiB limit, so the next growth of `bespoke-proofs.wasm` fails that check: before then, the maintainer chooses between a separate module for art-heavy decks, art compression, or a higher module limit.

## D-158 Props Click Where They Are Drawn: Areas on the Art, Sprites by Their Frame (2026-11-21, status: accepted; P46-05)

**Context.** The first hand-play of The Lamplighter's Round (2026-11-21) found that a person drawn as a 96-pixel sprite was clicked and highlighted only at the disc at their feet, which read as a mark, and that the shop window and door painted on the backdrop could not be clicked at all. The maintainer asked that a click anywhere on the window, the door, Hobb, or the lamp act on it, "like a real game".

**Decision.**
1. **Areas.** `area <Prop>: x y w h` gives a prop a rectangle in art pixels on the art (inside 320x180, at least 1x1, one per prop, for a prop some scene lists). A click anywhere inside acts on the prop, the hover prompt sits above it (the rectangle itself is drawn only with the debug overlay, as a layout aid, by the maintainer's preference after the second hand-play), a walk to the prop aims for the mark nearest the rectangle's foot (desktop and browser alike), and a prop with an area and no sprite or theme drawing draws nothing of its own. A theme may draw inside an area, as the Lamplighter's lamps do. `CompiledProgram.art.areas`; `.bspk` version 26.
2. **Sprites by their frame.** A person or prop drawn as a declared sprite is clicked anywhere in its frame, as well as at the disc on its spot; the frame's outline, like an area's, shows only with the debug overlay. `renderer.sprite_box` gives the box drawing, hit tests, and outlines share; `hit_test_actor` and `hit_test_hotspot` take the art.
3. **Marks stay marks.** Marks are where people stand and walk. A painted door is a prop with an area; the mark in front of it has its own name.

**Alternatives:** per-pixel hit tests on sprites, rejected for now because a transparent gap inside a figure would swallow clicks; areas in world units, rejected because art and world meet only at the 4x scale (D-152) and authors draw in art pixels; enlarging every disc, rejected because discs overlap on a crowded stage.

**Consequences.** Areas are another declaration the studio's room editor writes (P47-03). Image-stage browser frames moved where a hovered sprite lost its ring. The area and hit-test code took `bespoke-proofs.wasm` past its 1 MiB limit, the case D-157 foresaw; D-159 raised the limit.

## D-159 The Wasm Module Limit Is 1.5 MiB (2026-11-21, status: accepted; amends D-067, D-141, D-157)

**Context.** D-158's areas and sprite-frame hit tests took `bespoke-proofs.wasm` to 1,052,988 bytes, 4,412 over the 1 MiB module limit that D-141 kept as D-067's tripwire and D-157 said would fail next. The maintainer chose on 2026-11-21 to raise it.

**Decision.** `wasmModuleBytes` is 1.5 MiB (1,572,864). A 1.5 MiB module is 2 MiB as base64, so the 2 MiB page budget (D-157) remains the binding limit for a page and the module limit stays a tripwire just under it.

**Alternatives:** a separate module for the pixel-art page, which would bring the shared module back to about 730 KB; compressing art (a new package version), which shrinks the package but not the loader code.

**Consequences.** The proof module has about 520 KB of room. Every page still carries the Lamplighter's art and the package loader. Revisit with measured pages when a second art-heavy deck arrives.

## D-160 Handlers With One Signature Run in Source Order, Each Guard Falling Through to the Next (2026-11-22, status: accepted; answers Q-020, amends D-072)

**Context.** Q-020: `cue_handler_entries` keys one handler per signature, so a second `on cue` with the same signature replaces the first with no diagnostic, and a package compiled from such a script refuses to load (`InvalidCueGuard`). Authors write guarded alternatives as separate handlers, as the Lamplighter's first script did. 1.0 freezes the language, so the rule is settled before it.

**Decision.** The maintainer chose ordered fall-through on 2026-11-22.
1. Every handler of a signature is kept, in source order. `select_cue_handler` tries them in that order; a handler whose guard fails is skipped and the next one with the same signature is tried, and only when all of them decline does the search move to the next broader signature form (D-072).
2. A handler that follows an unguarded handler of the same signature can never run, and is a compile error naming both lines.
3. The package stores each signature's handlers as an ordered list in a new package version; older versions load as one handler per signature, which is how they behaved.

**Alternatives:** make a repeated signature a compile error (no format change; authors nest `if` lines in one handler); keep last-wins and diagnose only a handler that can never run.

**Consequences.** Guarded alternatives read as written. One cue can now run at most one handler, as before. Built by P48-01 (2026-11-22): `CompiledProgram.cue_handler_chain` maps each handler to the next of its signature, `cue_handler_entries` still names the first, `select_cue_handler` walks the chain before the broader forms, and `.bspk` version 27 appends the links (`InvalidCueChain` refuses a bad one).

## D-161 Case Decides Role: Capitalised Names Are Things, Lowercase Names Are Bound Variables (2026-11-22, status: accepted; P48-02, amends D-037, D-072)

**Context.** P48-02 asked what a lowercase cue parameter means in a handler body: the `where` guard binds it (D-072), but the body read it as an entity name, so `remember CharmedBy(target, Bard)` wrote about an entity called `target`. Answering that needs a case rule. Names were case-sensitive, and case carried meaning only in cue parameters and `when` patterns, where a lowercase name is a variable (D-037); everywhere else a lowercase name was silently an entity (`entity hero` was legal, and `remember Holds(Hero, sword)` interned `sword`). Separately, `now Lamp is lit` and `Lit(Lamp)` were two relations, so `if Lit(Lamp)` was false after `now Lamp is lit` (observed 2026-11-22 with `bespoke run`).

**Decision.** The maintainer chose on 2026-11-22:
1. Names are case-sensitive, and the first letter decides the role. A name that starts with a capital letter is a thing: an entity, relation, routine, scene, or other declared name. A name that starts with a lowercase letter in an argument position is a variable and must be bound; an unbound one is a compile error whose help suggests the capitalised name. Declaring a thing with a lowercase name (`entity hero`) is an error. `_` stays the wildcard; numbers and values are unchanged.
2. A cue handler body sees its parameters: a lowercase parameter, and any variable its `where` guard binds, read in the body as the entity the cue was fired with (or the guard matched).
3. A state word after `is` names the relation with its first letter capitalised: `now Lamp is lit`, `Lamp is lit`, and `when Lamp is lit` use `Lit`, the same relation as `Lit(Lamp)`.
4. A variable used in a `when` rule body is a compile error for now. Binding it later adds meaning to scripts that do not compile today, so it can follow 1.0 without breaking any.

**Alternatives:** bind only the names a handler declares and keep every other name an entity whatever its case (a typo still creates an entity); case-insensitive names with a sigil such as `?item` for variables (breaks every script's variables); keep state words and capitalised relations distinct; bind `when` bodies now.

**Consequences.** A script's meaning no longer depends on whether a lowercase word happens to be declared. Scripts with lowercase entity or relation names stop compiling and must be capitalised. A handler fiber carries its bindings, so saves carry them too. Proof goldens that print state relation names may move; each move is called out in review.

## D-162 A Save Names the Build That Wrote It; an Author Declares Which Patches Keep Saves, and Routines Restart (2026-11-22, status: accepted; answers Q-021)

**Context.** Q-021: a `.sav` held raw entity and relation ids, fiber bytecode positions, and stacks, and nothing about the program that wrote it, so a patched build loaded old saves unchecked. Peter Spicer's review (2026-11-22): whether a save survives an update is the author's call, because no algorithm can tell a logic fix from a change of meaning (a corollary of Rice's theorem); the save should record its program and refuse by default; studios such as Wadjet Eye Games have shipped save-compatible bug fixes, but as the exception; snapshots and branch worlds belong only to the world iteration they came from, as Inform's blessed skeins are invalidated by a change of logic; and identity is the entity, not its representation, so a rename cannot be inferred to be the same thing.

**Decision.** The maintainer chose on 2026-11-22:
1. Every save records a fingerprint of the compiled program and the script's declared save version (`save version N`, 1 when absent).
2. A save loads when its fingerprint matches. When only its save version matches, the author has declared the patch compatible: facts load with entities and relations remapped by name, and every routine restarts from its beginning, since a bytecode position from another build means nothing. Otherwise the load is refused with a message naming both versions.
3. Rewind snapshots and branch worlds never cross a program change.
4. The engine infers nothing about renames: a renamed entity is a new entity unless an author-written migration says otherwise, which may follow 1.0.

**Alternatives:** declared resume points in routines; cross-version loads only from saves with no routine mid-flight; a host or build setting instead of a script line.

**Consequences.** Routines that should survive a patch pick up from facts. The save format gains a version (the fingerprint and save version). P48-08 builds it.

## D-163 Script Names Stay ASCII; What Players Read Is Separate Unicode Text, and Engine Sentences Are Whole Templates (2026-11-22, status: accepted; answers Q-022 in part)

**Context.** Q-022: one name served as identifier, on-screen name, and command word, and only a lowercase ASCII first letter writes a variable (D-161). Peter Spicer's review (2026-11-22): restricting source names is acceptable as long as what the player sees is clean Unicode, and dialogue is commonly kept outside the source; internal relational state should not reflect its external representation; and phrases compounded from names and counts ("you need x more y") break in languages whose nouns change with number in patterns English lacks. The engine wrote English sentences itself: `Look in the {room}.` and `You need the {thing}.` in hints.

**Decision.** The maintainer chose on 2026-11-22:
1. Identifiers stay ASCII, and D-161's lowercase ASCII variable rule stands; no case-independent variable marker.
2. What a player reads of an entity is separable from its identifier and may be any UTF-8 text; an entity with no display name keeps today's derived one (D-093).
3. Every sentence the engine writes for a player is a whole-sentence template in a table a game may replace per language, with one placeholder per name and no counts, plurals, or articles composed by the engine. The built-in table is English.
4. `alias` phrases stay command vocabulary and do not feed display or hint text.

**Alternatives:** keep built-in English and defer translation past 1.0; one `alias` declaration feeding screen, commands, and hints (Peter warned against compounding).

**Consequences.** Hint wording becomes data a game can replace without changing what a hint means. Still open from Q-022: refusing names that differ only in case. P48-09 builds it.

## D-164 Engine Bookkeeping Moves to a Namespace Scripts Cannot Type; an Author's Own Declaration Wins Over a Later Engine Name (2026-11-22, status: accepted; answers Q-023)

**Context.** Q-023: about two dozen engine relations used ordinary capitalised names, so a script could share one unknowingly, and each later engine feature would add to the list. Peter Spicer's review (2026-11-22): put pure bookkeeping authors have little reason to touch in such a namespace, and leave authors who extend the core to namespace their own; namespacing added late is painful; a game declaring the engine version it targets, as Windows serves API versions, works but makes the runner much more complex; and the State drawer's separation should be configurable for debug and build environments.

**Decision.** The maintainer chose on 2026-11-22:
1. Pure bookkeeping relations (decision, dilemma, drift, appeal, agenda, evidence, grid seeding, and score state) take a reserved prefix no script identifier can spell, as path initialisers already do (`#path:`).
2. Relations scripts are meant to read or write (`Knows`, `Believes`, `Rejects`, `Presented`, `Chose`, `PathActive`, the grid cell states, `ConvergenceReady`, `LoopClosed`) are documented as reserved words with fixed meanings.
3. When a script declares a relation that a later engine release also names, the script's declaration wins and the compiler warns that the engine feature of that name is off for this game. No target-version tracking.
4. The State drawer and debug console show engine relations apart from the author's, with the separation configurable.

**Alternatives:** target-version gating; documenting a prefix convention for authors and nothing more.

**Consequences.** Renaming bookkeeping changes fact names, so final digests in goldens move once. P48-10 builds it.

## D-165 What an Entity Looks Like Is a Fact, and a Sprite May Carry Attached Parts (2026-11-22, status: accepted; answers Q-024 in part)

**Context.** Q-024: only walking changed a sprite's frame, so art that followed the story (the Lamplighter's lit lamp) needed a Zig theme, which Phase 47's authors will not write. Peter Spicer's review (2026-11-22): look to how classic adventures rigged art, where a hero's walk had a headless body frame and separate head frames so the head could turn toward whoever spoke; give an object a primary sprite with attached sub-sprites, each of whose state can depend on world state (night versions of both body and head); follow the relational model, an entity with a sprite attaching a second entity at an offset; and prefer a concept that needs no significant new grammar.

**Decision.** The maintainer chose on 2026-11-22:
1. Which image an entity shows is a fact: a reserved property relation, written and forgotten like any other, so `now` and `remember` switch a lamp to its lit image and saves, rewinds, and branches carry it. With no such fact the entity shows its declared sprite.
2. Animations belong to an image, so switching images switches its idle and walks.
3. A part is its own entity attached to another at an offset in art pixels; it is drawn with its host, has its own appearance fact and facing, and is clicked as its host.

**Alternatives:** `when` lines under each sprite choosing frames; leaving fact-driven art to host themes until after 1.0.

**Consequences.** The Lamplighter's lamp theme can become script. The reserved relation joins D-164's documented list. P48-11 builds it.

## D-166 Art Is True Colour, Compressed in the Package; a Palette Is an Optional Style Rule (2026-11-22, status: accepted; answers Q-024 in part, amends D-152, D-153, D-156)

**Context.** D-152 set one 256-colour palette per game, and packages stored indexed pixels raw (the Lamplighter's two rooms are 125,943 bytes inside a module every page carries). Peter Spicer's review (2026-11-22): one palette per game was not the norm even in the classic era, when games used scene palettes sharing a range with sprites; a 256-colour limit is worth imposing only when an author wants it for style; compressed art was standard practice then; PNG is the easy way in, since authors draw in dedicated tools; run-time PNG decoding is cheap; and QOI is a reasonable fallback.

**Decision.** The maintainer chose on 2026-11-22:
1. Pixels are full colour with binary alpha. A script may still declare `palette:`, and then every colour must come from it, as a style rule.
2. Packages store art compressed with a QOI-style codec: a small decoder, fast, and well suited to flat pixel art.
3. PNG stays the authoring input, decoded at build time (D-156); the browser module carries the small codec, not a PNG decoder.

**Alternatives:** per-scene 256-colour palettes; storing PNG bytes and the 25 KB decoder in the browser module; deflating raw pixels.

**Consequences.** A package format version replaces indexed art; existing indexed packages keep loading. The art limits of D-153 are restated for true colour. P48-12 builds it.

## D-167 Behaviour Numbers Are Author-Tunable Defaults; Sanity Ceilings Are Overridable Under a Fixed Safety Cap (2026-11-22, status: accepted; answers Q-025 in part)

**Context.** Q-025: behaviour numbers (axis range, tiers at 7 and 3, drift 5 points a step and 2 steps a dilemma) and capacity ceilings were engine constants with no promise attached. Peter Spicer's review (2026-11-22): anything behavioural should be tunable by the author, per axis, with today's values as defaults, and engine changes to defaults belong in upgrade guides; a capacity ceiling that is only a sanity check should be a default the author must consciously override, while a real engine limit is a hard cap now that may grow, and breaching it fails compilation.

**Decision.** The maintainer chose on 2026-11-22:
1. Dilemma tiers and drift become settings per axis (and where it makes sense per dilemma), defaulting to today's values; a change to a default is a documented upgrade note.
2. Sanity ceilings (goals, needs, decisions, dilemmas, options, axes, spells, words) are defaults a script raises explicitly with a declaration such as `limit decisions 64`. The package loader keeps a much higher fixed ceiling as its bound on untrusted input.
3. Structural limits stay hard compile errors: three cue parameters, eight guard variables, and the three generated hint tiers.

**Alternatives:** raising every ceiling and keeping them fixed.

**Consequences.** Still open from Q-025: whether authored hints may add tiers beyond the generated three (Peter: if a fourth tier is presentational it should be adjustable), and what a game with several spellbooks looks like (`host.cast` names a spell, not a book). P48-13 builds the rest.

## D-168 Rewind and Load Restore Everything, Dice Included; the Seed Belongs to the Run, and a Branch Rolls Its Own (2026-11-22, status: accepted, point 1 amended by D-360; answers Q-026)

**Context.** Q-026: `roll` drew from one generator per VM, seeded 42 at VM creation and never saved or snapshotted, and `host.Timeline` snapshots held the world and temporal envelope but not fibers, so a rewind stepped facts back while routines carried on and the same action could roll differently. Peter Spicer's review (2026-11-22): the question is what the player expects and what the randomness is for, real risk or variety; a player who rewinds to escape bad luck expects a fresh roll, while rewinding to escape a used-up object points to a design problem; a load or rewind should restore routines exactly, since a guard moved by the restore can soft-lock a game that was winnable when saved, and players expect the exact world they left; a game does not seed, it asks for a roll, and the save keeps the seed and generator state and reuses them on reload, with a seed override at start for test suites; and a branch world takes its own source of randomness, the future never affecting the present, with its outcome kept in the saved state so a save can be audited for whether the branch became canonical.

**Decision.** The maintainer chose on 2026-11-22:
1. A rewind restores the world, every fiber, and the generator, so the same action after a rewind rolls the same. A script whose dice are for variety declares that rewinds reroll.
2. A load from the same build restores the same (D-162 governs loads across builds).
3. Scripts never set a seed. A save records the seed and the generator's state and continues from them; a host or command-line option may set the seed when a run starts.
4. A branch world draws from a generator of its own, and its outcome is kept in the saved state.

**Alternatives:** fresh rolls after a rewind with an author lock; requiring every script that rolls to choose.

**Consequences.** Snapshots grow by the VM's fibers and the generator; saves gain the seed and generator state, a save format change folded into P48-08's. P48-14 builds it.

## D-169 A Game May Span Files: Includes Expand in Place, Once, From the Main Script's Folder (2026-11-22, status: accepted; answers Q-027 in part)

**Context.** Q-027: a game was one file, and D-160 made source order part of a handler's meaning, so splitting a game needed an order rule. Peter Spicer's review (2026-11-22): support it for organisation, a common folder plus one per act keeping code and art together, which also supports modding; a main script at the top level declares what is global and includes the rest; resolve each include at parse time as if the file were pasted at that point; and ignore a second inclusion of the same file.

**Decision.** The maintainer chose on 2026-11-22:
1. `include "<path>"` expands the named file at that point at parse time; a file already included is skipped.
2. Every include path, and every art path inside an included file, is relative to the main script's folder, uses `/`, and has no `..` (as D-156 rules for PNGs).
3. Source order, for D-160 and everywhere else, is the order after expansion.
4. Diagnostics name the included file and its line.

**Alternatives:** paths relative to the including file.

**Consequences.** Only command-line compiles read included files; a package holds the expanded program, so browsers and hosts are unaffected. Still open from Q-027: how often a bound `when` body fires, whether mods may add handlers to a base game's cues, and a reference test suite for D-160 and D-161. P48-15 builds the include rule.

## D-170 A `when` Rule Fires Once; `when each` Fires per Matching Row and Binds It (2026-11-22, status: accepted; answers Q-027 in part, amends D-161)

**Context.** D-161 refused a `when` body that reads its trigger's variables, leaving binding for later. A rule keeps one on/off flag (saved as one byte), so `when Holds(who, Sword):` fires once however many rows match, and a fire-once body would have no single row to read. Peter Spicer's review (2026-11-22): handle both, since whether every match matters depends on the situation; firing once is the natural default.

**Decision.** The maintainer chose on 2026-11-22:
1. `when <trigger>:` fires once when the trigger first holds, as now, and its body still cannot read the trigger's variables.
2. `when each <trigger>:` fires once for each matching row as it starts to hold, and its body reads that row's variables as a cue handler reads its parameters (D-161). Each row's flag is saved state.

**Alternatives:** binding the fire-once body to the first match in fact-table order, which would make an implementation detail part of the language.

**Consequences.** The once form stays exactly as shipped. `each` rules add per-binding flags to the save, folded into P48-08's save format. P48-16 builds it.

## D-171 BeSpoke 1.0 Has No Mod System; Includes Stay the Author's (2026-11-22, status: accepted; answers Q-027 in part)

**Context.** Q-027 asked whether a mod may add a handler for a cue the base game handles, which D-160's fall-through would make possible. Peter Spicer's review (2026-11-22): a story should set its own load order with mods applied on top; mods need more than fall-through: to replace a handler outright, to add behaviour before or after it, or to replace it while still calling the original, as a subclass calls its parent; and what mods are for should be settled before what they may do.

**Decision.** The maintainer chose on 2026-11-22: 1.0 defines no mod mechanism. `include` (D-169) is the author's own organisation, and D-160's fall-through is not a mod hook. Peter's four needs (load order on top of the story's, replace, before and after, call the original) are the brief for a later design, which can arrive in 1.x without changing any 1.0 game.

**Alternatives:** data-only mods in 1.0; designing handler hooks before the freeze.

**Consequences.** Nothing to build for 1.0.

## D-172 Packages Are Tagged Sections Marked Required or Optional; 1.0 Reads Its Own Format, and 0.x Packages Are Converted (2026-11-22, status: accepted; answers Q-028 in part, amends D-106; its required and optional flags replaced by D-394)

**Context.** Q-028: `.bspk` versions 16 to 28 were each a fixed-order append, a reader refused any newer version, and 1.0 would have carried every 0.x version in every browser page. Peter Spicer's review (2026-11-22): skipping unknown sections is safe only where a partial reading is still a valid outcome, so some blocks may be an acceptable loss and others required (key art required, a later lip-sync feature optional); shipping the interpreter with the game makes most of this moot, provided a newer interpreter still runs an older game; the real question is whether 1.0 reads pre-1.0 formats or only its own, and whether 1.1 reads 1.0; and a web build, shipped with its game, should carry only the interpreter features that game needs, while standalone downloads carry everything.

**Decision.** The maintainer chose on 2026-11-22:
1. From 1.0 a package is a header followed by sections, each with a tag, a length, and a required flag. A reader refuses a package with an unknown required section and skips an unknown optional one.
2. 1.0 reads the 1.0 format only. `bespoke upgrade` converts a 0.x package (versions 1 to 28) to it; the 0.x fixtures stay as the converter's inputs.
3. Every 1.x reader loads every earlier 1.x package.
4. A web build links only the loader code its game's sections need (extending D-147); a standalone build links all of it.

**Alternatives:** fixed versions as before; reading every 0.x version forever.

**Consequences.** `COMPATIBILITY.md` is rewritten around sections. Still open from Q-028: whether the `wasm_*` exports are supported, `host` entry points for hints, decisions, and dilemmas, and whether 1.0 reads 0.x saves. P48-17 builds the format.

## D-173 A Conformance Suite of Scripts Defines What the 1.0 Language Does (2026-11-22, status: accepted; answers Q-027)

**Context.** Q-027 asked whether D-160 and D-161 need a reference suite apart from the proofs, so a second implementation could show it agrees. The studio compiles with the engine's own compiler (P47-01), so no second implementation of the rules is planned; the editor grammar (Phase 40) mirrors only the lexer. The frozen rules were pinned by Zig unit tests that call internals such as `select_cue_handler` and `cue_handler_chain`, which a refactor would change along with the code.

**Decision.** The maintainer agreed on 2026-11-22:
1. `tests/conformance/` holds one directory per frozen rule: each case is a `.bespoke` script and its expected result, citing the spec section and decision it pins, run through the stock CLI by `zig build test-conformance`.
2. A valid case expects its final facts and selected events; a headless transcript line is expected only where speech is what the case tests, since D-163 makes engine sentences replaceable.
3. An invalid case expects its error kind, line, and column. The 1.0 promise covers a diagnostic's kind and position, not its wording, so messages may improve in 1.x.
4. The suite covers every rule 1.0 freezes. It lands right after P48-04, and each later Phase 48 item adds the cases for what it builds.

**Alternatives:** keeping the Zig unit tests as the only definition; matching transcripts throughout.

**Consequences.** `script_spec.md`'s coverage table gains a conformance column. P48-18 builds it.

## D-174 1.0 Keeps No Compatibility With 0.x Files (2026-11-22, status: accepted; answers Q-028 in part, amends D-106, D-172)

**Context.** D-106 and `COMPATIBILITY.md` kept every package and save version loadable, and D-172 planned a `bespoke upgrade` converter for 0.x packages. The maintainer, 2026-11-22: pre-1.0 compatibility is a non-issue, because nobody has produced a game with the engine yet, its own team included.

**Decision.** 1.0 reads only the 1.0 package format and the 1.0 save format. It neither loads nor converts 0.x packages or saves, and `bespoke upgrade` is dropped from D-172. The 1.x promise (D-172, point 3) starts at 1.0.

**Consequences.** When P48-17 lands, the 0.x compatibility fixtures and the loader paths for versions 1 to 28 retire to `docs/archive/` history rather than staying as tests, and `COMPATIBILITY.md` starts its tables at 1.0. Until then the current reader and fixtures stay as they are.

## D-175 The Browser Exports a Generated Project Uses Are Supported; Scripts Never See Their Platform (2026-11-22, status: accepted; answers Q-028 in part)

**Context.** Q-028 asked whether the browser module's `wasm_*` exports are an API. The module exports 25. The page and smoke test that `bespoke init` generates use 15 (`wasm_init`, `wasm_step_tick`, `wasm_get_tick`, `wasm_get_fact_count`, `wasm_render_frame`, `wasm_framebuffer_ptr`, `wasm_framebuffer_len`, `wasm_on_pointer_down`, `wasm_on_pointer_move`, `wasm_on_right_click`, `wasm_on_key_down`, `wasm_on_char`, `wasm_command_bar_focused`, `wasm_audio_render`, `wasm_audio_sample_rate`); proof pages use 8 more, and 3 are used by neither. Peter Spicer's review (2026-11-22): by Hyrum's Law what starter projects already depend on is part of the contract, intended or not; and game code should not depend on its runtime, except for progressive enhancement gated on features ("does it support this") rather than on the platform ("is it the browser").

**Decision.** The maintainer chose on 2026-11-22:
1. The 15 exports a generated project uses are supported: listed in `API.md` and pinned by a test against the generated page.
2. The other 10 are internal and documented as such; proof pages may keep using them.
3. A script never learns which platform runs it. A capability that differs by platform reaches scripts, if ever, as a feature fact, never as a platform name.

**Alternatives:** supporting all 25; a supported JavaScript wrapper with the raw exports internal.

**Consequences.** Renaming or removing one of the 15 is a breaking change from 1.0. P48-04 lists them.

## D-176 Every Feature a Script Declares Has One Supported Question a Front End Can Ask (2026-11-22, status: accepted; answers Q-028)

**Context.** Q-028 asked whether hints, decisions, and dilemmas need `host` entry points, since hosts read `compiled.goals.items` and `compiled.red_lines.items`, tables `API.md` calls internal, and `hint`, `value`, and `dilemma` were not supported names at all. The browser module exports no hint query, so no browser player can ask for a hint. The question as first written was about Zig signatures; the maintainer settled its plain form: should every declared feature be reachable from any front end (desktop window, browser page, the studio) through one documented door?

**Decision.** The maintainer chose on 2026-11-22: yes. `host` gains one supported call per declared feature, alongside `present`, `appeal`, and `cast`: the hint for an actor at a tier, a decision's chosen option and stage, a dilemma's stage and outcome, and a character's known value. None takes a `CompiledProgram` table. The browser module gains matching exports, including a hint key on the stock page.

**Alternatives:** asking the reviewer the reworded question first.

**Consequences.** The `hint`, `value`, and `dilemma` namespaces stay internal except the result types the new calls return. P48-19 builds the calls and exports; P48-04 lists them.

## D-177 Case-Only Twins Are Refused; 320x180 Holds for 1.x; Authored Hints May Have More Tiers; One Spellbook Is the Boundary (2026-11-22, status: accepted; answers the rest of Q-022, Q-024, and Q-025)

**Context.** Four sub-questions stayed open after D-163, D-166, and D-167. Peter Spicer's review (2026-11-22): he leaned towards case-insensitive names, asking what refusing case-only twins would get, and noted that languages differ (some even treat variables and functions differently); 320x180 is a sensible promise for 1.x, with freer graphics a 2.0 feature; a published adventure has puzzles with six or seven authored hint tiers shown in one interface however many are revealed, so three looked like a sanity valve rather than a limit; and several spellbooks would only suit a game spanning several magic systems, which is probably too big to be one game, so one book is a logical boundary, and if books ever multiplied a spell name should be unique across them so the player casts a spell without caring which book holds it.

**Decision.** The maintainer chose on 2026-11-22:
1. Names stay case-sensitive (D-161), and a name that differs from an existing one only in case (`LAMP` beside `Lamp`) is a compile error whose help names the existing spelling. Refusing catches the typo that would silently make a second entity and keeps one spelling per thing in saves, packages, and debug output; script spelling never reaches players (D-163).
2. Art resolution is 320x180 drawn at 4x for all of 1.x; another resolution is a 2.0 change.
3. Authored hints may declare tiers beyond the three generated ones, shown through the same interface; their ceiling is a sanity ceiling under D-167. The three generated tiers (room, thing, relation) stay structural.
4. A game has one spellbook. `MAX_BOOKS` stays 1 as a design boundary, not a sanity ceiling; a later multi-book design would need spell names unique across books.

**Alternatives:** case-insensitive names matched by ASCII folding with the first declared spelling kept, which would make names case-insensitive except for the first letter's role under D-161.

**Consequences.** `COMPATIBILITY.md` states the resolution promise when P48-17 rewrites it. P48-20 builds the case check; P48-13 lets authored hints exceed three tiers.

## D-178 A Relation's Object Is Always an Entity or Always a Number (2026-11-22, status: accepted; P48-08, refines D-162)

**Context.** D-162 reloads facts by name when an author declares a patch save-compatible. A fact's object slot is a raw `u32`, an entity in `Holds(Cask, Coin)` and a count in `Clue(Diary, 3)`, and nothing recorded which, so a loader could not know what to translate. A scan on 2026-11-22 of every checked-in script and embedded test script found 68 relations with an object, each used one way only, apart from `Lit` in two engine unit tests.

**Decision.** The maintainer chose on 2026-11-22: each relation's object kind is fixed. The compiler infers it from how the script writes and tests the relation (an entity name makes it an entity relation, a number, `true`, `false`, or an axis value makes it a number relation), and using one relation both ways is a compile error at the second use. Engine relations declare their kind where the engine creates them. The package and the save record each relation's kind, so a compatible load translates entity objects by name and copies numbers unchanged.

**Alternatives:** a flag on every stored fact, which changes the flat four-slot fact layout; translating subjects only, which leaves entity objects pointing at whatever the new build numbered them.

**Consequences.** About 85 engine sites that create relations declare a kind. P48-08 builds it after saves record their build.

**Update, 2026-11-22 (P48-08 built).** Building it settled four details. A fourth kind, `transient`, marks engine state that belongs to a running routine (open dialogue, its prompt, fiber, and options); a compatible load drops it, since the routines restart. A fact whose relation is still `unknown` and holds a nonzero object refuses the load (`SaveNotTranslatable`), as does a relation that changed type or kind between the builds; the load checks every fact before changing anything. Motor agents stay where the running session has them, the scene is kept by name, and each `when` rule that already holds counts as fired, so a reached ending does not fire again. A save carrying a temporal envelope never loads into another build. The two `Lit` uses were in separate test programs and needed no change. Kinds ride in the high bits of a relation's type byte in world snapshots (so older snapshots read as `unknown`) and in package format 30.

## D-179 `name` Gives an Entity Its On-Screen Text; `phrase` Replaces an Engine Sentence; Chrome Stays English (2026-11-22, status: accepted; P48-09, refines D-163)

**Context.** D-163 separated what players read from script identifiers and made engine sentences whole templates a game may replace. Building it needed a syntax, a scope, and an answer for the window's font, which draws only the 95 printable ASCII characters (`FONT5X7`) and draws every other byte as a blank, so a two-byte character left two gaps. An inventory on 2026-11-22 found four hint sentences, seven command and action replies, the browser's action and walk lines, three fallback names, and about fifteen window chrome messages (save, load, cancel).

**Decision.** The maintainer chose on 2026-11-22:
1. `name <Thing>: "<text>"` sets what players read for an entity. Without it the name is derived as before (D-093). `name` stays usable as an ordinary word.
2. `phrase <Key>: "<text>"` replaces one engine sentence by its documented key; each key lists the placeholders it takes, such as `{room}`. A build has one language; shipping several with a player's choice is a later, additive feature.
3. Story text goes through the table: hints, command and action replies, walk and arrival lines, and fallback names. Window chrome (save and load messages, cancellations, key hints, debug) stays fixed English for now. The ambiguity reply keeps a list, built from per-item and joining phrases.
4. Display names and phrases may hold any UTF-8. The window draws each non-ASCII character as one placeholder glyph, not as blanks, until a wider font lands (P48-21).

**Alternatives:** `entity X as "..."`; language blocks now; every visible string through the table; ASCII-only display text; a Latin font in this item.

**Consequences.** The English defaults equal today's text, so no golden moves. Display names and phrases are program data, like value bounds: the package carries them and saves do not. P48-09 builds them.

## D-180 Engine Bookkeeping Is Named With `#`; States Scripts Test Stay Reserved Words; the Drawer Hides Bookkeeping Until Asked (2026-11-22, status: accepted; P48-10, refines D-164)

**Context.** D-164 put pure bookkeeping behind a prefix scripts cannot type and made a script's own declaration win over a relation a later engine release adds. Building it needed the list, the prefix, the warning's reach, and the drawer's behaviour. An inventory on 2026-11-22 found no script reading any bookkeeping relation; the spec invites scripts to test `AgendaState(WarnOff, Pursuing)`, while `DecisionState` and `DilemmaState` appeared only in decision records.

**Decision.** The maintainer chose on 2026-11-22:
1. Behind the prefix: the fourteen `Dialogue*` relations, `DilemmaWeighed`, `DriftHolding`, `PendingAppeal`, `EvidenceSeen`, `AgendaCooldown`, `GridSeeded`, `SceneScore`, `PlayingScore`, and each axis's `drift` and `drift steps` pair.
2. The prefix is `#` (`#DialogueOpen`), which no identifier can contain; path initialisers already use `#path:`.
3. `AgendaState`, `DecisionState`, `DilemmaState`, `Knows`, `Believes`, `Rejects`, `Presented`, `Chose`, `Appealed`, `PathActive`, `Pursuing`, the grid cell states, `ConvergenceReady`, and `LoopClosed` are reserved words with documented meanings that scripts may read and, where documented, write.
4. The engine keeps a table of its author-facing relations with the release that added each. The compiler gains warnings, which `bespoke check` prints; a script that declares a relation the table marks as newer than 1.0 keeps its own, and the engine feature of that name is off for the game. All entries are 1.0 today.
5. The State drawer and the debug console list the story's facts and leave out `#` relations until a key, or a host option, shows them after the story's.

**Alternatives:** hiding the three state relations too; `engine:` as the prefix; documenting the warning without building it; an always-visible engine section in the drawer.

**Consequences.** Renaming moves final-fact digests and any golden that shows these names. P48-10 builds it.

## D-181 Named Looks Over a Sheet, Switched by `Looks` Facts; Parts Declared With `part`; a Sprite With an Area Draws There (2026-11-22, status: accepted; P48-11, refines D-165)

**Context.** D-165 made what an entity shows a fact and let a sprite carry attached parts. Building it showed that one sheet often holds several states: The Lamplighter's Round draws its lamp from one 12x36 sheet whose frames are dark, lit, and nesting, chosen by a Zig theme hook from `Lit` and `Nesting` and drawn at the top-left of the lamp's area. Sprites draw bottom-centre on their spot.

**Decision.** The maintainer chose on 2026-11-22:
1. `look <Name>: <Image>` declares a look: an image with its own `idle` and walk lines, written like a sprite block, so several looks can share one sheet. `sprite <Thing>: <Look or Image>` gives the default; an image named as a look idles on frame 0.
2. `Looks(Thing, Look)` is a reserved property relation, written like any fact (`remember Looks(LaneLamp, LampLit)`), so saves, rewinds, branches, and `when` rules all work on it. With no such fact a thing shows its sprite.
3. `part <Part> of <Host> at <dx> <dy>` attaches a part at an offset in art pixels from the host's anchor. A part draws just after its host, follows the host's walking and heading, shows its own `Looks` fact or sprite, and is clicked as its host.
4. A sprite on a prop that has an area draws at the area's top-left, since the area marks where the prop is on the art.

**Alternatives:** whole images as the unit (one sheet declared once per state); a `now X looks Y` statement; parts as facts attached during play; keeping sprites bottom-centre and moving marks.

**Consequences.** The Lamplighter's lamp moves from its theme hook into the script with its goldens unchanged. `Looks` joins the reserved words (D-180). P48-11 builds it.

## D-182 Art Is Stored as Standard QOI Streams; the Art Limits for True Colour Add a Total Pixel Cap (2026-11-23, status: accepted; P48-12, refines D-166, restates D-153)

**Context.** D-166 made art true colour with binary alpha and compressed in the package with a QOI-style codec, and asked for D-153's limits to be restated. A prototype on The Lamplighter's Round's seven images shrank 120,784 raw indexed bytes to about 27,900 with QOI's pixel ops. With no palette there is no per-game colour count to bound memory, and 1,024 sheets of 1,048,576 pixels at four bytes each would let a corrupt package ask for 4 GiB, and the browser runtime's heap is 16 MiB (D-071).

**Decision.** The maintainer chose on 2026-11-23:
1. Each image in the package is a complete standard QOI stream (the 14-byte `qoif` header, RGBA channels, and the 8-byte end marker), so any QOI tool can open or write one. The loader checks the header's size against the image record and refuses any alpha other than 0 or 255.
2. The limits are 1,024 images, 2,048 pixels on a side and 1,048,576 pixels per sheet, as before, and at most 2,097,152 pixels across all images (8 MiB decoded, about 36 full backdrops). A declared `palette:` holds at most 256 colours; a game without one has no colour limit. The maintainer first chose 4,194,304 pixels; building it showed that 16 MiB decoded is the whole browser heap (`WASM_HEAP_LIMIT`, D-071), and the maintainer halved the total on 2026-11-23 so the rest of a browser game keeps 8 MiB.

**Alternatives:** bare QOI ops in BeSpoke's own record (about 22 bytes smaller per image, readable by no outside tool); keeping the per-image limits with no total; raising the browser heap to 32 MiB to fit 4,194,304 pixels; a total of 1,048,576 pixels.

**Consequences.** Images are RGBA in memory; a transparent pixel is stored as all zeroes. The palette is a compile-time rule and no longer reaches the package. Package format 34 carries QOI art; versions 24 to 33 load their indexed art through their palette. P48-12 builds it.

## D-183 Drift Steps Belong to the Axis, Tiers and Drift Caps to the Dilemma; `limit` Raises Nine Ceilings to Eight Times Their Default; Hint Tiers Past Three Are Authored and Fall Back (2026-11-23, status: accepted; P48-13, refines D-167 and D-177)

**Context.** D-167 made dilemma tiers and drift author settings and sanity ceilings overridable under a fixed safety cap; D-177 let authored hints exceed three tiers. Drift points accumulate per character per axis across every dilemma that drifts that axis (`#Mercy drift`), so points per step must be one number per axis; tiers compare two axes and the drift cap is counted per dilemma (`#Mercy drift steps(StolenBread, n)`).

**Decision.** The maintainer chose on 2026-11-23:
1. An indented `drift step N` under `axis` sets the points that move that axis one step (default 5). In a dilemma, `tiers S and M` sets the strong and moderate boundaries, mirrored around zero (default 7 and 3), and `drift cap N` the steps the dilemma may move each axis (default 2). Omitted lines keep today's numbers. The axis range stays -10 to +10.
2. `limit <name> N` raises one of nine ceilings: `goals` (default 16), `needs` per goal (16), `decisions` (32), `options` per decision (8), `dilemmas` (32), `axes` (64), `spells` (16), `words` per kind (12), and `hints`, the tiers per need (3). Each has a fixed safety cap of eight times its default; a limit above it, or below the default, is a compile error, and the package loader refuses counts above the cap. A limit is a compile-time rule and is not stored in the package. Other bounds (leans, drifts, appeals, red lines, cue parameters, guard variables) are unchanged.
3. Tiers above 3 have no generated text, so each needs a `hint N` line. A query for a tier a need lacks answers with its highest tier below the one asked and reports which tier it gave, so one hint control can step through any count.

**Alternatives:** every setting on the dilemma, with a compile error when two dilemmas disagree about an axis's step; one safety cap of 1,024 for every ceiling; a query that answers nothing for a missing tier.

**Consequences.** Package format 35 carries the axis step, the dilemma tiers and cap, and tiers above 3. Changing a default later is an upgrade note (D-167). P48-13 builds it.

## D-184 Snapshots Hold What a Save Holds; `rewinds reroll` Keeps the Generator Going; Windowed Runs Take a Fresh Seed; a Branch's Seed Is Derived (2026-11-23, status: accepted; P48-14, refines D-168)

**Context.** D-168 made rewinds and loads restore every fiber and the generator, kept the seed with the run, and gave a branch world its own generator. Building it left four choices: the seed a run uses when nothing sets one (every run used 42), how a script asks for rerolls, what a rewind snapshot holds beyond fibers and the generator, and where a branch's generator gets its seed without disturbing the present's.

**Decision.** The maintainer chose on 2026-11-23:
1. Headless runs, tests, goldens, and the conformance suite use seed 42 unless `bespoke run --seed N` or a host sets one. A new game in the desktop window or a browser page takes its seed from the clock. A save records the seed and the generator's state, so a load continues the same run.
2. `rewinds reroll`, one top-level line of two plain words, makes a rewind restore everything but the generator, which keeps going. Loads still restore it.
3. A rewind snapshot holds what a save holds: the world, walking agents, the VM's fibers, scene, and rule edges, both generators, and the temporal state, written by the save's own serializer, so a rewind is a load from memory.
4. A branch's seed is mixed from the run's seed and the tick the branch opens. Opening a branch draws nothing from the present's generator, so the present rolls as if the branch never happened, and the same branch at the same tick rolls the same. The branch generator lives in the temporal state.
5. A browser page passes its seed to `wasm_init(scenario, seed_low, seed_high)`. The supported export list stays at fifteen (D-175); a page that passes only the scenario, as every generated project so far does, sends zeros, which mean seed 42.

**Alternatives:** seed 42 everywhere until set; a `dice: variety` setting; snapshots of the world, fibers, and generator only; a branch seed from the clock.

**Consequences.** Save format 4 and temporal snapshot version 2 carry the generators; package format 36 carries the reroll flag. A windowed run's rolls differ between plays and match across its own rewinds and loads. P48-14 builds it.

## D-185 Includes Sit at the Top Level and Expand Before Lexing, With a Line Map for Diagnostics (2026-11-23, status: accepted; P48-15, refines D-169)

**Context.** D-169 expands `include "<path>"` in place, once, from the main script's folder, with diagnostics naming the included file. It left open where an include line may sit, and the acceptance asked for a real game split across files.

**Decision.** The maintainer chose on 2026-11-23:
1. An `include` line starts at column 0, between declarations; an indented one is a compile error. Included files may include others, with paths still from the main script's folder, and a file already included is skipped, which also ends cycles.
2. The compiler expands includes into one text before lexing and keeps a map from each line back to its file and line, so every diagnostic (lexer, parser, compiler, and warnings) names the file it is in.
3. The Lamplighter's Round is the split game: its art and its talk move to their own files, and its goldens do not move.

**Alternatives:** includes anywhere, re-indented to the block they sit in; a sample scenario as the split game.

**Consequences.** A diagnostic in an included file reports that file's path; `CheckResult.file()` names it. Only a command-line compile reads includes; a package holds the expanded program. P48-15 builds it.

## D-186 `when each` Is Rising Only, Runs New Rows in Name Order on Their First Subject, and Keeps Its Rows as Saved VM State (2026-11-24, status: accepted; P48-16, refines D-170)

**Context.** D-170 added `when each <trigger>:`, firing once per matching row as it starts to hold, with the row's variables bound in the body and each row's flag saved. Building it left four choices: which edges take `each`, the order of rows that start together, which fiber runs a row's body, and where the rows' flags live. Fact-table order cannot order rows: forgetting a fact swaps the last row into its place.

**Decision.** The maintainer chose on 2026-11-24:
1. Only the rising form takes `each`; `when each ... stops being` and `when each X forgets` are compile errors in 1.0.
2. Rows that start to hold on the same tick run in the order of their bound values' names, trigger variable by trigger variable.
3. A row's body runs on its first trigger clause's subject, as the once form does with a constant subject: it interrupts that entity's routine, or starts a fiber owned by it; an `interrupt X with:` body names its own target.
4. Each `each` rule keeps the bindings of its rows that hold now. Saves (format 5) and rewind snapshots carry them; a save holding more rows than the safety bound is refused. Once rules keep their one byte.

**Alternatives:** falling and expiry edges too; ordering by entity ids; a fiber of its own per row; one `#` fact per row, which cannot hold more than two bound values.

**Consequences.** A game that relies on several rows in one tick can say which runs first by naming. P48-16 builds it.

## D-187 The 1.0 Package Is 'BSP1' Format 1 With Only the Sections It Uses; the 1.0 Save Is 'BSV1' Format 1; Browser Builds Link Only Their Sections' Readers (2026-11-24, status: accepted; P48-17, refines D-172 and D-174; its package format replaced by D-394)

**Context.** D-172 made 1.0 packages tagged sections, each with a length and a required flag, and D-174 dropped every 0.x package and save. Building it left four choices: how the header names the new format, which sections a package writes, what the 1.0 save is, and whether P48-17 also makes browser builds link only the readers their game's sections need (D-172 point 4).

**Decision.** The maintainer chose on 2026-11-24:
1. A 1.0 package opens with the magic `BSP1` and format 1, then its sections. A 1.x addition is a new section; the format number moves only for a change sections cannot express. A pre-1.0 `BSPB` file is refused with a message to rebuild it from its script.
2. A package writes one section per part of the program, and only the parts the game uses; every 1.0 section is required.
3. The 1.0 save keeps the version 5 layout under the magic `BSV1` and format 1, and later 1.x saves add versions as before; save versions 1 to 4 and their fixtures retire.
4. A browser module reads its decks' embedded packages when it is built and links only the readers for the sections they contain, as D-147 does for source and packages.

**Alternatives:** keeping `BSPB` and numbering on from 37; writing every section, empty ones included; sectioned saves; leaving link pruning to 1.x.

**Consequences.** Every 0.x package and save fixture, the fuzz seeds built from them, and the version-by-version loader paths retire to history, and `COMPATIBILITY.md` starts at 1.0. P48-17 builds it.

## D-188 A Turn Clock Advances on Every Resolved Command and While the Player Walks; a Game Is Turn-Based or Realtime (2026-11-25, status: accepted; answers Q-029, P48-22)

**Context.** Q-029 asked which player actions take a turn under a clock that moves only when the player acts. Peter Spicer (2026-11-25): any instruction that is understood and parseable is a turn-consuming action, as is the convention; for 1.0 the clock can be a simple either/or, with mixing looked at for 2.0 if it proves a gap.

**Decision.** The maintainer chose on 2026-11-25:
1. `clock: turns` at the top level makes the game turn-based; `clock: realtime` is the default and may be written. A game has one clock.
2. A typed command takes one turn when the parser resolves it to an action on things that are here, even when the script answers "Nothing happens." A parser refusal (an unknown word, "You don't see that here.", "Which do you mean") takes none.
3. Engine actions never take a turn: save, load, rewind, scrub, hints, and the inspector.
4. In a hybrid game a click that resolves to an action takes one turn, as its typed form would, and a walk advances the clock one tick at a time until it arrives, so crossing a room passes time; the clock stops on arrival.
5. Headless, a turn game runs its `--input` lines in order: each line that takes a turn runs one tick, and a walk runs until it arrives.

**Alternatives:** a turn only when a handler answers; hints costing a turn; a walk of any length as one turn; `turn based` as two plain words; mixing clocks in one game (left for 2.0).

**Consequences.** Package format 1's `CODE` section carries the clock. A routine's `wait 3 ticks` in a turn game waits three turns. P48-22 builds it.

## D-189 Format 1 Bytecode Is Bounded to 64 KiB and Validated at Both Package Load and VM Execution (2026-11-26, status: accepted, points 2 and 3 amended by D-355)

**Context.** The 1.0 audit found that `package.zig` appended raw `CODE` bytes without verifying instruction boundaries, while `vm.zig` decoded opcodes via `@fromBackingInt`, read operands without slice bounds checks, wrote past `EmittedCue.args` if `arg_count > 4`, left condition stack pushes/pops unchecked, and could panic on `i16` jump negation or stack-to-`u16` narrowing. Simultaneously, `codegen.zig` emitted 16-bit PCs and jump offsets under unchecked `@intCast` casts despite `SECURITY.md` advertising a 16 MiB source limit.

**Decision.** The maintainer chose on 2026-11-26:
1. Enforce bytecode validity at both boundaries: `bytecode.validate` performs a linear pass at package load/save time, and `vm.zig` checks every opcode, operand slice, jump target, cue argument count, condition stack slot, and `u16` operand conversion at runtime.
2. Keep the 65,535-byte (`u16` max) bytecode ceiling for `BSP1` format 1 stability, returning `BytecodeTooLarge` or `JumpOffsetTooLarge` cleanly from the compiler and package loader instead of panicking.
3. In `save.zig`, cap `waiting_cond` to `u16` in `read_fiber_state` and validate restored fiber and interrupt PCs against `chunk.code.len` whenever bytecode is present (`chunk.code.len > 0`), preserving empty-chunk test harnesses.

**Alternatives:** validating at runtime only; widening `BSP1` format 1 opcodes to 32-bit PCs (which would break format 1 compatibility without new opcodes or sections).

**Consequences.** Corrupt `.bspk` packages and `.sav` files fail cleanly with named errors; games exceeding 65,535 bytes of bytecode or 32,767 bytes in one branch get a compile diagnostic rather than crashing. `loadPackageResealed` in `tests/fuzz.zig` steps two VM ticks after loading so mutated bytecode reaches execution.

## D-190 Colour Cycling Uses Top-Level Code Lists, Forward Flow, Disjoint RGB Remapping, and an Optional 'CYCL' Package Section (2026-11-26, status: accepted; P49-01)

**Context.** Classic parser and hybrid adventures animate water, fire, and lights by rotating palette colours on static art (`P49-01`). Because `D-182` stores decoded art as RGBA pixels in standard QOI streams, cycling needs a syntax, rotation direction, overlap rule, and a 1.0-compatible wire format.

**Decision.**
1. Top-level `cycle "a" "b" ... [every N]` lists two or more quoted `palette:` codes on one line; `every N` is optional (default `6` 60 Hz display frames, bounded `1..600`). `cycle` stays a non-reserved contextual word (matches only when followed by a quoted string on the same line).
2. Rotation flows forward: at step `k = (clock / every) % colours.len`, a pixel originally painted with `colours[i]` draws `colours[(i + colours.len - k) % colours.len]`, so a highlight painted in `"a"` travels visually along `"a" -> "b" -> "c"`.
3. Cycling requires a declared `palette:`, refuses index 0 (transparent), and refuses duplicate RGB values within a cycle or across two cycles (max `64` cycles, max `255` cycled colours in all). Cycles apply globally across all drawn art (backdrops, sprites, looks, parts), never to HUD or text.
4. Packages store cycles in an optional `BSP1` section tagged `CYCL` with `flags = 0` (optional), so 1.0.0/1.0.1 readers skip it and render the static QOI art cleanly. Presentation-only: nothing enters `World`, saves, or rewinds.

**Alternatives:** range syntax (`cycle "a" to "c"`); indented inside `palette:`; in-place next-colour rotation; per-scene scoping; true indexed CLUT cycling inside QOI or a second indexed image section (tabled for future consideration because it breaks standard QOI or 1.0 compatibility or reintroduces a second pixel representation).

## D-191 Text-First Projects Use '--template text' and Supported Command/Animation Browser Exports (2026-11-26, status: accepted; P49-02)

**Context.** Classic parser adventures (`P49-02`, `P49-03`) present a transcript and command field with an optional picture of the current room rather than a full-width stage canvas. `bespoke init` previously generated only the stage template (`P29-03`), and Lantern Watch (`scenarios/lantern_watch/web.zig`) relied on the internal `wasm_deck_action` export.

**Decision.**
1. `bespoke init <name> [--template stage|text] [--engine <path>]` defaults to `stage` (preserving the first-game tutorial and existing projects byte-for-byte) and selects the text-first template with `--template text`.
2. Promote `wasm_set_animation_clock` and add `wasm_submit_command(len: u32) u8` to the supported browser module exports (`docs/API.md`, 23 exports, pinned by `tests/test_browser_exports.py`). `wasm_submit_command` reads UTF-8 bytes from `wasm_query_ptr()`, dispatches them through the deck's `on_typed` hook (or default typed-command handler), records a snapshot, and renders a frame without re-rendering per keystroke.
3. The `text` template generates a turn-based (`clock: turns`) parser starter (`scripts/main.bespoke`), matching native tests (`src/game_test.zig`), a transcript/scene/picture bridge (`src/web.zig` exporting `game_text_ptr/len/clear`, `game_scene_ptr/len`, `game_has_picture`), an accessible responsive page (`web/index.html`, 44 px touch targets, optional animated room picture with Show/Hide toggle, Hint button, AudioWorklet sound toggle, and `tools/pack_game_page.py`-compatible `WebAssembly.instantiateStreaming(fetch('<name>.wasm'), {})` loader), and a Node smoke test (`web/smoke.js`).

**Alternatives:** a separate CLI subcommand (`bespoke init-text`); calling `wasm_deck_action` (internal) or looping `wasm_on_char` per character (renders a full frame per keystroke and lacks UTF-8).

## D-192 The Studio Keeps the Browser Page and Takes an Intuition-Style Interface (2026-11-27, status: accepted; P47)

**Context.** The maintainer wants the Phase 47 Studio to follow the interaction model of the Amiga's Intuition, as a surprise for Peter Spicer, and asked whether the window code itself should be engine code. D-151 chose one browser page on the Wasm engine and rejected a desktop studio on the SDL2 window because it needs a GUI toolkit written from scratch. The maintainer chose to keep the browser page and take the look and model from Intuition (2026-11-27).

**Decision.**
1. D-151 stands unchanged: the Studio is one browser page, `P47-01` keeps the file picker, and the Studio keeps no project state of its own (D-151 item 6).
2. The interface follows Intuition's model: screens (the workspace and the running game on separate, depth-ordered screens), draggable and resizable windows with depth, close, and zoom gadgets (one per editor), boolean, string, integer, and proportional gadgets, a menu bar on the secondary pointer button with command keys, and requesters for file and diagnostic dialogs. Input is one queue of discrete messages per window, in the manner of IDCMP, matching the engine's cue model.
3. The look is original: BeSpoke's own palette, bevels, and bitmap font. No Commodore or Amiga artwork, fonts, icons, or names appear in the page or its copy (D-075 applies; the lint stays the check).
4. The window layer is Studio code, in the page's own JavaScript and CSS. It does not enter `src/`, and the engine is not given a windowing module (D-031). Phase 47 covers the Studio page only: the proof pages and the native SDL window keep their current presentation, so `proofs/golden/render.txt` does not change. Bringing the model to the native window would be its own phase and decision.
5. A failed mode falls back to a working screen. When the preferred path fails (a project that does not compile, a package or image that does not load, a saved screen or font setting the page cannot apply, or a game screen that stops), the Studio reports what failed and opens its built-in workspace screen, which depends on nothing in the project, so the author can open and fix the cause from there. The failure is always shown; nothing is replaced silently. The Studio never shows a page that cannot be used.
6. Fidelity is a touch-safe homage. On a desktop pointer the period behaviour holds: menus appear while the secondary button is held, command keys, and screens dragged down by their title bar. On touch, menus also open on a tap and gadgets grow to the 44 px rule (P42-06), so the touch-target lint applies to the Studio unchanged.

7. The Studio draws all text in the engine's 5x7 face at integer scale (2x by default), reading its glyphs from `src/display/font.zig`, so the editors and the running game share one face and its Latin-1 and UTF-8 coverage. An original 8-pixel face may follow (`P47-08`); it is drawn fresh, not traced from any period system font.

**Open.** Whether the window layer is later extracted for other BeSpoke front ends. It does not block `P47-01`.

**Answered 2026-11-27 by the maintainer:** scope is the Studio only; the fallback rule applies to the Studio; fidelity is the touch-safe homage; `P47-01` is the window layer, the fallback screen, and one project window; the font is the 5x7 engine face now, with an 8-pixel face later (items 4 to 7).

**Consequences.** `P47-01` builds the Studio from `studio/` into `site/studio.html` with its own wasm module, `bespoke-studio.wasm`, which checks scripts through the supported `compiler.check_source_with` and adds nothing to `bespoke.wasm` or the supported browser exports. The 5x7 face reaches the page through the internal `display.font`, read once at build time, so the page can draw before and without the module (items 5 and 7); a change to `font.zig` shows as a stale page in `build_studio.py --check`, and a font promoted to the supported API would remove the exception. Its message kinds are the Studio's own words (`gadget`, `menu`, `close`, `resize`, `activate`, `requester`), not period names.

**Alternatives:** a native SDL2 Studio with an engine-side window layer, rejected again for the toolkit cost D-151 named and because the browser page ships to authors with no install; a plain modern web UI, rejected as the maintainer's choice of look.

## D-193 The Studio Reads PNG Art; a Game's Browser Runtime Still Never Does (2026-11-27, status: accepted; P47-01, clarifies D-151)

**Context.** The maintainer's hand test of `P47-01` opened The Sunken Vault from disk, and the Studio refused its first `image CourtyardArt from "courtyard.png"`: the parser compiled PNG reading out of every freestanding build, to keep D-151 item 3 ("the runtime never decodes PNG"). The Studio's module is freestanding too, so it inherited a rule meant for a game's runtime, and could not check any project with art. P47-02 needs PNG import in the Studio regardless. The maintainer chose a build-level switch (2026-11-27).

**Decision.**
1. D-151 item 3 means a game's runtime: the module a game ships to players. Authoring tools that compile a project, the command line and the Studio, read and decode PNG.
2. `parser.reads_image_files(os, root_opts_in)` decides it: native builds read image files; a freestanding build reads them only when its root declares `pub const bespoke_reads_image_files = true`. Only `studio/wasm.zig` declares it. The declaration is internal, not supported API, and a game that sets it gains nothing at run time, since a runtime loads packages and never compiles PNG art.
3. Evidence that runtimes are unchanged: `bespoke.wasm` and `bespoke-proofs.wasm` built byte-identical before and after (SHA-256, 2026-11-27); `bespoke-studio.wasm` grew from 400,441 to 420,234 bytes for the decoder.

**Consequences.** The Studio checks a project with art exactly as `bespoke check` does (`studio/check_wasm.js`). The hand test also showed `scenarios/sunken_vault/` failing `bespoke check` in place, because its script named bare PNG files that only its generated build put beside it; the script now names `art/<name>.png`, the build copies the images to `scripts/art/`, the scenario checks in place in both tools, and the packed page is byte-identical. A native test pins the rule's four cases.

**Alternatives:** a `build.zig` option module, rejected because every module and every standalone `zig test src/...` run would need the import; a Studio-side PNG pass in JavaScript, rejected because it would be a second decoder whose rules could drift from `png.zig`; leaving the gap until P47-02, the maintainer's second choice.

## D-194 Generated Projects Track Their Inputs Through a Dependency File (2026-11-27, status: accepted; P49-06)

**Context.** A project from `bespoke init` compiled `scripts/main.bespoke` in one build step that named only that file, so an edit to an included script or a PNG left the package, the bundled executable, and the browser build stale. Zig 0.17 caches the configure phase: a `build.zig` that lists `scripts/` while it configures marks that cache unusable, so every `zig build` of every game would re-run configure, and `--cache-poison=disallowed` would panic. The maintainer chose a dependency file (2026-11-27).

**Decision.**
1. `bespoke compile <script> -o <package> --deps <file>` writes one Make rule after a successful compile: the package, then the script and every file the compile read through its `FileSource` (included scripts and `image ... from` PNGs), in first-read order, with spaces, `#`, and backslashes escaped and `$` doubled. A failed compile writes no file. `runner.compile_file_with` and `runner.CompileOptions` carry it for hosts; `compile_file` is unchanged.
2. The template's `compiled_package` passes `--deps` through `addDepFileOutputArg2`, so Zig re-runs the compile when any listed file changes and the configure cache stays pure.

**Consequences.** A project generated from this template needs an engine whose CLI has `--deps`, so the starter CI pin (`BESPOKE_ENGINE_REF`, still `refs/tags/v1.0.0`) moves to the release that ships it, as it must for the text template's exports (D-191). `zig build test-template` edits only an included script of the generated starter and requires the browser build to change (`tools/check_template_deps.sh`).

**Alternatives:** listing `scripts/` at configure time and poisoning the cache, rejected for the cost to every build; `addDirectoryArg` on `scripts/`, rejected because Zig hashes the path, not the folder's contents.

## D-195 The Studio Plays the Game in a Second Module From Package Bytes (2026-11-27, status: accepted; P47-06)

**Context.** P47-06 runs the game beside the editors. The engine's browser runtime ran only a program embedded when its module is built (`load_program` takes `comptime` data), so the page had no way to hand it a game built while the page is open. The Studio module already holds the project's files and the compiler. D-192 item 5 requires that a failed mode leave a working Studio, and a game can trap or exhaust its heap. The roadmap item also promised a jump from a fact to the script line that wrote it; neither the bytecode nor the facts record a source line. The maintainer chose (2026-11-27): keep the Studio and the game in separate modules, hand the game over as package bytes, show the runtime's own frame with Studio gadgets, and split the line jump out.

**Decision.**
1. The Studio module builds the project with `compiler.compile_source_with` and the supported `package.save_package`, as `bespoke compile` does (`studio_build`, `Project.build`). The check runs first, so a script that does not compile reports the same diagnostic as Check and no package is made.
2. The play module, `bespoke-play.wasm` (`studio/play.zig`), is the engine's browser runtime through `export_runtime` with one deck whose `load` calls the new `WasmRuntime.load_package_bytes`. The page copies the package in through `play_alloc` and starts it with the supported `wasm_init`; `play_failure_ptr`/`len` name the error when the runtime refuses it. These `play_*` exports belong to the Studio and are not engine API.
3. `WasmRuntime.load_package_bytes(data)` loads a package handed over at run time and starts it as `load_program` does, through one shared `start_program`. It links every section reader, so only a module that calls it pays for them; a module whose decks embed their program keeps D-147 and D-187. It copies what it needs, so the caller may reuse the buffer.
4. The play module reads no files and decodes no PNG: the package already holds the art as QOI (D-151, D-182). Only the Studio module opts in to the PNG path (D-193).
5. The play window draws the runtime's 1280x720 frame and its gadgets press the runtime's own keys (Pause, Step, Rewind, Hint, State) or its right-click (Verb), so a gadget and its key cannot disagree. Every call into the game goes through one guard: a trap ends that instance, the fault panel reports it, and Run starts a fresh instance. The project window, the compiler, and the open files are untouched.
6. The jump from a fact to the line that wrote it becomes P47-09. It needs a decision on a source-line table for compiled code and a record of writers kept beside the world, so the 4-tuple fact layout and saves stay unchanged.

**Consequences.** The Studio page carries two modules, 470,486 and 560,345 bytes (2026-11-27, ReleaseSmall), within the 1.5 MiB module and 2 MiB page budgets. Sharing `start_program` changes the embedded-program modules: `bespoke.wasm` grows by 14 bytes and `bespoke-proofs.wasm` shrinks by 10,382, because the start code is no longer copied once per embedded deck; the showcase pages are rebuilt for the new proof module, and the Harbour and Sunken Vault pages are unchanged. Sound in the play window plays through the same AudioWorklet as a generated game page.

**Alternatives:** one module carrying both the compiler and the runtime, rejected because a game's failure would take the editor with it; handing source to the play module, rejected because it would duplicate the project table and include plumbing and carry a second compiler; drawing Studio-owned controls instead of pressing the runtime's keys, rejected because two code paths for one action can disagree.

## D-196 The Pixel Editor Paints Existing PNG Art and Writes Only the PNG It Changed (2026-11-27, status: accepted; P47-02)

**Context.** P47-02 is the Studio's pixel editor. D-151 item 6 keeps scripts as the source of truth and the Studio without project state of its own. Since D-166 art is true colour with binary alpha, and a declared `palette:` is an optional style rule. Both real projects (The Lamplighter's Round, The Sunken Vault) name their art as `image X from "file.png"`; inline `image` rows remain for small scripts. Creating or importing an image needs a new `image` line in a script, and nothing in the Studio writes script text yet. The maintainer chose on 2026-11-27: save edits as PNG files, and split new images and import into their own item.

**Decision.**
1. The editor opens an image a script names with `from "<file>.png"` and writes only that PNG when it changed. Inline-row images open read-only with a note saying so. P47-02 rewrites no script.
2. The Studio module encodes the PNG (8-bit RGBA) and decodes the result with the engine's own `png.decode` before anything is written; a mismatch refuses the write. An indexed original therefore becomes RGBA with the same pixels, which the compiler reads identically.
3. Pixels follow the compiler's rules: alpha 0 or 255 only, and when the script declares `palette:`, only its colours. Without one the colour picker adds any colour. A transparent pixel is written as 0,0,0,0.
4. The editor shows the sheet cut by the script's `frames WxH` and previews the script's own animations from the compiled art table, so a preview matches the game.
5. Save asks the browser for write permission on the opened folder only when an edited file needs writing, checks that the file on disk still holds the bytes the Studio opened (as P47-01 does), and leaves every other file untouched. A browser that opened the folder read-only offers the edited PNG as a download instead.
6. New images and PNG import, which each add one `image ... from` line to a chosen script, are P47-10.

**Consequences.** The Studio module gains a PNG encoder on `std.compress.flate` (`studio/png_write.zig`), which took `bespoke-studio.wasm` from 470,486 to 491,140 bytes (2026-11-27); the play and game runtimes are unchanged (D-151, D-195). The compiled art keeps no file names, so the supported compiler surface gains `art_sources` (with `ArtSources`, `ArtImage`, and `ArtAnimation`): it parses a script as `script_palette` does and lists each image with its PNG as the `from` line wrote it, the file and line that declare it, its frames, the sprites' and looks' animations, and the declared palette. A sheet is at most 2,048 pixels on a side (D-182), within a browser canvas. Undo lives in the page for the visit and is never saved (D-151 item 6); undoing back to the pixels as opened restores the file's own bytes, so Save writes nothing for it. An edit reaches the compiler's file table at once, so Check and Play use it before Save. Opening another project or leaving the page with unsaved edits asks first.

**Alternatives:** writing each image in its own form, rejected for now because splicing inline rows is script editing the Studio does not do yet; inline rows only, rejected because a backdrop becomes 180 lines of 320 or more codes; using the browser's canvas encoder, rejected because colour management and premultiplied alpha are outside the engine's control and its output is not checked by the engine's decoder.

## D-197 New and Imported Images Add One Script Line After the Last Image, and Nothing Else (2026-11-27, status: accepted; P47-10)

**Context.** P47-10 lets the Studio make a new image or import a PNG, split from P47-02 (D-196). The compiler only knows an image a script declares, so each one needs an `image <Name> from "<file>.png" [frames WxH]` line: the Studio's first write to a script. D-151 item 6 keeps scripts the source of truth, and D-156 maps PNG colours exactly or refuses them. The maintainer chose on 2026-11-27: put the line after the last image, refuse an import the compiler would refuse, and declare only.

**Decision.**
1. The line goes into a script the author chooses, offered first as the one that already declares PNG images (else the main script), directly after its last `image` declaration (after an inline image's rows), or at its end when it declares none. Every other byte of the script is kept: its line endings (the new line uses the file's own), its byte-order mark, and its last-line newline.
2. A new image is a fully transparent sheet with the size and frames the author gives; an imported PNG is copied in byte for byte. Either is stored as `art/<name>.png` beside the main script unless the author names another path inside the project, and an existing file is never overwritten.
3. An import the compiler would refuse (partly transparent pixels, colours outside a declared `palette:`, a PNG the engine cannot read, a sheet past D-182's limits) is refused with the compiler's reason and its first bad pixel; nothing is added. The Studio does not convert.
4. Before anything is kept, the edited script and the new PNG are checked together with the engine's compiler; if the project does not check, the change is undone and the diagnostic shown.
5. P47-10 adds only the `image` line. Attaching an image as a backdrop or sprite belongs to the room and cast editors (P47-03, P47-05).
6. The new PNG and the script edit wait in the page like a painted edit (D-196 item 5): Save creates the file and writes the script after the same on-disk check, asking for write permission on the folder; a read-only folder offers both as downloads.

**Consequences.** `Project.add_image` in `studio/project.zig` makes the change and checks it inside the Studio module, so the page only ever holds a script the compiler accepts; `bespoke-studio.wasm` grew from 491,140 to 496,093 bytes (2026-11-27). The insertion point comes from `compiler.art_sources` (D-196): an inline image's rows are taken to follow its line, one per row. Text fields are the browser's own inputs styled as recessed string gadgets, the first in the Studio. Save writes new files before scripts, and stops at the first new file it cannot create, so a saved script never names a PNG that is missing.

**Alternatives:** appending at the end of the script, rejected because art lines drift apart; converting partial alpha and off-palette colours on import, rejected because D-156 keeps art mapped as drawn; offering a backdrop or sprite binding, deferred to the editors that own those blocks.

## D-198 Rooms Are Laid Out in the Script, in Art Pixels, Before the Room Editor Writes Them (2026-11-27, status: accepted; P47-03, P47-11)

**Context.** P47-03 is the Studio's room editor: a backdrop, marks, props and hotspots, exits, walkways, and the optional grid, written as the scene's declarations (D-151 item 6). Scoping it found that the language cannot yet say any of this. The compiler places a scene's marks 20 world units apart on one row and joins them in a chain (`codegen.stage_x`, D-100); props sit at fixed offsets; only `area` (art pixels, D-158) and a grid's `place` position anything. Exits exist only in Zig host code (`Deck.exits`, `host.add_exit_marks`, D-094), so a `bespoke init` game cannot walk between rooms without Zig. The engine's world maps to the frame at 18 by 12 frame pixels per unit, which is 4.5 by 3 art pixels, so art pixels and world units do not meet on whole numbers. The maintainer chose on 2026-11-27.

**Decision.**
1. **Language first.** Room declarations become their own item, P47-11, ahead of the editor: positions for marks and props, walkways between marks, and exits, with compiler, package, desktop, browser, CLI, authoring guide, and manual support. P47-03 then becomes the editor that writes them.
2. **Art pixels.** Positions in scripts are x and y on the 320x180 art, as `area` is, so a mark sits where it is painted on a backdrop and the editor places it where the author clicks. How the engine maps art pixels to its world (or moves its world to art pixels) is settled when P47-11 starts.
3. **Exits in scripts.** A script can declare an exit from a mark to a scene and mark. A package carries them in a new optional section, the D-172 rule for format changes after 1.0. Host `Deck.exits` keeps working.
4. **One block per scene for the editor.** The room editor owns one top-level block per scene and rewrites that block whole; it never edits lines elsewhere. Comments inside that block are not kept, which the authoring guide will say. P47-11 defines the block, so a hand-written script and the editor's output are the same language.

**Consequences.** Scripts without room declarations keep today's layout, so no existing game, golden, or package changes. P47-11 needs its own scoping talk for the syntax, the mapping, how walkways replace the default chain, and what a mark without a position does in a scene that positions others.

**Alternatives:** one item for both the language and the editor, rejected to keep two reviewable changes and to design the syntax for hand-written scripts first; world units, rejected because they do not meet art pixels on whole numbers; leaving exits to hosts, rejected because a script-only game could not walk between rooms; editing lines in place across a scene's declarations, rejected because those lines can sit anywhere, across included files.

## D-199 Room Blocks: Positions Snap to the World, Declared Walkways Replace the Chain, Every Thing Placed (2026-11-27, status: accepted; P47-11, follows D-198)

**Context.** D-198 put room layout into the language ahead of the room editor, in art pixels, with script exits and one block per scene, and left four points for P47-11's scoping. The engine's world is 18 by 12 frame pixels per unit at 1280x720 (`renderer.world_to_screen`), so one unit is 4.5 art pixels across and 3 down. The maintainer chose on 2026-11-27.

**Decision.**
1. **Syntax.** One top-level block per scene:
   ```
   room Courtyard:
     mark Gate at 40 120
     mark Well at 200 132
     prop Bucket at 214 128
     area Window: 96 40 24 30
     walkway Gate to Well
     exit Gate to Guardhouse at Door
   ```
   `mark` and `prop` lines place things the scene already lists; `area` is the existing line (D-158), which may still be written at top level; `walkway A to B` joins two marks both ways; `exit <Mark> to <Scene> at <Mark>` leaves when a plain walk ends on the mark, as host exits do (D-094). Names follow the language's name rules (quoted when they need to be). A scene has at most one room block.
2. **Snap to the world.** The compiler rounds each art-pixel position to the nearest world unit; marks, walking people, hit tests, saves, and pathfinding are unchanged, and the room editor shows the snapped spot. A mark can sit up to 2 art pixels (9 frame pixels) off the painted spot sideways and 1.5 down. A position outside the 320x180 art is refused.
3. **Declared walkways replace the chain.** A scene whose room block has any `walkway` line uses only its declared walkways; with none, the default chain of D-100 stays.
4. **Every thing placed.** Once a scene has a room block, every mark and prop the scene lists needs a `mark` or `prop` line there, and the error names the first one missing; placing a name the scene does not list is also an error.

**Consequences.** Built 2026-11-27 (session 132): 64 existing scripts compile to byte-identical packages with and without the change, and every golden is unchanged. The browser modules grew by 16 to 18 KB each (`bespoke.wasm` 631,231 to 648,289 bytes, `bespoke-proofs.wasm` 1,063,966 to 1,081,474), mostly the parser's new refusals, within D-159's 1.5 MiB. With no scene named, an exit reads the player's own room as the scene on stage, as the browser already shows it (D-071), since the command line keeps no scene of its own. A script's exits join its fingerprint only when it has some, so every existing fingerprint is unchanged. Mark positions already live in the spatial graph that packages carry, so positions and walkways need no format change; exits need the optional section D-198 item 3 named, and a reader without it refuses the package by name (D-187). A script without room blocks compiles exactly as before, so goldens and packages of existing games stay byte-identical, which the item must show. The authoring guide, the spec, and the manual gain the block; `AUTHORING.md` says the room editor rewrites a room block whole and drops comments inside it (D-198 item 4).

**Alternatives:** exact art-pixel positions throughout the engine, rejected as a much larger change to spatial, rendering, hit tests, saves, and packages for at most 2 art pixels; walkways added to the chain, rejected because two marks could never be kept apart; unplaced marks on their default spot, rejected because it rarely matches a painted backdrop.

## D-200 The Room Editor Writes Only Room Blocks, Placing What a Scene Lists (2026-11-27, status: accepted; P47-03, follows D-198 and D-199)

**Context.** P47-03 is the Studio's room editor over the room blocks P47-11 added (D-199). D-198 has it own one block per scene and rewrite it whole. Four points were left: where a first block goes, whether the editor may add marks and props, the grid, and the backdrop, which live outside room blocks. The maintainer chose on 2026-11-27.

**Decision.**
1. **A first block follows its scene.** A scene with no room block gets one directly after its `scene <Name>:` block, in the file that declares it, in that file's own line endings. An existing block is rewritten in place, whole (D-198 item 4).
2. **Place what the scene lists.** The editor positions, joins, and links the marks and props the scene's `marks:` and `props:` lines name, and sets their areas and exits; it never edits a `scene` block. Adding names comes later, with the cast editor (P47-05).
3. **Grids are shown, not edited.** A scene's grid cells draw over the backdrop read-only; editing grid blocks is its own item (P47-12).
4. **The backdrop is shown, not chosen.** The editor draws the scene's backdrop, or the neutral stage without one; `backdrop:` stays hand-written for now.
5. **As every Studio write:** the rewritten script is checked with the compiler before it is kept, and the change is undone when it does not check (D-197 item 4); Save writes it after the on-disk check (D-196 item 5). A block that holds comments is rewritten only after the author agrees to lose them.

**Consequences.** The editor shows each mark where the engine will draw it, snapped through the same mapping as `spatial.art_to_world` and its inverse `spatial.world_to_art`, and writes the art pixel the author chose; the module, not the page, writes the block text, so its names are quoted exactly when the lexer needs them. The supported compiler surface gains `room_sources` (with `SceneRoom`, `RoomPlace`, and `ScriptLines`), parse-only like `art_sources`, listing each scene's lines, places, walkways, exits, areas, grids, and room block across included files; scenes and room blocks record their line ranges in the parser. The page sends an edit as tab-separated records rather than JSON, which kept about 45 KB of JSON reader out of the module: `bespoke-studio.wasm` went from 512,533 to 532,042 bytes (2026-11-27). Undo restores the edited script's exact earlier bytes, so undoing a scene's first edit leaves no block behind. A first walkway edit on a scene that still uses the default chain writes the chain out as walkways first, so nothing it joined comes apart.

**Alternatives:** a first block after the file's last room block, rejected so a scene and its layout read together; adding marks and props here, deferred because it edits the `scene` block; grid and backdrop editing, deferred for the same reason.

## D-201 The Grid Editor Owns a Scene's Grid Block, Writes Merged Rectangles, and a Mark Has One Source of Position (2026-11-27, status: accepted; P47-12, follows D-200)

**Context.** P47-12 edits the optional grid overlay (D-054, D-055) that the room editor shows read-only (D-200 item 3). A grid is a `grid <Name> in <Scene>:` block of `size`, `cell`, `origin`, the four automata rates, attribute lines for single cells or rectangles, and `place` lines, all in world units, so one cell of size N covers 4.5N by 3N art pixels. Scoping found that a grid's `place` silently overrides a position the same mark has in a room block (codegen applies grid places after room layout, D-199), and that the spec says a grid origin is non-negative while the parser and `grid.zig` accept any integer. The maintainer chose on 2026-11-27.

**Decision.**
1. **Own the block.** The editor rewrites a scene's grid block whole where it stands, or adds a first one directly after the scene's room block, else after its `scene` block, in the file's own line endings. A block with comments asks first; every write is checked with the compiler before it is kept (D-197 item 4, D-200 item 5).
2. **Merged rectangles.** Each attribute's cells are written as the rectangles a row-then-column merge finds, so a painted floor stays a few lines; the order may differ from a hand-written block.
3. **One source of position.** The compiler refuses a mark placed by both a room block and a grid `place`, naming both lines. Room blocks are new (P47-11), so no existing script breaks. The grid editor edits `place` lines, and the room editor shows a grid-placed mark as placed by the grid and does not write a position for it.
4. **Form plus painting.** A form sets size, cell, origin, and the burn, spread, dissipate, and flow rates in world units, with the grid's footprint drawn on the art as they change; painting sets cell attributes and `place` lines.

**Consequences.** Built 2026-11-27 (session 132). A mark a grid places needs no room-block line, so D-199 item 4's every-mark rule counts a grid `place` as placing it; the refusal for a mark placed both ways is at the room line and names the grid's `place`. The room and grid blocks are written by one Studio edit and checked once, since moving a mark onto the grid must change both together; edits on one line are applied grid first so a new room block lands above a new grid block. `bespoke-studio.wasm` went from 532,042 to 554,183 bytes. The language change in item 3 lands with P47-12, with two `d201-grid-placement` conformance cases and the spec's grid section updated; the spec's "non-negative origin" claim is corrected to match the code, which accepts any origin, since a grid over the art's upper or left part needs a negative one (art pixel 0, 0 is world -15, -32). The room editor's place records skip grid-placed marks.

**Alternatives:** editing grid lines in place, rejected as much more splicing for a block authors rarely annotate; one line per cell, rejected because a painted floor would run to hundreds of lines; letting the grid's `place` win silently, rejected because a mark would have two positions in the script and only one would count; painting only, rejected because a grid could not be made from nothing.

## D-202 The Cast Editor Adds Names, Display Names, Axes, and Starting Values as Single Lines; Routines Stay Text (2026-11-27, status: accepted; P47-05)

**Context.** P47-05 covers characters, routines, values, red lines, dilemmas, and appeals (Phase 45): six kinds of declaration, too many for one reviewable change. D-200 item 2 deferred adding marks and props to it. A character's starting value is a top-level `remember <Axis>(<Character>, N)` statement today, routines are statement bodies, and a scene's `cast:`, `props:`, and `marks:` lines may repeat, each later one belonging to the most recent scene. The maintainer chose on 2026-11-27.

**Decision.**
1. **Cast and values first.** P47-05 is a Cast window: per scene, its cast, props, and marks; adding a name to a scene; display names (`name <Thing>: "<text>"`); value axes; and each character's starting values. Dilemmas with their tiers, leans, drift, and appeals, and red lines, become P47-13.
2. **Routines are listed, not edited.** The window lists each character's routines and cue handlers and opens the read-only script view at the line; editing statement bodies would make the Studio a script editor, which it is not.
3. **Starting values edit their own lines.** The editor rewrites an existing top-level `remember <Axis>(<Character>, N)` line in place, or adds one directly after that axis's declaration; no language change.
4. **A new name is a new list line.** Adding a mark, prop, or cast member writes `  marks: <Name>` (or `props:`, `cast:`) as a new line at the end of the scene's block; the lines the author wrote are untouched.
5. **As every Studio write:** each change touches one line or adds one, keeps the file's line endings, and is checked with the compiler before it is kept (D-197 item 4); Save writes after the on-disk check (D-196 item 5).

**Consequences.** Unlike the room and grid editors, which own whole blocks, the cast editor edits single lines, so the parser records the line of each display name, axis declaration (with its `drift step` lines), top-level `remember`, and cue handler, and the supported `compiler.cast_sources` reports them (built 2026-11-27, session 132). A new display name goes after the block of the first scene that lists the thing, a new axis after the last axis, and a new starting value after its axis; changing an axis's poles rewrites only its `axis` line. The room, grid, and cast editors share one edit-and-check routine in the Studio module. `bespoke-studio.wasm` went from 554,183 to 571,805 bytes. A name added to a scene that has a room block also needs a position there (D-199 item 4), so adding a mark or prop to such a scene writes its room-block line in the same checked edit, at its default spot.

**Alternatives:** all of Phase 45 in one item, rejected as too large to review; editing routine bodies, rejected because it is a script editor; a new `values <Character>:` declaration owned by the editor, rejected to avoid a language change; appending to the existing list line, rejected because it rewrites a line the author wrote.

## D-203 The Dilemma Editor Owns the Block, Takes Clauses as Text, Previews the Tier, and Ticks Red Lines (2026-11-27, status: accepted; P47-13, follows D-202)

**Context.** P47-13 is the Studio's editor for dilemmas (D-146), their drift (D-148) and appeals (D-149, D-150), tier settings (D-183), and red lines (D-145), split from P47-05 (D-202). A dilemma block has many line kinds: `actor`, `fires`, `requires`/`unless` trigger lines, `weighs`, `tiers`, up to eight `leans`, five tier lines with a spoken line and an action, up to eight `drifts`, and `appeals`. Red lines are one `red lines <Character>: <Option>, ...` line per character, naming options the character's decisions offer. The maintainer chose on 2026-11-27.

**Decision.**
1. **Own the block.** A form holds every line of a dilemma, and Apply rewrites the block whole where it stands, checked with the compiler before it is kept (D-197 item 4); a block with comments asks first. A new dilemma goes after the last dilemma, else after the last axis.
2. **Clauses are typed text.** Each `requires`, `unless`, `leans`, and `drifts` clause is a text field written as typed; the compiler checks it and names any mistake.
3. **A tier preview.** The actor's starting values on the two weighed axes, plus a checkbox per `leans` line for whether it holds, give the delta and the tier, with its spoken line and action, computed with the dilemma's own tier boundaries (`tiers`, or 7 and 3).
4. **Red lines are a checklist.** In the Cast window, a character's decision options are a checklist; a change rewrites that character's `red lines` line in place, or adds one after the last decision, or removes it when none is ticked. The compiler still refuses a decision left with every option vetoed and a dilemma tier whose action is a red line.

**Consequences.** Built 2026-11-27 (session 132). The parser keeps the line of the last token it consumed, which gives every block its true last line; dilemma, decision, and red-lines ranges come from it, and the supported `compiler.dilemma_sources` reports them. The form shows the block's lines as written, read from the file. The preview is computed in the Studio module with the engine's own `dilemma.tier_in`, not repeated in the page, so the preview and the game cannot disagree; the smoke test also plays the saved dilemma with `bespoke run` to the previewed line. A lean's preview checkbox means the line counts, whether it is a `when` or an `unless` line. A dilemma is not renamed by the editor. A block the Studio inserts is now followed by a blank line when the next line is not blank. `bespoke-studio.wasm` went from 571,805 to 584,839 bytes.

**Alternatives:** editing lines in place, rejected as much more splicing for a block of many line kinds; pickers for clauses, rejected as larger than the gain while wildcards and negation would need their own controls; no preview, rejected because a tier is the dilemma's whole point and otherwise needs a play-through to see; a typed red-lines list, rejected because the options are a known set.

## D-204 The Dialogue Map Reads Choice Sets as Written; a Guard That Never Holds Is a Compiler Warning (2026-11-27, status: accepted; P47-04)

**Context.** P47-04 promised a dialogue map "written as `dialogue` and `choice` blocks". Scoping found no `dialogue` block in the language: a conversation is `choice "text" [if <guard>] [where <pattern>]:` statements inside cue handlers and routines (D-046), with `say` lines and nested choice sets in their bodies, so writing dialogue means editing statement bodies, which D-202 item 2 kept out of the Studio. The roadmap also asks that a guard that never holds be shown; the engine records pruned branches only at run time (D-058), and the compiler has warnings since P48-10. The maintainer chose on 2026-11-27.

**Decision.**
1. **A read-only map first.** P47-04 maps every choice set as written: the conversation it belongs to (a cue handler, routine, or the top level), the speaker, each choice with its guard, and the `say` lines and nested sets under it; any line opens the read-only script view there. Writing dialogue is its own item, P47-14, which starts with a language decision, as rooms did (D-198).
2. **A guard that never holds is a compiler warning.** When a guard's relation is written by no `remember` in the script, no top-level fact, and no engine relation, the choice can never be offered (and a `not` guard on it is always true); the compiler warns, naming the choice and the relation, so `bespoke check`, the Studio's Diagnostics window, and the map all show it.
3. **A tree per conversation.** The map draws one conversation at a time, top-down: boxes for what the speaker says, an arrow per choice to what follows, the guard on the arrow, and a never-holding guard marked.

**Consequences.** Built 2026-11-27 (session 132). The parser records the lines of choices and `say` statements, and the supported `compiler.dialogue_sources` reports each conversation (cue handler, routine, or top level) as its nodes in order. `codegen.written_relations` is the one rule the warning and the map share: every `remember` in any body, the engine's author-facing relations, and a duel's; a script with societies or degradations is not checked, because their configured states write relations by name in ways the rule does not follow, and a false warning would teach authors to ignore true ones. The conformance suite has no way to expect a warning, so a compiler test and the Studio smoke test (which runs `bespoke check`) pin the rule. No script in the repository trips it, so no golden or package moves; `bespoke-studio.wasm` went from 584,839 to 596,962 bytes.

**Alternatives:** the language and editor in one item, rejected to keep reviewable changes and to design a dialogue block for hand-written scripts first; editing choice statements in place, rejected because it reverses D-202 for one kind of statement; computing the rule only in the Studio, rejected because the command line would stay silent about a choice no player can see; an indented outline, rejected because nested sets read better as a tree.

## D-205 A Fact's Writer Is Found in the Script, Not Recorded at Run Time (2026-11-27, status: accepted; P47-09, follows D-195)

**Context.** P47-09, split from P47-06 (D-195 item 6), jumps from a fact in the playing game to the script line that wrote it. A fact is a flat 4-tuple, subject, relation, object or value, and expiry (D-001, D-006): nothing records who wrote it, and compiled bytecode keeps no source lines. Recording writers at run time would need a source-line table in compiled code, a writer log beside the world, and a rule for rewinds and loads, which restore facts without their writers. The maintainer chose on 2026-11-27, deciding the plain way: look it up rather than record it.

**Decision.**
1. **Look it up in the script.** For a fact such as `Paid(Hero)`, the Studio lists every `remember` line in the script that could have written it: the same relation, with every fixed name in the line matching the fact (a variable or parameter matches anything). One candidate opens the script there; several show as a short list to choose from. With several candidates it cannot say which one ran, and says so.
2. **A Facts list in the Play window.** The Play window gains a panel listing the game's live facts, read from the play module and filterable by relation, each with a Show line button. It works with touch and keeps the game picture unchanged.
3. **Engine facts name their system.** A fact the engine writes (Knows from appeals, Chose from decisions and dilemmas, grid cell facts, AgendaState, and the rest of the engine's relations) shows "written by the engine" with the system, and where one drives it, the declaration's line, such as the dilemma or decision block.

**Consequences.** Built 2026-11-27 (session 132). No engine, VM, package, or save change, and nothing ships in games; rewinds and loads cannot make the answer stale. The parser records each `remember` statement's line, and the supported `compiler.writer_sources` reports them with the decisions and dilemmas that write facts. The play module (Studio code) exports its live facts by name through the supported `World.query` and `get_relation_meta`, leaving bookkeeping relations out; it keeps the runtime its deck's `load` was given, since the runtime is the module's one global. A variable or `_` in a `remember` matches any name, so a line in a routine for `who` is offered for every subject. `bespoke-play.wasm` went from 567,000 to 569,324 bytes and `bespoke-studio.wasm` from 596,962 to 601,700. Exact run-time recording stays possible later as its own item if the lookup proves too vague in use.

**Alternatives:** recording writers while playing, rejected for now as engine work in the VM, package, and save paths for a question the script can mostly answer; picking the fact in the runtime's drawn State drawer, rejected because it is mouse-and-keys only and needs the inspector's selection exposed; hiding engine facts, rejected because an author looking at `Chose` wants to know where it came from.

## D-206 A Named Dialogue Block, Run by `talk`, Holding Only Dialogue Lines; Language Before Editor (2026-11-27, status: accepted; P47-14, P47-15, follows D-204)

**Context.** D-204 made the dialogue map read-only because the language has no dialogue block: a conversation is `choice` statements inside handler and routine bodies, which D-202 keeps out of the Studio's editing. P47-14, writing dialogue, starts with a language decision on a block the editor can own, as room blocks did (D-198). None of `dialogue`, `talk`, or `speaker` is a word of the language today. The maintainer chose on 2026-11-27.

**Decision.**
1. **A named block, run by `talk`.** A top-level block holds a conversation, and any handler or routine runs it with one statement:
   ```
   dialogue AskGuide:
     speaker Guide
     say "Well, traveller?"
     choice "Pay the toll." if not Paid(Hero):
       remember Paid(Hero)
       say "Thank you kindly."
       choice "Ask the way.":
         say "North, past the mill."
     choice "Goodbye.":
       say "Come back soon."

   on cue TalksTo(Hero, Guide):
     talk AskGuide
   ```
   `talk <Dialogue>` runs the block as if its lines stood there, so it compiles to the same choice sets (D-046) and plays, saves, and rewinds exactly as inline choices do. Inline `choice` sets keep working.
2. **Dialogue lines only.** A dialogue holds `speaker <Name>` (once, first; the default speaker of its `say` lines), `say "<text>"` or `say <Name>: "<text>"`, `choice` with its `if` and `where` guards and nested lines, `remember` and `forget`, and `talk <Other>` to hand on to another dialogue. Anything else stays in handlers and routines, so everything in a dialogue is something the editor can show and write.
3. **Language, then editor.** P47-15 adds the block and `talk` to the language: compiler, the dialogue map (which lists dialogue blocks as conversations), the never-offered warning (D-204), the spec, the authoring guide, and conformance cases. P47-14 then builds the editor.
4. **A line form with the live map.** The editor is a form of the block's lines with indent and outdent buttons, Apply rewrites the block whole, checked by the compiler before it is kept (D-197 item 4), and the dialogue map beside it redraws from what is typed.

**Consequences.** Built 2026-11-27 (session 132, P47-15). The parser replaces each `talk` with the dialogue's lines once the script is read (`expand_talks`), so code generation never meets one; a test shows a dialogue run by `talk` compiles to byte-identical code and fingerprint as the same lines written inline. A `talk` that names an unknown dialogue is refused at the `talk`, and one that leads back to a dialogue already running is refused at the `talk` that closes the loop; nesting is bounded as statement nesting is (`MAX_STMT_DEPTH`). `talk` and `dialogue` are words only when a name follows on the line, so both stay usable as names. The dialogue map lists dialogue blocks as conversations of their own, and a handler that `talk`s one shows the same lines at the dialogue's own line numbers; the never-offered warning and the fact-writer lookup list a dialogue's choice or `remember` once however often it is talked. 67 existing scripts compile to the same packages as before. The browser modules that compile scripts grew by about 10 KB (`bespoke.wasm` 654,901 to 665,071 bytes, `bespoke-proofs.wasm` 1,088,114 to 1,097,630), within D-159's 1.5 MiB. The editor (P47-14, built the same day) reads a block's lines with each line's depth counted from its distinct indents, so a block indented four spaces a level edits as cleanly as one indented two; it writes two spaces a level, refuses a line that nests more than one level below the line before it, and previews by reading the typed block alone with the engine's parser. A new dialogue goes after the last dialogue block, else at the main script's end. `compiler.Conversation` gains the dialogue's name and block range. `bespoke-studio.wasm` went from 613,279 to 626,578 bytes.

**Alternatives:** a dialogue bound to its cue in its header, rejected because one cue would take one dialogue and none could be reused; any statement inside a dialogue, rejected because the editor could not show or write all of it; the language and editor in one change, rejected to keep reviewable changes, as rooms went; editing on the map itself, rejected for now as a larger piece of UI than a line form beside a live map.

## D-207 A Studio Export Is init's Page Shell Around the Play Module and the Game's Package, Downloaded (2026-11-28, status: accepted; P47-07, follows D-195)

**Context.** P47-07 exports the game as one HTML page, "through the same packer as `bespoke init` projects". A project from `bespoke init` builds its page with Zig: the compiled package is embedded in the game's own `.wasm` (D-066, D-147), the page `index.html` (stage, or text, D-191) loads it, and `tools/pack_game_page.py` inlines the `.wasm` as base64 and adds the license as a template into one file. The Studio cannot run Zig in the browser, but it already carries a generic runtime that loads a package at start, the play module (D-195), and it builds packages itself. The maintainer chose on 2026-11-28.

**Decision.**
1. **The play module is the runtime.** An exported page carries `bespoke-play.wasm`, the runtime the Play window runs, with the game's package handed in at start (`play_alloc`, then `wasm_init`); the page is what the author tested in Play. Unlike an `init` build, the package is loaded at start rather than built into the `.wasm`.
2. **init's own shells.** The page is the `index.html` that `bespoke init` writes, stage or text (D-191) chosen at export, with only its loader swapped to instantiate the inlined module and hand over the package; the packer's one-file form and license template are kept, so a Studio export looks and plays like a game built from a project.
3. **A download.** The browser saves `<game>.html`; nothing is written into the project, and no folder permission is asked.
4. Export builds the project first, as Play does; a script that does not compile shows its diagnostic and exports nothing.

**Consequences.** The Studio page carries the two `init` shells and the license text, built in by `tools/build_studio.py` from `src/scaffold/` and `LICENSE`, so they stay one source; a test pins the Studio's loader swap to the packer's shape. The play module's Studio-only exports (`play_facts`) ride along in exported pages unused. A page's size is the play module plus the package; budgets (D-141, D-157) are checked on an export of The Sunken Vault. As built (2026-11-28): the play module holds a second deck for the text shell, with that shell's transcript, room name, and picture exports; `Deck.keyed = false` keeps it off the `[1]` to `[9]` keys, so a stage page or the Play window never switches into it. The swapped loader for a text page resolves an instance whose `wasm_init` names that deck, so the shell's own text is unchanged outside its loader.

**Alternatives:** a separate page module, rejected because a third module would take the Studio page past its 2 MiB budget for no gain the author can see; a Studio shell, rejected so exports match games built from projects; writing into the project, rejected for now because a download needs no permission and works in every browser.

## D-208 A Script's Transition Brings the Player Along (2026-11-28, status: accepted; P49-07)

**Context.** `transition to scene X` changes `VM.current_scene`, the room the window shows, but moves no one. Typed commands resolve nouns in the player's room, its waypoint's room before the current scene (`host.command_room`), so a player who is a cast or routine actor stays in the old room: in `scenarios/night_watch.bespoke`, after the Warden climbs to the Rampart, "use beacon" answered `I don't know the word "beacon".` Proofs that transition from Zig place their own players (`lamp_point.follow_into_scene`, `valerius.follow_into_spring`), and The Sunken Vault avoids it by playing as the stage actor `Scene`, which has no place on the map. The maintainer chose on 2026-11-28.

**Decision.**
1. After each tick, a host brings its player along when the script's own `transition to scene` named a room the player is not standing in: `host.follow_transition` places the player on that room's first mark (`SpatialSystem.transition_actor`). The runner, `Session`, and the browser runtime call it.
2. Only the statement counts. The `transition_scene` opcode sets `VM.script_transition`; `VM.transition_to_scene` called from Zig does not, so a host that moves its own player keeps doing so.
3. A top-level `transition` picks the room the game opens on and moves no one: `start_script` clears the flag, since cast lists have already placed everyone.
4. It runs after the exit check, and a pending walk to act on something is dropped: being placed is not arriving (D-036), so a player set down on a doorway mark does not walk back out through it.
5. A player with no place on the map (the stage actor) and a room with no marks are left alone.

**Consequences.** Scripts like `night_watch.bespoke` play as written; the 19 proof goldens and every package are unchanged. The flag is consumed after the tick that set it, so saves and snapshots carry nothing new. Pinned by a host test and `tests/conformance/d208-transitions/`.

**Alternatives:** an explicit `transition <Actor> to scene X` form, rejected for now because existing scripts would stay broken until edited; moving the player whenever the current scene differs from its room, rejected because watching another room (D-139, The Long Gallery) keeps the player where they stand.

## D-209 Typed Commands Find Things Where At Facts Put Them (2026-11-28, status: accepted; P49-04)

**Context.** Typed nouns resolve against a scope of the actor's room (`command.Scope.gather`): people standing there, its marks, the props its scene lists, and what the actor holds. A prop's room is fixed by its scene, so a pure-parser game could not drop a thing in one room and pick it up in another: the prop stayed nameable where it was declared and nowhere else. The Sunken Vault already writes `At(Scene, room)` for the player. The maintainer chose on 2026-11-28.

**Decision.**
1. An `At(thing, room)` fact puts the thing in that room's scope, whatever its scene listed.
2. A prop leaves the scope of the room its scene listed when anyone holds it (`Carries` or `InInventory`) or when it has `At` facts and none names that room.
3. Scripts write the facts; the engine only reads them. There is no engine `drop` verb, and the relation is found by name (`At`, `Carries`, `InInventory`), like the hold relations before it.
4. Scope only: the prop's picture and click spot stay where the scene put them.

**Consequences.** A parser game moves things between rooms with two lines in its own handler. A prop that a non-player character carries is no longer named in the room where it was declared, which no repository script relied on: the proof goldens, the conformance suite, and The Sunken Vault's checks are unchanged. Pinned by a unit test and `tests/conformance/d209-item-scope/`.

**Alternatives:** moving the prop's click spot and art as well, deferred because it touches drawing and hit tests for a parser feature; an engine-run `drop` verb, rejected because where a dropped thing lands is the script's to say.

## D-210 Several Phrases on One Command Line, and a Limit for Commands (2026-11-28, status: accepted; P49-05, follows D-183)

**Context.** Each `command Cue: "..."` line declared one phrase, so a parser game wrote `north` and `n` on two lines (The Sunken Vault has 29 such lines). The frame list held 64 frames, the engine's 13 defaults after the script's, and silently stopped there: a script's 52nd phrase dropped the engine's last frames, and a 65th was lost with no diagnostic. The package loader refused more than 256 commands. The maintainer chose on 2026-11-28.

**Decision.**
1. `command Cue: "a", "b", "c"` gives several phrases on one line, separated by commas; each compiles to the same entry a line of its own would, so packages do not change.
2. `commands` becomes a tenth `limit` (D-183): 51 phrases by default, the room scripts always had, up to 408. A phrase past the limit is a compile error naming the `limit` line needed.
3. The frame list holds the cap and the engine's frames, script phrases first, so no phrase and no engine frame is ever dropped; the package loader holds the count to the same cap.

**Consequences.** Every repository script compiles to the same package. A package with more than 256 phrases loads only in 1.2 and later readers. The frame list is about 90 KB on the stack while a line is read, within the 8 MiB wasm stack. Pinned by a package test and three `d210-commands` conformance cases.

**Alternatives:** an indented block of phrases, not chosen; a comma list may not continue onto the next line, since the indented line reads as a block.

## D-211 New Projects, New Scripts, and Script Text in the Studio (2026-11-28, status: accepted; P47-16, P47-17)

**Context.** The Studio could only open an existing folder, and its script window only showed text. An author starting from nothing needed `bespoke init` and a text editor outside the Studio. Found during the maintainer's hand test; the maintainer chose on 2026-11-28.

**Decision.**
1. **New project** writes `bespoke init`'s starter script, stage or text (chosen in a requester), as `scripts/main.bespoke` into an empty folder the author picks, saves it at once, and opens it. A folder holding anything but hidden entries is refused. No `build.zig`, tests, or page: a folder the Studio edits, which `bespoke check` and `bespoke run` also accept. Without folder access the project lives in the page and Save offers the script as a download. The starters are built into the page from `src/scaffold/` by `tools/build_studio.py`, so they stay one source.
2. **Script text.** A script window has Edit, which shows the file in a plain text area with the browser's own cursor, selection, clipboard, and undo. Apply checks the project with the new text and keeps it only if it compiles; a refusal names the line, moves the caret there, and keeps what was typed. The file keeps its byte-order mark and line endings. Save writes it like any other edit.
3. **New script** creates `<name>.bespoke` beside the main script and adds `include "<name>.bespoke"` to the main script, after its last include or after its opening comment lines; both are checked together, and a refusal keeps neither. The new script opens for editing.

**Consequences.** An author can start, write, play, and export a game without leaving the Studio. The starter's opening comment still says to run `zig build`, which only a full `bespoke init` project can. Every other editor lists the project again after a text edit. Pinned by step 17 of `tools/studio_smoke.js`.

**Alternatives:** writing the full `bespoke init` tree, rejected because the page cannot know where the engine is and the build files would need a pinned release; a Studio-drawn text editor, rejected as much more work for the same edits; keeping text that does not compile, rejected so the other editors always read a project that checks.

## D-212 BeSpoke 1.2.0 Publishes the Studio and Pins New Projects to It (2026-11-28, status: accepted; supersedes D-192's off-the-showcase rule)

**Context.** D-192 kept the Studio off the showcase and out of the site export until it was ready. The maintainer's hand test of 1.2.0 passed well enough to release on 2026-11-28. New projects from `bespoke init` pinned their CI to `refs/tags/v1.0.0`, though the template has since needed `--deps` (D-194) and the text template's exports (D-191), which 1.0.0 lacks. The maintainer chose on 2026-11-28.

**Decision.**
1. The Studio goes out with 1.2.0 as a page to try: the showcase links it from its opening buttons and a short section ("New in 1.2: try it out"), and `tools/deploy_site.py export` writes `studio.html` beside the other pages, checked against a fresh build as they are.
2. `bespoke init`'s workflow pins `BESPOKE_ENGINE_REF` to `refs/tags/v1.2.0`, the release this template ships in.

**Consequences.** The published site carries the Studio (about 1.9 MB, inside the 2 MiB page budget). A project made by the 1.2.0 CLI builds in CI against the same engine; earlier projects keep their own pins until their authors move them.

**Alternatives:** keeping the Studio unlinked for another release, not chosen after the hand test; pinning new projects to `main`, rejected because a generated project should build the same way tomorrow.

## D-213 Every Demo Opens in the Studio: Scripts Now, Mechanics Later (2026-11-28, status: accepted; P50-01 to P50-03)

**Context.** The maintainer asked that every demo game open and be editable in BeSpoke Studio, PNGs included. Six scenarios and two proofs were already `.bespoke` files and PNGs. The other proofs kept their scripts as Zig strings, drew their art in Zig (`proofs/art.zig`), and seventeen of their browser decks run Zig hooks beyond the script (staging, per-tick rules, verb handling, page buttons, typed commands, choices, doorways), so a proof played from its script alone is a different, sometimes unwinnable, game. The maintainer chose on 2026-11-28.

**Decision.**
1. **Scripts now.** Every proof's script is a `.bespoke` file under `proofs/scripts/`, which the proof loads with `@embedFile`, so the Studio opens the text the proof runs.
2. **Built into the page.** Project > Open example lists every demo (`studio/examples.json`), bundled in `site/studio.html` as gzip-compressed JSON by `tools/build_examples.py`; an example lives in the page until Save writes it into an empty folder. A demo whose deck runs Zig hooks opens with a note naming them; the manifest's hook list is tested against `proofs/wasm_deck.zig`.
3. **Snapshot backdrops.** Each code-drawn scene's backdrop is drawn once, alone, by the render harness and kept as an indexed 320x180 PNG under `proofs/scripts/art/`; the example's script gains its `image ... from` and `backdrop:` lines. The proof keeps drawing in code until its porting item.
4. **Mechanics later.** Phase 50 holds one item per demo whose Zig code the Studio cannot run (`P50-04` onward), each moving that code into the language or the script.

**Consequences.** The Studio page grows by about 80 KB (to about 1.96 MB of 2 MiB). The render test compares every committed snapshot with a fresh drawing, so a theme change that moves a backdrop fails until `--snapshots` is run. Snapshots sample the 1280x720 frame down to 320x180, so lettering painted into scenery comes out as smudges to paint over. Three proofs the render harness does not draw (The Saltmarket, The Word Foundry, The Cinder Table) have no snapshot yet.

**Alternatives:** offering only the demos that play the same from their script, rejected because the maintainer asked for every demo; porting every mechanic first, deferred to Phase 50's items; example folders in the repository, rejected because the published site could not reach them.

Amended by D-314. Studio’s bundled picker covers the showcase roster.

## D-214 Scripts Name Their Player, Their Props' LOOK Text, and Where a Transition Lands (2026-11-28, status: accepted; P50-14, extends D-208)

**Context.** Porting the proofs into their scripts (Phase 50) found three things each deck said in Zig that no script could: who the player is (thirteen proof scripts have no routine, so `host.player_actor` finds no one, and each deck passed `.player`), a prop's LOOK text (`add_hotspot`'s examine text, shown when no handler answers), and which mark a scene change lands the player on (D-208 uses the first mark; the Bell Tower's descent lands on the stair foot). The maintainer chose on 2026-11-28.

**Decision.**
1. `player <Name>`: a top-level line naming the player, who must be in some scene's cast. `host.start_script` returns it before the first routine's actor. It rides in a new optional `PLYR` section, which an older reader skips and falls back to the routine rule.
2. `look <Prop>: "text"`: a top-level line giving a prop's LOOK text, which must name a scene's prop. It sets the hotspot's examine text, already carried in `PLAC`, so no format changes. A click already showed that text when no handler answered; a typed LOOK now does too, when the text differs from the prop's name.
3. `transition to scene X at Mark`: a new opcode, `transition_scene_at` (0x45), with the mark; `host.follow_transition` places the player on that mark, even within the room. Unquoted names already swallow `at`, so codegen splits a name at its last " at " only when the whole is not a declared scene and the part before is; a scene named with "at" keeps working. An unknown mark is the `UnknownMark` error at the statement.

**Consequences.** A script can be its whole game for the proofs that only needed these. A package using `at` holds an opcode a 1.2 reader rejects when it validates the code; one with a `player` line plays in a 1.2 reader with the routine rule. `look` now has two meanings, told apart by what follows the colon. No golden changed. Pinned by compiler, host, and package tests and three `d214-player-and-arrival` conformance cases.

**Alternatives:** the player in a scene block, not chosen; reordering marks so the first is right, rejected because a scene entered from two sides has no single right first mark; `LooksAt` handlers for every prop, rejected as many lines for one sentence each.

## D-215 Room Blocks Say Where the Cast Starts, and Scripts Say How Fast They Walk (2026-11-28, status: accepted; P50-07)

**Context.** Porting The Borrowed Beard found two more things its deck did in Zig: putting each cast member on their own starting mark (Rook on Room7, Bramble on his bed, Wick at the counter) where the script's rule puts everyone on a scene's first mark, and giving each a walking speed (10 to 13; The Long Gallery's Corin walks at 2). The Living Village, The Copper Weathercock, and The Long Gallery need the same. The maintainer chose on 2026-11-28.

**Decision.**
1. `start <Actor> at <Mark>` is a room-block line: the actor must be in that scene's cast and the mark one of its marks, and an actor starts once. It replaces the actor's entry in the compiled cast list, so the existing `CAST` section carries it.
2. `speed <Actor> <N>` is a top-level line, 1 to 100, for a cast member; the name is one word or quoted, since an unquoted name would run into the number. It rides in a new optional `SPED` section. `host.place_cast` and the routine start use it (`host.speed_of`), else the standard 10.
3. The Studio's room editor carries `start` lines through its rewrite of a block, as written; it does not move them yet.

**Consequences.** A script places its whole cast. A package with speeds plays in a reader without `SPED` at the standard speed. Pinned by compiler and package tests and two `d215-starts-and-speeds` conformance cases.

**Alternatives:** a start mark on the `cast:` line, not chosen, as it crowds the cast list; a top-level start line naming scene and mark, not chosen, as the room block already holds where things are; no speeds, rejected because The Long Gallery's slow walk is the puzzle's timing.

## D-216 Scenes Carry Their Names, and Scripts Answer Arriving and Leaving (2026-11-28, status: accepted)

**Context.** Writing The Sunken Vault showed two gaps the maintainer and a playtester raised. A scene's display name was a separate `name` line after the scene, though it is part of the scene itself. And a script could not react to the stage arriving in or leaving a scene: the engine tracked the change only for music, `when X arrives at <Mark>` fires only for walks (D-036), and the Vault kept its own `At(Scene, room)` facts in every movement handler. Puzzles that reset when the player leaves need a hook that fires however the player left. The maintainer chose on 2026-11-28.

**Decision.**
1. `scene <Name>: "<Display name>"` gives the scene's name in its header, in either header form; it is stored as a `name` line is, and a second name for the scene is refused. The Studio's Cast window rewrites it inside the header.
2. `on enter <Scene>:` and `on leave <Scene>:` are cue handlers for the engine's `EntersScene` and `LeavesScene` cues, the scene their one argument. The VM notes every scene change, by script or host; `host.tick` fires leave then enter, and their handlers run on the next tick. A lowercase name handles any scene without its own handler, since a cue takes its most specific handler (D-072).
3. The engine remembers `Visited(<Scene>)` when the stage leaves a scene, so in an `on enter` handler `not Visited` means a first visit. `Visited` is an engine relation new in 1.3 (D-180): it is kept only for a script that reads it, and a game that declared its own, as Lantern Watch does, keeps its own with a warning.

**Consequences.** No package format changes: handlers are cue handlers and `Visited` is a fact. A game that uses neither has the same facts and goldens as before; no golden changed. The Vault's names moved into its headers with a byte-identical package. The scene change is not saved, so a change made by a host between ticks and followed by a load before the next tick fires no event. Pinned by compiler, host, and Studio tests and a `d216-scene-events` conformance case.

**Alternatives:** a `name` line inside the scene block, not chosen, since the name is the scene's identity rather than one of its details; `Visited` set on arrival, rejected because a first-visit check in `on enter` would always see it set; running every matching enter handler, rejected to keep one rule for all cues.

## D-217 The Engine Keeps Here(<Scene>) for the Scene on Stage (2026-11-28, status: accepted; extends D-216)

**Context.** After D-216, the maintainer asked that the demos drop their own scene bookkeeping. The Sunken Vault's direction commands ask where the player is with `At(Scene, room)` facts that every movement handler forgets and remembers; The Harbour's `HarbourAt` is written by its Zig host. D-216's events could keep such a fact from one `on enter room:` handler, but a scene with its own enter handler would skip it, since a cue takes its most specific handler. The maintainer chose on 2026-11-28.

**Decision.** The engine keeps `Here(<Scene>)`: true of the scene on stage and no other. `host.tick` moves it with every scene change, however made, before the leave and enter handlers are fired, so they read the new scene. As `Visited` is (D-216, D-180), it is new in 1.3, kept only for a script that reads it, and a script that declared its own `Here` keeps its own with a warning.

**Consequences.** A game that reads neither has the same facts as before; no golden changed. A scene change made during a tick moves `Here` at that tick's end, so the statements after a `transition` in the same handler still read the old scene; one a host makes between ticks (a doorway taken after a walk) moves it at the start of the next tick, before that tick's handlers run. The Harbour found the second case. Pinned by host tests and a `d217-here` conformance case.

**Alternatives:** a `Here` the script writes from `on enter room:`, rejected for the reason above; a condition form such as `if in scene Courtyard`, not chosen, since a fact also works in `when` rules, goal needs, and the State drawer.

## D-218 A Walk to Another Scene Sets the Actor Down There (2026-11-28, status: accepted; extends D-214, D-217)

**Context.** Making each of Lantern Watch's landings a scene (D-217) left the Keeper's routine with nowhere to walk: `walk Keeper to WatchRoom` named a mark, and the watch room is now a scene. Scenes are not joined by walkways, so a walk across them found no path and the walk did nothing. The maintainer chose the form on 2026-11-28.

**Decision.** `walk <Actor> to <Scene> at <Mark>` names a mark in another scene, as `transition to scene <Scene> at <Mark>` does (D-214), and the compiler refuses a mark that scene does not declare. When no walkway reaches the mark, even through blocked marks, the actor is set down on it and has arrived, as at the end of a walk, so `when <Actor> arrives at <Mark>` runs and the routine carries on. A walk that a walkway reaches is walked as before, and one whose only walkway is blocked is refused, so a block is never jumped.

**Consequences.** No package section changes: the walk already carries a mark, and only the compiler reads the scene. A walk within a scene, and a host's walkways between rooms (The Tavern Heist, The Copper Weathercock), behave as before; no golden changed. Pinned by a spatial test and a `d218-cross-scene-walk` conformance case.

**Alternatives:** a `move <Actor> to <Scene> at <Mark>` statement, not chosen, since the author means a walk and the routine waits on it as on one; setting the actor down on every cross-room walk, rejected after it broke the Tavern, Weathercock, and save tests, whose hosts join rooms with walkways.

## D-219 host.tick Steps a Script's Societies (2026-11-28, status: accepted; answers Q-030)

**Context.** A script's `society` ran only when a host built `host.ScriptSociety` and stepped it after each tick. The Harbour's host did; the stock browser runtime and the Studio did not, so the Studio's Harbour could never be won (P50-04). The Living Village and The Larkspur Observatory stepped theirs in proof code. The maintainer chose on 2026-11-28.

**Decision.** `host.tick` steps every declared society once a tick, after the rules, subsystems, scene events, and weaves, where hosts stepped them. The VM owns one `Society` per declaration, built on first use from configuration alone (`Society.configure`); it holds no state a save needs, since every need, trade, and arrest is a fact (D-034). `initialize_subsystems` seeds a society's starting facts once, when its first member has no currency fact, so a restored save is never reseeded. `host.society(vm, compiled, index)` gives a host the VM's instance. `ScriptSociety.step` does nothing, so a host written against 1.2 still runs its society once a tick.

**Consequences.** The Harbour's host, the Village's deck hook, and the Observatory's two step calls are gone; every transcript golden is unchanged. The Observatory's State tab staging calls `initialize_subsystems`, which now seeds the staff, so its two render hashes change: the header counts 41 facts where it counted 32, and the panel 22 where it counted 13; the drawing is otherwise the same. A script that names a society relation in its own rules before the society interns it still gets an ordinary relation (unchanged). Pinned by a host test and a `d219-society-steps` conformance case.

**Alternatives:** the stock runtimes step societies and `host.tick` does not, rejected because every custom host would repeat it; a line in the `society` block opting in, rejected as ceremony for the common case.

## D-220 A Walk Over to Act Is Not an Arrival (2026-11-28, status: accepted; amends D-036)

**Context.** A USE click on The Donkey of Lamp Point's hatch walked Tamsin to the hatch's mark (D-092), and that walk's end ran `when Tamsin arrives at HatchMark`. The click then fired `Uses(Tamsin, CellarHatch)`, whose handler walks her to the mark she stood on, which D-036 counts as a second arrival, so Cudgel shoved her twice. The showcase hid this with an `on_act` hook; the Studio could not (P50-09). The maintainer first chose that a walk to the mark an actor stands on should not arrive; that conflicts with D-036, which keeps it so a click on the ladder underfoot still climbs out, and the maintainer chose this instead on 2026-11-28.

**Decision.** The walk a host makes to bring the player over before a clicked action ends without an arrival (`SpatialSystem.walk_to_act`, a motor flag any new walk clears). The action it then fires decides what happens: a handler that walks to the same mark raises the one arrival. The browser runtime, the stock runner, and `host.Session` use it for every approach. D-036's other rules stand, the zero-length walk included.

**Consequences.** Lamp Point's deck drops its `on_act` hook, so its Studio example lists no Zig hooks. No golden changed. A script that relied on a click's approach alone to fire an arrival rule, with no walk in the action's handler, now needs that walk; no shipped script did. Proof hosts that drive their own window loops keep their own walks. Pinned by a spatial test and the Lamp Point deck's one-click, one-shove test, now without the hook.

**Alternatives:** a walk to the mark an actor stands on never arrives, rejected because a click on the hatch while standing on it would do nothing (D-036); keeping the Zig hook, rejected because the Studio cannot run it.

## D-221 A Script Declares Its Page Buttons (2026-11-28, status: accepted; extends D-095)

**Context.** Five showcase decks answer page buttons with Zig (`on_action`, D-095), which the Studio cannot run, so their examples cannot play as the showcase does (Phase 50). The maintainer asked for a script form on 2026-11-28 and chose the shape and its dialogue rule.

**Decision.**
1. `button <Cue>: "<Label>" [key <K>]` declares a button, mirroring `command <Cue>: "<words>"`. A label is 1 to 24 characters; a key is one letter other than H, I, N, R, and S, which the pages keep for hint, inspector, step, rewind, and the solution step (digits answer dialogue); at most eight buttons, each cue and key once.
2. Pressing a button closes an open dialogue offer, as any action of the player's own does, fires `<Cue>(<player>)`, and takes a tick (`host.press_button`). An unanswered button says "Nothing happens."
3. The buttons ride in an optional `BTNS` section. The browser runtime exports `wasm_button_count`, `wasm_button_label`, `wasm_button_key`, and `wasm_press_button`; the showcase wrapper, the Studio's play window, and the `bespoke init` page build a button for each, and the desktop window maps each key to a `press_button` action that the stock runner presses.

**Consequences.** The Pip-Spitting Green's Spit is its script's `button Spits: "Spit" key P`, and its deck drops `on_action`; no golden changed. The four other decks' buttons drive engine features (a party switch, a watched room, the spell combiner, card rounds) or Zig rules (the fire escape's grid acts), so they move as those become script. The desktop window binds keys but draws no buttons; a host with its own window loop binds them by calling `set_button_keys` and handling `press_button`. Pinned by package, host, parser, and window tests and two `d221-buttons` conformance cases.

**Alternatives:** `button "Label" fires Cue`, not chosen, to read as `command` does; buttons that wait while a dialogue offer is open, not chosen, since the Green's Spit has closed the offer since D-095.

## D-222 A Script Names Its Party (2026-11-28, status: accepted; extends D-025)

**Context.** The window has drawn party portraits and switched members on clicks and the number keys 1 to 4 since D-025, but only for a host that registered the party in Zig. The Well of Three Tides did, on the desktop, and its showcase deck switched with three page buttons (`on_action`), so the Studio could not play it (P50-10). The maintainer chose the form and what the stage does on 2026-11-28.

**Decision.**
1. `party <Name>, <Name>...` lists two to four members, each in some scene's cast, in portrait order. A `player` line names the starting member and must be one of them; without one the first member starts.
2. Switching to a member (`host.switch_player`) moves the stage to the scene the member stands in, so `on leave` and `on enter` run on the next tick as for any scene change, and fires `Switches(<Member>)`. No tick passes; the host keeps the member as its player.
3. The party rides in an optional `PRTY` section. The browser runtime draws the portraits, switches on a portrait click and on the number keys while no dialogue is open, and exports `wasm_party_count` so a page holding many decks passes those keys only to a game with a party. The stock runner registers the party and handles the window's switch.

**Consequences.** Three Tides lists `party Ossie, Nell, Juno` and `player Nell`; its deck drops `on_action` and its page its three buttons, and its help says to click a portrait or press 1 to 3. The desktop proof reads the party from the script. Its browser golden changes 13 hashes and nothing else, because the browser now draws the portraits the desktop draws; facts, ticks, and banners are the same. Pinned by host, parser, and package tests, the deck's clicks-and-keys test, and a `d222-party` conformance case.

**Alternatives:** `player Nell, Ossie, Juno`, not chosen, since the party and who starts are two facts; a stage that stays put when the player switches, not chosen, since each member plays in their own scene.

## D-223 A Script Fires a Cue (2026-11-28, status: accepted)

**Context.** Seven showcase decks answer clicks with Zig (`on_act`), each for a different gap. The Pip-Spitting Green's TALK on the judge opened a menu in Zig whose first choice spat, because a script's choice could not do what a button or a click does. The maintainer chose a `fire` statement first on 2026-11-28, of the gaps found (fire, start a routine, start a duel, counts in text).

**Decision.** `fire <Cue>(<Actor>[, <Target>[, <Target>]])` in any body queues the cue. The VM holds no handler table (D-029 kept it so), so the `fire_cue` opcode (0x57, the cue's name as an interned entity, as choice text is, and an argument count of one to three) appends to `VM.pending_fires`, and `host.tick` fires them after weaves, as it dispatches weaves. Each handler runs on the next tick; a cue nothing answers does nothing. Arguments may be the handler's parameters. `fire` is matched as a word, so a parameter named `fire` still reads `fire is lit`.

**Consequences.** The Green's script answers `TalksTo(Tamsin, JudgeMarrow)` with three choices, the first `fire Spits(Tamsin)`; its deck drops `on_act` and `on_choice` and has no Zig hooks but the solve key. The desktop window keeps its own menu. Its transcript digest changes because the choice texts are new entities and object ids moved; its four facts are the same by name. A package that uses `fire` carries an opcode 1.2 readers refuse, as `transition ... at` (D-214) already does. Pinned by a host test and two `d223-fire` conformance cases.

**Alternatives:** firing at once inside the tick, rejected because the VM would need the program's handler table; a `start` statement, a `duel` statement, and counts in text, recorded for The Saltmarket, Brackwater Barbs, and The Cinder Table and not built yet.

## D-224 The Studio Page Carries Its Modules Gzip-Compressed (2026-11-28, status: accepted; amends D-195)

**Context.** The Studio page embedded its compiler and play modules as plain base64 (D-195). With D-223 the page reached 2,099,719 bytes, 2,567 over its 2 MiB budget (D-141, D-157). The maintainer chose compression over a larger budget on 2026-11-28.

**Decision.** `tools/build_studio.py` embeds both modules gzip-compressed (level 9, no timestamp, so builds stay byte-stable) in base64, as it already embeds the examples (D-213). The page inflates each once, on first use, with the browser's `DecompressionStream` (`studioModule` in `studio/play.js`). An exported game page still inlines the play module as plain base64, inflated at export, so exported pages and `tools/pack_game_page.py` are unchanged.

**Consequences.** The page is 939,136 bytes. The Studio now needs `DecompressionStream`, which its examples already needed. The modules' own budget (1.5 MiB, D-159) still measures them uncompressed. Pinned by the Studio smoke, which plays, exports, and opens examples from the built page, and by `check_web_budgets.py`.

**Alternatives:** raising the page budget to 2.5 MiB, not chosen, since the page would keep growing toward it.

## D-225 A Script Chooses a Path and Starts a Routine (2026-11-28, status: accepted; extends D-052, D-223)

**Context.** The Saltmarket's deck opened its three ways in with a Zig menu that called `select_path`, and ran the chosen way's solution routine when Tamsin took the logbook (`on_act`), because a script could neither choose a path nor start a routine (P50-12). The maintainer chose the forms on 2026-11-28.

**Decision.** `choose path <Name>` selects a declared path, as a host's `select_path` does, and `start <Routine>` runs a declared routine for the actor its declaration names. Both are checked against the declarations when the script is read. Like `fire` (D-223), each queues (`choose_path` 0x58, `start_routine` 0x59, the name as an interned entity) and `host.tick` acts on it as the tick ends, after fired cues: a second path is refused quietly, as `select_path` refuses it, and a routine whose fiber is still running is left alone (`Fiber.routine_entry` records which routine a fiber runs). `choose` and `start` are words, so a parameter of either name still reads `start is set`.

**Consequences.** The Saltmarket's script lays out the market, opens with a `Welcome(BrokerQuince)` routine offering the three ways in, and answers `Takes`/`Uses(Tamsin, Logbook)` with `start SolveCunning` and the like; its deck keeps only its intro and solve key. The desktop proof stages itself as before, so its transcript and render goldens are unchanged. The browser golden runs a tick later; the opening frame holds no facts, since the offer opens on the second tick, and a scrubbed frame holds 20 facts where it held 12, since a script's choice set records the inspector's branch facts. A path's own facts run the tick after it is chosen, so the deck tests tick once more before checking the locked gates. Pinned by a host test and two `d225-choose-and-start` conformance cases.

**Alternatives:** `take path` and `run`, not chosen; `start <Routine>(<Actor>)`, not chosen, since a routine's declaration already names its actor.

## D-226 The Engine Takes a Duel's Turns, and a Script Starts One (2026-11-28, status: accepted; extends D-035, D-078, D-082, D-083, D-085)

**Context.** The duel module (D-035) scored rounds, but who attacks, how a round is offered, what the foe says when stumped, and when the duel ends lived in the Brackwater Barbs proof (`Bout`, D-078, D-083), with its knowledge dealt in Zig (D-082) and its fencers' own stumped lines in a Zig table (D-085). The deck started duels with an `on_act` hook and answered rounds with `on_choice`, which the Studio cannot run (P50-11). The maintainer chose the move and the forms on 2026-11-28.

**Decision.**
1. `Bout` moves into the engine (`src/bout.zig`) unchanged in its rules; it reads stumped lines from the declaration. The VM owns one duel and bout per declaration, built on first use, re-pointed at the live world on every use.
2. A duel block may write `deal among <Name>, ...`, which `host.tick` deals once from the game's dice (D-184) with D-082's percentages, applying `tier` lines with it, and `stumped <Name>: "line", ...`. A bookkeeping fact, `#DuelDealt`, records the deal, so a restored save is never dealt again; a host that deals by its own rules calls `bout.mark_dealt` before its first tick.
3. `duel <Player> with <Foe>` (opcode 0x5A) queues a duel that `host.tick` starts as the tick ends, seeding the bout's picks from the dice once and opening its first round. A player already in a duel starts none.
4. `host.answer_duel` plays a chosen answer and opens the next round, or ends the duel and fires `WinsDuel(<Winner>, <Loser>)`. The browser runtime calls it for any generated choice no deck hook takes, and shows the round's lines as click-through messages (D-080).

**Consequences.** Brackwater Barbs' script lays out its three scenes with their doorways, starts, and speeds, starts a duel from each fencer's `TalksTo`, and deals and stumps in its duel block; the deck keeps its intro and [S] key. The desktop proof plays the engine's `Bout` and keeps its fixed and clock-seeded deals, marking them; its transcript gains the `#DuelDealt` fact. The browser golden changes the deck's 13 lines: the deal comes from the game's dice (93 facts where 102 were), and the harness's walk clicks the doorway marks in their new place in the waypoint order. The packages carry a `DBTS` section and a new opcode that 1.2 readers refuse. Pinned by host tests, a package test, the deck's duel and rotation tests, and a `d226-duel` conformance case.

**Alternatives:** `remember` lines for the fencers' knowledge (D-078's first form), not chosen, since D-082 made the deal random by design; a statement naming the duel declaration, not needed while a script has one duel; answering rounds in `host.Session`, not done, since the desktop proofs drive their own windows.

## D-227 A Line Names Values: `{param}` and `{count ...}` (2026-11-28, status: accepted)

**Context.** The Cinder Table's deck wrote its tally, its hand counters, and each play's announcement in Zig, because a script's line could not say a number or a name it was given (P50-21). The maintainer chose two forms on 2026-11-28 and left lists out.

**Decision.** A `say` text may hold `{name}`, a handler's or a `when each` row's parameter, said by its display name, and `{count Rel(a, b)}`, how many facts match, `_` matching anything and a parameter standing for its value. Values are read as the line is said. The compiler turns the text into a template, each placeholder written `{}`, and code that pushes each value (`push_local`, or the new `count_facts` opcode 0x5C); `format_text` (0x5B) renders the line and interns it, as every line is, so the speech log, saves, and rewinds carry it. Any other `{...}` is refused (`UnknownPlaceholder`), as are more than eight values in a line.

**Consequences.** The Cinder Table's script lays out its table as the deck did, names its twelve cards, announces each play from a `when each Played(who, card)` rule, and answers LOOK on the tally, the tokens, and each seat with counts; the deck keeps its intro, solve key, and Next round page button, which steps ticks and has no script form. A seat says how many cards it holds where the deck listed them. The desktop transcript gains the twelve announcements, each a tick after its play, since a `when each` body runs on the next tick; the browser golden changes 12 lines for the same reason and the new texts. Every distinct rendered line is a new interned entity, which a long game with many counts grows by one name per distinct line. Pinned by two `d227-text-values` conformance cases and the deck's Cinder test.

**Alternatives:** `{list Rel(...)}`, listing the matches, not chosen for now; reading values when the rule fired rather than when the line is said, not chosen, since a line says what is true as it is heard.

## D-228 A Script Watches Another Room (2026-11-29, status: accepted; extends D-138)

**Context.** The browser runtime can show another room read-only while the player stays put (`watch_scene`, D-138), but only a deck's Zig set it: The Long Gallery's V button did, so the Studio could not (P50-19). The maintainer chose the form on 2026-11-28.

**Decision.** `watch <Scene>` and `stop watching` queue (opcode 0x5D, the scene or none) and take effect as the tick ends, like `start` (D-225): the engine keeps `Watching(<Scene>)`, one fact at most, so saves and rewinds keep the watch and a handler that tests it reads it as it was, which lets one button toggle it with two `if` lines. The browser runtime shows the room a host's own `watch_scene` names, else the one `Watching` names. `Watching` is reserved from 1.3; `watch` is a word, so a parameter named `watch` still reads `watch is on`.

**Consequences.** The Long Gallery's script lays out both rooms as the deck did, with its LOOK texts, speeds, and starts, adds `button Watches: "Watch the studio" key V`, and answers the rope and Audra; its deck keeps its intro and solve key, which presses the button. The desktop proof drops its own rope and easel hotspots and takes the room blocks' layout, so the window draws the rope by the studio arch as the page does, and Corin, walking farther, catches Pell at tick 10 where it was tick 7. The browser golden's later frames change: the watch is a fact, so pressing the button takes a tick and a rewind undoes the watch. Pinned by two `d228-watch` conformance cases and the deck's gallery test.

**Alternatives:** one `toggle watch <Scene>` statement, not chosen; a watch held outside the world, as `watch_scene` is, not chosen, since saves and rewinds should keep what the player sees.

## D-229 Scripts Know Where Actors Stand (2026-11-29, status: accepted)

**Context.** The Larkspur Observatory is one room, so every prop can be named from anywhere; its Zig refused a typed action unless Ines stood at the right mark, or within one mark of Pell, before the script ever saw it. Its Zig also lifted six grid-placed marks one unit off their cell centres to clear the message band (Q-013). The Studio runs neither (P50-16). The maintainer chose the forms on 2026-11-29.

**Decision.**
1. The engine keeps `StandsAt(<Actor>, <Mark>)` for each actor at rest on a mark, one fact per actor and none while it walks, refreshed as `host.tick` begins and ends, for a script that reads it (as `Here`, D-217). It is reserved from 1.3.
2. `if A is near B:` (opcode 0x5E) holds when the two stand on one mark or on marks a walkway joins, a walking actor counting from the mark it last reached, as the proof's `within_reach` did; `is not near` negates it.
3. A grid's `place <Mark> <x> <y> up <N>` sets the mark N world units above its cell centre.

**Consequences.** The Observatory's script lifts the working floor's marks `up 1`, places its props and its two extra walkways in a room block with starts and speeds, and has each action check `StandsAt` or `near` and say the proof's refusal; typed lines go through the stock command bar, so the deck keeps its intro and solve key. Refusals now come from handlers, so they take a tick and show as speech. `host.present` records `Presented` before the handler runs, so a presentation refused for distance still counts toward Pell's rattled and broken states, which the Zig refusal prevented; the solve key and the desktop route walk to Pell first. The desktop route now does, so its transcript runs later from that point; the inspector staging and the browser golden count the `StandsAt` facts. Pinned by a `d229-stands-and-near` conformance case, the Observatory's render frames (the lifted marks draw where the Zig put them), and the deck's typed-command test.

**Alternatives:** conditions checked against the spatial system with no fact, not chosen, since a fact also serves `when` rules and the State drawer; moving the whole grid row, not chosen, since its props stay on the row.

## D-230 Scripts Change Grid Cells Through Their Facts (2026-11-29, status: accepted)

**Context.** The Castle Fire Escape's Zig lit the tapestry with `grid.ignite`, wet the door's cell, and after every tick revealed the door when the tapestry beside it caught and collapsed it if its own cell burned (P50-15). The Studio runs none of it. A grid's cells are already facts on the grid entity (`CellFlammable(Grid, index)` and the rest, D-054), which a script can name with a number for the index.

**Decision.** A script reads and writes a grid's cell facts with the ordinary forms, and the spec says so: `if` and `when` read a cell, `remember` and `forget` change one, and lighting a cell is `forget CellFlammable(...)` with `remember CellBurning(...) for N ticks`, N being the grid's `burn` rate. No new statement.

**Consequences.** The Fire Escape's room, its three buttons (F, L, T), its USE handling, and both door rules are script, so its deck keeps its intro and solve key, and the desktop proof presses the script's buttons. The door rules are `when` rules, which react on the tick after the grid changes, so the door shows and burns a tick later than under the Zig rule; the desktop transcript says so from the second failure on. A refusal is a handler's line and takes a tick. Wren walks at speed 4 from her start mark, as the Zig staging set. The goldens count `StandsAt(Wren, ...)`, which the script reads. A light written by hand repeats the grid's `burn` number, so the two can drift apart; an `ignite` statement would remove that, and waits for a second game that needs it. Pinned by a `d230-cell-facts` conformance case and the Fire Escape's run.

**Alternatives:** an `ignite <Grid> <x> <y>` statement, not chosen yet, since fact writes already say it; conditions on cells by coordinates, not chosen, since the index form already reads.

## D-231 A Spellbook Is Worked at a Prop (2026-11-29, status: accepted)

**Context.** The Word Foundry's Zig opened a three-step word menu at the crucible, read typed `combine forge ember bolt` and `cast kindle`, and offered the spellbook's words as completions (P50-20). Only Zig could call `host.combine` and `host.cast`, so the Studio's example could learn words and never cast. The maintainer chose the forms on 2026-11-29.

**Decision.**
1. A spellbook takes `at <Prop>`, a prop some scene lists, carried in an optional `SPAT` section. USE or TALK on that prop, clicked or typed, opens an engine-made menu instead of firing the cue: power, then element, then form, each offering the words of that kind the caster knows and a way to step back. A full triple combines at the prop. The menu keeps its progress in the offer's action ids (the step and the chosen words' indexes in the book), so it is World facts and survives saves and rewinds. `host.offer_spell_menu` and `host.answer_spell_menu` serve every host.
2. The stock command bar reads `cast <Spell>` and `combine <Word> <Word> <Word>`, words in any order, in a game with a spellbook, as the command `Casts`, which fires at the book's prop when it is in the caster's room. Completion offers the two verbs, the words the caster knows, and the spells they can cast.
3. The engine's sentences for both are phrases (`SpellPower`, `SpellElement`, `SpellForm`, `SpellStepBack`, `SpellNoWords`, `SpellFizzles`, `SpellUnlearned`, `SpellWordUnknown`, `SpellCombineHow`).
4. A crucible's status is the script's: a handler and a `button` with `{count ...}` lines.

**Consequences.** The Word Foundry lays out its room, answers USE and TALK on its clues, and says its status in its script, so its deck keeps only its intro and solve key. Its page loses the Combine words button, since a button fires a cue and cannot open the menu; USE on the Crucible does. A look at the crucible is a handler and takes a tick, so the browser golden's later frames run one tick later; the desktop transcript does not change. A game whose script overrides one of the new phrases does not load in a 1.2 reader, which refuses a phrase key it does not know, as with any phrase a release adds. `dispatch_command` renders a spellbook refusal into a buffer the host module owns, which holds one reply at a time. Pinned by two host tests and the `d231-spell-menu` conformance cases.

**Alternatives:** a `combine <Caster>: <Words> on <Prop>` statement with the author writing the menu as dialogue, not chosen (fourteen choices for this game); script `command` lines per spell, not chosen, since every spellbook game would repeat them; an engine `words` command, not chosen, since the script says the status in its own words.

## D-232 Demos Draw Their Own Pixel Art, Everywhere (2026-11-29, status: accepted)

**Context.** The Studio's examples got their backdrops as captures (D-213): each proof theme's 1280x720 drawing, cut to 320x180 by keeping one pixel in sixteen. Text and thin lines break up, and the capture holds only the backdrop, not the props and signs the theme draws over it. The maintainer opened the Pip-Spitting Green in the Studio and found it illegible, and chose on 2026-11-29 to redraw the demos as pixel art that lives in their scripts, drawn the same everywhere, over a Studio-only replacement.

**Decision.**
1. A redrawn demo's script names its art (`image ... from`, `backdrop:`, `sprite`, `look`, `area`) and lays out its room, so the showcase, the desktop window, and the Studio draw one picture. State a theme drew (a wind sign, a moved flag) becomes a sprite whose look the script picks with `Looks`.
2. The art is painted by code in `tools/draw_art.py` at 320x180, deterministic, with any lettering in a 5x7 pixel font; the PNGs are committed beside the script, and `--check` and `tests/test_draw_art.py` fail when one differs from its painter.
3. A script that names PNG files compiles only where it can read them, so the demo compiles into a package in `build.zig` (one line in its table, as the Lamplighter and the Tide Beacon already did), and its proof, browser deck, and render goldens load the package.
4. A scene whose script declares a backdrop needs no capture: the render harness skips it, and the build's capture list and the test's count shrink by one per redrawn scene.

**Consequences.** The Pip-Spitting Green is the first: a harvest-fair lawn by the harbour, its room block at the desktop proof's exact positions, a windsock that streams while the breeze blows, and pegs that move nearer the chalk when Tamsin moves them, which replace the theme's text line and flag. Its desktop transcript is unchanged but for the final digest, since new entities shift the ids the digest hashes. The showcase now uses the desktop's layout, so its deck's walks run longer and its later frames differ; the render golden loses its `+wind_blowing` and `+pegs_tampered` variants, which toggled the theme's drawing, and a browser test checks the windsock and pegs instead. People are still the engine's discs until a demo gives them sprites. P50-28 tracks the rest.

**Alternatives:** keep captures but average the pixels and drop their text, not chosen, as it stays a stand-in; drawn art in the Studio only, not chosen, since the two would look different; 1280x720 backdrops, not chosen, as it breaks the 320x180 art model (D-152).

## D-233 Proof Pages Carry Their Module Gzip-Compressed and Share One Package Loader (2026-11-29, status: accepted; extends D-224, D-232)

**Context.** Redrawing every demo as script pixel art (P50-28, D-232) embeds each demo's compiled package in `bespoke-proofs.wasm`. After six packaged decks, `bespoke-proofs.wasm` reached 1,399,846 bytes and each standalone proof page reached 1,891,147 bytes (under 206 KB below its 2 MiB budget) because `tools/build_site.py` inlined raw base64 Wasm and `wasm.script_deck_with` instantiated `load_package_linked` per distinct section bitmask.

**Decision.**
1. `tools/build_site.py` embeds `bespoke-proofs.wasm` gzip-compressed (level 9, `mtime=0` for byte-stable builds) in base64, and `tools/proof_page.js` inflates it once on boot via `DecompressionStream('gzip')`, matching the Studio page (D-224).
2. `proofs/wasm_deck.zig` loads packaged proof decks through a shared `package_deck_with` helper backed by `WasmRuntime.load_package_bytes` (D-195), so the multi-deck module links one full package loader instead of instantiating `load_package_linked` per section mask. Single-game builds keep `wasm.script_deck_with` and the D-187 per-section savings unchanged.

**Consequences.** Standalone proof pages shrink from ~1.93 MiB to ~600 KB, well under the 2 MiB budget. Proof pages now require `DecompressionStream`, as `site/studio.html` already does. `bespoke-proofs.wasm` keeps its uncompressed budget check in `tools/check_web_budgets.py`. Pinned by `tests/test_site.py`, `tools/check_web_budgets.py`, and `tools/browser_smoke.js` (Chrome opening `site/pips.html` from `file://`).

**Alternatives:** raising the proof page budget beyond 2 MiB, not chosen while gzip shrinks the pages by more than two-thirds.

## D-234 The Shared Proof Module Keeps a 2 MiB Uncompressed Budget (2026-11-29, status: accepted; updates D-159, extends D-232, D-233)

**Context.** Redrawing the showcase demos with embedded packages (`P50-28`, `D-232`) pushed the shared multi-deck browser module (`bespoke-proofs.wasm`, holding 17 packaged decks at `three_tides`) to 1,589,655 bytes, past the original 1.5 MiB (`1,572,864` byte) ceiling set in `D-159` and tracked in `tools/web_budgets.json`.

**Decision.** Raise `wasmModuleBytes` in `tools/web_budgets.json` from `1,572,864` to `2,097,152` bytes (2 MiB), matching `standalonePageBytes`.

**Consequences.** Because `tools/build_site.py` now gzip-compresses the inlined Wasm module on standalone proof pages (`D-233`), standalone HTML pages stay around 628 KB while holding all redrawn demo packages inside the shared module. Single-game `bespoke.wasm` stays well below 2 MiB. `tools/check_web_budgets.py` continues to enforce the 2 MiB uncompressed module limit and both page budgets.

**Alternatives:** moving packaged decks out of `bespoke-proofs.wasm` or splitting per-proof Wasm modules, rejected as unnecessary complexity once gzipped proof pages sit under one third of their 2 MiB budget.

## D-235 Scripts Declare and Open Branch Worlds; the Engine Runs Them (2026-11-29, status: accepted)

**Context.** The Copper Weathercock's deck forked its borrowed month in Zig, stepped the hypervisor after every tick, moved the weathercock prop into the whirl (a script could not move a prop), copied the flood and the note back into the real world when the loop closed, and set its banners (P50-13). The Studio runs none of it. The maintainer chose the forms on 2026-11-29.

**Decision.**
1. `branch <Name>:` declares a branch world: `for <Receiver>`, `keystone <Thing>`, `converge at <Scene> <Mark>`, `lasts N ticks`, and up to eight `carry` facts (written to the real world when the loop closes, as dream residue) and eight `keep` patterns (copied back from the branch then). Optional `BRCH` package section.
2. `open branch <Name>` (opcode 0x5F) queues it; `host.tick` forks it as the tick ends, steps it after everything else on later ticks, and when it collapses swaps `VM.world` back, hands the branch's clock to the real world, and fires `BranchResolves(<Branch>)` or writes `BranchExpired(<Branch>)` and fires `BranchExpires(<Branch>)` there. One branch is open at a time.
3. The branch runs in `VM.hypervisor`: a host's, attached before the first tick (the browser runtime does this for any program that declares a branch), or one the VM creates and owns.
4. The engine keeps `BranchTicksLeft(<Branch>, <N>)` in the open branch; it and `BranchExpired` are reserved from 1.3. The open branch is found from that fact, so the branch world (already snapshot state, D-048) is the only record.
5. `place <Thing> at <Scene> <Mark>` (opcode 0x60) sets a person on a mark at once, or moves a prop's hotspot there; the convergence check accepts a keystone prop whose hotspot stands on the mark.

**Consequences.** The Weathercock's script opens the month, places the weathercock, and says the closing lines; its room blocks join the scenes with exits and start the cast, so its deck keeps its intro and solve key, and with it every demo plays from its script alone. The theme reads the countdown from `BranchTicksLeft` rather than from the deck. The browser opens the branch on the opening tick, so its frames start at tick 1. The desktop proof still drives the hypervisor by hand as an API demonstration and never runs the script's opening statements, so the engine's branch code leaves it alone; its transcript prints the convergence waypoint's id, which the two new doorway marks shift. A desktop window running such a script reads the world from `VM.world`, which the stock runner's display does not yet follow during a branch. Pinned by three `d235-branch` conformance cases and the deck's tests.

**Alternatives:** a block that opens itself at the start, not chosen, so a script can open a branch later; outcome facts only, not chosen, since the script says the closing lines from cues; the engine moving the keystone when `ConvergenceReady` holds, not chosen, as `place` is general.

## D-236 The Save's Version 2 Keeps a Fiber's Routine Entry and Hyper-Temporal Flag; Restore Counts Have High Safety Ceilings (2026-12-01, status: accepted; answers Q-031, updates D-106 and D-187, extends D-225)

**Context.** Session 137's review found two save defects. A fiber records `routine_entry` so a script's `start <Routine>` can see the routine already running (D-225), and `is_hyper_temporal` so a restored fiber keeps its priority and spawning rules, but `write_vm_state` wrote neither: after a load or a rewind, the same `start` began the routine a second time. `read_vm_state` also left the replaced state's `pending_fires`, `pending_runs`, `pending_branch`, `script_transition`, `script_transition_mark`, and `scene_changed` in place, so a load could fire the previous run's work into the restored world. Separately, `fiber_count`, `rule_count`, and `agent_count` were unread `u32`s and `path_index` was unchecked, so a 32 MiB save with a valid CRC32 could ask for a million fibers of more than a kilobyte each (Q-031). Both fixes are save-layout or save-policy changes, so the maintainer chose them on 2026-12-01.

**Decision.**
1. **Version 2.** `SAVE_VERSION` is 2 and `MIN_SAVE_VERSION` stays 1. In each fiber record, after `local_base`, version 2 adds a byte for `is_hyper_temporal`, a presence byte for `routine_entry`, and the entry point as a `u32` when present. A version 1 save reads with both absent, so every earlier save loads unchanged; the reader rejects an entry past the program's code, as it already rejects a bad `pc`. The checked-in `tests/fixtures/compat/format-2-fibers.sav` holds one plain and one hyper-temporal fiber, and `src/save.zig` reads it on every test run.
2. **A load drops the replaced state's queues.** A tick's queues belong to the state that built them, so a restore clears the pending fires, runs, and branch, the script transition and its mark, and the scene-changed flag, beside the emitted cues and weaves it already cleared.
3. **High restore ceilings.** A save may restore at most 32,768 fibers (`8 * MAX_FIBERS`, eight times the spawn cap), 65,536 rules, and 65,536 walking agents; a reader that sees more refuses with `SavePayloadTooLarge` before allocating. A route's index is not checked against its length: `transition_actor` frees a route and leaves the index where the walk reached, so a save legitimately holds an index past an empty route, and the runtime already guards a non-empty one. D-106's guarantee is unchanged: the existing test still restores a save holding 4,097 fibers, above the 4,096 spawn cap, and the ceiling sits eight times higher.
4. **Waypoint ids are not checked against the graph.** A cross-build restore can legitimately hold waypoint ids that the current program numbers differently (D-162), and the runtime already handles an unknown id: `MotorAgent.step_tick` stops at one and `find_path_avoiding` now refuses a route whose endpoints or edges leave the graph. Refusing such a save at load would reject a load that works today, and `Q-031`'s option named waypoint validation only as a possible part of the ceiling.

**Alternatives:** re-derive a fiber's routine instead of saving it, rejected because a reload has no entry point to compare and a routine may be entered from several places; refuse saves above the 4,096 spawn cap, rejected as a break of D-106; validate every waypoint id against the current graph, rejected under point 4; append the fiber fields as a trailing table instead of inline, rejected because the record is read field by field and an inline append is the format's established shape.

**Consequences:** a save written from now on is version 2, and a 1.3 reader refuses it as an unsupported version rather than misreading it; every 1.0 to 1.3 save still loads. A save that lies about its counts is refused before it can allocate. `docs/COMPATIBILITY.md`, `docs/SECURITY.md`, and `docs/ARCHITECTURE.md` state the version and the ceilings.

## D-237 The Studio Keeps a Recoverable Workspace in the Browser (2026-12-01, status: accepted; answers Q-032, amends D-151 item 6)

**Context.** D-151 item 6 said the Studio keeps no project state of its own, but commits `cb5991d` and `731ee26` gave it `localStorage` (tools, autosave, the last run's snapshot, drafts) and IndexedDB `bespoke.studio` (the last project's file handles and a draft copy of files), so a refresh could reopen the project and a lost edit could be recovered. The docs and the Studio's own header still claimed otherwise (Q-032).

**Decision.** The maintainer chose on 2026-12-01 to keep the behaviour and correct the claim. The Studio may keep a workspace in its own browser storage: the last project's file handles and bytes, its drafts, the open tools, the autosave setting, and the last run's snapshot. A project's files on disk remain the source of truth: nothing is written back without Save, the bytes an editor changed stay in the page until then, and reopening the folder reads the files as they are. The storage belongs to the origin and is cleared by the browser's site-data controls; `Close project` and `Lose edits` discard the in-page copy as they always did. No engine state, package, or credential lives there.

**Alternatives:** remove the persistence, rejected because the maintainer wants a refresh to recover work; keep the persistence and leave the docs saying otherwise, rejected as a claim the code contradicts.

**Consequences:** `docs/ARCHITECTURE.md`'s Studio row and `Claims vs. code` row, and the header comment in `studio/studio.js`, now describe the workspace; the `Claims vs. code` row is removed because the claim is corrected.

## D-238 The Browser Keeps 32 KiB per Rewinding Slot and Names a Moment That Does Not Fit (2026-12-01, status: accepted)

**Context.** The browser's ring of 32 snapshots stored each moment in an 8,192-byte slot and returned silently when a write did not fit (`record_snapshot`). Measured across the nineteen proof decks, the largest moment was 8,185 bytes (the Copper Weathercock with its open branch), so the whole showcase was one fact below losing every rewind, and a game past the line had a timeline that looked complete and was not.

**Decision.** `SNAPSHOT_SLOT_BYTES` is 32 KiB, four times the measured worst, for 32 slots plus the scratch buffer, about 1.05 MiB of the runtime's fixed memory beside the 3.7 MiB frame; the 16 MiB heap cap (D-071) is unchanged. A moment that still does not fit is not recorded, the slot and its head do not move, the previous moments stay, and the runtime puts a short line in the banner saying the moment is too large to keep for rewinding, so a gap in the timeline is visible.

**Alternatives:** 16 KiB, rejected as only 2x the measured worst for a game that will grow; grow every slot on demand, rejected because the slots are fixed state in a freestanding runtime and the heap cap already bounds it; report overflow through a new browser export, rejected as a public API addition for a diagnostic the banner already carries.

**Consequences:** the proof module's fixed memory grows by about 800 KiB, which stays far below the page budget, and `tools/check_web_budgets.py` is unchanged. A game larger than 32 KiB per moment now loses only the moments that do not fit, and says so. A test drives every proof deck for sixty ticks, its whole solve key, and sixty ticks after it, and fails if any recorded moment outgrows its slot (`proofs/wasm_deck.zig`).


## D-239 A File the Studio Offered as a Download Counts as Saved (2026-12-01, status: accepted; closes a session 137 Studio review item)

**Context.** A browser without the file system access API opens a project read-only; Save offers each edited file as a download. The Studio kept `dirty` set and left `original` where it was, so every file kept its edited marker, the close prompt counted them as unsaved, and its Save button could never clear them: `confirmDiscard` proceeds only when nothing is dirty, so the author who took the download route could not close the project through the prompt at all, and the drafts kept re-offering the files.

**Decision.** A file whose bytes the Studio handed to the browser as a download has `original` set to those bytes and `dirty` cleared, as a write to a handle does. The requester still says the browser opened the folder read-only and that the files were offered as downloads.

**Alternatives:** keep the file marked edited and track a separate `downloaded` flag, rejected because nothing in the page could ever clear the marker, so both the list and the close prompt would stay wrong; keep `dirty` until the author reopens the folder, rejected because a read-only folder offers nothing to reload against.

**Consequences:** the Studio treats "offered" as "saved", which it cannot verify: a download the author dismissed leaves the marker clear. The alternative is a marker no action can clear; an honest one needs the file system access API.


## D-240 The Studio May Rewrite an Image Line's frames Values as One Checked Edit (2026-12-01, status: accepted; P52-11, amends D-197)

**Context.** Phase 52's frame animation inserts, duplicates, and deletes frames. A sheet's frame grid lives in the script's `image ... from "file.png" [frames WxH]` line, and D-197 lets the Studio write exactly one thing into a script: a new image line, placed after the last image. A frame edit that leaves the declaration alone either lies to the compiler or cannot be expressed. The maintainer answered Q-033 on 2026-12-01: widen that write to the frames values, and nothing else.

**Decision.**
1. The editor may rewrite the `frames WxH` values of the image line that declares the sheet it is editing. It changes no other token of that line, and no other line of the script.
2. Every other byte of the script is kept as D-197 item 1 keeps it: its line endings, its byte-order mark, and its final newline.
3. A frame insert, duplicate, or delete is one edit: the pixels are re-sliced and the declaration rewritten together, and the engine's compiler checks the edited script and the sheet before either is kept (D-197 item 4). A refusal restores both and shows the diagnostic.
4. The sheet's own pixel size is not writable. A resize needs resampling and is outside this decision; the Art window offers a new image instead.
5. A frame grid whose side would pass D-182's 2,048 pixels is refused before the edit is made.

**Consequences.** The Studio gains a second script write, so the byte-exact editing D-197 item 1 describes now covers two shapes of line, and the smoke can exercise the rewrite only through a real frame edit because it types no script text. Insert and delete re-slice the whole sheet, so a frame edit is one undo step even when it touches every frame after the edited one.

**Alternatives:** hold the editor to the frames a script declares, rejected because the most-used animation action becomes a hand edit in the script; write the whole image declaration from the editor's model, rejected because it would normalise formatting and placement the author chose.

## D-241 The Declared Palette Stays the Author's and the Art Editor Edits Pixels (2026-12-01, status: accepted; P52-06, P52-07)

**Context.** D-166 makes a `palette:` declaration a style rule the compiler enforces on art, and D-196 item 3 refuses pixels outside a declared palette. Phase 52's palette panel wants ranges, Spread, Mix, Remap, and colour cycling, and each one changes colours; a cycle has no script form at all. Every image in a project shares the declaration, so a palette edit made from one image would reach art the author did not open. The maintainer answered Q-034 on 2026-12-01.

**Decision.**
1. The editor never writes the `palette:` declaration back. The declaration belongs to the author and is edited in the script.
2. Remap is always available: it maps pixels from one declared entry to another, so every pixel stays inside the declaration and the compiler's rule still holds.
3. Spread and Mix are offered only when the script declares no palette, where the sheet's own colours are the palette (D-196 item 3). With a declaration they are refused, and the refusal names it.
4. Colour cycling is a preview. It cycles a chosen range on the preview canvas while the Art window is open, writes nothing, and never marks a file edited.
5. A cycle a game can carry is a language form: a declaration naming a range and a rate, compiled into art metadata and honoured by the desktop and browser renderers. It is not part of Phase 52; the editor would author it once the language has it.

**Consequences.** The palette panel is a remap and range tool over a fixed palette, and the strip shows the declaration rather than an editable list. Spread keeps its Deluxe Paint look only in projects that declare no palette, which is where a new image starts. Cycling is the one signature feature the editor can show and the engine cannot yet play.

**Alternatives:** write the palette back into the script, rejected because one edit would silently change every image sharing the declaration and the Studio would become a general script rewriter with no stated scope (D-151 item 6); keep a per-visit palette override that only the preview sees, rejected because the saved PNG would not match the colours the author approved.

## D-242 Drawing Modes Draw Only from the Palette and the Sheet (2026-12-01, status: accepted; P52-05)

**Context.** Phase 52's drawing modes each choose colours: Dither wants two neighbours, Shade a step along a range, Tint one entry onto another. A script's `palette:` is a style rule the compiler enforces on art (D-166), and D-241 keeps the declaration the author's, so a mode that blended or invented a shade would write a sheet `bespoke check` refuses and leave art the author cannot keep.

**Decision.**
1. A stroke takes one ordered list of colours when it begins: the declared palette in the author's order, else the colours the sheet held plus the two chosen ones, which the colour picker is the only door to when no palette is declared (D-196 item 3).
2. Every mode picks only from that list. Dither alternates the chosen entry with the next one; Shade steps one entry on from the pixel's own colour; Smear carries a colour the sheet already holds; Tint maps the secondary colour onto the primary one. A pixel whose colour is not in the list, or the last entry under Shade, is left alone rather than given a colour the sheet has no right to.
3. The whole declared palette is the range until P52-06 adds ranges and a selector. A declared `cycle` is not read by a mode.
4. Modes apply to the freehand brush. Shapes and Fill write the plain colour, the Eraser and a transparent colour erase (Tint excepted, because its two entries are the two colours), and a picked-up brush keeps its own pixels (P52-03).

**Consequences.** No mode can write a colour the compiler's palette rule refuses, so a mode stroke always leaves a checkable sheet. Tint's two entries are the two buttons, which is one reading of "map one range entry onto another"; P52-06 names ranges explicitly and can revisit it.

**Alternatives:** let a mode blend or interpolate between entries, rejected because it invents colours the declaration does not hold; apply the modes to shapes and Fill, deferred because Smear has no direction inside a shape and a fill has no brush footprint.

## D-243 The Palette Panel Numbers a Stable List and Works in a Range (2026-12-01, status: accepted; P52-06)

**Context.** P52-05 gave the drawing modes a colour list taken when a stroke begins, and D-242 left the whole declared palette as the range until a selector existed. Remap, Spread, and Mix need something finer, and Deluxe Paint II's panel is both the ruler and the selector: numbered entries, a range picked out of them, and operations over that range. A range is an index into a list, so the list has to be stable while the panel is open, and a mode that stepped by a different index than the panel's would make the range meaningless.

**Decision.**
1. One list is the panel's: the declared palette in the author's order, else the sheet's own colours in first-appearance order plus any the picker adds. It is built once and kept while the editor is open. `colours()` returns it, the strip draws it with an index under each swatch, and the drawing modes read it in place of D-242 item 1's per-stroke list, so a mode, the range, and Remap count in one index. D-242's guarantee, that no mode writes a colour the sheet cannot hold, is unchanged: without a declaration the panel's list is the palette.
2. The range is a start and a length over that list, clamped when the list changes. Shift-clicking a swatch picks one end, a second Shift-click sets the other, and `All` returns the whole list. Shade steps within the range and stops at its end.
3. Remap recolours the image through a one-to-one map of the range, each entry taking the next entry's colour or the previous one's, so every pixel stays inside the palette and the palette itself is unchanged. It is one undo step, and a Remap that moves no pixel takes none.
4. Spread and Mix write new colours, so a declared `palette:` refuses them with a requester that names the declaration and changes no pixel, takes no undo step, and touches no file byte (D-241). Without a declaration the panel's list is the palette: Spread walks the range's first colour to its last by index, Mix steps each entry halfway to the one after it, wrapping at the range's end, and both rewrite the entries in place and recolour their pixels as one undo step.
5. An undo step carries the pixels and, without a declared palette, the panel's colour list, so undoing a Spread or a Mix puts the strip back with the sheet.

**Consequences.** Where a palette is declared the strip is read-only: it shows the author's declaration and the panel's tools move pixels rather than rewrite the script (D-241). A picked colour joins the list, so the picker stays the door to a new colour without a declaration (D-196 item 3). Because the modes share the panel's list, a colour the sheet no longer holds can remain listed after Spread or Mix; it is still a colour the author's project may paint.

**Alternatives:** let Spread and Mix append their new colours without rewriting the range's entries, rejected because the range would grow with each operation and its indices would stop naming the colours the author picked; rewrite the `palette:` declaration, rejected in D-241; keep the modes' per-stroke list separate from the panel's, rejected because a Shade would then step by a different index than the range the author selected.

## D-244 The Panel's Own Colour List Stops at 64 Sheet Colours (2026-12-01, status: accepted; P52-06, P52-07)

**Context.** With no `palette:` declared, D-243's panel lists the colours the sheet holds, in first-appearance order, plus those the picker adds. The first implementation stopped at 64 entries without recording why, and the same limit turned a pick past the cap into a silent refusal; where a script does declare `palette:` the list is the declaration and was never built, so a pick there dereferenced a null list.

**Decision.**
1. The sheet's own colours contribute at most 64 entries, taken in first-appearance order. The cap bounds what one sheet can do to the panel's height, because the strip wraps and a photographic sheet would otherwise fill the window; it says nothing about the engine's palette size.
2. A colour the author picks always joins the list, even past the cap, because a pick is the author asking for that colour (D-196 item 3). The strip wraps to show it.
3. A pixel whose colour is not in the list is left alone by every drawing mode and by Remap, which D-242 item 2 and D-243 item 3 already require; past the cap the plain Colour mode and the picker remain the way to paint a colour the panel cannot list.
4. Adding a colour builds the list if it does not exist yet and does nothing where the script declares a palette, so the picker cannot throw on a project whose panel is the declaration.

**Consequences.** A sheet painted in more than 64 colours shows its first 64 in the panel with no marker for the rest, and a mode over those colours leaves their pixels alone. The strip's height stays bounded however photographic the sheet is.

**Alternatives:** list every colour, rejected because hundreds of swatches make the range unreadable and push the sheet out of the window; drop the least-used entry when full, rejected because D-243 keeps the list stable so a range's indices keep naming the same colours; refuse the picker past the cap, rejected because that is the silent refusal this record removes.

## D-245 Colour Cycling Is a Display Rotation of the Range (2026-12-01, status: accepted; P52-07)

**Context.** D-241 kept a `cycle` a preview: the engine has no cycle form, and a declaration the Studio wrote back would be a script rewrite it has no scope for. P52-07 asks for Deluxe Paint's signature effect, a selected range turning over at a chosen rate, with the file's bytes and edited marker unchanged.

**Decision.**
1. Cycling draws the canvas from a rotation of the range's entries, built for the display from the sheet on every step. `E.pixels` keeps the author's colours, so painting during a cycle is safe and what Save writes is always the authored frame.
2. The panel row carries one toggle, `Cycle`/`Stop`, and one rate button that steps through 1, 2, 4, and 8 steps a second. Starting and stopping both reset the rotation to the authored frame, so the still image is never left turned.
3. Transparent pixels stay transparent: the rotation moves colour, not shape.
4. No step takes an undo entry, calls `commit`, or marks a file edited, and the interval is cleared when the window closes, so cycling runs only while the Art window is open.
5. The rotation is computed per draw, so a range changed while cycling is followed rather than frozen at the start.

**Consequences.** The effect is visible and saves nothing, which is the honest limit of an engine without a cycle form: an author judges a cycle in the editor, and a game-visible cycle waits for a language item. The cost is one image copy per step, bounded by the sheet's size and the eight-a-second ceiling.

**Alternatives:** write a `cycle` declaration from the Studio, rejected in D-241; cycle only the animation preview thumbnail, rejected because an image outside an animation has none and the palette belongs to the whole sheet; rotate `E.pixels` on a timer and restore on stop, rejected because an undo, a save, or a crash mid-cycle would keep the rotation.

## D-246 A Stencil Gates the One Write Path and the Lock Guards a Colour (2026-12-01, status: accepted; P52-08)

**Context.** P52-08 asks for Deluxe Paint's confinement tools: a stencil that limits where a stroke may land, a locked background colour that no mode may paint, and a matte that makes one colour of a brush transparent. The editor has one write path (`setPixel`) but several callers, and a mask that only the pencil respected would be a trap.

**Decision.**
1. A stencil is one byte a pixel over the sheet, and `setPixel` refuses any write outside it. Every tool, mode, shape, fill, stamp, Remap, and Spread goes through that path or checks the mask itself, so confinement cannot be forgotten by a later tool.
2. `Box` drags a filled rectangle on the shape machinery and replaces the mask; `Free` draws the mask at the brush's footprint along a Bresenham line and adds to it. A stencil drag edits the mask, never the sheet, so it takes no undo step and never marks a file. The tools stay armed so a stencil can be built up; `Clear` lifts it and returns to the pencil.
3. The pixels the stencil excludes are washed dark by a scrim rebuilt only when the mask changes, so a freehand drag does not rebuild a whole image per pointer move.
4. `Lock` takes the colour of the button that is set and refuses every write onto a pixel that already holds it: it protects the background that is there rather than the colour being painted. `Matte` takes the same way and drops brush pixels of that colour while a grabbed brush stamps.
5. The stencil, the lock, and the matte live in the editor and are not written to the project: they are editing aids, and a saved sheet is only ever the pixels.

**Consequences.** A confined stroke changes no pixel outside the mask and takes no undo step, and the locked colour survives every mode because the refusal sits under all of them. The lock's reading of "a locked background colour no mode may paint" is the pixels already holding that colour, not a ban on painting that colour elsewhere; a second reading would need a mask of its own.

**Alternatives:** a separate mask check in every tool, rejected because a new tool would silently step outside the stencil; confine only the pencil and shapes, rejected because a fill or a mode would then breach the stencil the author drew; store the stencil in the project, rejected because it is a working aid with no place in the script and no byte the engine would read.

## D-247 The Paint Window's Controls Are a Step Smaller Than the Studio's (2026-12-01, status: accepted; P52-08)

**Context.** The Art window grew row by row through Phase 52 (brushes, modes, the palette panel, cycling, stencils), and each row came out of the sheet's view. At the window's default 560x520 the 320x180 sheet was left with 96 pixels of view: reachable only by scrolling, and invisible as a whole picture while painting.

**Decision.**
1. The paint window is the one window whose controls are a step smaller than the Studio's: a 14-pixel gadget font, an 8-pixel gadget and swatch, a 2-pixel row gap, and a 2-pixel body gap, all scoped to `[data-window^="paint:"]`. The touch rule wins where it applies: a coarse pointer still lifts every gadget to 44 pixels.
2. The palette strip is one row that scrolls sideways rather than wrapping, so a long palette cannot take the view's height. The range readout is `a-b/n` with the long form as its accessible name.
3. The sheet must fit the view at the window's default size, and the smoke holds that: it measures the paint view and its canvas as the Vault's editor opens and fails with every row's height when the sheet overflows.

**Consequences.** The sheet is visible whole while painting at the default size, and the fit is enforced rather than remembered, so a later row that pushes the sheet out fails a check instead of quietly shrinking the picture. The cost is a denser panel than the Studio's other windows, and a palette that scrolls on a palette long enough to overflow the row.

**Alternatives:** raise the window's default height, rejected because a short screen would still hide the sheet and the window's size is the author's to set; let the controls scroll in a fixed column, rejected because a hidden control is worse than a smaller one; drop controls into menus, rejected because Deluxe Paint's panel is the point of the item.

## D-248 Symmetry Mirrors About Each Frame's Centre in the Stamp and Shape Paths (2026-12-01, status: accepted; P52-09)

**Context.** P52-09 adds horizontal (`Sym X`), vertical (`Sym Y`), and four-way symmetry to the Art window for pencil strokes, shapes, and stamps. A sprite sheet can hold multiple animation frames (`frames WxH`), so mirroring about the whole sheet's centre would throw a stroke across into another frame.

**Decision.**
1. Symmetry mirrors about the centre of the frame (`img.frame_width` by `img.frame_height`) where the stroke or shape started (`frameOrigin`). On a single-frame image, that is the sheet's centre.
2. `withSymmetry` runs inside `stamp` (covering pencil, eraser, dotted brushes, modes, and grabbed brush stamps), `endShape`, and the shape drag preview in `draw()`. Every write still goes through `setPixel`, so stencils and locked colours confine mirrored pixels automatically.
3. `Sym X` and `Sym Y` sit on the existing actions row rather than adding a new toolbar row, preserving D-247's sheet fit at the default window size. Stencil drags (`Box` and `Free`) stay unmirrored.
4. Thin axis guides mark each frame's active symmetry axes on the canvas without touching `E.pixels`.

**Consequences.** One stroke, shape, or stamp writes all mirrored pixels together and takes one undo step. A stroke that crosses a frame boundary stays mirrored about the starting frame's centre and clips at the sheet's edges.

**Alternatives:** mirror about the whole sheet's centre, rejected because multi-frame sprite sheets would mirror into adjacent frames; add a separate symmetry toolbar row, rejected because it breaks D-247's default window fit; call `stamp` four times per sample, rejected because `Mode` strokes like `Shade` and `Smear` need per-pixel mirrored direction vectors (`flipX`/`flipY`) and a single `beginStroke`/`endStroke`.

## D-249 The Paint Window Uses a Side Icon Dock, Persistent Colour Picker, Pixel Grid, and PNG Export (2026-12-01, status: accepted; Phase 52)

**Context.** Hand-testing the Art window after P52-09 turned up four usability gaps: the text tool and action rows wrapped unevenly and took vertical room, `Grid on` drew nothing on single-frame sheets, the `<input type="color">` lived inside `E.win.body` so `render()` detached it mid-pick, and there was no way to edit an existing swatch or export a single sheet as a standalone PNG.

**Decision.**
1. **Deluxe Paint II side dock.** Brush sizes sit in a 3x2 icon grid and drawing tools, grid, symmetry, zoom, undo/redo, and `PNG` export sit in a 2-column uniform icon grid (`.paint-dock`) beside `.paint-view`, keeping every `[data-gadget]` ID and `aria-label` intact.
2. **Pixel cell grid.** When `E.grid` is on, `draw()` renders a subtle 1-pixel cell grid at `zoom >= 4` in addition to the stronger frame boundary lines on multi-frame sheets.
3. **Persistent colour picker and swatch editing.** `colourInput` is mounted on `E.win.el` outside `E.win.body` so `render()` never closes the OS picker mid-selection. When no `palette:` is declared, `Edit` opens the picker on the active swatch, recolours matching pixels (respecting stencils) in one undo step, and `Colour...` updates one new swatch until `change` commits; declared palettes refuse `Edit` with the D-241 requester.
4. **Standalone PNG export.** `Export PNG` (`exportPng`) encodes the current sheet through `hooks.encode` and offers `<filename>.png` as a browser download without modifying project files or dirty state.

**Consequences.** Moving the tools and brushes to a side dock increased the default paint view height from 211 px to 309 px while keeping the 320x180 sheet whole with no scrollbar (D-247).

**Alternatives:** keep top text toolbars in a fixed grid, rejected because they cost vertical view height; add a custom in-app colour modal, rejected because fixing the DOM mount lets the browser's native colour picker stay open cleanly.

## D-250 Drawing Modes Separate Replace From Palette-Snapped Tint and Guard Multi-Pixel Shade and Smear (2026-12-01, status: accepted; amends D-242)

**Context.** Hand-testing the Art window's drawing modes revealed three issues: dragging `Shade` over a pixel stepped it repeatedly on every move sample instead of once per stroke, `Smear` overwrote its own source pixels within a multi-pixel brush and copied transparent background air over painted art, and `Tint` was only a `Right -> Left` colour replacer.

**Decision.**
1. **Per-stroke visited set.** `beginStroke` records a `visited` pixel set so `Shade` and `Tint` apply at most once to any pixel during a single drag. Right-button `Shade` steps backward along the active range instead of erasing.
2. **Non-destructive buffered Smear.** `Smear` skips transparent source pixels so dragging from empty air does not erase painted pixels, and `stamp` buffers all `Smear` writes for a stamp before applying them so multi-pixel brushes do not cascade over their own source pixels.
3. **Separate `Replace` and `Tint`.** The `Right -> Left` colour-replacement mode is renamed `Replace` (with right-button `Left -> Right` swap), while `Tint` blends opaque pixels halfway toward the active colour and snaps to the nearest colour in the panel's list (`E.stroke.colours`), keeping every stroke inside the declared palette.

**Consequences.** Dragging a multi-pixel `Shade` or `Smear` brush behaves predictably, `Replace` keeps its exact swap semantics, and `Tint` tints any opaque pixel on the sheet without inventing a colour.

**Alternatives:** keep `Tint` as colour-replace without adding true tint, rejected because authors expect `Tint` to blend toward the active colour; allow `Tint` to write un-snapped RGB averages, rejected because it violates the declared-palette invariant (D-242).

## D-251 Real Luminance Shading, Free-Colour Tinting, and On-Demand Reflowing About Window (2026-12-01, status: accepted; amends D-250)

**Context.** On sheets without a declared `palette:`, stepping along the swatch strip (`k -> k + 1`) flipped between unrelated painted colours instead of shading, and snapping `Tint` back to a small strip produced little or no change. Separately, the About window opened automatically on every refresh and did not re-wrap its text when resized.

**Decision.**
1. **Free-colour `Shade` and `Tint`.** When no `palette:` is declared and no sub-range is selected, `Shade` darkens RGB by ~18% on left-drag and lightens ~18% toward 255 on right-drag, and `Tint` blends 30% toward the active colour in RGB. Neither adds entries to the swatch strip.
2. **Declared-palette `Shade` and sub-ranges.** If the author explicitly Shift-clicked a sub-range on the strip (`r.len < list.length`), `Shade` walks that ramp (`k + 1` on left, `k - 1` on right). With a declared `palette:` and the full strip active, `Shade` picks the closest declared entry with strictly lower luminance on left-drag or strictly higher luminance on right-drag.
3. **About window.** `about()` no longer opens automatically at Studio startup (remaining available from the Project menu and `openAbout()`), and its `resize` message re-wraps its lines to the window's new width.

**Consequences.** `Shade` and `Tint` produce real shading and tinting on free-colour sheets without flooding the swatch strip, while declared-palette projects remain strictly inside their `palette:`.

**Alternatives:** always append shaded colours to `E.own`, rejected because it floods the strip and moves indices; keep About open at startup, rejected as redundant once the Project window is open.

## D-252 Copy Buffer Uses a Shared Clipboard and Floating Paste Before Commit (2026-12-01, status: accepted; P52-10)

**Context.** P52-10 adds `Cut`, `Copy`, `Paste`, and horizontal/vertical flips (`Flip H`, `Flip V`) to the Art window. A paste needs to float over the sheet under the pointer before landing so the author can position and flip it without creating intermediate undo steps or marking the file dirty.

**Decision.**
1. `copyBuffer` lives in `createPaint` so `Copy` and `Cut` in one Paint window can `Paste` into another.
2. `Select` drags a normalized rectangular marquee `E.sel`. `Paste` creates `E.floating` (pixels + offscreen preview canvas) that follows pointer movement in `draw()` without modifying `E.pixels`, `undo`, or project dirty state.
3. Left-click or `Enter` commits `E.floating` once through `setPixel` (honouring stencils, locked colours, mattes, and symmetry) as a single undo step; `Escape` drops the float cleanly.
4. `Flip H` and `Flip V` operate on `E.floating` if active, else `E.sel`, else a grabbed brush `E.custom`, else the full sheet.

**Consequences.** Positioning and flipping a floating paste takes zero undo steps and leaves the file's bytes untouched until committed, and one undo restores both the pixels and the file's clean state.

**Alternatives:** commit paste immediately at `(0, 0)`, rejected because placement and flipping before landing is the point of a floating selection; keep clipboard per-editor, rejected because sharing `copyBuffer` lets authors move sprites between sheets.

## D-253 Built-In OPL2-Style FM Preset Bank and @f0..@f7 MML Selection (2026-12-01, status: accepted; P53-02)

**Context.** `P53-01` added a pure-integer 2-operator FM voice (`FmPatch`, `FmVoice`) to `src/audio.zig`. `P53-02` exposes an 8-preset OPL2-style bank to `score` declarations in `.bespoke` scripts without breaking existing MML `@0`..`@7` envelopes, grid tracks, `proofs/golden/audio.txt`, or `.bspk` 1.0 compatibility.

**Decision.**
1. **MML selector syntax:** `@f0`..`@f7` selects built-in FM preset `0..7` on melodic parts (`lead`, `bass`, `chords`). Plain `@0`..`@7` selects chiptune envelope `0..7` and returns the part to chiptune mode. `@f` on a percussion track is rejected (`"FM presets belong on melodic tracks"`); out-of-range `@f` values are rejected (`"FM preset must be @f0 to @f7"`); plain `@8` remains rejected as `"envelope must be @0 to @7"`. `@s0`..`@s7` is reserved for Phase 54 SID presets.
2. **Built-in preset bank (`FM_PRESETS`):** Eight OPL2-style `FmPatch` entries in `src/audio.zig`: `@f0` Brass, `@f1` Organ, `@f2` Harpsichord, `@f3` Bell, `@f4` FM Bass, `@f5` Strings, `@f6` Flute, `@f7` Clav.
3. **Mixed playback and compatibility:** Each melodic part in `ChiptuneSynth` can switch between chiptune and FM mid-track while sharing the integer MML clock (`MmlState.clock`) and whole-score loop (`L`). Existing MML scripts without `@f`, grid tracks, `proofs/golden/audio.txt`, and `.bspk` 1.0 remain unchanged.

**Consequences.** Authors can mix FM and chiptune parts in any `score` block using existing `.bspk` string storage (`ScoreDecl`), with no format bump.

**Alternatives:** extend `@8`..`@15` for FM presets, rejected because mixing chiptune envelope indices and synth families in one flat number range blurs `@0`..`@7` envelope switching and crowds Phase 54's SID presets.

## D-254 Built-In SID Preset Bank, @s0..@s7 Selection, and A Arpeggio Command (2026-12-01, status: accepted; P54-02)

**Context.** `P54-01` added a pure-integer SID-style subtractive voice (`SidPatch`, `SidFilter`, `SidVoice`) to `src/audio.zig`. `P54-02` exposes an 8-preset SID bank and an optional arpeggio offset command to `score` declarations in `.bespoke` scripts while keeping chiptune (`@0`..`@7`), FM (`@f0`..`@f7`), grid tracks, `proofs/golden/audio.txt`, and `.bspk` 1.0 compatibility unchanged.

**Decision.**
1. **MML selector syntax:** `@s0`..`@s7` selects built-in SID preset `0..7` on melodic parts (`lead`, `bass`, `chords`). `@0`..`@7` returns the part to chiptune; `@f0`..`@f7` switches to FM. `@s` on a percussion track is rejected (`"SID presets belong on melodic tracks"`); out-of-range `@s` values are rejected (`"SID preset must be @s0 to @s7"`).
2. **Arpeggio command (`A`):** `A<o1>,<o2>` (`-24..24`) sets a 3-step semitone arpeggio `{0, o1, o2}` on the melodic part's SID voice; `A0` (not followed by `,`) turns arpeggio off (`len = 1`). Uppercase `A` avoids colliding with lowercase note `a` (`'a'...'g'`), matching uppercase `L` vs. lowercase `l`. `A` on percussion is rejected (`"arpeggio belongs on melodic tracks"`).
3. **Built-in preset bank (`SID_PRESETS`):** Eight SID-style `SidPatch` entries in `src/audio.zig`: `@s0` PWM Lead, `@s1` Resonant Bass, `@s2` Fast Arp Chord, `@s3` Sync Lead, `@s4` Ring Bell, `@s5` Filtered Pad, `@s6` Acid Lead, `@s7` Snappy Synth.
4. **Mixed playback and compatibility:** Each melodic part in `ChiptuneSynth` can switch between chiptune, FM, and SID mid-track while sharing the integer MML clock (`MmlState.clock`) and whole-score loop (`L`). Existing MML scripts, grid tracks, `proofs/golden/audio.txt`, and `.bspk` 1.0 remain unchanged.

**Consequences.** Authors can mix chiptune, FM, and SID parts in any `score` block using existing `.bspk` string storage (`ScoreDecl`), with no format bump.

**Alternatives:** lowercase `a` for arpeggio, rejected because `a` is already the note A; extending `@8`..`@23`, rejected for the same family-separation reason as D-253.

## D-255 Tracker Grid Quantization, Free-Form MML Refusal, and Checked Score Writer (2026-12-01, status: accepted; P55-01)

**Context.** Phase 55 adds a ProTracker-style pattern editor (`studio/tracker.js`) to BeSpoke Studio that edits `score Name:` blocks in `.bespoke` scripts without inventing a separate binary or sample format (D-151). Existing hand-written MML scores may use triplets, 32nds, 64ths, or staggered `L` loop points that do not fit a fixed-step tracker grid.

**Decision.**
1. **Fixed 16th-note grid:** Each tracker row is `STEP_TICKS = 12` (`TICKS_PER_WHOLE / 16`), giving 4 rows per beat and 16 rows per 4/4 bar, capped at `MAX_TRACKER_ROWS = 1024` rows (64 bars).
2. **Free-form MML refusal (no silent reformat):** Any `score` with an event whose tick length is not a multiple of 12, exceeding 1024 rows, or with mismatched `L` loop rows across looping parts is reported by `studio_scores` as `editable: false` with a human-readable `reason`. The tracker never silently quantizes or reformats free-form MML.
3. **Minimal checked writes:** `studio_write_score` serializes edited grid rows to canonical `l16` MML (preserving `scene` bindings, voices `@0..@7`/`@f0..@f7`/`@s0..@s7`, arpeggios `A`, volumes `v`, tempo `t`, and loop `L`), replaces only the declaring `score` block's line range via `Project.apply_edits`, validates with the compiler, and rolls back on any refusal, leaving all other bytes of the script untouched.

**Consequences.** Tracker-authored scores round-trip cleanly and pass `bespoke check`, while hand-authored free-form MML scores are protected from accidental data loss.

**Alternatives:** silently round triplets/32nds to 16ths on load, rejected because it destroys authored rhythms without consent.

## D-256 Resolve Script Includes and Image Paths from Project Root (2026-12-02, status: accepted)

**Context.** Projects created by `bespoke init` place the entry script at `scripts/main.bespoke`, while `D-156` and `D-169` originally resolved `image ... from "..."` and `include "..."` paths relative to `dirname(script_path)`. An author writing `image Title from "art/title.png"` in `scripts/main.bespoke` naturally creates `art/title.png` at the project root, which failed with `FileNotFound` because `ScriptFiles` and Studio looked under `scripts/art/title.png`. Meanwhile, `src/scaffold/game_test.zig.tmpl` and `text_game_test.zig.tmpl` called `compile_source`/`check_source` without `ScriptFiles`, breaking `zig build test` on any script referencing external files.

**Decision.**
1. **Standardize on the project root:** Both `image ... from "..."` and `include "..."` resolve from the project root across the CLI/runner, starter builds/tests, and BeSpoke Studio.
2. **CLI and runner (`src/runner.zig`, `src/main.zig`):** `ScriptFiles.for_script` resolves from the parent directory when the script sits inside a `scripts/` folder whose parent contains `build.zig.zon`, and otherwise resolves beside the script (keeping standalone folders such as `scenarios/sunken_vault/` and `proofs/scripts/` working without changes). `bespoke run`, `compile`, `check`, and `import` accept `--root <dir>` (`ScriptFiles.for_root`) to override the root explicitly; starter `build.zig` and `src/main.zig` pass `.`.
3. **BeSpoke Studio (`studio/project.zig`):** `Reader`, `table_script`, and `write_result` resolve all paths from the opened project root (`""`) regardless of where `main.bespoke` sits.
4. **Scaffold tests:** `src/scaffold/game_test.zig.tmpl` and `src/scaffold/text_game_test.zig.tmpl` pass `ScriptFiles.for_root(testing.io, ".")` to `check_source_with` and `compile_source_with`.
5. **Security boundary preserved:** The folder jail (`beside_script` plus canonical containment in `ScriptFiles`) is unchanged; paths must stay relative, use `/`, contain no `..`, and remain inside the resolved root.

**Consequences.** A `bespoke init` project writes `image Title from "art/title.png"` and `include "scripts/rooms.bespoke"` from the project root identically across `bespoke check`, `bespoke compile`, `bespoke run`, `zig build run/test/web`, and Studio, while standalone scripts outside a `bespoke init` project keep their existing layout.

**Alternatives:** moving `scripts/main.bespoke` to the project root in `bespoke init`, or adding a dual-location fallback search; rejected in favor of explicit project-root semantics without fallback ambiguity.

## D-257 Script-Declared Custom FM Instruments and `@(Name)` Selectors (2026-12-02, status: accepted)

**Context.** Phases 53 and 54 added built-in 2-operator FM presets (`@f0`..`@f7`, `D-253`) and SID presets (`@s0`..`@s7`, `D-254`), while custom user-defined synthesis patches were deferred (`P53-04`, `P54-04`). Scripts need a declarative syntax to define custom 2-operator `FmPatch` timbres without breaking identifiers, MML goldens (`proofs/golden/audio.txt`), or `BSP1` 1.0 package readers.

**Decision.**
1. **Context-sensitive `instrument <Name> fm:` block:** Scripts declare custom patches with `instrument <Name> fm:` and optional indented fields `algorithm` (`fm` or `additive`), `feedback` (`0..7`), `modulator`, and `carrier` (`mult 1..255`, `detune i32`, `wave sine|half_sine|abs_sine|quarter_sine`, `level 0..255`, `attack/decay/release 0..65535`, `sustain 0..256`). Any omitted field keeps `FmPatch{}` defaults, `instrument` stays usable as an ordinary identifier, and up to `MAX_CUSTOM_FM` (32) custom FM patches are permitted per script.
2. **Order-independent `@(Name)` MML selector:** Melodic MML tracks (`lead`, `bass`, `chords`) select declared instruments with `@(<Name>)` (`src/mml.zig` `parse_with` and `InstrumentResolver`). `Parser.parse_program` validates score MML parts after all declarations are parsed so `instrument` blocks can appear before or after `score` blocks. Percussion tracks reject `@(Name)` cleanly, and `@0..@7` / `@f0..@f7` / `@s0..@s7` / `@(Name)` mutually switch voices on the melodic channel (`src/audio.zig`).
3. **Optional `BSP1` `FMPT` section:** `src/package.zig` writes custom patches in an optional section (`FMPT`, `flags = 0`) and decodes it before `SCOR` so untrusted package loads re-validate `@(Name)` references. Readers without `FMPT` skip it unless a score references `@(Name)`. Studio's Music Tracker (`studio/project.zig` `decode_score_grid`) marks scores using `@(Name)` as non-editable until `P55-05` adds an instrument drawer.

**Consequences.** Existing `.bspk` packages, chiptune scores, and `proofs/golden/audio.txt` are unaffected, and `P54-04` can extend the same `instrument <Name> sid:` pattern cleanly.

**Alternatives:** introducing reserved keywords or numbered `@c0..@c31` tables; rejected because keyword reservation breaks existing identifier names and named `@(Name)` stays readable across script reorders.

## D-258 Script-Declared Custom SID Instruments and Optional `SDPT` Package Section (2026-12-02, status: accepted)

**Context.** Following `D-257` (`instrument <Name> fm:`), scripts also need custom 6581/8580 SID-style patches (`SidPatch`, `P54-04`) declared cleanly in source, selected via `@(Name)` in melodic MML, and stored without breaking 1.0 `BSP1` readers or `proofs/golden/audio.txt`.

**Decision.**
1. **Context-sensitive `instrument <Name> sid:` block:** Scripts declare custom SID instruments with `instrument <Name> sid:` and optional indented lines: `wave` (`triangle`, `saw`, `pulse`, `noise`), `duty` (`2048..63488`), `pwm` (`rate`, `depth`), `sync` (`hard`, `ring`, `semitones -24..24`, `detune`), `filter` (`mode off|low_pass|band_pass|high_pass`, `cutoff 128..16384`, `sweep`, `resonance`), `envelope` (`attack`, `decay`, `sustain 0..256`, `release`), and `arp` (`off` or `offsets <o1> <o2>` `-24..24` with `samples 1..65535`). Names share a single script-wide namespace with FM custom instruments (`MAX_CUSTOM_SID = 32`).
2. **Unified `@(Name)` MML resolution:** `src/mml.zig` (`InstrumentResolver`, `Event.sid_custom`) resolves `@(Name)` to either `.fm_custom` or `.sid_custom`. Inline `A` arpeggios in MML override the patch's default `arp_offsets`/`arp_len` at `note_on`, matching `@s0..@s7` (`D-254`), while custom SID voices switch mutually with `@0..@7`, `@f0..@f7`, `@s0..@s7`, and custom FM instruments (`src/audio.zig`).
3. **Optional `BSP1` `SDPT` section:** `src/package.zig` writes custom SID patches in an optional section (`SDPT`, `flags = 0`) decoded before `SCOR` so untrusted packages validate names, bounds, waveforms, filter modes, and `@(Name)` targets cleanly.

**Consequences.** Authors can mix built-in and custom FM/SID patches inside a single script and MML score while keeping `BSP1` backward compatibility intact.

**Alternatives:** separate `@s(...)` syntax vs unified `@(...)`; unified `@(...)` keeps MML notation independent of synthesis engine choice.

## D-259 Studio Music Tracker Custom Instrument Drawer (2026-12-02, status: accepted)

**Context.** `P53-04` (`D-257`) and `P54-04` (`D-258`) added script-declared custom FM (`instrument <Name> fm:`) and SID (`instrument <Name> sid:`) instruments selected by `@(Name)` in MML. Without tracker support, opening scores that use `@(Name)` marked them non-editable and Studio offered no visual way to author or audition custom patches live.

**Decision.**
1. **Tracker grid round-trip (`studio/project.zig`):** `src/compiler.zig` adds `instrument_sources` alongside `score_sources`, returning declared FM and SID patches with source `ScriptLines`. `decode_score_grid` resolves `@(Name)` via `mml.parse_with` into `.custom` `VoiceSpec` cells so scores using custom instruments open and edit in the pattern grid, and `serialize_grid_to_mml` emits `@(Name)` verbatim.
2. **Checked instrument writes (`Project.write_instrument`, `studio_write_instrument`):** The tracker drawer serializes canonical `instrument <Name> fm:` / `sid:` blocks and commits via `Project.apply_edits`, validating the entire script and rolling back any edit (or deletion) that breaks compilation.
3. **Live drawer and patch audition (`studio/tracker.js`, `TrackerAudio.audition_patch`):** `TrackerAudio` syncs the project's declared FM/SID tables on score listing and instrument writes so pattern playback and note audition sound `@(Name)` identically to runtime audio, and `studio_tracker_audition_patch` auditions unsaved drawer edits on a live C note before saving.

**Consequences.** Authors can compose and tweak custom FM/SID synthesis patches beside four-channel MML patterns inside BeSpoke Studio with byte-exact rollback protection.

**Alternatives:** keeping `@(Name)` read-only in the tracker or editing raw script text in a textarea without compiler validation; rejected because checked block writes prevent breaking score references.

## D-260 First-Class Fact-Backed Containment, Typed Auto-Walk, and Built-In Look Fallback (2026-12-03, status: accepted)

**Context.** Pure-script scenarios needed verbose boilerplate to implement container props, keep items hidden inside closed boxes, walk the player to a hotspot or container when typing verbs (`open locker`, `take fuse`), and list room hotspots and open-container contents on bare `look`. Every new scenario risked duplicating per-game `Opens`/`Closes`/`Takes`/`TakesFrom`/`UsesOn`/`Surveys` rules instead of inheriting first-class parser and world behavior from the engine spine.

**Decision.**
1. **Fact-backed containment in `Scope` (`src/command.zig`):** Declare canonical relations `Contains(box, item)`, `Openable(box)`, `Closed(box)`, and `Locked(box)` (pure relational facts; zero `.bspk` or `.sav` binary format changes). `Scope.gather` hides any prop inside a container via `moved_away`, then iteratively adds items reached by `Contains(box, item)` from containers already in scope whose `Closed(box)` fact does not hold (up to four passes for nested open containers).
2. **Built-in parser frames (`DEFAULT_FRAMES` in `src/command.zig`):** Add `look`/`l` (`Surveys`), `open <thing>` (`Opens`), `close <thing>` (`Closes`), `take|get <thing> from <thing>` (`TakesFrom`), `take|get <thing>` (`Takes`), and `put <thing> in|into <thing>` (`PutsIn`) in longest-match-first order behind script-declared `command` frames.
3. **Typed interactive auto-walk (`src/host.zig`):** Extend `walk_target` to resolve room hotspots (picking the nearest room waypoint to `hs.pos`) and contained items (following enclosing `Contains` links). In `dispatch_command`, interactive cues (`Opens`, `Closes`, `Takes`, `TakesFrom`, `PutsIn`, `Uses`, `TalksTo`, `Presents`, `Reads`, `Flips`) initiate `walk_to_act` when the resolved destination differs from the actor's current waypoint, aligning typed verbs with `D-092` stage-click walking (`LooksAt`, `Surveys`, `Appeals`, and `WalksTo` follow their own rules).
4. **Built-in default handlers (`src/host.zig`):** When `vm.fire_cue` finds no script handler (`!reply.fired`), `dispatch_command` executes default semantics for `Opens`, `Closes`, `TakesFrom`, `Takes` (for contained items, `At(item, room)` props, or `Portable(item)` props), `PutsIn`, `LooksAt` (appending closed, locked, or open contents status to any `look` text), and `Surveys` (listing the room name, cast, hotspots with `(closed)` / `(locked)` tags, and open container contents). Scripts overriding any cue retain precedence.

**Consequences.** Any scenario declaring `Openable`, `Closed`, `Locked`, and `Contains` gets Inform-style containment, scope hiding, `look` room summaries, and typed auto-walk automatically without custom parser glue. Extending typed auto-walk to `TalksTo` shifted Hesper's position during `deck/13`'s `"ask valerius about mercy"` catalyst step, updating the two framebuffer hashes for `deck/13/catalyst` and `deck/13/ticked` in `proofs/golden/wasm.txt` with identical fact counts and speech banners.

**Alternatives:** introducing dedicated engine opcodes or `.bspk` sections for container objects, which would duplicate `World`'s flat fact store (`D-001`, `D-006`) and break format simplicity; or implementing containers per scenario in script boilerplate.

## D-261 Classic Parser Ergonomics: Pronoun Tracking, Command Replay, Preposition Synonyms, Inventory/Drop Defaults, and Implicit Take (2026-12-03, status: accepted)

**Context.** Adapting historical ZIL parser ergonomics (`P56-01`) onto BeSpoke's command parser and host dispatch removes everyday friction for parser-game players (`it`, `again`/`g`, natural prepositions, `inventory`, `drop`, and implicit take on `put ... in ...`) without changing `.bspk` or `.sav` binary formats or breaking existing script refusals.

**Decision.**
1. **Pronoun tracking and replay (`src/command.zig`):** `command.Interpreter` stores `last_target: ?EntityId` (updated on resolved object-targeting cues, excluding `WalksTo`, `Surveys`, `Inventory`, and `Appeals` values) and `last_input` (updated on direct command matches). Bare `"it"` resolves to `last_target` only when still in `Scope`; `"again"` / `"g"` re-runs `last_input` fresh against the current scope (`"Nothing to repeat."` when empty); `"it"`, `"again"`, and `"g"` register in `known_word`.
2. **Preposition synonym normalization (`src/command.zig`):** `match_frame` treats `onto` as matching `on`, `inside` and `into` as matching `in`, `using` as matching `with`, and `toward`/`towards` as matching `to` (both for literal elements and `<thing>` slot boundaries) while preserving original words for error reporting.
3. **Built-in `Inventory` and `Drops` (`src/command.zig`, `src/host.zig`):** `DEFAULT_FRAMES` includes `inventory`, `inv`, `i` (`Inventory`) and `drop <thing>` (`Drops`). When no script `on cue` handler fires, `Inventory` lists `Carries`/`InInventory` items (plus open carried containers' contents) and `Drops` moves a carried item to `At(item, room)`.
4. **Scoped implicit take (`PutsIn` only, `src/host.zig`):** When no script `on cue PutsIn` handler fires and the player is not carrying `item`, if the destination container is open and valid and `item` is accessible (`At`, `Portable`, or inside another open container, not held by anyone), `default_command_reply` runs `take_into_inventory` first and prefixes `(first taking the <item>) ` before placing `item` in `box`. `Uses` and `Presents` stay explicit so custom script `"You do not have X in hand"` checks remain untouched.

**Consequences.** Players can type natural classic-IF command sequences across any BeSpoke game with zero script boilerplate, while script-defined `command` frames and `on cue` handlers keep precedence.

**Alternatives:** enabling implicit take globally across `Uses` and `Presents`; rejected by the maintainer so existing custom item-in-hand checks keep firing accurately.

## D-262 World-Model Fact Traits: Surfaces, Transparent Containers, Wearables, Switchables, and Darkness (2026-12-03, status: accepted)

**Context.** Classic interactive fiction relies on a handful of orthogonal world-model properties (supporting surfaces, transparent closed containers, wearable items, switchable devices/lights, and room darkness). Implementing `P56-02` over pure `World` relations keeps `.bspk` and `.sav` formats unchanged while giving any script ZIL-style behavior out of the box.

**Decision.**
1. **Canonical trait relations (`src/command.zig`):** Added `Supporter`, `Supports(surface, item)`, `Transparent`, `Wearable`, `Worn(actor, item)`, `Switchable`, `On`, `Dark(room)`, `Lit`, and `LightSource`.
2. **Scope and darkness gating (`src/command.zig`):** `is_room_lit` holds when the room lacks `Dark`, carries `Lit`, or any reachable room/carried item (including items on `Supports` or inside open or `Transparent` containers) carries `Lit`. In an unlit dark room, `Scope.gather` returns only the actor's carried items and their open/transparent contents; `Surveys` (`look`) replies `"It is pitch dark. You can't see a thing."` `Scope.moved_away` excludes items resting on `Supports` from loose room scope, while `Scope.expand_held` reveals `Supports` items and `Contains` items inside open or `Transparent` boxes.
3. **Default frames and trait handlers (`src/command.zig`, `src/host.zig`):** Added `wear <thing>`, `put on <thing>` (`Wears`), `remove <thing>`, `take off <thing>` (`Removes`), `turn on <thing>`, `switch on <thing>` (`SwitchesOn`), `turn off <thing>`, `switch off <thing>` (`SwitchesOff`), and `put <thing> on <thing>` (`PutsOn`) to `DEFAULT_FRAMES`. When no script `on cue` handler fires:
   - `PutsOn` places an item on a `Supporter` (supporting implicit take and auto-doff); `Takes` and `TakesFrom` lift items off surfaces while still refusing anything inside a `Closed` container (including closed `Transparent` boxes).
   - `Wears` requires holding the item first (no implicit take); `Drops`, `PutsIn`, and `PutsOn` automatically remove worn items before moving them; `Inventory` tags worn items `(worn)`.
   - `SwitchesOn` and `SwitchesOff` toggle `On` on `Switchable` entities and automatically toggle `Lit` when `LightSource` holds.

**Consequences.** Authors get surfaces, glass display cases, clothing, switches, and dark rooms merely by asserting relations in script, with full `on cue` override precedence.

**Alternatives:** auto-taking loose wearables on `wear` or decoupling `Switchable` from `LightSource`; the maintainer chose explicit holding before `wear` and coupled `LightSource` toggling on `Switchable` lamps.

## D-263 Multi-Object Command Clauses: All, Except, and Chained Nouns (2026-12-03, status: accepted)

**Context.** Players in parser adventures routinely type `take all`, `drop all but key`, `take key, coin, and gem`, or `put all in crate`. `P56-03` adds multi-object resolution on top of BeSpoke's fixed-size stack `Command` and `dispatch_command` without heap allocation or binary format changes.

**Decision.**
1. **Fixed-capacity multi-target `Command` (`src/command.zig`):** Keep `Command.a` and `Command.b` intact and add `extra: [MAX_MULTI]EntityId` + `extra_len: usize` (`MAX_MULTI = 15`), allowing up to 16 resolved objects per command with backwards compatibility for all existing callers.
2. **Tokenizer & clause resolution (`src/command.zig`):** Retain `","` separators between words in `tokenize`, recognize `all`, `everything`, `and`, `,`, `but`, and `except`, allow multi-object syntax only on slot 0 of multi-capable cues (`Takes`, `TakesFrom`, `Drops`, `PutsIn`, `PutsOn`; returning `"You can't use multiple objects with that verb."` elsewhere), and return `"There is nothing to do that with."` when empty.
3. **Classic ZIL `Worn` exclusion (`src/command.zig`):** `drop all` and `put all in/on` automatically skip carried items carrying `Worn(actor, item)`, while `take all` collects only accessible non-held takeable items (`At`, `Portable`, open `Contains`, or `Supports`).
4. **Sequential per-object dispatch (`src/host.zig`):** When `command.extra_len > 0`, `dispatch_command` executes each target in order (firing custom `on cue` handlers first, falling back to `default_command_reply_into`), formatting replies as `"{Item}: {reply}"` inside an expanded 512-byte `command_reply_buf`.

**Consequences.** Classic mass manipulation commands work out of the box across every scenario while keeping existing single-target scripts and cue signatures untouched.

**Alternatives:** allocating a dynamic `ArrayList(EntityId)` inside `Command` or stripping worn clothing during `drop all`; rejected for stack predictability and ZIL ergonomics.

## D-264 Room-Level Pre-Action Interception and Canonical Verb Synonyms (2026-12-03, status: accepted)

**Context.** In classic ZIL (`M-BEG`), a room routine runs before any object or default verb handler so environmental hazards (vacuum, alarm, darkness, curfew) can block or rewrite actions in one place without repeating checks inside every prop rule. Likewise, ZIL's `SYNONYM` declarations let authors avoid writing separate frames for common verbs.

**Decision.**
1. **Room-level interception (`BeforeAct` in `src/host.zig`):** At the start of `dispatch_command` for every typed cue other than `Inventory` (matching ZIL's `M-BEG` scope), if the actor stands in `room`, look for a script `on cue BeforeAct(actor, room, target)` handler (when `command.a != null`), then fall back to `BeforeAct(actor, room)`. When either fires, `dispatch_command` returns `CommandReply{ .fired = true }` immediately, skipping auto-walk, prop handlers, and default replies.
2. **Canonical verb synonyms (`word_matches_literal` and `known_word` in `src/command.zig`):** Extend literal frame matching so `take` matches `grab`/`get`, `drop` matches `discard`, `put` matches `place`/`set`/`insert`, `close` matches `shut`, `examine` matches `inspect`/`check`, `talk` matches `speak`, `wear` matches `don`, and `remove` matches `doff` alongside preposition synonyms.

**Consequences.** Room hazards and lockdowns require a single `BeforeAct` rule (or `where` guard) instead of per-prop checks, while typed input accepts natural verb synonyms without expanding `DEFAULT_FRAMES` limits or script boilerplate.

**Alternatives:** hardcoding extra verb entries in `DEFAULT_FRAMES` (consuming more frame slots and missing multi-word combinations like `grab ... from ...`) or restricting `BeforeAct` to mutating cues only (diverging from ZIL `M-BEG`).

## D-265 Orphan Prompt Merging and Trait-Based GWIM Inference (2026-12-03, status: accepted)

When a typed command matches a frame missing a trailing object slot (`verb`, or `verb obj prep`), `src/command.zig` checks for an unambiguous target or prompts for the missing noun:

1. **Trait-based GWIM (`gwim_candidate` / `gwim_matches`):** For incomplete single-object verbs (`Takes`, `Drops`, `Opens`, `Closes`, `Wears`, `Removes`, `SwitchesOn`, `SwitchesOff`), if exactly one entity in `Scope` satisfies the matching world trait or relation (for example closed openable items for `open`, open closeable items for `close`, held wearable items not already worn for `wear`, worn items for `remove`), the interpreter resolves that unique target automatically and marks `Command.inferred = true`. When `Command.inferred` is set and no script handler overrides the reply, `dispatch_command` in `src/host.zig` prefixes the default reply with `"(the {Label}) {text}"`.
2. **Orphan prompt and bare-noun merging (`OrphanPrompt` / `Interpreter.Pending`):** When GWIM does not find a unique target (zero or multiple candidates, or another verb missing its trailing slot such as `examine`, `look at`, `take ... from`, `use ... on`, `talk to`, or `go to`), the interpreter returns `.orphan` (`"What do you want to {verb}?"` or `"What do you want to {verb} the {name} {prep}?"`) and records pending context. A dangling preposition on a single-slot match (`phrases[0]` failing lookup during `.none` handling) also falls through to `try_incomplete` instead of reporting `.not_here`. When the player answers with bare noun words, `Pending` merges the reply into the incomplete slot and resolves against `Scope`, chaining into `.ambiguous` if multiple matches remain.

Alternatives: treating bare verbs as syntax errors (`"Nothing happens."` or `"You can't see any such thing."`), which rejects natural ZIL-style elliptical commands (`open`, `take`, `put key in`) and follow-up noun replies; or inferring targets by recency rather than trait state, which guesses wrong when multiple props are nearby. Both mechanisms stay isolated in `src/command.zig` and `src/host.zig` with no save-format or script-syntax changes, and remain reversible.

## D-266 Post-Command Room Hook (AfterAct) (2026-12-03, status: accepted)

After any non-intercepted, non-`Inventory` typed command runs in `dispatch_command` (`src/host.zig`), the engine evaluates `command_room(vm, actor)` against the post-action state and fires `AfterAct(actor, room, target)` (when `command.a != null`) or `AfterAct(actor, room)` (when it exists and matches):

1. **Scope and timing:** Recomputing `command_room(vm, actor)` after `dispatch_command_body` ensures room-entry reactions and escalations see the destination room on movement or transition commands, and matches ZIL `M-END` by running after both handled and `"Nothing happens."` commands (except `BeforeAct`-intercepted actions and `Inventory`).
2. **Preserved command output and tick progression:** Firing `AfterAct` leaves any primary `reply.text` and `reply.walking` untouched while setting `reply.fired = true` so browser and desktop hosts advance the tick and run the spawned handler fiber in FIFO order after any primary cue handler. Built-in command mutations (such as `Takes`, `Drops`, `Opens`, `Closes`, `Wears`, `Removes`, `SwitchesOn`, `SwitchesOff`) occur synchronously in `dispatch_command_body` before `AfterAct` guards evaluate (`D-072`), whereas script primary-cue mutations run in fiber order ahead of `AfterAct` on the tick.

Alternatives: firing `AfterAct` only when a script or built-in handler matched (which skips `M-END`-style room escalations during failed or unhandled player attempts), or checking the pre-command room rather than re-reading `command_room(vm, actor)` after the body runs. The mechanism lives solely in `dispatch_command` with zero save-format or compiler changes and remains reversible.

## D-267 Multi-Room Scenery and Landmarks (VisibleFrom) (2026-12-03, status: accepted)

Entities linked to a room by a `VisibleFrom(entity, room)` fact join that room's `Scope` in `src/command.zig` without belonging to a single scene's `props:` or duplicating state across rooms:

1. **Scope and illumination (`Scope.gather_unfiltered`):** In a lit room, `Scope.gather_unfiltered` queries `VisibleFrom(_, room)` alongside `At(_, room)` and scene fixtures; in a `Dark` room, `VisibleFrom` entities stay hidden unless a `VisibleFrom` entity itself carries `Lit` (and therefore illuminates the room during `is_room_lit`).
2. **Distant reach guard (`is_distant_at`):** When an entity has one or more `At(entity, other)` facts and none matches the actor's current `Scope.room`, `Takes` (`src/host.zig`), `take all` (`eligible_for_all`), and GWIM `take` (`gwim_matches`) treat it as visible at range rather than reachable (`"You can't reach the {Name} from here."`).
3. **Survey listing and `look` compatibility:** `format_survey_reply` leaves `VisibleFrom` facts out of `"Hotspots here:"` (matching ZIL `LOCAL-GLOBALS`), and `D-214` / `BSP1` stay untouched (`look <Prop>:` continues to apply to scene props, while room-independent `entity` landmarks use built-in trait descriptions or `on cue LooksAt`).

Alternatives: relaxing `D-214` so `look <Entity>:` applies to all entities (which breaks `D-214`'s rejection of `look` on cast names unless `look_texts` is stored outside scene hotspots) or duplicating scenery props in every adjacent room with manual state synchronization. Reading `VisibleFrom` purely through flat facts in `Scope` keeps one source of truth with zero save-format or bytecode changes.

## D-268 Built-In Sensory, Turn-Pass, and Posture Verbs (2026-12-03, status: accepted)

Standard interactive-fiction sensory, turn-pass, and posture commands now live directly in `DEFAULT_FRAMES` (`src/command.zig`) and `default_command_reply_into` (`src/host.zig`) so scenarios do not need boilerplate `command` declarations for routine verbs while retaining full `on cue` and script-frame override precedence:

1. **Frames and ordering (`src/command.zig`):** `DEFAULT_FRAMES` adds `Waits` (`wait`, `z`), `Listens` (`listen to <thing>`, `listen <thing>`, `listen`), `Smells` (`smell <thing>`, `smell`), `Sits` (`sit on <thing>`, `sit in <thing>`, `sit down`, `sit`), `Stands` (`stand up`, `get up`, `stand`), and `Lies` (`lie down on <thing>`, `lie on <thing>`, `lie in <thing>`, `lie down`, `lie`). Placing multi-word frames ahead of single-word forms and placing `Stands` (`get up`) before `Takes` (`get <thing>`) avoids collision between `"get up"` and item taking, while targeted `listen to <thing>` / `smell <thing>` / `sit` / `lie` forms update the `it` pronoun and support `listen to` orphan prompts.
2. **In-place execution and default replies (`src/host.zig`):** None of these cues belong to `is_interactive_cue`, so they execute in place without implicit auto-walk. When no script `on cue` handler fires, built-in fallbacks answer `"Time passes."` (`Waits`), `"You hear nothing unusual from the {Name}."` / `"You hear nothing out of the ordinary."` (`Listens`), `"The {Name} smells like nothing in particular."` / `"You smell nothing unusual."` (`Smells`), `"You sit in/on the {Name}."` / `"You sit down."` (`Sits`, choosing `in` for non-supporter containers), `"You stand up."` (`Stands`), and `"You lie down on the {Name}."` / `"You lie down."` (`Lies`).

Alternatives: keeping these verbs script-declared per scenario (which forces every interactive-fiction script to declare `wait`/`z`/`listen`/`smell`/`sit`/`stand`/`lie` manually or reject standard player input) or emitting `"Nothing happens."` on unhandled sensory checks. Adding them to `DEFAULT_FRAMES` with built-in fallbacks keeps zero `.bspk`/`.sav` changes and remains reversible.

## D-269 Absent-Object Hook (NotHere) and Pronoun Continuity (2026-12-03, status: accepted)

Two scenario-craft gaps from `P56-06` close in `src/command.zig` and `src/host.zig` with zero bytecode or save-format changes:

1. **Absent-object cue (`NotHere(actor, room [, target])`):** When `interpret_command` receives `.not_here` or `.unknown_word`, `command.find_absent_target` checks whether the matched frame's missing `<thing>` slot uniquely names a declared world entity (`entity_in_world` plus identifier syntax filter, excluding punctuated speech text and out-of-world words) outside `Scope`. Only when the current room has a matching 3-arg `NotHere(actor, room, target)` or 2-arg `NotHere(actor, room)` script handler does `interpret_command` route to `NotHere`, bypassing `BeforeAct` and `AfterAct` in `dispatch_command`; rooms without `NotHere` handlers and unmapped gibberish preserve the exact existing `.unknown_word` / `.not_here` replies.
2. **Scripted transfer pronoun continuity (`Interpreter.sync_holdings`, `set_pronoun`):** At the start of `interpret_command`, `interp.sync_holdings(world, actor)` compares `HOLD_RELATIONS` (`Carries`, `InInventory`) against the interpreter's snapshot and sets `last_target` (`it`) to any newly acquired entity (after the initial baseline snapshot). If a scripted rule or dialogue action hands an object to the player (`remember Carries(Hero, Card)`), `examine it` and `drop it` immediately target the new object without requiring an extra noun reference. `record_target` leaves `last_target` untouched on `NotHere`.

Alternatives: expanding `Scope` or parser vocabulary globally for every world entity (which changes `"I don't know the word ..."` behavior in rooms with no `NotHere` handler and dark rooms) or tracking scripted transfers inside the VM bytecode runtime rather than the command interpreter snapshot. Keeping `find_absent_target` opt-in per `NotHere` cue match and `sync_holdings` inside `Interpreter` keeps all existing behavior intact and reversible.

## D-270 A Turn Settles Its Fired Cues (2026-12-04, status: accepted)

In a turn-clock game (D-188) a command took exactly one tick, and `fire` queues its cue for the next tick (D-223), so a move handler that ended in `fire Surveys(Hero)` printed the room only after the player's next command. Every room description in a parser game was one turn late, or had to be copied into every movement handler.

Decision (maintainer, 2026-12-04, P58-01): a turn host ticks again while the last tick queued cue handlers, up to `host.MAX_SETTLE_TICKS` (8) extra ticks. `VM.cue_spawns` counts handlers spawned; `host.tick` stores how many it queued in `VM.queued_handlers`, and `host.turn_unsettled` reads it for a turn-clock program only. `Session.advance`, `WasmRuntime.step_tick`, the headless turn loop, and the window loop apply the rule, so one player command remains one turn on the move counter however many ticks it settles. A realtime game is unchanged: its clock brings the next tick anyway. A loaded or rewound game starts settled (`save.read_vm_state` clears the count), and `queued_handlers` is not saved, so the save format is unchanged.

Consequences: in a turn game `wait 3 ticks` and `for N ticks` still count ticks, and a settled turn may spend more than one; a handler chain longer than the bound finishes on the next command, and a cue that fires itself forever costs nine ticks a command rather than hanging. The text template's browser host no longer needs its own scene-change settle tick.

Alternatives: printing the room description from the host on a scene change (it would bypass the script's own `Surveys` handlers and light rules), or running a fired cue inline in the tick that fires it (it would change D-223's ordering for every realtime game and every proof golden).

## D-271 Negated Guards, Else, Stop, and Actorless Routines Match the Spec (2026-12-04, status: accepted)

The P57-05 patterns in `docs/script_spec.md` were written in a language the engine did not accept: `where !X, !Y`, `if ...: else:`, `routine Name:` with `wait 3` and a bare `stop`, and `when A, B, !C:`. Worse, the lexer skipped a lone `!`, so `where !X` compiled as `where X` and ran each handler exactly when its author meant it not to (Q-035).

Decision (maintainer, 2026-12-04, P58-05): the engine keeps the spec's promises rather than the spec being cut back to the engine.

1. A lone `!` is the `not` keyword, everywhere a condition takes `not`; it is never dropped.
2. A cue or verb handler's `where` guard and a `when` rule's trigger join facts with `and` or a comma, and any fact may be negated (`!Lit(Lamp)`, `not Lit(Lamp)`). A negated clause is negation as failure: it holds when no fact matches under the bindings so far, and binds nothing. The compiler tests negated clauses after positive ones, whatever order they are written in, and refuses a variable that only a negated clause names (`NegatedGuardUnboundVariable`); `_` matches anything. A choice's `where` stays positive, since its `if not` already says it.
3. `if` takes an optional `else:` block at its own indentation.
4. A bare `stop` ends the routine or handler running it (`halt`); `stop animate`, `stop score`, and `stop watching` are unchanged.
5. `wait N` is `wait N ticks`; a word after the count on its line is still checked as `ticks`, so a typo keeps its hint.
6. `routine Name:` with no actor belongs to the Scene, as `routine Name(Scene):` does (D-094).

`PatternClause.negated` carries the flag; `World.match_multi_step` and `collect_multi_matches` test it. Packages carry it in a new required section, `NGRD`: the (guard, clause) pairs, then the (rule, clause) pairs, each strictly rising. It is written only when a script negates a fact, so every other package is byte-identical to 1.5's; a package that uses negation needs a reader that knows `NGRD`, and an older one refuses it as an unknown required section rather than running the guards inverted. Saves are unchanged.

One pattern example was the doc's error, not the engine's: `on cue Surveys(Hero) where At(Hero, Hallway):` could never fire, because the engine says where the player is with `Here(room)` (D-217) and `At` places things (D-209). The example now reads `where Here(Hallway)`.

Alternatives: rejecting a stray `!` and rewriting the examples without negation or `else` (the maintainer preferred the engine to match the promise); a negated clause that binds its variables existentially (it would read a value no fact supplies); encoding negation in the pattern term's tag (an older reader would fail with a corrupt-looking `InvalidPatternTermTag` instead of naming the section it lacks).

## D-272 A Prop Answers Verbs From a Respond Table (2026-12-04, status: accepted)

Classic graphical adventure engines gave each noun a table of messages per verb, so most refusals ("It's bolted down.") were data, not code (P59-01). A BeSpoke script wrote a one-line handler for each.

Decision (P59-02): `respond <Prop>:` holds indented `<Cue>[, <Cue>...]: "text"` lines and an optional `otherwise: "text"`.

1. A line answers a command whose first or second object is the prop, as the command's reply, when no handler answers first. The first object's table is tried before the second's; a cue line beats the prop's `otherwise:`.
2. Most specific wins. A handler that names one of the command's objects itself (`on cue Takes(Hero, Door)`, guarded or not) answers before the table when its guard admits; the table answers before handlers that reach the objects only through variables (`on cue Pushes(Hero, thing)`). A handler that declines leaves the table to answer.
3. A table line answers before the engine's built-in verb, so `Takes:` on a portable prop refuses the take.
4. `otherwise:` never answers `LooksAt` (the `look <Prop>: "text"` line owns it, D-214), `WalksTo`, `Surveys`, or `Inventory`; a `LooksAt:` line is refused for the same reason. Each cue must be an engine verb or a script `command`, and each table names a scene's prop.
5. A reply takes the turn the parsed command takes (D-188) and fires nothing; `AfterAct` still runs.

Packages carry the tables in a new required section, `RESP` (entity, cue, text rows; an empty cue is `otherwise:`), written only when a script has one. An older reader refuses such a package rather than carrying out verbs the script refuses. Saves are unchanged.

Alternatives: keying lines by the typed verb word (`take:`), which is ambiguous where one word starts several frames (`take` and `take ... from`, `put ... on` and `put ... in`); letting any handler beat the table, which made a game's catch-all handlers (`Pushes(Hero, thing)`) silence every table.

## D-273 Regions Group Rooms (2026-12-04, status: accepted)

The same engines grouped rooms into regions whose code ran in every member room (P59-01).

Decision (P59-03): `region <Name>: <Room>, <Room>...` on one line. Members are scenes; a region is not a scene and lists a room at most once; a room may belong to several regions.

1. `Here(<Region>)` holds while the stage is in any member room, set and cleared with the room's own `Here` (D-217).
2. `on enter <Region>:` and `on leave <Region>:` (the `EntersScene` and `LeavesScene` cues) fire only when the stage crosses the region's edge. Handlers queue nested: the room's leave, its regions' leaves, the new regions' enters, then the new room's enter.
3. `BeforeAct`, `AfterAct`, and `NotHere` try the room with the target, the room alone, then each region holding the room in source order, with the target and alone; the first that answers is the only one that runs.

Packages carry regions in a new required section, `REGN`, written only when a script declares one. Saves are unchanged: `Here(<Region>)` is an ordinary fact.

## D-274 Hands Off Locks the Player's Input (2026-12-04, status: accepted)

A scripted beat (a collapse, a cutscene) needs the player to watch, not act (P59-01).

Decision (P59-04): the statements `hands off` and `hands on`.

1. They remember and forget `#HandsOff(Scene)`, engine bookkeeping no script can write (D-164), so a save, a rewind, and an undo carry the lock. A 1.5 engine loads such a package and runs it without the lock.
2. While it holds, `host.run_command` and `interpret_command` answer "Not now; watch." (phrase `HandsOff`) and take no turn, `press_button` and `act` do nothing, and the desktop window and browser runtime ignore clicks on the world. Saving, loading, pausing, and the timeline still work.
3. A turn-clock host keeps ticking while it holds, so the beat plays out in the turn that started it, up to `host.MAX_HANDS_OFF_TICKS` (240) extra ticks; then the player has the clock back. `host.settle_more` is the one rule every turn host's loop asks (it also carries D-270's settle).
4. `hands` stays a usable name: the words match only with `off` or `on` after them on the line.

## D-275 Game Over Offers Restart, Restore, and Undo (2026-12-04, status: accepted, amended by D-360)

Classic adventures ended a lost or won game with a prompt to restart, restore, or undo, where BeSpoke scripts hand-rolled an ending with a room hook that refused every command (P59-01).

Decision (P59-05): `game over "text"`.

1. It says the text as the stage (`say Scene:`, templates allowed), releases `hands off`, remembers `#GameOver(Scene)`, and ends the routine or handler running it.
2. After it, a typed line that starts with RESTART, RESTORE, or UNDO (any case) picks that ending (`CommandReply.ending`); any other answers the prompt and takes no turn. Buttons and clicks do nothing, and turn hosts stop settling.
3. Every host offers RESTART and UNDO: `host.Endings` keeps the run as play began and the run before the last turn (one turn deep), and `host.run_turn` records the turn and carries both out. RESTORE is offered only where the host keeps saves (`vm.offers_restore`); the desktop window loads its quick save. The browser keeps no saves today, so its prompt reads "Would you like to RESTART, or UNDO your last move?" and RESTORE asks again. The Paper Kingdom's page reloads for RESTART, so its opening prints again.
4. The prompt is two phrases (`GameOverPrompt`, `GameOverPromptNoSaves`), with `NoUndo` and `Undone`, so a script can reword them.

No package section: the statement compiles to `say` and the ordinary fact opcodes. A 1.5 engine plays such a package and lets play continue after the end.

## D-276 A Respond Line Is Shown or Spoken by Context (2026-12-04, status: accepted)

Q-036 asked whether the graphical showcases should convert their one-line `say` handlers to `respond` lines, which answer on the banner at once, or keep the stage narration those handlers give after the tick. The maintainer answered that a reply belongs in either place, depending on context.

Decision (P59-06):

1. `Cue: "text"` stays a reply (D-272): the banner in a graphical host, the transcript line in a text host. Clicks now consult the table too, as typed lines do.
2. `Cue: Speaker: "text"` is spoken: the parser adds the handler it stands for, `on cue Cue(Speaker, Prop):` with `say Speaker: "text"`, so a character says it when they are the one acting. `Scene` narrating, or the table's own entity answering (`respond Keeper: TalksTo: Keeper: "..."`), does so for any actor. A table may give one cue a reply and several speakers' lines; the speaker's line names the prop, so it answers first when that speaker acts.
3. A spoken line may name `LooksAt`, and an item or mark that is no scene's prop; `otherwise:` takes no speaker, since it has no handler to stand for. Its cue must still be a verb the player can produce.

No package section: a spoken line compiles to an ordinary handler, so `RESP` holds only reply lines. Converting the showcases moved one proof golden, The Well of Three Tides, whose fact digest hashes entity ids that the new declaration order interns differently; its transcript is unchanged.

## D-277 Browser Pages Keep One Saved Game (2026-12-05, status: accepted, amended by D-360)

D-275 offered RESTORE only in the desktop window, since Wasm has no storage and the browser runtime kept no saves (P59-07).

Decision:

1. `WasmRuntime` keeps one save slot, a whole `BSV1` save naming the build (D-162). Once the page turns saves on (`wasm_saves_enable`), a typed line that is only SAVE or RESTORE (any case, `host.save_word`) writes or loads it and takes no turn; a longer line such as `save the cat` stays the script's. After `game over` the prompt offers RESTORE, and a line starting with RESTORE loads the slot. A game that is over is not saved, `hands off` answers both words with its lock, and a branch world refuses both (one plain slot cannot hold a branch's envelope).
2. The page keeps the slot in `localStorage` under `bespoke-save:` and its path (and deck, on proof pages), base64 encoded: it hands the stored bytes back after `wasm_init` (`wasm_save_reserve`) and copies the slot out after a line that saved (`wasm_save_changed`, `wasm_save_ptr`, `wasm_save_len`). A page whose storage is blocked never turns saves on, so its prompt and words stay as before. The generated pages, The Paper Kingdom's page, and the proof pages do this; Node checks run without storage, so their transcripts are unchanged.
3. Stored bytes are untrusted: RESTORE checks the save's checksum and build identity before touching state, and refuses a damaged save or one from another build whole ("That saved game cannot be restored here."). A slot is at most `MAX_SAVE_BYTES` (twice the browser world arena).
4. Restoring clears the rewind timeline and UNDO, as the desktop's quick load does. The five new lines are phrases (`GameSaved`, `GameRestored`, `NoSavedGame`, `SaveRefused`, `SaveBranched`).

One slot, as the classic parser games' single SAVE file read in practice; the desktop window keeps its numbered slots. The Studio's play window does not turn saves on: its game changes as it is edited, so a save would rarely match the build.

## D-278 Movers Keep an Actor Moving Until Stopped (2026-12-05, status: accepted)

Classic adventure engines gave an actor a motion (wander, follow, chase) that ran on its own until replaced, where BeSpoke scripts wrote a `loop:` of walks and waits, and agendas (D-056) pursue only from declared triggers (P60-01).

Decision:

1. Four routine and handler statements: `wander <Actor>`, `follow <Actor> after <Target>`, `chase <Actor> after <Target>`, and `stop <Actor>`. Each sets or clears the actor's mover and carries on at once; nothing waits on the motion. `wander`, `follow`, and `chase` are words, matched only with a name after them on the line (as `hands off` is), and the actor is one word or one quoted name, since `after` would otherwise read as part of a longer name.
2. A mover is one bookkeeping fact on the actor (D-164): `#Wanders(Actor)`, `#Follows(Actor, Target)`, or `#Chases(Actor, Target)`. A statement forgets the other two first, so an actor holds at most one. The statements compile to the ordinary fact opcodes, so a package needs no new section and a 1.5 engine loads one (its actors then stand still); saves, rewinds, and undo carry movers as they carry any fact.
3. `host.tick` steps movers after agendas, for actors at rest. A wanderer sets off one idle tick in `WANDER_REST_ODDS` (3), to a mark of its room chosen by the game's dice (D-184), so a seeded run wanders the same way. A follower that is not near its target (D-229) walks to the mark one short of it. A chaser heads for the mark its target last reached and re-plans as an agenda's pursuer does; when both stand still on one mark the mover ends and the engine fires `Catches(Actor, Target)`, run next tick. Movers stay in their room, honour blocked marks, and wait while an agenda pursues with the actor.
4. A `walk` statement on the actor ends its mover, so an explicit walk always wins.

The Borrowed Beard's dog now follows Tamsin between naps; its golden moved (one line of the dog's later, and the `#Follows` fact at the end).

## D-279 A Layer Image Gives a Scene Walk-Behind Depth, Triggers, and No-Go Areas (2026-12-05, status: accepted)

Classic adventure engines kept a second picture beside each room whose colours said where actors pass behind the scenery and where control areas fire or block, where BeSpoke drew every sprite over its backdrop in entity order and had no area a walker could step into (P60-02).

Decision (maintainer's choices, 2026-12-05):

1. `layers: <Image>` under a scene names one 320x180 frame laid pixel for pixel over the backdrop and never drawn. The room block maps its colours by RGB, so PNG and inline art both work: `behind <r> <g> <b> at <y>`, `trigger <r> <g> <b>: <Prop>`, and `no-go <r> <g> <b>`. Every mapped colour must appear in the image and be named once, a trigger names a prop the scene lists, a scene with a layer image needs colour lines and colour lines need a layer image, and a layer maps at most 64 colours. The three words start a room line only when a number follows.
2. **Depth.** Over a declared backdrop, the renderer repaints each backdrop pixel under a `behind` colour over any sprite whose feet (its frame's bottom edge) stand above that colour's baseline, so an actor walks behind a hedge until its feet pass the hedge's foot. Actors in a backdrop scene draw in order of their feet, farthest first, and a prop sprite standing in front of an actor is drawn again over it. A part takes its host's depth. Themed scenes without a backdrop keep entity order. Depth is presentation only.
3. **Triggers.** `host.tick` reads, after movers and agendas, the layer pixel under each walker's world position and keeps the trigger prop there as `#SteppedIn(Walker, Prop)` (a bookkeeping property, D-164). When that prop changes to a new one, the engine fires `Steps(Walker, Prop)`, run next tick: once per entry, including arriving in one. Reading world positions on the tick clock, never the display's, keeps saves, rewinds, and replays exact; a restored world holds the fact and fires no second entry.
4. **No-go.** The compiler leaves out of the walk graph any walkway, declared or chained, whose line between its two marks crosses a no-go pixel, so walks route around the area and a mark standing in it is unreachable. Walk polygons (P60-05) will exclude it too.
5. A new required `LAYR` package section, written only when a script names a layer image, holds each scene, its image, and its rules; the image travels in `IMGS` as any image does. `image.Art.layers` and `Art.layer_for` carry it. A reader that skipped the section would draw no depth and fire no trigger, so an older reader refuses such a package.

Consequences: in the backdrop scenes of The Tavern Heist, The Pip-Spitting Green, and the Drowned Lantern, actors now draw by their feet, which moves where name labels settle; 13 render golden frames and 11 browser golden frames changed, and no fact or tick did. The Studio room editor keeps colour lines as written when it rewrites a room block. No showcase uses a layer yet: the scene that paints a fountain (The Lamplighter's Round) stands every mark on one row, so walk-behind would never show.

## D-280 A Room's Scale Line Sizes People by Where Their Feet Stand (2026-12-05, status: accepted)

Classic adventure engines shrank a walking actor as it went up-screen, between a near row and size and a far row and size, so a room with depth read as one; BeSpoke drew every sprite at the art's 4x scale wherever it stood (P60-03).

Decision:

1. A room line, `scale <percent> at <y> to <percent> at <y>`, names two art rows and the size, in percent, of a person whose feet stand on each. Sizes between the rows are in proportion, in whole numbers; past either row a person keeps that row's size. The rows must differ, each size is 10 to 400 percent, and a room has one `scale` line. `scale` starts a room line only when a number follows. Either end may be the larger, so a script can grow people up-screen as easily as shrink them.
2. Only people (cast members drawn as sprites) scale, with their parts, whose size and offset follow their host. Props keep the size their art was drawn at, since an author paints a prop for where it stands, and a thing anchored to an area is part of the art.
3. Drawing, the hover outline, and clicks all use the scaled box (`renderer.actor_box`), so a click reaches what is drawn. At 100 percent the renderer uses the 4x blit it always has, so every scene without a scaler draws the same pixels; other sizes sample the art under each screen pixel's centre with integer arithmetic (`Canvas.draw_image_scaled`), so every host draws the same frame.
4. Scaling is presentation only and never enters the world, saves, or replays. It rides in a new optional `SCAL` package section, written only when a room has a `scale` line; a reader that skips it draws people at full size, which changes nothing a player can do, so an older reader may play such a package.

Consequences: no golden moved. No showcase uses a scaler yet, for the reason D-279 gives for layers: the scenes with sprite people stand their marks on one row. The Studio room editor keeps the `scale` line as written.

## D-281 Direction Loops: Eight-Way Walks, a Kept Facing, and Mirrored Loops (2026-12-05, status: accepted)

D-155 gave sprites four walks and one idle, picked from the heading by the larger world-axis distance. Classic adventure engines also walked diagonals, kept a standing actor facing the way it last moved, and drew left from right flipped. The maintainer chose all three on 2026-12-05 (P60-04): diagonals and standing loops, the facing as a world fact, and explicit `mirror` lines.

Decision:

1. A sprite or look may declare `walk up-left:`, `walk up-right:`, `walk down-left:`, `walk down-right:`, and `stand <direction>:` for all eight directions, beside `idle` and the four 1.0 walks. A walking person takes the eight-way walk toward the next mark on its path, with the distances compared as drawn (a world unit is 4.5 art pixels across and 3 down) and a diagonal within about 22 degrees, in whole numbers. A missing diagonal falls back to the 1.0 four-way walk, unchanged, then idle. A standing person takes the stand loop for the way it faces; a missing diagonal stand falls back to its left or right half, then idle. A sprite without the new loops draws as before.
2. `<loop>: mirror <loop>` draws another loop of the same block flipped left to right. The named loop needs frames of its own (mirroring a mirror would flip it back), and a loop may not mirror itself. Nothing flips unless a line says so, so a sprite with one side drawn is unchanged.
3. The facing is a world fact, `Faces(<Actor>, <Direction>)`, a property whose object is one of `Up`, `Down`, `Left`, `Right`, `UpLeft`, `UpRight`, `DownLeft`, `DownRight`. `src/facing.zig` updates it once per tick in `host.tick`, from world positions: a walking person faces its heading, and a stopped one keeps the last. `face <Actor> toward <Target>`, which compiled to a cue nothing read, now turns the actor toward a person, a mark, or a prop in its room. Saves, rewind, and replay therefore show the same stand loop, and a script may read `Faces`.
4. The engine keeps `Faces` only for a program that interned it: a stand loop, a `face` line, or a script that reads it. The compiler then interns the eight direction entities, so a tick never adds one. `Faces` is author-facing from 1.6; a script that declares its own keeps it, and the engine writes none (D-180).
5. The new loops and every mirror bit ride in a new required `DIRS` section, written only when a script uses one; the sprite and look sections keep their five 1.0 loops. A reader that skipped `DIRS` would draw a mirrored loop unflipped, so it must refuse the package. Fixture `format-1-directions`.

Consequences: the Spitting Contest and Tavern Heist, which use `face`, now keep `Faces` facts, so their transcript and browser goldens moved by fact counts; no other golden moved. No showcase draws the new loops yet, since none has art for them. The Studio pixel editor lists the new loops by their script words and plays a mirror loop flipped.

Amended 2026-12-05: Nell and Pike in The Lamplighter's Round now draw every new loop (painted from code in `tools/draw_art.py`, with the left diagonals as `mirror` lines), so the first showcase draws them; that proof's transcript golden moved by two `Faces` facts.

## D-282 Walk Areas: Floor Polygons for Ground Clicks (2026-12-05, status: accepted)

D-199 placed marks in art pixels, and people stood only on marks: a WALK click on open ground walked to the nearest mark in the desktop window and did nothing in the browser. Classic adventure engines let a click anywhere on the floor walk there. The maintainer chose on 2026-12-05 (P60-05): polygons written as corner points in the room block, walks that follow the marks and then go straight, player clicks only, and Market Steps as the showcase.

Decision:

1. `walk area <x> <y>, <x> <y>, ...` in a room block declares one floor polygon with 3 to 32 corners in art pixels. A room has up to 8, and the floor is their union; a polygon has no hole, so a floor round an obstacle is several areas. Edges count as floor.
2. A WALK click on open ground in a scene with walk areas goes to the point clicked when it is on the floor, and otherwise to the nearest point on the floor's edge. The walk follows the mark graph to the mark nearest that point whose straight line to it stays on the floor (the lowest id on a tie), then walks the line; with no such mark it stops on the mark nearest the point. A resting player whose own straight line to the point stays on the floor walks straight there. Marks, people, and props keep their claim on a click, so a prop's area takes a click before the floor does.
3. Turning a click into a walk is input mapping. The polygons ride with the art (`image.Art.walk_areas`) in a new optional `WALK` section, which an older reader skips and so walks a ground click to the nearest mark. The window and the browser resolve the click the same way (`walk_area.resolve`, `renderer.walk_area_target`), with integer arithmetic on art pixels.
4. The world gains one piece of state: `MotorAgent.spot`, the world point past the walk's last mark. Reaching it is not an arrival: no arrival rule, doorway, or `StandsAt` fact reacts, and a person resting there stands on no mark. `current_wp` stays the mark the walk came through, whose line to the spot is on the floor, so the next walk goes back along that line before taking the graph. A straight walk takes the resolved mark as that mark.
5. Save version 3 adds each walking agent's spot; versions 1 and 2 read with none. Fixtures `format-1-walk-areas` and `format-3-spot.sav`.
6. Scripts keep walking to named marks. There is no script form for a point.

Consequences: no golden moved, since only a click reaches a spot. An agent resting off its mark now walks back to it before taking the graph, where it used to cut straight to the path's second mark; before walk areas only a walk cut short left an agent there. The Studio room editor keeps `walk area` lines as written. Market Steps has four areas round the fountain, and the `Fountain` prop's area still takes clicks behind the basin.

## D-283 A Walk the Player Asks for Resumes a Paused Clock (2026-12-05, status: accepted)

D-033 makes a scrub restore a snapshot and pause, and Space toggles the pause. A walk click under a turn clock already cleared the pause, but in a real-time game a walk or verb click while paused planned the walk, drew its ring and path, and said "Walking to ...", and then nobody moved until Space. The maintainer hit this on Market Steps after a scrub and read it as the player stuck in a holding pattern. The maintainer chose on 2026-12-05: a click means play on.

Decision:

1. A walk the player asks for (a WALK click on a mark, a person, a prop, or the floor, the walk over to act with another verb, or a typed command that starts the player walking) clears the pause on every host, whatever the clock. Before, only a turn clock did.
2. A scrub and Space still pause, so the world holds still to be looked at. The inspector still pauses while open, and its clicks do not reach the world.
3. Resuming from a past point discards the future first, as a step or Space does there (D-033).

Consequences: `Session.walk_player`, the runner's walk click, and the browser's `plan_walk`, `plan_walk_to_act`, floor-spot walk, and typed walks clear `is_paused` when the walk starts. Tests in `src/host.zig` and `src/wasm.zig` pin a real-time game resuming after a scrub.

## D-284 People Take Room on the Floor, and a Walk to a Person Stops Beside Them (2026-12-05, status: accepted)

D-092 walks the player to the mark beside a person before a verb acts, and for a person that mark is the one they stand on, so the two share a mark and the window's standoff draws them apart. On Market Steps after D-282 this read badly: Nell stood on Constable Pike, and a second click near him landed on the floor and walked her to a spot inside him. The maintainer asked to settle how people share a floor, studying a classic adventure engine that is strong at it. Its source is under a licence other than MIT, so the study is clean-room as in Phases 59 and 60 (D-075): its published manual and play behaviour, never its code. There, characters may be solid, with a blocking box at their feet that other walkers route round and stop against, and scripts walk one character to an offset beside another. The maintainer chose on 2026-12-05: stop beside the person on the near side, give people a footprint, and keep D-282's marks-then-straight pathing.

Decision:

1. In a scene with walk areas, each person on stage but the player blocks a footprint: the art pixels strictly within 5 across and 2 down of their feet at full size, scaled by the room's `scale` line (D-280), never under a pixel. Its edge is floor.
2. A ground click inside a footprint goes to the nearest free point (`walk_area.nearest_free`), and the mark a walk leaves the graph from needs a straight line to the spot that crosses no footprint but one holding the line's start (`line_clear`, `resolve_floor`). Walkways between marks ignore footprints, so a walk may still pass through a person standing on a mark; full floor pathfinding is not part of this.
3. A verb other than LOOK on a person, in such a scene, walks the player to a floor spot beside them (`walk_area.beside`): left or right on the person's row, the side the player stands on (left when level), feet `2 * hw + 2` apart, where `hw` is the person's footprint half-width; the other side when the first is taken or off the floor; failing both, the free point nearest the first. The held verb acts when the walk stops there (`Approach.to_spot` waits for the walk to have moved). A player already resting within two art pixels of the spot acts at once. WALK on a person walks there with no verb. Without walk areas, the player walks to the person's mark as before.
4. When a verb other than LOOK reaches a person, the player turns to face them and a resting person turns to face the player (`host.face_each_other`), in a program that keeps `Faces` (D-281). A walking person keeps their heading.
5. Footprints and the spot are input mapping, worked out from positions when a click lands, in integer art pixels, the same on every host. Nothing is saved: the spot rides in the walker's existing `MotorAgent.spot` (D-282).

Consequences: no golden moved. The window's standoff still separates people who share a mark, which now happens only in scenes without walk areas or by script. The desktop proofs that act on people themselves call `host.face_each_other` where they act; The Lamplighter's Round does, and the others keep no `Faces`.

## D-285 The Player's Walks Route Across the Floor (2026-12-06, status: accepted)

D-282 walks a ground click along the mark graph to the mark nearest the spot with a clear line, then straight on, and D-284 keeps that and lets only the last straight leg go round people. A walk between marks still cut through a person standing on a mark, and a walk round a concave floor took the marks' long way. The maintainer asked for full floor pathfinding on 2026-12-06 and chose: the player's clicks first, with the host planning a route when the click lands and the world walking a saved list of points, script and character walks keeping their marks for now; and a route planned once, at the click, not replanned when someone steps into it.

Decision:

1. When the player asks for a walk in a scene with walk areas (a WALK click on the floor, a mark, or a person; a walk over to act on a prop or a person), the host plans a route over the floor from where the player stands to the goal (`walk_area.plan_route`): A* over art pixels on the floor less every other person's footprint (D-284), eight ways at 10 a straight step and 14 a diagonal, never cutting a blocked corner, every tie broken by pixel order. The pixel chain is pulled taut into straight legs that stay on that floor, and each turn then moves to the chain pixel that makes its two legs shortest, so a walk hugs the corners it rounds.
2. The route's turns become world points (`renderer.plan_floor_walk`). A turn whose rounding to world units (D-199) would put a leg into a footprint or off the floor moves to the nearest world point whose legs stay clear. A walk to a mark ends at the free floor point nearest the mark, then steps onto it.
3. `SpatialSystem.walk_floor` walks the turns in order, then the mark or the spot. Turns are no arrival. A walk that ends on its mark arrives there (or not, for a walk over to act, D-220); one that ends on a spot rests there with the mark `walk_area.resolve_floor` picked as the one it came through (D-282). Every host calls `host.walk_player_floor` for the walks a player asks for, so they walk the same route.
4. The world holds the turns on the walker (`MotorAgent.via`, at most 16, with the index of the next). Every other walk, a scene change, and a script walk clear them. Save version 4 adds them; versions 1 to 3 read with none. Fixture `format-4-via.sav`.
5. No route (another floor, a goal inside a footprint, more than 16 turns, or no heap for the search) leaves the walk to D-282 and D-284 as before. Typed walks keep the mark graph.
6. Script and character walks keep the mark graph; their walkways may still pass through people. People who move after the click are not avoided. The planner works on the art grid, so moving it into the world for every walker later reuses the stored turns.

Consequences: no golden moved, since only the player's clicks plan routes. D-284 point 2's remark that walkways ignore footprints no longer holds for the player's own walks. A search allocates up to 10 bytes a floor pixel for the call (under 600 KiB for a full-screen floor) from the spatial system's allocator.

## D-286 Footprints Are Four Rows Deep Either Way (2026-12-06, status: accepted)

D-284 point 1 made a footprint 2 rows up and down of a person's feet at full size. With D-285's routes, the player passed people that close, and at Constable Pike's size (87 percent, a footprint 2 rows each way) Nell walked in front of him with her body over his. The maintainer asked for deeper footprints on 2026-12-06.

Decision: a footprint reaches 4 art pixels up and down of the feet at full size (`walk_area.FOOT_HALF_H`), scaled as before (3 at 87 percent, 2 at half size, never under 1). Its width stays 5 either side, so the spot beside a person (D-284 point 3), which uses only the width, is unchanged.

Consequences: a walker passes a person at least 4 rows in front or behind at full size, so the two read as one in front of the other; tall sprites still overlap while one passes. A click on someone's feet goes up to 4 rows to the footprint's edge. A narrow strip of floor a person stands in is blocked sooner: on Market Steps, Pike at the basin's left closes 5 of the 27 rows there. No golden moved; nothing is saved.

## D-287 Floors Live in the World, and Every Walk on One Routes Round People (2026-12-06, status: accepted)

D-285 planned only the player's clicks, on the host, from the drawn frame: script walks, Pike's round, movers, and typed walks still followed the marks and passed through people, and a person who stepped into a route after the click was walked through. The maintainer chose on 2026-12-06 to move the floor into the world, with walkers stepping round anyone who steps into their way.

Decision:

1. The spatial system holds each room's floor (`SpatialSystem.floors`): its walk areas and its scaler, copied from the art when a program compiles or loads (`set_floors`, called by the code generator and the package loader). It is program data, like the graph and the grids, and is never saved. Art enters the simulation here and nowhere else: the polygons and the scale line, not images.
2. Every walk in a room with a floor routes over it: a script's or a mover's `walk to`, a walk over to act, a typed walk, and the player's clicks. The walk's unbroken run of marks inside the walker's room is replaced by a route to the last of them (`SpatialSystem.route_on_floor`), and the walk goes on from that mark as before, so exits and walks to other rooms keep the graph past it. A walk to a spot routes straight to the spot (`walk_to_spot`). Arrival rules fire on the walk's last mark only, as before; marks the route passes are no arrival. The planner and footprints are D-285's and D-284's, with footprints from where each agent stands in the world, scaled by the room's `scale` line.
3. Each tick, before anyone moves, the world takes where everyone stands. A walker whose next leg on a floor crosses the footprint of someone it yields to plans a new route from there (`leg_blocked`). A walker under way yields to people standing still and to walkers with a lower entity id; the lower id keeps its way, so two walkers never both step aside. With no route round, it walks on through. Taking positions before anyone moves keeps every plan independent of the order walkers step in, and the rule needs no saved state.
4. The host no longer plans routes: `host.walk_player_floor` and `renderer.plan_floor_walk` (D-285) are gone, and each host calls the same spatial walk it called before D-285. Turning a click into a mark and a spot (`walk_area_target`, `approach_target`) stays input mapping.
5. Save version 4 (D-285) already holds the turns; nothing new is saved.

Consequences: the Lamplighter golden's final digest moved: Pike faces a different way at the end, because his round now turns along routes on Market Steps (2026-12-06, the only changed fact). A `WaypointBlocked` mark inside a floor room still refuses walks to it, but a route across the floor does not avoid it; nothing uses that today. A walker replans every tick its next leg stays blocked, which costs one search a tick on a small floor.

## D-288 Other Engines' Code May Be Read for Ideas, Never Copied (2026-12-06, status: accepted)

Phases 59 to 61 studied other adventure engines clean-room: their published manuals and play behaviour, never their source (D-284), because the engines worth learning from are under licences other than MIT. Some questions, such as how a blocked walker waits or how two walkers pass, are answered best in an engine's code. The maintainer widened the rule on 2026-12-06.

Decision:

1. A contributor may read another engine's or game's source, under any licence, to learn how it solves a problem.
2. Nothing is copied into BeSpoke: no code, data tables, comments, text, or identifiers, and no line-by-line translation into Zig that keeps the source's structure. BeSpoke's code is written to its own design, from an understanding of the idea.
3. Borrowed names stay out of the repository (D-075); the third-party lint still runs. Naming an engine as an inspiration is attribution (D-075 point 4).
4. A decision that drew on a study says what was studied (the engine and the idea, in prose), without quoting its code.

Consequences: AGENTS.md states the rule beside the third-party lint. D-284, which says its study was clean-room, stays as written: it records what was studied then.

## D-289 Blocked Marks Take Room on the Floor, and a Walker with No Way Round Searches Once (2026-12-06, status: accepted)

D-287 left two gaps. A route across a floor replaced the marks it passed, so it could cross a mark that a `WaypointBlocked` fact or a blocking grid cell shuts (P24-02, D-054), which the mark graph avoids. And a walker whose next leg stayed blocked with no way round searched the floor again every tick while it walked on through. The maintainer chose on 2026-12-06 to close both.

Decision:

1. A blocked mark in a room with a floor takes room as a person standing on it would: a footprint at the mark (D-284, D-286), sized by the room's `scale` line (`SpatialSystem.blocked_marks`). Every floor plan made with a world sees them, other than the mark the walk is going to: a walk planned by `walk_to_with_world` (and so `walk_to_act`) or `walk_to_spot`, and the tick's replan round people, since the VM steps the spatial system with its world (`step_tick_in`). They are read when a walk is planned, as the graph reads them, so a mark shut mid-walk does not stop a walk already planned. `step_tick` and `walk_to` without a world see none.
2. A search that finds no route records what it learned on the walker (`MotorAgent.no_route`, `walk_area.NoRoute`): a key for what decides which pixels are open (the floor, the goal, each footprint, and which of them hold the start), and every open pixel joined to the start, or that the goal itself is shut. A later plan with the same key, from a start among those pixels that does not see the goal in a straight line, is the same failed search, so it is not run (`NoRoute.holds`). Any change to the people the walker yields to, or a new goal, runs the search again.
3. It is a cache, never saved. A world without it, after a load, runs the search once and finds the same, so every result matches a world that searched every tick. The record is dropped when the walk ends or a search finds a route; it holds a byte a pixel of the floor's bounding box.

Consequences: no golden moved; nothing is saved. A walker with no way round still walks on through, as D-287 point 3 says; waiting before it does would need saved state and is not part of this. `SpatialSystem.floor_searches` counts searches, for tests.

## D-290 A Walk to a Spot Inside Someone's Room Stops at Their Edge (2026-12-06, status: accepted)

A host turns a ground click into a spot using people's footprints only (D-284), so a click inside a blocked mark's room (D-289) gave a spot inside it, and a spot someone stepped onto after the walk began stayed inside them. The world routed to the edge, then took a last straight step in. The maintainer chose on 2026-12-06 to fix it in the world.

Decision:

1. When a walk to a spot begins (`walk_to_spot`), a spot on the floor inside room someone takes (a footprint, or a blocked mark with a world) moves to the world point nearest the free floor point nearest it, among those drawn on free floor (`SpatialSystem.free_spot`). Every host gets the same end without knowing which marks are blocked. A spot off the floor stays as the click gave it.
2. When the tick's replan finds someone standing on a walker's spot, the spot moves the same way, so the walk ends at their edge.
3. Nothing new is saved: the moved spot is the walker's `MotorAgent.spot` (D-282).

Consequences: no golden moved; spots come from clicks, which goldens do not make. A walk to a mark someone stands on still ends on the mark, as D-284 has it.

## D-291 A Walker with No Way Round Waits Two Ticks, Then Walks On Through (2026-12-06, status: accepted)

D-287 point 3 walks a walker on through someone in its way when no route goes round them, and D-289 stopped it searching every tick. Walking through someone reads badly. The maintainer chose on 2026-12-06: wait two ticks, then walk on through.

Decision:

1. Each tick, a walker whose next leg on a floor is blocked replans (D-287, D-289). If its next leg is still blocked, it stands still that tick and counts it (`MotorAgent.waited`). After `MotorAgent.WAIT_TICKS` (2) such ticks it walks on through without searching again, until its leg is clear.
2. A clear leg sets the count back to 0, so a walker goes on the tick someone steps aside. A new walk starts at 0 (`clear_via`); a replan of the same walk keeps the count.
3. Every walker decides from the positions taken as the tick began, before anyone steps, so the order walkers are held in does not matter.
4. The count decides whether a walker moves next tick, so it is saved: save version 5 adds one byte per agent, at most `WAIT_TICKS`. Versions 1 to 4 read with no wait. Fixture `format-5-wait.sav`.

Consequences: no golden moved. Not pursued, by the maintainer's choice on 2026-12-06: a finer world unit than D-199's (world positions stay about 4.5 by 3 art pixels; nothing in play shows it), and wider room for tall sprites passing each other (the renderer already draws people in order of the row their feet stand on, so one passing behind another overlaps it as depth should).

## D-292 Tallow Lane in Depth: a Stoop Hides Hobb, and the Lamp Post Takes Its Depth from Its Sprite (2026-12-06, status: accepted)

P61-01 asked for Tallow Lane to recede like Market Steps, "with a layer image for its lamp post and stoop". Two facts shaped how. The lane lamp is a sprite with three looks (dark, lit, nesting), and the renderer already draws prop sprites in depth by their feet and draws one again over an actor behind it (D-279 point 2), so a layer cover for the post would add nothing. And a layer cover shows only on painted scenery tall enough to hide someone standing behind it: a step against the shop front has nobody behind it.

Decision:

1. Tallow Lane is painted from code (`tools/draw_art.py`, `tallow_lane_backdrop`), with the shop front and the lane wall along the back (foot on row 82) and cobbles that grow toward the front edge, as Market Steps is.
2. Hobb's stoop is a waist-high stone block standing out in the lane under his window (`tallow_stoop`). Hobb stands behind it, so it hides his legs, and so it hides Nell when she walks behind it to talk to him. The layer image (`tallow_lane_layers.png`) paints the stoop's shape as a `behind` colour, baseline row 97 (between its back and front edge, so someone level with its side is not covered), and its footprint as no-go.
3. The lamp post stays a sprite and takes its depth from its feet. The walk areas leave out the stoop's footprint and a small box round the post's foot, so nobody walks through either: seven areas, since a polygon has no hole.
4. Marks stand on several rows (Hobb's stoop at the back, the doorstep at the door, the lamp post forward, the lane's end under the arch), with `start Hobb at Stoop` written out, and a `scale` line, 100 at row 120 to 70 at the wall's foot.

Consequences: the Lamplighter transcript changes only its art line (nine images, 65 colours); its final facts and digest are as before. Every browser frame of the deck moved, and one step lands a tick later because the walks are different lengths. The Tallow Lane render frames moved. The exit is still a walk onto the LaneEnd mark; the archway prop describes the arch.

## D-293 The Borrowed Beard in Depth: a Settle, a Net Rack, a Barrel, and a Counter, and Every Person a Sprite (2026-12-06, status: accepted)

P61-02 asked for the inn landing, the net loft yard, and the harbour office to recede, with layer images, scalers, and walk areas, and for Tamsin and Bramble to get direction loops so the dog's `follow` turns and walks with her. Three facts shaped how. A layer cover shows only on painted scenery tall enough to hide someone behind it (D-292). The proof drew its people as the theme's discs, and a disc and a sprite in one room do not mix. And the theme drew Tamsin's borrowed beard and the dog's "[STARTLED!]" tag on those discs, which a sprite replaces.

Decision:

1. Each room is painted from code (`tools/draw_art.py`) with its back wall's foot on row 82 and a floor in courses that grow toward the front edge, and one free-standing thing that hides whoever stands behind it: a high-backed settle out on the landing, which Rook passes behind as he paces; a net rack, whose cover is only its posts and strands so the yard shows through the mesh, and a rain barrel in the yard, each with its own `behind` colour and baseline; and Purser Wick's counter, waist high, with Wick behind it. Each footprint is no-go, and the walk areas leave it out.
2. Every person is a sprite. Tamsin and Rook walk and stand in eight directions on the Lamplighter's frames (Tamsin on Nell's, Rook on Pike's with a grey beard); Wick, who stays behind his counter, has an idle loop. Bramble has a 16x12 sheet: sitting and panting as the idle, side steps mirrored for the left, and steps toward and away from the viewer. The roadmap named only Tamsin and Bramble; Rook and Wick are drawn too so no disc remains.
3. Tamsin's beard is a look the script picks: `look TamsinBearded` carries the same loops on a bearded sheet, and the disguise handler remembers `Looks(Tamsin, TamsinBearded)`. The game shows the disguise from its own facts, not a theme hook (Phase 50). The "[STARTLED!]" tag is not carried over: the dog's flight under the gate shows it.
4. A prop's point is its area's centre, as before. A click finds the prop there, and a walk to it ends at the area's foot (`renderer.prop_anchor`); a point on the area's bottom edge rounds to world units outside the area, where a click misses.
5. Marks stand on several rows, and the default walkways between them pass clear of the no-go footprints: Bramble's basket stands left of the rack's front, since the line from it to the gate otherwise clips the rack's feet, and the compiler leaves such a walkway out (D-279), which left the gate unreachable for him.

Consequences: the transcript is unchanged. The Borrowed Beard's browser frames and render frames moved, and the disguised variant draws the bearded look. TALK on Wick walks Tamsin behind the counter beside him, as TALK on Hobb does on Tallow Lane. `tests/test_draw_art.py` recognises a layer image named `-layers.png` as well as `_layers.png`, since this folder names files with hyphens.

## D-294 Harbour in Depth: the Quay and the Watch Office, Shown in the Studio, Read by a Page That Decodes PNG (2026-12-06, status: accepted; amends D-193)

P61-03 asked for Harbour's quay in depth, the scenes it leads to, direction loops for its walkers, and a mover for a harbour figure who keeps the quay busy, with the scenes beyond the quay the maintainer's call. Harbour had no pictures: its page is a transcript and a command box, and its art only shows when the Studio plays the example. Its page compiles the script inside its wasm at load, and D-193 compiles PNG reading out of every game runtime.

Decision (maintainer, 2026-12-06):

1. **Scenes.** The quay and the watch office it leads to are in depth; the other eight stops keep the row the engine gave them. Both are painted from code (`tools/draw_art.py`) like The Borrowed Beard's rooms (D-293): the back edge's foot on row 82, floor courses that grow toward the front, `scale 100 at 118 to 70 at 82`.
2. **Where it shows.** In the Studio's play window only. The text page stays a transcript, and its golden is unchanged.
3. **The page reads PNG.** `scenarios/harbour/browser.zig` declares `bespoke_reads_image_files`, so the page compiles the same script, art and floors included, as the Studio and the native route. This amends D-193 item 2: a game whose page compiles its script at run time may opt in; `studio/wasm.zig` and Harbour's page declare it. The text host (`game.zig`) embeds the twelve PNGs and hands them to the compiler as a `FileSource`.
4. **Budget.** The decoder adds 74 KB to the page's wasm (1,509,654 to 1,584,103 bytes), which put the page 22 KB over its 2 MiB standalone budget. `standalonePageBytes` rises to 2.25 MiB (2,359,296 bytes), for every standalone page, keeping ReleaseFast so the benchmark stays like for like (D-117). A ReleaseSmall build (1,621,627 bytes packed) was the alternative.
5. **Depth on the quay.** The dispatcher's tall desk and the packet's cargo stand out on the flags, each with its own `behind` colour and baseline, and the desk hides whoever works behind it to the chest. The desk stands well forward of the harbour wall: the society gathers at `QuayDesk`, and a crowd in a narrow strip behind it closed every route, so walkers fell back on their marks and crossed the desk. Its footprint spans whole world rows (D-199). In the watch office a chart table holds the duty book and hides whoever passes behind it.
6. **People and a mover.** Everyone on the quay is a sprite on the Lamplighter's frames (D-293), with eight-way walk and stand loops: the watcher in an oilskin, the harbour master with a grey beard, the dispatcher, porter, runner, lamplighter, and clerk. A new figure, the packet's deckhand, joins the quay's cast and `wander`s its marks; three new marks (`Bollards`, `QuayCorner`, `CargoEnd`) give him places to go.
7. **A prop's mark.** A walk to a prop ends at the mark nearest the prop's foot (`renderer.prop_anchor`). With the duty book on the chart table the market door was nearest, and the walk left the room, so the office gains `ChartTable`, in front of the table and far enough forward that its default walkway from the market door clears the table's footprint (D-279).

Consequences: the native golden and the save check are unchanged. Floors make the quay's six walkers search the floor whenever they set off, and the Harbour benchmark measures that now: P61-10 made a search about four times cheaper with identical routes, and the rates fall from 1,054,538 native and 484,734 Chrome ticks/s (story state, before this change on the same machine) to about 4,000 and 3,500, still thousands of times the 1 Hz a game ticks at. `zig build test` runs `scenarios/harbour/game_test.zig` (`zig build test-harbour` alone).

## D-295 A Prop May Name Where a Walk to It Ends and Which Way the Walker Faces (2026-12-06, status: accepted)

P62-02 asked for walk-to points. A walk to a prop ended on the mark nearest the foot of its area (D-158), so a scene could steer it only by adding marks: Harbour's watch office needed a `ChartTable` mark, placed by trial so that its walkways cleared the table's footprint, before a walk to the duty book stopped leaving through the market door (D-294 point 7). Typed commands measured differently again: the mark nearest the prop's spot, in world units, ignoring its area. The idea comes from SCUMM, read in ScummVM's source under D-288: there every object carries the point an actor walks to and the direction it faces on arrival. Nothing was copied.

Decision (maintainer, 2026-12-06):

1. **The line.** A room line `walk to <Prop> at <x> <y> [facing <Direction>]` in art pixels, beside `area`. The prop is one its scene lists; a prop has one such line in the whole game, as it has one area. The direction is one a `Faces` fact names (`Up` to `DownRight`). In a room with walk areas the point must be on their floor, or the compiler refuses it.
2. **Where the walk ends.** On a floor, a walk to the prop ends on the point, routed over the floor as any spot walk (D-287), and the point moves to someone's edge when they stand on it (D-290). Without a floor, the walk ends on the mark nearest the point.
3. **All walks agree.** Clicks with a verb, WALK clicks, and typed commands on a prop end at the walk-to point, else at the mark nearest the area's foot, else at the mark nearest the prop's spot, the distance measured as drawn in the 1280x720 frame, as desktop clicks always measured it. `SpatialSystem.prop_reach` answers for typed commands and the browser; `renderer.prop_walk_target` and `prop_anchor` for the desktop window. Typed commands now honour a prop's area, and the browser measures a prop with no area as drawn rather than in world units; no golden moved.
4. **Facing.** Whoever stops on a prop's walk-to point (on a floor) or on the mark it picks (without one) faces the line's direction, or toward the middle of the prop's area (else its spot) when the line names none, in the tick the walk ends. It applies to every walker, the player and the people a script walks, and it is read from where they stopped (`SpatialSystem.stopped`, `facing.step`), so the hosts need no arrival hook. Only a program that keeps `Faces` (D-281) records it; a walker already standing there does not turn again.
5. **Storage.** The points ride with the art (`Art.walk_tos`) and in a new optional `WKTO` package section; a reader that skips it walks to the nearest mark as before. Spatial copies them with the floors (`set_floors`). Nothing is saved: the spot rides in `MotorAgent.spot` (D-282), and the list of walkers that stopped is read in the tick that fills it. Save format unchanged.
6. **Studio.** The room editor lists `walk to` lines and writes them back as written; it does not place them yet.

Consequences: Harbour's watch office drops `ChartTable` for `walk to DutyBook at 204 110 facing Up`, and the Watcher reads the book with his back to the player. A fixture (`format-1-walk-tos.bspk`) and four conformance cases pin the form.

## D-296 A Click on the Command Bar Focuses It (2026-12-06, status: accepted; amends D-057 item 6)

**Context.** In BeSpoke Studio, a typed `go forward` on Harbour's quay seemed to stall: the Watcher walked to the cargo and stood there under "Walking...", and a second try walked him off the doorway. The headless `harbour.Game` and a package saved and loaded as the Studio builds it both reach the watch office in 6 ticks, and a typed line focused with Enter reaches it in the Studio too. The stall was the click used to focus the bar. D-057 focuses the bar with Enter only; the bar is drawn from row `height - 118` to `height - 92`, inside the band a WALK click reads as ground (rows 72 to `height - 76`, D-282), so on a scene with walk areas a click on the bar walked the player to the floor point beneath it, which on the quay is beside the cargo, and left the bar unfocused.

**Decision.** A left click inside the drawn bar focuses it, as Enter does, and does nothing else. `renderer.get_command_bar_rect` is the one place the bar's rectangle is defined; drawing, `DisplayWindow.command_bar_click`, the desktop click handler, and the browser runtime's `pointer_down` all read it. Both hosts test it after a waiting message, an open dialogue panel, and the distaff, and before the verb bar, the tray, and the world, so a click that continues a message still does that. Only a host whose bar is shown (`command_bar_enabled`, no console) takes the click.

**Alternatives.** Keep Enter as the only way in and stop the ground band above the bar: rejected, because the click would then do nothing on a bar that looks like a text field. Leave it as it was and document Enter: rejected, because clicking a text field to type is what players do first.

**Consequences.** A click on the bar no longer walks; a game without a bar is unchanged. Tests: `wasm.zig` "D-296: a click on the command bar focuses it and walks nowhere" and `renderer.zig` "D-296: a click on the command bar focuses it instead of walking to the ground beneath", each seen to fail with the click test taken out. The engine's walk code and `walk_target` were not at fault.

## D-297 Walk Areas a Fact Shuts, and Areas That Turn and Size People (2026-12-07, status: accepted)

P62-03 asked for walk areas a script shuts and opens, and areas with their own facing and scale (stairs, a ladder), with the naming left to the item. The idea comes from the SCUMM study (P62-01, D-288): walk boxes there can be locked and carry their own facing and scale. Nothing was copied.

Decision (maintainer, 2026-12-07):

1. **The line.** `walk area [<Name>:] <x> <y>, <x> <y>, ... [facing <Direction>] [scale <percent> at <y> to <percent> at <y>]`. The name is one word and becomes an entity; one area in the whole game answers to it. An unnamed area is always open, so every earlier script reads as before.
2. **Shutting.** `AreaShut(<Name>)` shuts the area and forgetting the fact opens it. Codegen interns the relation and the name, so the engine adds nothing during a tick.
3. **Routes change at once.** The spatial system reads the shut areas from the world as each tick begins and when a walk is planned (`SpatialSystem.refresh_shut`). When they change, every walk under way in that room replans that tick, in entity order, and forgets a search it learned failed (D-289). Clicks never walk into a shut area: each frame carries the shut areas (`RenderFrame.shut_areas`), and the stage floor leaves them out.
4. **People on a shut area.** Someone standing in an area when it shuts may walk off it: their own area stays open to their searches (`walk_area.open_areas` with `keep`). A mark that lies on a shut area and on no open one is blocked, as a `WaypointBlocked` mark is (P24-02), so a walk to it is refused and routes go round it.
5. **Facing.** Whoever's feet are in an area with a facing faces its way, walking or standing, whatever else turned them that tick (`facing.step`, after headings, walk-to points, and `face` lines), and walks in that direction's loop, with a diagonal's left or right half as the four-way fallback (`display.pose_of`). An area with a facing keeps `Faces` (D-281).
6. **Scale.** An area's scale is the room scaler's form and sizes feet in that area in place of the room's (`walk_area.percent_at`), for drawing, hit boxes, and footprints.
7. **Storage.** The rules ride on `image.WalkArea` (`name`, `facing`, `scale`) and in a new optional `WKRL` package section, one entry per walk area in `WALK`'s order. A reader that skips it keeps every area open, unturned, and sized by the room. The shut mask is read from facts and never saved; a save or rewind that restores the walkers makes the next reading learn the mask without replanning (`forget_shut`), so a restored run walks as the uninterrupted one did.
8. **Studio.** The room editor lists each area's rules (`walk_rules`) and writes them back as written (`walkx` records); it does not edit them yet.

Alternatives: shutting by the existing `Closed` trait, rejected because `open` and `close` commands already act on it; a guard on the line naming any fact (`while Lowered(Bridge)`), rejected for a new guard form on a room line. For people on an area that shuts, stopping them where they stand was rejected. A facing only while walking, and a fixed size per area, were the other choices offered.

Consequences: no golden moved, since no shipped script names an area. A fixture (`format-1-walk-rules.bspk`) and five conformance cases (`d297-walk-area-rules/`) pin the form. Facing in an area overrides a `face` line every tick, so a script that wants a person on stairs to look elsewhere moves them off the stairs first.

## D-298 Talk Loops, Timed by the Line (2026-12-07, status: accepted)

P62-04 asked for a talk loop in sprites and looks, played while that person's line shows, presentation only. A line reaches the screen three ways: the banner and message log, which keep a line until the next one; a click-through message (D-080), which waits for a click; and the dialogue panel. "While the line shows" therefore had no single meaning. The idea comes from the SCUMM study (P62-01, D-288), where a costume has talk frames played while its actor's text is up. Nothing was copied.

Decision (maintainer, 2026-12-07):

1. **The loops.** `talk:` plays whichever way the speaker faces; `talk <direction>:` plays for one of the eight ways, as the stand loops do, and `mirror` may draw one as another flipped. A talking person facing a way takes that way's talk loop, then a diagonal's left or right half, then the plain `talk`, then the stand loops they would show anyway (`image.pick`). A sprite with no talk loop looks as it did.
2. **How long.** Each `say` line makes its speaker talk for a time set by the line's length: 3 display frames a byte (20 bytes a second at 60 Hz, D-152), at least 1 second and at most 6 (`display/talk.zig`). Two lines from one speaker in one tick talk end to end. While a click-through message from the speaker waits, they keep talking. The banner's and the panel's long life do not extend it, so a speaker does not talk until the next line.
3. **A walk wins.** A walking speaker shows the walk loop; talking shows only while standing.
4. **Presentation only.** Each frame carries the tick's `say` lines by speaker and length (`RenderFrame.talkers`, from the VM's emitted cues); the window starts the talking once a tick, on its own frame clock (`DisplayWindow.talk`). Nothing enters the world or a save, and a rewind that shows a tick again starts its lines again. The browser lends its own message queue to the window for each draw (`talk_messages`).
5. **Facing.** A talk loop for a direction needs the way the speaker faces, so it keeps `Faces` as a stand loop does (D-281); a plain `talk` does not.
6. **Storage.** The talk loops and their mirror bits ride in a new optional `TALK` section, so a 1.6 or 1.7 reader skips it and shows the stand loop. `DIRS` keeps exactly the walks and stands it held before (`image.DIRS_ANIM_END`, `DIRS_MIRRORS`): a 1.6 reader refuses a `DIRS` mirror bit it does not know, so a talk bit there would have made every package with a mirrored talk loop unreadable to it.

Alternatives: talking while the line is on screen, rejected because a banner line stays until replaced; talking for the tick the line was said in; one `talk:` loop only; and the talk loop winning over a walk.

Consequences: no golden moved, since no shipped sprite has a talk loop. A fixture (`format-1-talk.bspk`) and four conformance cases (`d298-talk-loops/`) pin the form. The talk time is the window's, so two hosts with different frame rates talk for different wall-clock times; both count 60 frames a second today.


## D-299 Palette Effects: Shades, Second Palettes, and Room Fades (2026-12-07, status: accepted)

P62-05 asked for fades between rooms, darkening a run of palette colours (lights out), and a timed shift from one palette to another (dusk), and named its first question: which of these are facts a save keeps, and which are presentation. The idea comes from the SCUMM study (P62-01, D-288), where rooms fade, palette ranges darken, and palettes shift. Nothing was copied.

Decision (maintainer, 2026-12-07):

1. **Facts hold the state; the motion is drawn.** Whether a shade is on and which second palette shows are facts, so a save, a rewind, and a replay keep them. The blend from one palette to the next and the fade between rooms run on the window's display frames and are never saved. A window that has drawn nothing shows the facts' palette at once, so a reloaded game opens on its end state rather than blending into it.
2. **Shades.** `shade <Name>: "<code>" ... to <percent>` names palette codes and how bright they are drawn while `Shaded(<Name>)` holds, 0 (black) to 100. A shade holds at once, with no blend. It darkens the colour a cycle shows now, so a cycling lamp stays dark as it cycles.
3. **Second palettes.** `palette <Name> [over <frames>]:` lists base palette codes with new colours. `Palette(<Name>)` shows it, blended in over `over` display frames (60 when omitted, 0 to 600); forgetting the fact blends back over the same palette's `over`. When several `Palette` facts hold, the palette declared first wins. Codes the palette leaves out keep their colours.
4. **Room fades.** `fade <frames>` fades every room change: the first half darkens the stage as last drawn to black, and the second half brings the new room up from black. The stage above the message band fades; the band and the command bar do not. Without the line rooms cut, as before.
5. **One map.** Cycles, the palette blend, and shades combine into the frame's colour map (`image.ColourMap.from_effects`, `image.effect_colour`): the colour a cycle shows, then that colour in the blended palettes, then darkened by each shade holding it, in whole numbers so every host draws the same pixels. A frame with no effect keeps the cycles' fast path.
6. **Frames and window.** Each frame carries the shades and palettes the facts turn on (`RenderFrame.shaded`, `palettes_on`); `DisplayWindow` keeps the blend and the fade (`display/effects.zig`).
7. **Storage.** Shades, second palettes, and the fade ride in a new optional `PEFX` section. A reader that skips it cuts between rooms and draws the art as painted, while the facts still hold. Codegen interns the names and the `Shaded` and `Palette` relations, so the engine adds nothing during a tick.

Alternatives: everything presentation, rejected because a reload would lose lights out and dusk; everything in the world stepped each tick, rejected because a blend at 1 Hz moves in visible steps; dimming `Dark` rooms that are not `Lit` automatically; and a tint toward one colour rather than a second palette.

Consequences: no golden moved, since no shipped script declares a shade, a second palette, or a fade. A fixture (`format-1-palette-effects.bspk`) and six conformance cases (`d299-palette-effects/`) pin the form. A fade's darkening repeats on the pixels the canvas already holds, so a host that draws something over the stage between frames of a fade (the State Inspector) fades that too.


## D-300 Interactive Music: a World Music Clock, Marks, Jumps and Layers by Fact (2026-12-07, status: accepted; P63-01)

P63-01 asked how the original interactive music system marks jump points and markers in a score, arms a jump from a script, switches parts on and off, fades parameters, and queues commands until a marker, and what an MML score with section marks needs to do the same on BeSpoke's tick and audio clocks.

**Study.** The system read is SCUMM's interactive music system, in ScummVM's source under D-288; nothing was copied. A score carries conditional points at places the composer chose as safe: each point names a class (jump, transpose, a part on or off, a part's volume or instrument) and a value. A script arms a class with a value; when playback reaches a point whose value matches, the point acts (a jump goes to a track, beat, and tick), and an armed value is cleared after one use or kept, by its range. A point with no value acts every time. A score also carries markers. A script queues commands behind a marker it names, and when playback reaches that marker the commands run in order, so a change waits for the music instead of cutting it. Faders move a part's volume, transposition, or the tempo to a target over a set time. The engine drives all of this from the audio clock; scripts learn where the music is by asking the queue.

**What BeSpoke has.** MML scores of four parts on one integer clock (D-060, D-061), chosen per scene or by `play score`, which is the `#PlayingScore` property of `Music` (D-062). Music plays on the audio thread's sample clock: no script sees its position and no save keeps it. The world ticks at 1 Hz by default, a player may run it from 10 Hz to 0.33 Hz (D-028), and a `clock: turns` game ticks only when the player acts (D-188).

**Decision (maintainer, 2026-12-07):**

1. **A world music clock.** The world keeps the playing score's position and steps it every tick from the score's tempo, in whole numbers, so a score's marks are passed on the same tick in every host, headless included, and a save keeps the position (a new save version). The synthesizer follows the world: it plays from the world's position and applies each decision the world made at the mark where it was made, resynchronizing where it has drifted. A tick holds a fixed second of music whatever speed the player runs the world at (maintainer, 2026-12-07, Q-037): at other speeds the synthesizer, playing in real time, drifts from the world and resynchronizes at marks. In a `clock: turns` game the music runs on its own on the synthesizer's clock, as today (maintainer, 2026-12-07, Q-037): jumps and layers read their facts as the synthesizer reaches each mark, marks fire no cues, and no position is saved.
2. **Marks.** An MML mark names a point in score time. Passing one fires a cue a script can wait on (`MusicAt(<Score>, <Mark>)`, or the form P63-02 settles), which takes the place of the original's command queue: a `when` rule or a routine that waits for a mark does what queued commands did. A score with no marks plays as it does today.
3. **Jumps by fact.** A score line names a jump from one mark to another, in the same score or another, guarded by a fact. When the world's clock reaches the mark and the fact holds, the score jumps; while the fact holds it acts on every pass, and forgetting it disarms the jump. This is the original's kept hook, written as a fact a save already keeps; a one-shot arming is a script that forgets the fact in the rule the mark fires.
4. **Layers by fact.** A part line may carry a fact. The part keeps its place in time while silent, and comes in or goes out at the next mark after the fact changes, fading over a set time.
5. **Compatibility.** Every score without marks, jumps, or layers plays sample for sample as before: `@0` to `@7`, the FM and SID presets, custom instruments, and the audio goldens stay unchanged. New forms ride in optional package sections where an older reader can play the plain score.

**Alternatives:** music led by the audio thread with scripts unable to see marks, rejected because "tells scripts where it is" was part of the goal; the audio thread reporting marks to the host, rejected because headless runs, replays, and goldens would disagree; a one-shot `cue music` statement, and parts switched mid-bar the moment their fact changes, were the other choices offered.

**Consequences:** Phase 63 is P63-02 to P63-07 in `ROADMAP.md`. Script-visible music events land on tick boundaries, so at the default clock a mark is seen up to a second after it sounds, or before, by the synthesizer's drift; marks spaced closer than a tick are passed together in order. The music position becomes saved state, which is new: a save version, a fixture, and a compatibility note follow in P63-02.

## D-301 Music Marks and the World Music Clock (2026-12-07, status: accepted; P63-02)

P63-02 needed the form of a mark, the cue it fires, and where the world keeps the position. The maintainer chose all three on 2026-12-07.

1. **The mark.** `!Name` inside a part's MML string, with a capitalized name of letters, digits, and underscores (at most 64 characters). It takes no time. It may not sit inside a repeat, since it would then name several moments, and a part names it once. One mark in several parts must fall at one score time, or the script is refused at that part's column; it fires once there. A score holds at most 64 marks.
2. **The cue.** Passing a mark fires `MusicAt(<Score>, <Mark>)`, with the score as the actor and the mark as a thing; the compiler makes each mark a thing, so `on cue MusicAt(Theme, Bridge):` names it, and the handler runs on the next tick like every engine cue.
3. **The position is facts.** Four `#` properties of `Music` hold it: `#ClockScore` (the score the position belongs to), `#ClockAt` (the tick within the pass, with bit 31 set in a loop pass), `#ClockCarry` (time short of a whole tick), and `#ClockTempo`. Saves, rewinds, and branch worlds already carry facts, so the save version stays 5. This amends D-300 point 1, which expected a new save version. A save from before has no position, and its score starts from its top. `tests/fixtures/compat/format-5-music.sav` pins the facts.
4. **Timing.** A tick steps one second of music: 1,000 steps of `tempo * 48` units against 60,000 units a score tick, the synthesizer's own ratio per sample, so a second holds `tempo * 48 / 60` ticks in whole numbers and the remainder carries. A tempo change takes effect at its tick, in the middle of a second. The first pass ends when every part has ended; a score with an `L` then plays loop passes, each part from its own `L`, as the synthesizer loops it, and a score without one ends and fires nothing more. A change of score starts the new one from its top, where a mark at tick 0 fires. At most 16 marks fire in one tick.
5. **The synthesizer follows.** The frame carries the position, and the audio bridge passes it on when it changes. At each mark the synthesizer reads, and once when a score starts, it works out where the world is now: the last tick's position plus the time since, at the world's tempo. Within a beat (48 ticks) it plays on, which is the default clock speed. Otherwise it seeks: it replays the score silently from its top to that tick, so the notes sounding there start fresh. A report for another track moves nothing.
6. **Turns.** A `clock: turns` game steps no clock and holds no position facts; its music stays synthesizer-led, and its marks fire nothing (Q-037).
7. **Reference.** US patent 5,315,057 (filed 1991-11-25, expired) describes the method family: conditional points in the score, points that run queued work, and two ways to move playback, one keeping held notes and one starting the notes sounding at the destination. It was read for ideas under D-288; no text or names were taken. The seek in point 5 is the second way; P63-03 chooses for jumps.

**Alternatives:** a save version 6 section, rejected because facts already reach every save, rewind, and branch with no new reader; `[Name]` marks and a separate marks line counted in bars; a `Marked(<Mark>)` cue, which would need mark names unique across scores.

**Consequences:** Studio's Music Tracker opens a score with marks read-only, since its rows keep no marks. A package's score text with a mark needs a reader from this release, because packages re-parse MML on load. A mark may share its name with another thing, such as a prop, and is then that thing.

## D-302 Jumps by Fact (2026-12-07, status: accepted; P63-03)

P63-03 needed the form of a jump, what guards it, what happens to the notes sounding, and whether a jump may land in another score. The maintainer chose on 2026-12-07.

1. **The form.** A score line `jump <From> to <To> while <Fact>`, beside its part and `scene` lines, where `From` and `To` are marks of the same score. `<Fact>` is one fact of one or two named things or a number (`Danger(Harbour)`, `Tide(Harbour, 3)`), or its negation with `!` or `not` (D-271). A variable is refused, since a jump names one moment and one condition. A score holds at most 32 jumps.
2. **Who decides.** The world, as its music clock reaches `From` (D-301): the first jump from that mark, in source order, whose fact holds (or, negated, does not) sends the score on from `To` in the first pass, at the tempo in force there, with the rest of the second played from there. `From` fires its `MusicAt` cue as it is passed; `To` does not, since it was not passed. A jump acts every time while its fact holds, so a script arms it with `remember` and disarms it with `forget`, and a one-shot jump is a `MusicAt` handler that forgets the fact. At most 16 jumps are taken in one second.
3. **Notes.** Cut and start: at a jump the synthesizer ends the notes sounding and starts the notes sounding at `To` from there, so every part lands in step. This is the second of the two ways the expired patent describes (D-301 point 7), and the way P63-02's seek already moves.
4. **The synthesizer takes the same jumps.** Each tick the world writes `#ClockArmed`, a property of `Music` with one bit per jump whose fact holds, in a turn game too. The frame and the audio bridge pass it on, and the synthesizer takes the first armed jump from a mark as it reads that mark, then skips its clock check at that mark, since the world's report may not show the jump yet. In a turn game, which keeps no position (Q-037), this is how its music answers the facts.
5. **Packages.** Jumps ride in a new optional section, `SJMP`, written only when a score has a `jump` line: mark indexes and the fact as world ids. An older reader skips it and plays the score straight through, with its marks. `tests/fixtures/compat/format-1-score-jumps.bspk` pins it.
6. **Another score.** A jump into another score needs the change of score to wait for a mark, which is P63-05's subject; it moves there (`jump <From> to <Score> <Mark>`). A jump in P63-03 stays within its score.

**Alternatives:** `at <From> jump to <To> if <Fact>`; a positive fact only; keeping held notes across a jump, the patent's first way; building the mark-timed change of score here.

**Consequences:** a jump between marks at one moment cannot spin, by the per-second cap; a jump whose fact flips between the world's tick and the synthesizer's mark is corrected at the next mark by D-301's clock check. The synthesizer's seek replays its score from the top, so a long score's jump costs time on the audio thread, bounded by `MAX_SEEK_TICKS`.

## D-303 Layers by Fact (2026-12-07, status: accepted; P63-04)

P63-04 needed where a layer's fact is written, the unit of its fade, and what a layer does in a score with no mark to change at. The maintainer chose on 2026-12-07.

1. **The form.** A part line may end with `while <Fact>` and an optional `fade <beats>`: `drums "k4 h4 s4 h4" while Danger(Harbour) fade 2`. The fact is a jump's (D-302 point 1): one fact of one or two named things or a number, or its negation with `!`. A part with no `while` is always heard. A layer plays in time whether heard or not, so its notes, its marks, and the score's length are the same either way.
2. **When it changes.** The world writes `#ClockLayers`, a property of `Music`, each tick: in its low four bits the guarded parts heard, in the next four the guarded parts whose fact holds. The parts wanted change as soon as the fact does; the parts heard become the parts wanted when the clock passes a mark, so a layer comes in or goes out only at a mark. A new score hears what is wanted from its top. A save carries the bits as any fact.
3. **The fade.** In beats at the tempo playing, 0 to 64; a line with no `fade` fades over one beat, and `fade 0` cuts at the mark. Beats keep a fade the same length of music at any tempo, and the world does not count the fade: only which parts are heard is world state.
4. **No mark.** A score with a layer and no mark is refused at the layer, since it would never change.
5. **The synthesizer.** At the start of a score, and after a seek to the world's position, it sets each layer's gain at once to the parts the world hears; at each mark it moves each layer toward the parts the world wants, over that layer's fade, ramping its gain every sample. A jump keeps the gains across its seek and then fades at its mark. In a turn game, which keeps no position (Q-037), the parts wanted are the parts heard at the start, and the synthesizer brings them in at its own marks. Without a report from the world, a layer stays silent. A part at full gain plays its samples exactly as before, so no audio golden moves.
6. **Packages.** Layers ride in a new optional section, `SLYR`: one bit per guarded part, then each guard's fact as world ids and its fade. An older reader skips it and hears every part. `tests/fixtures/compat/format-1-score-layers.bspk` pins it.

**Alternatives:** a score line naming the part (`layer drums while <Fact>`); a fade in seconds or in world ticks; letting a score without marks change its layers at once; the world counting the fade.

**Consequences:** a fact that holds only between two marks is never heard; a layer whose fact changes just after a mark waits for the next one, which in a long section is a while, so a composer places marks where a part may enter. The synthesizer reads the world's wanted bits at its own mark, which may lie up to a tick from the world's; D-301's clock check corrects the position, and the parts heard follow at the next mark.

## D-304 Changing Scores at a Mark (2026-12-07, status: accepted; P63-05)

P63-05 needed how a change of music asks to wait for a mark, what the change sounds like there, what a jump into another score does to the facts, and when a waiting change happens in a turn game. The maintainer chose on 2026-12-07.

1. **The form.** A score line `leave at mark` makes every change away from that score wait for its next mark: `play score`, `stop score`, and a scene change whose music differs. A score without the line changes at once, as before. A score that says it needs a mark. The composer places the marks, so the composer decides where the music may be left.
2. **The world.** The score the facts want (`#PlayingScore`, else the scene's score) and the score sounding (`#ClockScore`) may now differ. While they differ and the score sounding leaves at a mark, it plays on; the first mark it passes after the change gives way to the score wanted, which starts from its top at that moment and plays the rest of the second. The wait counts marks from the tick after the change is seen (`#ClockLeaving`), because the world's position is where the music is at the end of a tick, which is when the synthesizer learns of the change; counting from there, both pick the same mark. A score sounding that has ended gives way at once. Marks of both scores fire `MusicAt` with their own score.
3. **The sound.** A clean switch: the old score fades out over the synthesizer's usual short fade (about a fortieth of a second) and the new one starts on the mark. No second set of voices, so no size cost on the audio thread or the page.
4. **A jump into another score.** `jump <From> to <Score> <Mark> while <Fact>` lands on that score's mark at the tempo there, and writes `#PlayingScore` as `play score` does, so it is saved, a script can read it, and it holds until another `play score` or `stop score`; from scene music it therefore overrides the scene's score in every scene. Jumps keep D-302's order and cap; a jump into another score from a mark at a score's very top, as it starts, is not taken.
5. **The synthesizer.** The frame reports the score the facts want, as before, and the clock of the score sounding under that score's own track. A score that leaves at a mark holds a change of track until it reaches its own next mark, or its end, then switches with the fade; in a realtime game the world makes the same change at the same mark, and in a turn game (Q-037), which keeps no position, this is the whole of it. A jump into another score cuts the notes and plays the new score's track from the mark, as a jump within a score does.
6. **Packages.** `leave at mark` rides in a new optional section, `SLVE`, a byte per score; an older reader skips it and changes scores at once. A jump into another score rides in `SJMP` with flag 4 and the score's index; `SJMP` is unreleased, so its layout grows here without a new tag. `tests/fixtures/compat/format-1-score-changes.bspk` pins both.

**Alternatives:** `play score <Name> at mark` per change, which leaves scene changes immediate, or both forms; an overlapping crossfade over beats with a second set of voices; a jump that changes only the score sounding and returns to the wanted score at the next mark; changing at once in a turn game.

**Consequences:** while a turn game's synthesizer holds the old score, the world reports the jumps and layers of the score wanted, so the old score's jumps and layers rest until it gives way. A change asked for just after a mark waits a whole section, so a composer who wants quick changes marks often. Scene music changed by a jump into another score stays changed until a script says otherwise.

## D-305 Music Fades (2026-12-07, status: accepted; P63-06)

P63-06 needed the script's form of a fade, the score's form, the unit of a fade's time, and what a fade does when the score changes. The maintainer chose on 2026-12-07.

1. **What fades.** A part's volume (`lead`, `bass`, `chords`, `drums`) from 0 to 100 percent of what the score writes, the tempo from 25 to 400 percent of the score's tempo, and the transposition from -24 to 24 semitones. Each is relative to the score, so its own `t` and `v` changes still act under a fade.
2. **The script's form.** A statement, `fade music <what> to <N> [over <beats>]`, in a routine, a handler, or at the top of a script. It compiles to a `remember` of an order fact (`#Fade<What>Order` on `Music`) that the world's music clock takes on its next step, so it needs no new opcode and a 1.7 reader loads it and ignores the order.
3. **The score's form.** A guarded line, `fade <what> to <N> [over <beats>] while [!]<Fact>`, with a jump's fact (D-302). At each mark the first line for each thing whose fact holds steers it; when no line holds any longer, the thing goes back to the script's target over the beats of the line that let go. While a line steers a thing, a `fade music` order for it sets only the target it goes back to. A score with a fade line needs a mark; it holds at most 16.
4. **Time.** In beats at the tempo playing, 0 to 64, one by default; 0 is at once. A tempo fade changes how long its own beats last as it goes.
5. **On a change of score.** Fades reset: a new score starts at its written volume, tempo, and key, with the fade lines that hold already in place, as a layer heard is (D-303). A `fade music` order given while no score with marks plays is dropped, since there is nothing to fade.
6. **The world.** Each thing's value, target, step a beat, script target, and the line steering it are `#Fade<What>...` properties of `Music`, in thousandths of the unit, written only while the thing is away from its default, so a save keeps a fade midway. Each second the tempo as faded scales the clock's rate (exactly the written rate when unfaded), and the values move by the beats the second held. In a turn game, which keeps no position (Q-037), the world keeps the script's targets and the bits of the fade lines holding (`#ClockFadeLines`); the synthesizer moves the values and applies the lines at its own marks.
7. **The synthesizer.** It adopts the world's values with each report and moves them on toward their targets every sample. A faded volume scales its part's samples, the tempo scales the clock's rate, and the transposition moves each new note by the nearest whole semitone; notes sounding keep their pitch. Unfaded, every sample is as before, so no audio golden moves.
8. **Packages.** Fade lines ride in a new optional section, `SFAD`; an older reader skips it and plays the score unfaded. `tests/fixtures/compat/format-1-score-fades.bspk` pins it.

**Alternatives:** facts holding the targets with the time taken from a score line or a default; a ramp written inside the MML; time in seconds; fades that carry over to the next score like a mixer.

**Consequences:** a fade acts only on a score with marks, since only such a score has the world's clock. The world moves values once a second and the synthesizer every sample, so a fast tempo fade leaves them a little apart until the next report, and D-301's resynchronization corrects the position at a mark. A volume cannot rise above what the score writes.

## D-306 Standalone Pages up to 2.5 MiB (2026-12-07, status: accepted; P63-07)

Phase 63's music forms took Harbour's page from 2,286,583 bytes (P63-02) to 2,332,959 (P63-06), about 26 KB under the 2.25 MiB standalone budget of D-294, before P63-07 adds a showcase scene. The maintainer raised `standalonePageBytes` to 2.5 MiB (2,621,440 bytes) on 2026-12-07, for every standalone page, as D-294 did, keeping ReleaseFast so the benchmark stays like for like (D-117). `tools/web_budgets.json` stays the one source of the limit (D-115).

**Alternatives:** trimming Harbour's module (dropping PNG reading or the FM and SID banks from its build), a ReleaseSmall build, or a budget for Harbour alone.

**Consequences:** a page embeds its module as base64, so a page may now carry a module of about 1.87 MiB; the first load of a standalone page may be up to 256 KB larger than before.

## D-307 Walks Cross a Room by Its Doors (2026-12-07, status: accepted; P64-01)

Floor routes (D-285, D-287) searched art pixels for every walk, and Harbour's quay society searched about 2.6 times a tick, so its benchmark ran at 4,315 ticks/s native against about a million before floors. P64-01 asked for a per-room table of the next walk area toward each other area, rebuilt only when an area shuts, with the pixel search kept near people's footprints. The idea comes from the SCUMM study (P62-01, D-288); nothing was copied.

Decision (maintainer, 2026-12-07):

1. **Doors.** A door between two walk areas is the pixels in both, or in one beside a pixel of the other, kept as runs along rows (`walk_area.AreaTable`). The table is built from the open areas alone, when a walk first needs it, and kept per set of open areas on the room's floor (`RoomFloor.tables`, four kept, oldest replaced), so a shut area builds another and opening it again reuses the first. Footprints never enter it. It is a cache: never saved, and a world without it walks the pixel search.
2. **The way through the doors.** The maintainer chose distance through the doors. A table of the next area, built from area centres, sent walks on Harbour's long quay rows up to five times the shortest length, since a long area's centre lies far from where most walks in it start. So the table holds the doors, and each walk searches them from where it stands: each door entered at its point nearest the point before, at most two nodes a door, ties to the lower door. A walk whose start shares an area with its goal weighs the straight line too.
3. **Door to door, pulled taut.** Each door's point moves to the shortest way on toward the next door's point, or the goal, and the chain is pulled taut as D-285 pulls one: from each point the farthest point it sees is the next.
4. **Pixels near people.** A leg that stays blocked (a footprint, a blocked mark, or a bend in an area) is searched in pixels over the blocked stretch of the leg, from the last open pixel before it to the first after, within 8 pixels; then over the whole leg's box; then the walk falls back to the whole floor's search, which also learns a failure as before (D-289). A goal that is not open fails at once, as before.
5. **Routes change.** On Harbour's quay every door route is clear of people and no more than a quarter longer than the pixel search's shortest (121 percent at worst over 2,720 routes, test `P64-01: door routes cross a floor of many areas`). The lamplighter deck's wasm frames moved and Harbour's music transcript shifted by one tick of walking; text goldens did not move. Harbour's benchmark went from 4,315 to 11,537 ticks/s native and 3,617 to 8,426 in Chrome.

**Alternatives:** a pixel search confined to the chain's areas; a next-area table by fewest areas; the whole floor searched for any blocked leg; the table computed by the compiler into the package.

## D-308 Wide Rooms and a Camera (2026-12-07, status: accepted; P64-02)

Every room's art was exactly 320x180 art pixels, one screen (D-097, D-152). P64-02 asked for backdrops wider than 320, a camera that follows the player within bounds, and scripted pans, and for the item to start with a decision on frames, clicks, layers, walk areas, and the Studio's room editor. The idea comes from the SCUMM study (P62-01, D-288); nothing was copied.

Decision (maintainer, 2026-12-07):

1. **Size.** A room is as wide as its backdrop, 320 to 1280 art pixels; the height stays 180. Its layer image is the same size. Marks, props, walk areas, walk-to points, scalers, and layer rules use the room's own x, from 0 to its width less one. The frame stays 1280x720, showing 320 art pixels of the room at once.
2. **The camera is world state.** Its left edge in art pixels, the actor it follows, and a pan under way are `#` facts of a `Camera` entity, stepped each tick by the host after the walkers, so saves, rewinds, branch worlds, and headless transcripts agree on it. The display eases between ticks at 60 Hz as walkers do. A change of scene resets the camera to follow the player.
3. **Following.** The camera stays put while the actor it follows stands in the middle third of the screen and moves only as far as keeps them there, never past the room's edges.
4. **Script forms.** `pan camera to <Mark> [over <N> ticks]` pans so the mark is centred, within the room, over N ticks (one if left out) and holds there; `camera at <Mark>` cuts there at once and holds; `camera follows <Actor>` follows that actor again. They compile to `remember` lines of camera facts, so no opcode is added.
5. **Clicks.** A click or tap on the stage adds the camera's left edge to the art x before walk areas, marks, props, and people are hit, in the window, the browser, and the Studio.
6. **Old readers.** A wide backdrop fails an older reader's image size check, so it refuses the package with an error; COMPATIBILITY records that a wide room needs this release, and a fixture keeps it honest.
7. **Studio.** The room editor keeps its zoom and scrolls sideways over a wide room.
8. **Showcase.** Harbour's quay is repainted 640 wide by `tools/draw_art.py`, its walk areas, marks, and society spread over both screens.

**Alternatives:** rooms that grow in both directions; a camera worked out by each host per frame and never saved; a new optional section an older reader skips, showing a wide room's first screen; a room editor that fits the whole width.

## D-309 Heights Above and Below the Floor (2026-12-07, status: accepted; P64-03)

A person or prop stood where its feet are, drawn bottom-centre on that spot (D-155). P64-03 asked for things drawn raised (a ledge, a hanging sign) or lowered (wading, a pit), with the feet's row still deciding depth, scale, and the floor. The idea comes from the SCUMM study (P62-01, D-288); nothing was copied.

Decision (maintainer, 2026-12-07):

1. **Two sources.** A walk area may carry `height <N>`, so anyone whose feet stand in it is drawn N art pixels higher (N > 0) or lower (N < 0), as its facing and scale do (D-297). A `Raised(<Thing>, <N>)` or `Lowered(<Thing>, <N>)` fact lifts or lowers one person or prop; the fact wins over the area.
2. **One height a thing.** Facts hold no negative numbers outside axes, so raising and lowering are two engine relations, each a property of one number. Remembering one forgets the other, so a thing has one height.
3. **Range.** -64 to 120 art pixels: down a pit about a person's height, up two thirds of the screen.
4. **Lowered is cut.** A lowered sprite moves down and nothing below the row its feet stand on is drawn, so a wader shows from the knees up and someone in a pit sinks into it.
5. **Feet stay put.** Depth order, walk-behind layers, the floor, footprints, routes, triggers, and the size a scaler gives all read the feet's own row; only the picture moves.
6. **Clicks follow the picture.** Hit boxes, hover outlines, and name labels use the box as drawn, as D-155 keeps them.

**Alternatives:** a fact alone, with wading set by triggers; room lines alone, fixed at compile time; one `Height` relation that allows negative numbers; a lowered sprite moved down whole over the floor; clicks at the feet's box.

## D-310 Screen Shake (2026-12-08, status: accepted; P64-04)

P64-04 asked for a script to shake the stage for a number of ticks, as presentation only. The idea comes from the SCUMM study (P62-01, D-288); nothing was copied.

Decision (maintainer, 2026-12-08):

1. **Form.** `shake screen for <N> ticks [strength <S>]`: 1 to 60 ticks, as a camera pan takes; strength 1 to 8 art pixels, 2 when left out. A new shake replaces one under way.
2. **World state.** The order and the shake's ticks left and strength are `#Shake...` facts of the `Camera` entity, stepped once a tick by the host after the camera, so saves, rewinds, branch worlds, and replays agree on whether the stage shakes. The display draws the wobble; nothing else reads it.
3. **The stage only.** The backdrop, people, props, and their labels move; the status bar, verb bar, message band, and other window furniture stay still. A click on the stage is read where things are drawn, the shake's offset taken off.
4. **A fixed pattern.** The offset follows a fixed sequence on both axes from the display's frame clock, at the shake's strength, easing off over its last ticks, so every host draws the same frames and no dice are drawn.

**Alternatives:** a fixed strength, or a shake started and stopped by two orders; a display-only cue, lost by a save or rewind mid-shake; the whole window shaking; offsets from the game's dice.

## D-311 Queued Verbs (2026-12-08, status: accepted; P64-05)

P64-05 asked for a script line that acts as a click does: `fire` (D-223) fires a cue where the actor stands, so a cutscene that should walk the player over to a person or prop and act there had to spell out the walk, and a walk that failed still fired. The idea comes from the SCUMM study (P62-01, D-288); nothing was copied.

Decision (maintainer, 2026-12-08):

1. **Form.** `act Cue(Actor, Target[, Target])`: the actor walks over as a click with that verb would take them (beside a person on a floor, to a prop's walk-to point, else to the mark), the two face each other when the target is a person, the cue fires, and the line waits for the tick its handler runs on. Several `act` lines run one after another, each after the last has acted.
2. **Any actor.** The actor may be the player or anyone else the script moves; the walk is the click's walk, computed by `SpatialSystem.act_reach`.
3. **Failure drops the act.** A target in another room or out of reach, or a walk the actor never finishes (another walk sent mid-way), drops the act: no cue fires, and the script goes on to its next line. A script that must not be interrupted holds the player's hands with `hands off` (D-274).
4. **`LooksAt` does not walk.** As a click with LOOK, `act LooksAt(...)` fires where the actor stands.

The walk and the arrival check are two opcodes, `approach` and `arrived_to_act`; `act` is a word, as `fire` is, so a variable named `act` still reads `act is lit`.

**Alternatives:** `fire ... walking`; a queue the host drains; only the player acts; a failed act halting the routine, or firing anyway; LOOK walking too.

## D-312 Smooth Motion Between Ticks (2026-12-08, status: accepted; P65-01)

Walkers move `speed` units a tick (`MotorAgent.step_toward`) and the renderer drew them where each tick left them, so at the default 1 Hz clock people hopped once a second. The camera eased a sixth of the way each draw (D-308) toward a goal that itself jumped once a tick, so it lurched and settled. The maintainer asked for both to move smoothly (2026-12-08).

Decision (maintainer, 2026-12-08):

1. **Presentation only.** The world, its clock, saves, rewinds, replays, and transcripts are unchanged. The window draws motion between two ticks the world has already reached; nothing in the simulation reads it.
2. **A tick behind.** Each person is drawn partway from where the previous tick left them to where this tick put them, by the fraction of the tick interval that has passed. The picture trails the world by up to one tick and never overshoots a turn, a stop, or an interrupted walk.
3. **The host says how far through the tick it is.** The desktop session knows when it last ticked; a browser page passes the fraction before each draw through a new optional export, `wasm_set_tick_progress`, which joins the supported browser contract (D-175) as `wasm_set_animation_clock` did. A page that never calls it, an offscreen window, and every render test draw the tick's own positions, so render goldens do not move.
4. **The camera glides with the tick.** The drawn camera moves from the previous tick's left edge to this tick's at the same pace as the walkers, replacing the per-draw ease of D-308, so a followed player holds steady on screen and a pan moves evenly.
5. **Always on.** No script form turns it off.
6. **Snaps.** A person who was not on the stage last tick, a change of scene, a rewind, scrub, load, or any tick step other than one forward, and a move longer than the walker's own speed (`place`, a door) draw at the new position at once. Turn games tick at the same interval while the player walks (D-188), so they glide the same way.
7. **Clicks where drawn.** Hit tests, hover outlines, and labels read the drawn positions, as they do for heights and shake (D-309, D-310).

**Alternatives:** guessing ahead from this tick (no lag, but overshoots); the runtime counting its own draws at an assumed 60 Hz (no new export, wrong speed on other refresh rates); keeping the camera's ease toward the smoothed player; a `motion: stepped` line for games that want hops; raising the tick rate, which changes every game's timing.

## D-313 The Lamplighter's Round Is Untimed (2026-12-08, status: accepted; P66-01)

The showcase described a deadline. The script triggers Pike's round when both lamps are lit and permits either order. The maintainer chose to keep the untimed puzzle and make its opening and showcase copy agree with the script. Nell names the market lamp when she lights it. The closing exchange marks completion once both lamps are lit.

## D-314 Studio Bundles the Showcase Roster (2026-12-08, status: accepted; P66-03, amends D-213)

The maintainer chose to remove The Night Watch and Guard Patrol from Studio’s bundled examples. Both remain standalone repository scripts with their artwork and CLI checks. The Night Watch also remains in the Linux release sample. The retained 27 examples each have a playable showcase page.

## D-315 Check Studio Counterparts in the Showcase Export (2026-12-09, status: accepted; P66-04)

`studio/examples.json` names each example's exported showcase route. CI builds the same static export the maintainer uploads and opens those files in Chrome. The check matches proof routes to the gallery and exercises a defining control for each example. Proof checks use a fixed seed and assert the change in ticks and facts, with named facts and full solutions covered by the native proof tests. Parser checks read scene names or story replies. Synth checks select an instrument and observe non-silent audio from the page's AudioWorklet pump. Published entry points stay in the release hand test (D-074).

## D-316 One Music Showcase Links Three Reproducible Concerts (2026-12-09, status: accepted; P66-05)

The maintainer chose one Music Showcase entry for the FM, SID, and custom patches on 2026-12-08. The homepage links `site/music.html`. The hub links each existing concert URL, and each concert links back to the hub.

`tools/build_site.py` compiles the concert sources named in `studio/examples.json` and embeds each package with the compressed `bespoke-play.wasm` in the stage shell (D-207). The concert buttons come from each script. The site check and export rebuild the expected pages from the local CLI and play module and refuse stale copies. Studio still lists each concert as an editable example.

## D-317 Signal 47 Leads the Showcase (2026-12-09, status: accepted; P66-06)

Signal 47 is the main homepage feature. The Harbour and The Sunken Vault are available from a More games section and remain listed on the state page. The homepage keeps direct links to the standalone games. The Chrome export check follows both More games links.

## D-318 Scripted Liquid Transfer Reuses Container Degradation (2026-12-09, status: accepted; P66-06)

The maintainer chose a direct Talk and Take route for The Tavern Heist and a timed, player-controlled route for Caustic Grog on the showcase and in Studio. The public guided steps use the same scripted actions. The original native proof runners retain their demonstrations.

Scripts can use `pour <source> into <target>` to transfer the full contents between two vessels in one declared degradation profile. It uses the atomic transfer from D-051 against the active world. Successful transfers conserve volume, keep both damage stages, and arm the destination at its own stage. A refused transfer leaves the vessel facts intact. Scripts can then inspect their declared volume and other vessel facts to narrate the outcome. Quote a source name with spaces.

The instruction adds opcode 0x63. Older engines refuse packages that use it, and the save format stays at version 6. The declaration stays in the compiled program, while vessel facts and their expiry ride in saves and rewinds as before.

## D-319 Named Verb Sets Switched by `Verbs(<Name>)` (2026-12-09, status: accepted; P68-01)

A game can declare named verb sets (`verbset <Name>:`) containing 1 to 5 targeted `verb <Cue>: "<Label>" [word "<Phrase>"] [at range]` lines, and activate or clear them through the unary world fact `Verbs(<Name>)` (matching `Palette(<Name>)` in D-299). The first active set in declaration order replaces the stock 5-verb bar (`WALK`, `LOOK`, `TALK`, `TAKE`, `USE`); when no `Verbs` fact holds, the stock bar is shown.

Custom verbs target actors, props, and items (with an inventory item in hand still firing `Uses(Player, Item, Target)`). Clicking an actor or prop walks to it first (D-092), or acts immediately when the verb is marked `at range`, then fires `<Cue>(Player, Target)` with fallback to `respond` tables and the `"Nothing happens."` phrase; immediate no-target actions remain `button`s (D-221).

Verb sets ride in the optional `VRBS` section of `BSP1` format 1 (D-172), so older readers skip them. Saves need no format change: `Verbs(<Name>)` is a regular world fact, and the currently selected verb slot is peripheral UI state.

## D-320 Script-Controlled Stage HUD Visibility and Modal Screens via `HudHidden(<Scene>)` (2026-12-09, status: accepted; P68-02)

`remember HudHidden(<Scene>)` hides the entire stage chrome (top status bar, timeline scrubber, party portraits, verb/inventory bar, action sentence, footer, and message log) while `<Scene>` is on stage. Leaving the scene restores the HUD automatically, and `forget HudHidden(<Scene>)` restores it in place. Dialogue choices, click-through messages, and inspector/pause keys remain active.

Clicks in hidden chrome bands pass through to stage props, areas, and actors rather than hitting invisible HUD controls. When the HUD is hidden and no `Verbs(<Name>)` verbset is active, clicking a prop/area or actor acts in direct-click modal mode: it fires `Uses(Player, Target)` immediately (`at range`, without walking), falling back to `respond` tables and the `"Nothing happens."` phrase; if a `Verbs(<Name>)` verbset is active, the active custom verb is used instead.

Saves and `.bspk` packages need no format change: `HudHidden` is an ordinary unary world fact.

## D-321 Dynamic Party Membership via `InParty(<Character>)` (2026-12-09, status: accepted; P68-03, extends D-222)

Any script (with or without a `party` declaration) can add or remove playable party members at runtime with `remember InParty(<Character>)` and `forget InParty(<Character>)`, up to `MAX_PARTY_MEMBERS` (4). When a script uses `InParty`, `host.start_script` seeds `InParty` before running initial statements for each member of `party`, or for the starting `player` when no `party` line exists; scripts that never mention `InParty` keep static `party` behavior unchanged.

Active portraits list declared `party` members that hold `InParty` first in declared order (or the active `player` first when no `party` line exists), followed by any dynamically added `InParty` members sorted by entity ID. If `forget InParty(<Character>)` removes the currently controlled character, the host automatically switches control to the first remaining `InParty` member (moving the stage if needed and firing `Switches(<Next>)`); if no `InParty` member remains, control stays on the current character and the portrait bar hides.

Saves and `.bspk` packages need no format change: `InParty` is an ordinary unary world fact.

## D-322 Actor-as-Tool Two-Object `USE` via `Usable(<Actor>)` (2026-12-09, status: accepted; P68-04)

`remember Usable(<Actor>)` marks a standing character so clicking `USE` on them (when they are not the active player) selects them as the active tool rather than firing a single-target verb. Clicking a prop, another character, or an inventory item then walks to the target (`D-092`, unless in modal `HudHidden` mode) and fires `Uses(Player, Actor, Target)`, matching typed parser mode (`use max on door`).

Clicking the already-selected `Usable` character a second time deselects them (`Action cancelled.`), matching inventory items; right-click, switching verbs, switching party members, or the actor leaving the scene or losing `Usable` also clears the selection. `TALK`, `LOOK`, and `TAKE` on a `Usable` character behave normally. Saves and `.bspk` packages need no format change.

## D-323 Mid-Dialogue Staging Statements in `dialogue` Blocks (2026-12-09, status: accepted; P68-05, extends D-206)

`dialogue <Name>:` blocks accept a bounded set of staging actions alongside `say`, `choice`, `remember`, `forget`, and `talk`: `wait` (`wait <N> [ticks]` and `wait until <expr>`), `animate` (`animate <Clip>` and `animate(<Target>, <Clip>)`), `act <Cue>(...)`, `fire <Cue>(...)`, and `shake screen for <N> [ticks] [strength <S>]`. Because `expand_talks` expands `talk <Name>` directly into the enclosing handler or routine AST before codegen (D-206), these statements compile, run, save, and rewind identically to inline statements with zero bytecode, package, or save format changes.

Studio's Dialogue editor already stores and rewrites `dialogue` blocks as indented line records validated by `compiler.dialogue_sources`, so staging lines round-trip intact while non-choice statements remain omitted from the tree map nodes. Choreography and routing statements such as `walk`, `face`, loops, and branches remain outside `dialogue` blocks in handlers and routines.

## D-324 Bound One-Shot `when` Rule Bodies (2026-12-09, status: accepted; P67-01, amends D-161, D-170)

A rising one-shot `when <pattern>:` rule whose body references trigger variables binds the first matching row in canonical name order (`row_before` in `src/vm.zig`, matching `when each` in D-186), runs once when the rule transitions from inactive to active, and keeps the single `is_active` fired flag. An expiry rule (`when <who> forgets <Rel>:`) whose body references trigger variables binds the expired fact's subject (and object slot if present) from the expired event. Both emit `bind_cue_args` when read and keep `owner_slot` unset (`when each` only), so `BSP1` packages and `BSV1` saves stay unchanged.

A falling one-shot `when` rule (`when <who> stops being <State>:`) has no holding row when triggered and `BSV1` stores only `is_active`, so reading trigger variables in a falling one-shot body remains refused with `WhenBodyVariable`. Multi-row edge handling across falling and expiry rules belongs to `when each` (P67-02).

## D-325 Falling and Expiry Edges for `when each` (2026-12-09, status: accepted; P67-02, amends D-186)

`when each` supports rising triggers, falling state triggers (`when each <who> stops being <State>:`), and TTL expiry triggers (`when each <who> forgets <Relation>:`), refusing only `when each <Actor> arrives at <Mark>:`.

Falling `when each` rules reuse the saved `rows` set on each rule: `evaluate_each` diffs `prev_set` minus `now_set` (`rows` held on the prior tick that no longer match) and runs each departed row once in canonical name order (`row_before`), updating `rows` to the matches holding now. After a load or rewind, `save.zig` populates `rows` from the restored world's holding facts, so only rows departing later fire. Expiry `when each` rules scan the tick's expired facts, match clause 0, deduplicate by row key, and run expired rows once in canonical name order. `BSP1` packages and `BSV1` saves keep their format (`read_each` allows `.rising`, `.falling`, and `.on_expire`).

## D-326 Multi-Enforcer Societies via `Member.enforcer` (2026-12-09, status: accepted; P67-03, extends D-032)

A society now supports zero, one, or multiple enforcers via `Member.enforcer: bool = false` in Zig configs and the `enforcer` directive inside `member <Name>:` blocks in script declarations. Society-level `Config.enforcer: ?usize = null` (and top-level `enforcer <Name>` in scripts) remains supported as shorthand enabling that roster member, and `MemberState.enforcer` combines both at configuration time.

A broadcaster seeking to report unarrested crimes selects the nearest unaware enforcer by squared world distance (with roster order breaking ties), falls back to walking to `gathering` only if no enforcer is placed or unaware, and skips arrested enforcers. In `evaluate_justice`, any enforcer who has heard a rumor issues a warrant, interrupts, and pursues; whichever enforcer arrests the culprit first clears stale `WarrantFor` facts on every other enforcer (restoring their `idle` activity when no other warrants remain). In `SOCY` (`BSP1` packages), `Member.enforcer` rides in bit 1 (`0x02`) of the existing `broadcaster` flag byte, keeping 1.x `.bspk` packages and `BSV1` saves unchanged.

## D-327 Eight-Note Octave Distaff (`C` through `C5`) (2026-12-10, status: accepted; P69-01, extends D-029)

**Context.** `src/draft.zig` capped drafts and `DistaffInput.reach` at seven degrees (`C` through `B`), whereas musical-draft puzzle design in the *Loom* tradition relies on a full eight-note diatonic octave ending on high C (`C5`, MIDI 72). Extending the scale had to preserve existing seven-note proofs, goldens, save compatibility, and case-role conventions (`D-161`).

**Decision.**
1. Extend `draft.Note` with `.C5 = 7`, raise `MAX_NOTES` and `DistaffReach` capping from `7` to `8`, and extend `DISTAFF_MIDI` in `src/audio.zig` to `{ 60, 62, 64, 65, 67, 69, 71, 72 }`. Scripts spell the eighth degree `C5` inside `draft` declarations (`C5` lexes as a plain `.identifier` without changing `D-161` case rules or apostrophe scanning).
2. Keep the distaff HUD inside the existing `336 px` panel width with an adaptive 7/8 button row (`src/display/renderer.zig`): scripts whose drafts stay within `C..B` and `DistaffReach <= 7` render the existing 7-button layout (preserving all existing 7-note render and browser goldens), while scripts declaring `C5` or setting `DistaffReach` to `8` switch to 8 `35 px` buttons at step `40`.
3. Map keyboard degree `7` to both `8` and `Shift+C` on SDL2 desktop (`distaff_event_to_degree`) and to `'8'` in `src/wasm.zig` (keeping single-byte `'C'` mapped to `.C` for existing browser callers). Wire `DistaffInput` in `src/runner.zig` so desktop `bespoke run` plays draft scripts identically to the browser runtime.
4. `DRFT` keeps one `u8` per note byte: `1.0` to `1.9` packages load unchanged, while eight-note packages emit byte `7`, which older readers refuse with `InvalidDraftNote`.

**Alternatives considered.**
- Calling for a lowercase `c` or `c'` or apostrophe syntax in scripts, which was rejected to keep `D-161` case rules simple and avoid altering `.identifier` lexing.
- Always drawing 8 buttons or widening the HUD panel: rejected because shrinking the message band moves all existing Bell Tower render and browser goldens unnecessarily.

## D-328 By-Ear Distaff Modes and World Motif Playback (`DistaffMode`, `echo`) (2026-12-10, status: accepted; P69-02, extends D-029, D-180, D-327)

**Context.** Musical-draft adventures need two ear-training capabilities beyond pitch labels: hiding visual staff and letter clues as players progress from practice to by-ear play, and letting scripts play 4-note motifs in world audio when inspecting resonant props or talking to NPCs.

**Decision.**
1. Express distaff presentation as the author-facing unary fact `DistaffMode(<Mode>)` (`Practice`, `Standard`, or `Expert`), governed by `reserved.engine_may_use` (`D-180`, `.since = 1.10`) so any script declaring its own `DistaffMode` relation keeps ownership. Default `.practice` (`0`) leaves zeroed frames and all existing proofs/goldens untouched, showing the five-line staff, pitch-height noteheads with note letters, and labelled buttons. `Standard` keeps staff lines and pitch heights while replacing letters with neutral dots. `Expert` omits staff lines and pitch contours, showing a flat 4-step progress row and unlabelled pads.
2. Add the contextual `echo` statement (allowed in routine, cue, rule, choice, `during`, and `dialogue` bodies, while `echo is <State>` keeps its state-phrase reading): `echo <Draft>` (`echo_draft = 0x64` with `EntityId` operand) targets a declared forward or reverse draft, and `echo(n1, n2, n3, n4)` or `echo n1, n2, n3, n4` (`echo_notes = 0x65` with four note bytes validated `< 8`) plays four explicit notes (`C..C5`).
3. Both opcodes queue transient `PendingEcho` entries on `VM` (cleared at tick start and on restore/snapshot load; never saved). Hosts drain them immediately after `host.tick` via `host.flush_echoes` (`Session.advance_once`, `WasmRuntime.sync_audio`, and desktop `runner.zig`) into `AudioEvent.play_motif: [4]u8`. `ChiptuneSynth.trigger_motif` plays note 0 immediately and steps notes 1..3 inside `render_stereo` every `MOTIF_STEP_SAMPLES` (`SAMPLE_RATE / 4`, 0.25 s), replacing any unfinished prior motif when a new one arrives.

**Alternatives considered.**
- Adding static compiler settings or package headers for distaff visibility: rejected because difficulty switching or progression unlocks work naturally as world facts that participate in saves and rewinds.
- Suspending a script fiber across ticks while a motif plays: rejected so chimes layer freely over simulation and music without stalling turns or dialogue.

## D-329 Seeded Constrained Randomized Drafts (`random`, `DRND`) (2026-12-10, status: accepted; P69-03, extends D-029, D-168, D-184, D-327, D-328)

**Context.** Musical-draft adventures need replayable puzzle variation across runs while preserving three structural and progression invariants: irreversible drafts are designed as palindromes so forward and reverse play match identically, progression-gated drafts require notes unlocked later in the story (`needs G`, `needs C5`) rather than drifting into already-known notes or above early `DistaffReach`, and all drafts in a spellbook must stay disjoint in both forward and reversed directions.

**Decision.**
1. Extend `draft` declarations with `draft <Name> random [palindrome] [up to <Note>] [needs <Note>...] [reverse <Inverse>]`. `palindrome` enforces `(a, b, b, a)` with `a != b` and refuses `reverse`; non-palindrome rules forbid palindromes and 3+ identical consecutive notes; `up to <Note>` caps every note cleanly (`B` default unless `needs C5` widens the default ceiling to `C5`); `needs <Note>[, ...]` requires those pitches to appear at least once inside the 4-note motif.
2. Validate the entire combined fixed and random draft pool at compile time and on `.bspk` package load using exact 12-bit MRV constraint propagation and permutation (`src/draft.zig`), refusing unsatisfiable constraints deterministically before execution.
3. Resolve random drafts once at `host.start_script` from the run seed (`VM.dice.seed`, without drawing from `VM.dice.prng`) and store each resolved 4-note tuple on its draft entity via `#DraftNotes` world property facts. Saves (`BSV1`), timeline rewinds (even under `rewinds reroll`), and branches inherit `#DraftNotes` automatically without changing save versions; `weave_notes`, `echo <Draft>`, and `uses_eighth_note` consult resolved facts and rule ceilings seamlessly.
4. Encode random constraints in a new required `.bspk` section (`DRND`, written only when a script declares random drafts), so fixed-only packages stay byte-identical and older readers refuse randomized packages instead of running placeholder sequences.

**Alternatives considered.**
- Rejection sampling per draft in declaration order: rejected because wide constraints claimed before tight progression pools (`up to E` or `palindrome up to D`) can exhaust valid assignments on unfortunate seeds.
- Storing resolved melodies in `.sav` headers or `VM` runtime state: rejected because `#DraftNotes` world facts integrate directly with snapshots, branches, and `BSV1` version 6 with no save-format bump.

## D-330 Dialogue Close-Up Portrait Insets (`Portrait`) (2026-12-10, status: accepted; P69-04, extends D-077, D-080, D-180, D-181)

**Context.** Dialogue scenes often pair spoken lines or branching choices with a close-up character portrait while preserving the `1280x720` frame, `MAX_COLUMNS = 60` text wrap, and message-band clearance rules (`D-124`, `D-133`).

**Decision.**
1. Introduce the author-facing property relation `Portrait(<Speaker>, <LookOrImage>)` in `src/reserved.zig` (`.since = 1.10`, guarded by `D-180`), interned as `.property` / `.entity` so scripts can assign or swap speaker expressions with ordinary facts (`remember Portrait(Elder, ElderShocked)`, `forget Portrait(Elder, _)`) while scripts declaring their own `relation Portrait` keep set semantics and disable portrait rendering. When `image` or `look` declarations exist, compile-time validation checks literal portrait names against both `art.looks` and `art.images`.
2. Snapshot active `Portrait` facts into `RenderFrame.portraits` (`DisplayBridge.capture_frame`) and resolve them for both click-through `Beats` (`portrait_named`) and branching `SpeechBalloon` panels (`portrait_of`). Speakers without a live `Portrait` fact render unchanged, leaving all existing goldens untouched.
3. Draw a `96x96 px` framed close-up box inside the left edge of `DialoguePanel` (`dialogue_panel.layout_inset` and `layout_message_inset`), shifting speaker/prompt/choice columns rightward past the portrait (`text_x = pad + 96 + pad`), growing panel height to at least `96 + 2 * pad`, keeping choice boxes and hit-testing aligned to the right of the portrait frame, and drawing inside `.chrome` (`D-127`) with nearest-neighbor aspect-fit scaling and talk-pose animation when the portrait names a `look`.

**Alternatives considered.**
- Adding a static portrait keyword limited to top-level `dialogue` declarations: rejected because `Portrait` facts handle both `say` beats and choice dialogues dynamically, support animated `look` talking poses, and ride cleanly in `BSV1` saves with zero package or save format changes.

## D-331 Widening Browser Rewinding Slots to 128 KiB for Multi-Act Games (`SNAPSHOT_SLOT_BYTES`) (2026-12-11, status: accepted; extends D-238)

**Context.** Expanding `scenarios/signal_47/` in Phase 71 grew its interned entity/string count to 665, pushing per-tick `World` + `Spatial` + `VM` snapshot serialization past `D-238`'s 32 KiB `SNAPSHOT_SLOT_BYTES` ceiling (`"This moment is too large to keep for rewinding."` in the browser banner on every tick), with an active Act IV `branch TapeLoop` doubling serialized world state.

**Decision.**
1. Widen `SNAPSHOT_SLOT_BYTES` in `src/wasm.zig` from `32 * 1024` to `128 * 1024` (`128 KiB`), keeping the 32-slot fixed `.bss` ring (`~4.13 MiB`, zero `.wasm` download byte overhead) and `16 MiB` `WASM_HEAP_LIMIT` (`D-071`) unchanged, and preserving the explicit `snapshot_overflowed` banner invariant if any future game still exceeds `128 KiB`.
2. Enforce Signal 47 rewind functionality in `tools/showcase_parity.js` (`R` key must decrement `wasm_get_tick()`) alongside the 19-deck `D-238` check in `proofs/wasm_deck.zig`.

**Alternatives considered.**
- Leaving slots at 32 KiB or raising to 64 KiB: rejected because 32 KiB already failed on Tick 1 of Signal 47 and 64 KiB would still fail once `branch TapeLoop` doubles `World.save_state` in Act IV.
- Dynamic per-slot heap allocation or splitting immutable string tables out of `World.save_state`: rejected for now to preserve `D-238`'s fixed-slot guarantee and avoid save-format changes (`BSP1`/`BSV1` unchanged).

## D-332 Speech Boxes by Script Declaration (`speech: click | timed | log`) (2026-12-11, status: accepted; P72-03, extends D-080, D-298, D-330)

**Context.** Playtesting the Phase 72 jam game showed that `say` lines and important announcements scroll away in the message log under the stage: the player misses dialogue while the clock runs on. The engine already has a click-through message box (`Beats`, D-080) with speaker names, portraits (D-330), and talk loops (D-298), but only duels queue to it, and a script has no way to send its lines there.

**Decision.**
1. A top-level line `speech: click`, `speech: timed`, or `speech: log` chooses where `say` lines are shown. `log` is the default and today's behaviour. A game has one speech style; `speech` stays usable as a name.
2. Under `click` and `timed`, both hosts (`WasmRuntime.show_story` in the browser, the runner's tick in the desktop window) queue each line to the message box as well as the log, so the log keeps the history.
3. Under `click`, a waiting box holds a realtime clock (`WasmRuntime.reading`, `timer_ticks`; the runner's `reading` gate). Click, Enter, Space, or S closes it, as for every D-080 box.
4. Under `timed`, the clock keeps running and the box closes once its line's talk time (`talk.frames_for`, D-298) has passed on the display clock (`Beats.expire`), counted from the frame the box was first seen. A click still closes it early.
5. The style is presentation. It rides in a new optional package section, `SPCH` (one byte, written only for `click` or `timed`); an older reader skips it and shows speech in the log. It is not part of the program fingerprint, so a save loads across a change of it, and headless runs ignore it.

**Alternatives considered.**
- Exporting speech text so a page draws its own boxes: rejected; every game page would reimplement the box, and the desktop window would still log.
- Text over the speaker's head: deferred; it needs placement, wrapping, and overlap rules the box already solves. A later roadmap item.
- Holding the clock under `timed` too: rejected; a timed box exists so that the world keeps moving while a line shows.

**Update, 2026-12-11 (after 1.10.0):** a desktop check showed timed boxes still asking the player to "Click or press Enter to continue". A timed box now lays out no hint row (`Beats.timed`, `Beats.hint`, set by both hosts from the script); a click still closes it early.

## D-333 The Player HUD by Default, the Developer HUD on F8 (`dev_hud`) (2026-12-11, status: accepted; P72-03, extends D-011, D-099, D-332)

**Context.** The jam playtest showed that a game in the browser or the desktop window opens with the engine's own furniture: a status line with the tick and fact count, the timeline scrubber, a footer of engine keys, and the message log above the verb bar. A player of a finished game would not see these. The one existing switch, `show_stage_chrome`, hides the verb bar and inventory too, which players need.

**Decision.**
1. The developer HUD is the status line, the timeline scrubber, and the key-help footer. `DisplayWindow.dev_hud` gates their drawing, and the timeline takes no click while hidden. The verb bar, inventory, party portraits, command bar, theme HUD, and the distaff's note-key footer stay.
2. Hosts start games with the player HUD: `Deck.dev_hud` and `ScriptDeckOptions.dev_hud` default to false in the browser, and `RunConfig.dev_hud` (`bespoke run --dev-hud`) in the desktop runner. The window's own field defaults to true, so offscreen windows and render goldens are unchanged.
3. Proofs opt in, since they demonstrate rewinding and the timeline: every proof deck, the golden test's image deck, Studio's play window, and the desktop proofs (which keep the window default).
4. F8 toggles the developer HUD on desktop (`DisplayWindow.toggle_dev_hud`) and on pages (`wasm_toggle_dev_hud`, a supported export, mapped on the generated page, the proof pages, and Studio).
5. The message log shows with the developer HUD, and always in a `speech: log` game. While it is hidden, replies (script responses, "Nothing happens.", hints, inventory looks) open a message box with no speaker, following the game's `speech:` style. Status chatter (walking, the verb, cancelled actions, rewinds, scene arrivals, saves) goes to the log only (`DisplayWindow.notice`, `WasmRuntime.notice`), so it never opens a box. The log keeps every line for when F8 shows it.

**Alternatives considered.**
- Only new projects get the player HUD: rejected by the maintainer; existing games would keep showing engine furniture to players.
- A script line such as `hud: player`: rejected as the default way; the player HUD is what a game wants unless it says otherwise.
- A slim fading line for replies: rejected for boxes, which already follow the game's speech style.

## D-334 The Command Bar Under the Verb Bar, Its Help as Placeholder Text (2026-12-11, status: accepted; P72-03, extends D-057, D-296, D-333)

**Context.** With the player HUD (D-333), the jam's typed-command bar sat between the stage and the verb bar and showed a separate help line ("[Enter] type a command ...") until focused. The maintainer asked for the bar below the verb bar, as one entry box, with the help shown inside it while empty.

**Decision.**
1. The command bar is drawn in the bottom strip under the verb bar (`COMMAND_STRIP_H`, 44 pixels), the strip the developer HUD's key-help footer uses. `get_command_bar_rect` names it; hit tests and clicks follow it.
2. The bar is one entry box. Empty, it shows `COMMAND_PLACEHOLDER` dimmed (`Color.placeholder`, the subtext colour at alpha 120) after the prompt, with the caret before it when focused. Typed text replaces the placeholder.
3. When the bar shows, it owns the strip: the developer HUD's key-help footer and the distaff's note-key footer are not drawn. The status line, timeline, and log still show under F8.
4. The bar no longer lifts the message log or the dialogue panel, since it no longer sits above the verb bar. The message band rule (`band.zig`) keeps its old bottom, so where art may go does not change.

**Alternatives considered.**
- Stack the footer above the bar under F8: rejected; it would push the verb bar up only in developer view and move every hit test with it.
- Keep the bar above the verb bar and move only its help: rejected by the maintainer.

**Consequences.** The three proof decks with a command bar (The Larkspur Observatory, Valerius and the Bread, The Word Foundry) draw new frames, so their `proofs/golden/wasm.txt` hashes changed; banners and fact counts did not. Those proof pages lose their key-help footer while the bar shows.

## D-335 Compound Conditions: `and` and `or` in `if`, `wait until`, and Choice Guards (2026-12-12, status: accepted; P73-01, extends D-271, D-204)

**Context.** `if`, `wait until`, and a choice's `if` guard took one condition, while `when` rules and `where` guards took `and`. Scripts nested `if`s instead (Signal 47 has 83 `if` lines three levels deep or more; the jam's ending nests four, jam F6), and `docs/AUTHORING.md` said choice conditions take `and` and `or`, which was untrue. Testing found that `wait until` conditions run in a separate evaluator (`VM.eval_condition`) that knew a fixed list of opcodes and read any other as false, so a wait it could not read never ended; `wait until roll 2d6 >= 8` was such a wait in 1.11 and earlier.

**Decision.** The maintainer chose (2026-12-12):
1. `if`, `wait until`, and choice `if` guards take conditions joined all by `and` or all by `or`, with parentheses to group and `not (...)` to negate a group. Mixing `and` and `or` without parentheses is a compile error naming both groupings. A comma does not join conditions in these three; `when` and `where` keep their comma.
2. Parts are read left to right and reading stops at the deciding part, on the fiber and in `VM.eval_expr` alike, so a `roll` past it draws no dice.
3. `and` and `or` lower to `jump_if_false`, `jump`, `not`, and `push_const`, opcodes every 1.x reader runs, so `if` and choice guards need no new opcode or section.
4. The wait evaluator follows those jumps and reads `roll_dice` and `gte`, under an instruction budget. A `wait until` whose condition has an `and` or `or` emits a new opcode, `wait_until_jumps` (0x66), with `wait_until`'s operand, so a reader from 1.11 or earlier refuses the package (`InvalidOpcode`) instead of loading a wait it would never end (the `NGRD` principle, D-271). A `wait until` without one still emits `wait_until`.
5. The evaluator's catch-all is an error (`UnsupportedConditionOpcode`) instead of false.
6. The D-204 "never offered" warning reads only what a compound guard requires: the positive parts of an `and`. A never-written relation inside an `or`, under `not (...)`, or negated within an `and` decides nothing alone, so warning there would be untrue. A pruned compound choice's inspector text is the whole condition ("failed ..."), since which part failed is not recorded.

**Alternatives considered.**
- `and` binds tighter than `or`, parentheses optional: rejected by the maintainer as a hidden rule.
- A comma for `and` in `if`: rejected, as one more synonym (P73-09).
- Lowering a compound `wait until` to a poll loop on existing opcodes: rejected; it checks during the routine's turn rather than before every routine runs, so it can resume a tick earlier than a single-condition wait.
- `or` in `when` and `where` (P73-11) and number comparison (P73-12): split into their own items.

**Consequences.** `wait until roll ...` now resumes in packages built by any 1.x compiler, on readers with this change; a reader from 1.11 or earlier still never ends it. No golden changed, since no script used compound conditions.

**Correction (2026-12-16, P74-13).** Point 4 says a reader from 1.11 or earlier refuses the package with `InvalidOpcode`. It refuses it at load with `InvalidBytecode`: the loader reports every `bytecode.validate` failure but size by that name (`src/package.zig`). The decision is unchanged.

## D-336 `else if` Chains and the `if P` / `if not P` Warning (2026-12-12, status: accepted; P73-02, extends D-271)

**Context.** An `if` took one `else:` (D-271), so a third case nested an `if` inside it. Scripts wrote `if P:` then `if not P:` instead: 195 such pairs across the proofs, scenarios, and scripts. When the first block forgets P (or the reverse), the second runs too: The Paper Kingdom answered "extinguish match" with "You shake out the match." and then "It isn't lit." (jam F11 found the same in its own game).

**Decision.** The maintainer chose (2026-12-12):
1. `else if condition:` chains cases before an optional `else:`. The parser stores it as an `else:` block holding one `if`, so it compiles to the jumps nesting made: no opcode, section, or save change.
2. `bespoke check` warns at an `if` directly after its opposite (`if P:` then `if not P:`, or the reverse, same fact pattern, the first with no `else:`) when the first block, at any depth, forgets P (or remembers it). The other pairs are harmless and do not warn.
3. The seven pairs the warning finds in the shipped games are fixed with `else:` (six in Signal 47's `puzzles.bespoke`, one in The Paper Kingdom). The other pairs stay until P73-10 updates the reference scripts.

**Alternatives considered.**
- `otherwise if` / `otherwise`: two words for one thing beside `else:` (P73-09). `elif`: not English.
- Warning on every adjacent pair: 195 warnings across our own scripts for mostly harmless code.
- Converting every pair now: a large diff of its own, left to P73-10.

**Consequences.** The warning reads `forget` and `remember` in the first block, which covers state phrases (`now Match is not lit` is a `forget`); a `when` rule, a `fire`d handler, or a routine that changes P goes unseen. `bespoke check` shows the first four warnings (`CheckResult.warnings`), so the trap count was confirmed with every script checking clean afterwards; a script with four other warnings can hide one. No existing test reached the seven branches, so no golden changed. Signal 47 now has native tests and a walkthrough golden in `zig build test` (`scenarios/signal_47/game_test.zig`, `golden.txt`), and The Paper Kingdom a test for the match; each fails against the scripts as they were.

## D-337 A WALK on a Door's Picture Goes Through It (2026-12-12, status: accepted; answers Q-039, amends D-094 and D-220)
**Context.** Testing Signal 47's stage clicks (session 162), a WALK click on the Observation Deck's door walked the Operator to the door's `walk to` point and stopped, the banner still reading "Walking to Relay Hall Door..."; only a click on the floor mark below left the room. A walk to a prop is a walk to act (D-092), which never exits (D-094, D-220), and WALK fires no cue, so the click did nothing on arrival. The maintainer chose "walk through it" (2026-12-12).

**Decision.** A WALK on a prop whose `walk to` point stands on an exit's own mark goes through that exit once the player has stopped there, as a WALK on the mark does. `host.take_prop_exit` decides it for every host: the prop needs a `walk to` line, its point (on a floor) or the mark it picks (without one) must be the exit's mark, and the player must be standing on it. The browser runtime calls it when a WALK on a prop arrives or the player already stands there (`WasmRuntime.act_now_verb`); the desktop runner calls it for a held WALK on a hotspot. Other verbs keep D-220: a USE on the door walks over and fires `Uses`, and never leaves by itself.

**Consequences.** Signal 47's doors, each with a `walk to` point on its exit mark, now take a WALK click on their pictures. A prop with no `walk to` line, or a point off the mark (a prop beside a doorway), still walks over and stays, so Harbour, Lantern Watch, and the proofs, whose exits have no matching `walk to` line, behave as before; no golden changed. Pinned by the D-337 test in `src/wasm.zig` and Signal 47's first stage test. The desktop path is not exercised by a test; it needs a window.

**Alternatives:** any WALK on a prop leaving through the nearest exit mark, rejected because a prop beside a doorway would leave the room; clearing the banner only, rejected by the maintainer; a `GoesTo` handler in each script, rejected because the stage fires no cue for WALK.

## D-338 Text Blocks Choose Words by Condition (2026-12-12, status: accepted; P73-03, extends D-227)
**Context.** A `say` line could name only a parameter and a count (D-227), so words that depend on the world were written out whole for every combination: Signal 47's Observation Deck look was a 19-line tree of `if` and `if not`, the locker's state spelled out twice. The maintainer chose among three forms on 2026-12-12: named blocks, guarded parts of a `say`, and conditions inside the string.

**Decision.** `text <Name>:` declares rows of `if <condition>: "words"` and an optional last `else: "words"`; a `say` line writes `{Name}`. As the line is said, the first row that holds gives the words, else the `else:` row's, else nothing. Conditions are any an `if` takes. Codegen writes each row into the line as it compiles (`Codegen.emit_line`), one branch per row, each ending in a plain line or a D-227 template, so a row may name parameters, counts, and other blocks, and conditions read the handler's parameters. A block's name is capitalised and a parameter's is not (D-161), so they never collide. Refused: a block that reaches itself (`TextNamesItself`), and a line its blocks would expand past 64 lines (`TooManyTextLines`). Only `say` lines read blocks.

**Consequences.** No opcode, section, or save version: a package with blocks loads in every 1.x reader. Choosing in code, rather than pushing the words as a value, keeps them out of `format_text`'s display-name reading and 64-byte name buffer, which would re-space or cut them. A line's code grows with the product of its blocks' rows, hence the cap. Signal 47's look is two blocks and a four-line handler; a native test pins its words in all four states and the walkthrough golden is unchanged. Pinned by `tests/conformance/d338-text-blocks/` (six cases).

**Alternatives:** guarded parts in a multi-line `say` (good for lists, but alternatives need opposite conditions on every part); conditions inside the string (hard to read past two cases); a new opcode pushing the chosen words as a value, rejected for the reasons above and because older readers would refuse it. `look` lines, `respond` tables, and phrases reading blocks are left for later, by the maintainer's choice.

## D-339 Warn About Names That Do Nothing (2026-12-12, status: accepted; P73-04, amends D-111)
**Context.** `bespoke check` passed a misspelled thing (`Lit(Lmap)`), relation (`if Lt(Lamp)`), cue (`on cue Usse(...)`), speaker (`say Haro:`), and mark (`walk Hero to Nowhere`). D-111 keeps implicit names legal and undiagnosed. A first rule, "a name used once, one edit from a name used twice", gave 10 warnings across the 266 shipped scripts, all false (`Bakery` the room beside `Baker` the cast member, cues `Wakes` and `Takes`, `Room4` and `Room7`), and caught 2 of the 5 cases. The maintainer chose warnings about names that do nothing, per kind, on 2026-12-12.

**Decision.** `Codegen.warn_names` warns, and never refuses, about:
- a relation a condition reads (`if`, `if not`, `N of`) that no `remember` in the script writes, that the script does not declare, and that the engine does not use (`engine_relation`): the condition never changes. Skipped for scripts with a society or degradation, which write relations at run time;
- a `walk` to a name that is no scene's mark, which the compiler sends to the first mark;
- a thing or speaker declared nowhere (`entity`, `cast`, `props`, `marks`, scenes, party), used in one place, with exactly one declared name one edit away;
- a cue handler whose cue no built-in frame, `command`, `button`, `verbset`, `fire`, or `act` names, with exactly one such cue one edit away.
The first two always warn, being wrong whatever was meant; the last two need the near name, since an off-stage voice (`Narrator`) and engine-fired cues (`EntersScene`, `WinsDuel`, and others with no single list) are meant. Each adds "did you mean" when D-111's rule finds one name of the same kind.

**Consequences.** No syntax, bytecode, package, or save change. D-111's "do not diagnose implicit names" now reads: never refuse them. All five cases warn; the shipped scripts raise one warning, a true one: the Pip-Spitting Green's judge walked to `Fairgoers`, a cast member, and reached them only because `Crowd` is the first mark; the script now names `Crowd`, compiling to the same walk. An included file checked on its own may warn about relations its main script writes. `engine_relation` lists the engine's relations; a test reads every module's `*_RELATION` constant at compile time and fails on one missing. D-111 hints skip names under three letters, so `Lt` warns without "did you mean 'Lit'".

**Alternatives:** spelling alone, per kind (quiet, but misses a typo with no near name, such as `walk to Nowhere`); revisiting D-111 to refuse undeclared names (breaks 1.x scripts); warning on every unfired handler (needs a list of every cue the engine fires, which lives in many hosts and modules).

## D-340 `narrate`, and a Warning for Expiry Rules That Never Run (2026-12-12, status: accepted; P73-05, keeps D-012)
**Context.** Two forms read as more than they do. `when X forgets Y:` answers only the expiry of a timed fact (D-012); the jam's alarm rule never ran because `Tampered` was remembered with no time and then forgotten by hand (jam F7), and `bespoke check` said nothing. Narration is `say Scene: "..."` (490 lines in the shipped scripts), which reads as the scene talking; ten lines write `say Narrator:`, which prints `Narrator: "..."` like any speaker. The maintainer chose per form on 2026-12-12.

**Decision.** `forgets` keeps its meaning: the Paper Kingdom shakes out a match without "the match burns down", and Signal 47 uses its coolant without the expiry notice. `Codegen.warn_names` warns at a `when X forgets Y` rule when no `remember Y(...) for N ticks` exists and Y is not an engine relation: the rule never runs. For a fact written with one argument and a named subject, the warning names `when X stops being Y:`, which runs on a forget and on expiry; otherwise it says to do the work where the fact is forgotten (`when not Y(X):` is no stand-in: it also runs once when the game starts). `narrate "words"` is a statement in every body that takes `say`, dialogues included, parsed to `say Scene: "words"`; `narrate` stays a word, so `narrate is ...` keeps its old reading, and `narrate` without quoted words on its line is refused with its own message.

**Consequences.** No bytecode, package, or save change; a package from `narrate` is the one `say Scene:` makes. The shipped scripts raise no new warning. The text starter and the guide narrate with `narrate`; the 490 `say Scene:` lines stay, and whether to lint them is P73-09's call. Pinned by `tests/conformance/d340-narrate/` and a `check_source` test.

**Alternatives:** `forgets` answering any forget (matches the word, but changes two shipped games' meaning under D-173); a new `expires` spelling beside `forgets` (one more synonym, P73-09); documenting narration only, or warning on `say Narrator:`.

## D-341 Standalone Pages May Be 5 MiB, Modules 3.75 MiB (2026-12-12, status: accepted; amends D-306, D-159, D-234)
**Context.** Harbour's page embeds the compiler with the game, and after P73-05 it stood at 2,618,871 of its 2,621,440 bytes (D-306), so the next compiler change would fail `zig build harbour`. The module limit, 2 MiB, had no derivation of its own; the proofs module stood at 1,991,218 bytes of it.

**Decision.** The maintainer raised, on 2026-12-12, `standalonePageBytes` in `tools/web_budgets.json` to 5,242,880 bytes (5 MiB) and `wasmModuleBytes` to 3,932,160 bytes (3.75 MiB). The page limit covers every standalone page: the five games, the Studio, the proof pages, and the music pages. The module limit, covering the engine, proof, Studio, and play modules, is the largest module a 5 MiB page carries as base64, so the two limits agree. The showcase page budget (1.25 MiB) is unchanged.

**Consequences.** Pages are larger to download on slow links before compression; the budget checks still catch growth past the new limits. A module within its limit always fits a standalone page, so the page limit binds only through a page's own markup and art.

**Alternatives:** keeping compiler warnings out of game-only builds (saves a few kilobytes per warning, but adds a build option and two compiler shapes); raising only Harbour's limit (a per-page budget the manifest does not have); a 4 or 5 MiB module limit (round numbers, but a module near either would not fit a 5 MiB page).

## D-342 `walk X through Door` (2026-12-12, status: accepted; P73-06, builds on D-218)
**Context.** A person leaving a room took four lines: walk to the door, wait, walk to the other room's door mark, walk on (jam F12). The exit already names both ends (`exit Gate to Guardhouse at Door`), so the script repeated what the room block says. Rerouting the old `walk X to Scene at Mark` through the door was rejected: Lantern Watch relies on its set-down under D-218. The maintainer chose the form on 2026-12-12.

**Decision.** `walk Actor through <Door> [to <Mark>]` names an `exit` mark. It compiles to a walk to the door, a two-tick wait (`DOOR_PAUSE_TICKS`), a walk to the exit's mark in the other room (set down there, as D-218 does), and a walk on to `<Mark>`, which must be a mark of that room. A door that is no room's exit is `UnknownDoor`; a door name two rooms share is `AmbiguousDoor`. `through` ends the actor's name, so an actor named with several words still reads.

**Consequences.** No bytecode, package, or save change: the statement compiles to the walks and wait written by hand. The old four-line form stays. Pinned by `tests/conformance/d342-walk-through/`.

**Alternatives:** routing `walk X to Scene at Mark` through the exit (changes Lantern Watch's meaning under D-173); a pause set per door (a room-line field no game needs yet).

## D-343 `hearing: room` (2026-12-12, status: accepted; P73-06)
**Context.** Sixty of the 147 `if Here(<Room>):` blocks in the shipped scripts wrap only `say` lines, so a player does not hear a person in another room. The maintainer chose a game setting on 2026-12-12.

**Decision.** A top-level `hearing: room` (or `hearing: everywhere`, the default) is read like `speech:` (D-332). Under `room`, the compiler gives each `say` outside a dialogue a third cue argument, 1; the VM's `emit_cue` drops a flagged say whose speaker stands on a mark of a room other than `current_scene` (`VM.heard_on_stage`). A speaker the spatial system does not place, narration (`Scene`), dialogue lines, and lines before a scene is on stage are always heard.

**Consequences.** No opcode or package section: the setting lives in each say's argument count, and every reader takes the first two arguments, so a package from a `hearing: room` game loads in every 1.x reader; an older engine shows every line. Dropping the line at the VM means every host (desktop, browser, headless, Studio) agrees and the speech log never holds an unheard line. Saves are unchanged. Pinned by `tests/conformance/d343-hearing/`, which gains an `expect no line` directive.

**Alternatives:** filtering in each host's speech reader (five places to keep in step); a package flag (a section 1.x readers would skip, so they would show every line anyway, at more cost); a per-line `say ... nearby` (one more word on sixty lines).

## D-344 Dialogue Parameters (2026-12-12, status: accepted; P73-06, amends D-206)
**Context.** Dialogues took no values, so the jam's four ledger dialogues were copies differing in the passenger, the cabin, the correct answer, and the next dialogue. Dialogues compile inline at each `talk` (D-206), so a value can be bound where the dialogue is expanded. The maintainer chose the form on 2026-12-12.

**Decision.** `dialogue Name(who, ...):` declares lowercase parameters, and `talk Name(Thing, ...)` gives one value each. The parser brackets the expanded lines with `bind` and `unbind` statements; codegen keeps a stack of bindings, and `resolve_entity` and `{name}` placeholders read through it, innermost first, so a value may itself be the parameter of an outer dialogue. A wrong number of values is an error at the `talk`. A dialogue still may not talk round to itself (D-206 is unchanged), so a routine runs several in turn. The Studio's dialogue editor keeps a dialogue's parameters when it rewrites the block.

**Consequences.** No bytecode, package, or save change: each `talk` compiles to the lines with its values written in. Values are things, not handler variables; a dialogue parameter shadows nothing outside its own lines. Pinned by `tests/conformance/d344-dialogue-parameters/` and a Studio test.

**Alternatives:** runtime parameters in locals (a dialogue would need a frame of its own, against D-206's inline model); allowing a dialogue to call itself with other values (needs a depth bound and loses D-206's guarantee that every conversation is a finite tree).

## D-345 Labelled Society and Degradation Rows (2026-12-12, status: accepted; P73-07, keeps D-173)
**Context.** A society `need` row was thirteen or fourteen values in a fixed order (`need Hunger high 100 3 1 55 trade Baker 5 50 5 80 60 10 "a meal"`), unreadable without the reference; member, routine, work, flight, degradation stage, and vessel rows were shorter versions of the same problem. The positional rows are frozen 1.0 syntax (D-173). The maintainer chose, on 2026-12-12, an indented block for `need`, labelled member and degradation rows (not duel rows or prop areas), every value required, and rewriting the shipped scripts.

**Decision.** A `need Name:` block holds labelled parts in any order, each once, separated by commas or lines: `worse`, `max`, `worsens`, `at rest`, `seeks at`, and either `trade from` with `price`, `relief`, `floor`, `steals past N: relief N, floor N` or `never steals`, and `item`; or `stay at` with `restore`, `until`, `activity`, `unaware`, `state`, and `verb`. Labelled rows: `member Name:` with `gold N` and `idle <Activity>` lines; a member's `need Name starts N[, worsens N][, buys from <Name>]`; `routine [Activity] every N ticks at Stops`; `work at Place every N ticks, earns N[, restocks]`; `flight to Place [then Place] every N ticks`; `stage Name lasts N ticks` or `lasts forever`; `vessel Name holds N, filled N, starts Stage`. The labels are `worsens` and `at rest`, not "rate", because both add pressure, which makes a `worse high` value rise and a `worse low` one fall.

"Every value required" holds for numbers and names. Two kinds of slot are read by the existing conventions instead: a flag (`unaware`, `restocks`) is written when true, as `broadcaster` and `enforcer` are; and a slot whose positional value is `none` meaning "the society's own" (a member need's rate and provider, a routine's activity, flight's second place) is left out. `never steals` compiles to no critical value and zero theft relief and floor, which the engine never reads without one.

**Consequences.** No bytecode, package, or save change: the four shipped scripts with a society or degradation (Harbour, the Living Village, the Larkspur Observatory, Caustic Grog) compile to byte-identical packages after the rewrite, and a package test compiles a positional and a labelled script that use every form and compares the bytes. The positional rows stay valid; the compatibility fixtures and the D-219 conformance case keep them. Errors name the missing, repeated, or unknown part.

**Alternatives:** labels on one line in the positional order (still a long line); keeping the rows and labelling them in the Studio (the script stays unreadable); defaults for common values (each default a decision kept under D-173).

## D-346 Statements for Settings Written as Facts (2026-12-12, status: accepted; P73-08, keeps D-181, D-330)
**Context.** Some facts exist only to switch what the engine shows. `remember Looks(Lamp, LampLit)` appeared 60 times in the shipped scripts and was never tested or forgotten; `remember Portrait(Operator, OperatorPortrait)` was written once per speaker at the top of a script; `remember ResetTurns(Scene)` zeroed the text template's turn counter. The reference also named engine-internal `#` relations (`#TurnCount`, `#SceneScore`, `#Wanders`, `#SteppedIn`, `#Shake`) that no script can type. The maintainer chose, on 2026-12-12, `show`, `portrait`, and `reset turns`; words in place of `#` names with one debugging list; and rewriting the shipped scripts. Height (`Raised`, `Lowered`) and `DistaffMode` stay facts: no shipped script writes them.

**Decision.** `show <Thing> as <Look>` is parsed to `remember Looks(<Thing>, <Look>)`, in any body that takes `remember` and at top level for a starting look. `portrait <Speaker>: <LookOrImage>` at top level is the starting `remember Portrait(...)`. `reset turns` is `remember ResetTurns(Scene)`. Each is matched only in full on its line, so `show`, `reset`, and `portrait` stay usable as names. The facts are unchanged: a script still tests `if Looks(...)`, and the fact forms still compile. The reference describes `#` relations in words and lists them once, beside the State drawer's `E` key, for reading the drawer; the glossary keeps them in its code-names column.

**Consequences.** No bytecode, package, or save change: the 14 shipped scripts that wrote these facts compile to byte-identical packages after the rewrite. `show Bell as Rang` with no such look is refused as `UnknownLook`, as the fact is. Pinned by `tests/conformance/d346-setting-statements/`.

**Alternatives:** `Lamp looks LampLit` (a statement starting with a thing's name is a new shape); statements for height and distaff mode (no script uses them yet); keeping the `#` names in the reference for debugging (they are listed once instead).

## D-347 One Preferred Spelling per Synonym Pair, Taught and Used (2026-12-12, status: accepted; P73-09, keeps D-173, amends D-340)
**Context.** The 1.0 language accepts two spellings for several forms, and the reference named both as equals. The shipped scripts mostly agreed on one (`on cue` 620 uses against no `verb` handler, `not` 523 against 4 `!` negations, 490 `say Scene:` lines against no `narrate`), but the spec, guide, manual, and examples did not say which to write. All the spellings are frozen syntax (D-173). The maintainer chose on 2026-12-12: a preferred spelling in the docs, examples, and Studio, with no warning and no formatter, and the shipped scripts rewritten.

**Decision.** The preferred spellings are `on cue Name(...)` (not `verb`), `Rel(A, B)` (not `Rel[A, B]`), `not` (not `!`), `scene Name:` (not `scene: Name`), `transition to scene Name` (not `scene:`), `done` (not `resume ...`), `and` in a `when` rule (not a comma), `when X is Y` (not `when currently X is Y`), `when X stops Y` (not `stops being`), and `narrate "words"` (not `say Scene: "words"`). The reference, the guide, the manual, the scaffold, and the shipped scripts write the preferred spelling; the reference states the other spelling is accepted and means the same. Nothing is refused or warned about. `!` stays the way a score's `while` writes a negation, since no `not` form exists there.

**Consequences.** No syntax, bytecode, package, or save change: each of the 32 shipped scripts that compile on their own compiles to a byte-identical package after the rewrite (490 `narrate` lines, 32 scene headings, 14 transitions, 2 `done`, 1 relation, 3 `when` lines). D-340 left the 490 `say Scene:` lines; they now read `narrate`. The conformance cases keep the other spellings on purpose, since they pin what 1.0 accepts.

**Alternatives:** a `bespoke check` warning per non-preferred spelling (each warning is a new diagnostic kept under D-173, and `CheckResult` holds four); a formatter (a new tool and surface); removing the alternates (breaks 1.x scripts).

## D-348 A Task Index in the Guide, and the Reference Scripts Written With `else` and `and` (2026-12-13, status: accepted; P73-10, extends D-271, D-335, D-336)
**Context.** Features that would have saved work went unfound: the jam nested four `if`s where `if 4 of Correct(_):` was already there (the reference files it as an "evidence threshold"), and the guide named none of `else if`, `roll`, `N of`, `hearing:`, or dialogue parameters. The reference scripts predated `else` (D-271) and `and` (D-335): The Lamplighter, the model new authors read, ordered its branches around the `if P` / `if not P` trap (jam F11). The maintainer chose on 2026-12-13: a task index in `docs/AUTHORING.md`; every adjacent pair rewritten to `else:`; the nests that only wrap one `if` in another rewritten to `and`; no compiler change, warning, or lint.

**Decision.** `docs/AUTHORING.md` gains "Find a feature by task" after the model section: four groups (Decide, Words, People and rooms, When something changes), each a table of "How do I..." with the form to write and a link to the spec's heading, and one whole script that the guide test compiles. Entries use the author's words, since the reference names the same forms by their mechanism. The guide still teaches by walkthrough; entries for features it already covers (timed facts, `show`, `include`, `clock: turns`, `fire`, the State drawer) stay in their sections.

A rewrite tool (not committed) changed the shipped scripts only where the change cannot alter a run: `if P:` followed directly by `if not P:` (or the reverse, or `X is Y` against `X is not Y`) becomes `if P:` and `else:` when the first block holds no `wait`, `walk`, `choice`, `act`, `duel`, `talk`, `transition`, `loop`, or `interrupt`, no `remember`, `forget`, or `now` of a relation or state the condition reads, and no `roll`; `if A:` whose body is one `if B:`, with no `else` on either, becomes `if A and B:` (a part holding `or` takes parentheses). Chains merge repeatedly.

**Consequences.** 334 pairs became `else:` and 42 nests became `and`, in 20 scripts; the first count is higher than the 182 first reported, since that scan found one order only. 19 pairs stay (17 whose first block suspends, 2 whose first block changes a relation the condition reads) and 2 nests stay (an outer `else`). No syntax, bytecode, package, or save change; the packages differ from before, since `else` compiles to a jump where the second `if` tested again, so equivalence was checked by `zig build test` (every proof golden, Signal 47's goldens, Harbour's, The Paper Kingdom's, and each scenario's game tests unchanged), `bespoke check` on every script (no warning), and six reviewers reading the diff of each file for a block that mutates what its condition reads. Not exercised: paths no test reaches in Sunken Vault, Lantern Watch, and Harbour.

**Alternatives:** restructuring the guide into task chapters (a larger diff that moves the tested walkthroughs); retitling the spec's headings by task; warning on pairs that are harmless (D-336 chose against); leaving the scripts as they were.

## D-349 `or` in `when` Rules and Cue Guards, Whole-Condition Firing, and a Required `ORGP` Section (2026-12-13, status: accepted; P73-11, extends D-160, D-324, D-335, D-271, keeps D-173)
**Context.** `if`, `wait until`, and choice guards took `or` with P73-01 (D-335); `when` rules and cue handlers' `where` guards still took only `and` and a comma. Authors wrote two rules with one body: the Weathercock proof has three such pairs. The ROADMAP left two things open, when a `when ... or ...` fires and what a variable bound on one side of an `or` holds. The compiled form was a flat list of clauses (a conjunction, `PatternClause`), with one `is_active` flag per rule (D-170) saved by rule id.

**Decision.** (Maintainer's choices, 2026-12-13.) A condition is a set of branches, each a conjunction; the rule or guard holds when any branch does. `when A or B:` fires when the whole condition turns from false to true, the same edge as today, so B turning true while A already holds fires nothing, and it fires afresh after neither has held. `or` follows D-335: all `and` or all `or` at one level, parentheses to mix (`A and (B or C)` distributes into two branches), no comma beside `or`, up to eight branches, `not` before one fact and never before a group. Only the `Rel(...)` rule form and handler `where` guards take `or`; `is`, `stops`, `forgets`, `arrives at`, `when each`, and a choice's `where` refuse it with a message that names the form that works. A variable that only some branches bind is a compile error (`OrBranchVariable`) when the body reads it, and a negated fact may name only variables its own branch (or a parameter) binds. For a one-shot rule the first branch in written order that holds supplies the bindings in a guard, and the first row in name order across all branches in a rule body (D-324). A rule's owner entity is its first fact's subject only when every branch starts with that same constant.

**Format.** `PatternClause` gains `group` (0 for a plain conjunction). The matcher splits a clause list into runs of one group, so the VM, the save loader, and the guard dispatch need no change. A package that uses `or` carries a new required section `ORGP` of (guard or rule, clause, group) triples for clauses outside group 0, after the same pattern as `NGRD` (D-271); an older reader refuses it by name, instead of reading the branches as one conjunction that almost never holds. Every package without `or` is byte-identical. Saves are unchanged: one `is_active` flag per rule, restored by rule id.

**Consequences.** `docs/script_spec.md`, `docs/AUTHORING.md` (its stale claim that a `when` trigger cannot say `not` is corrected, since D-271), `docs/COMPATIBILITY.md`, and a compat fixture (`format-1-or-groups`) say so; eight conformance cases pin the meaning and each refusal. The Weathercock proof's three rule pairs read `or`, and its transcript is unchanged since `show` is idempotent. Found while scoping: expiry and arrival rules read only their first clause, so the parser must refuse `or` there, which it does.

**Alternatives:** firing on either side's own edge (a flag per branch, a save change, and a double fire where `when each` was added for it); lowering each branch to a sibling rule (no format change, but the either-side reading, shifted rule ids, and a body copy per branch); allowing a one-sided variable to read as no entity (a silent wrong value); `or` in `is`/`stops` forms (no coherent edge for `stops A or stops B`).

## D-350 Number Comparison: `Gold(Hero) >= 3`, Signed on Axes, and the Opcode `query_compare` (2026-12-13, status: accepted, right side amended by D-359; P73-12, extends D-335, D-144, keeps D-173)
**Context.** The language could say "at least N" of a count or a total (`3 of`, `3 points of`) and could test an exact value (`Gold(Hero, 3)`), but nothing said "at most" or compared one property to a number. The lexer already read `>`, `<`, `<=`, and `>=`, and `roll 2d6 >= 8` was the only user. An axis stores -10 to +10 as two's complement, so the plain unsigned `gte` orders -3 above 5.

**Decision.** (Maintainer's choices, 2026-12-13.) A condition atom `Rel(Subject) OP N` with `OP` one of `>=`, `>`, `<=`, `<` compares the value of a `property` relation with a whole number. The left side names the subject only (the one-argument form, which no condition used for a number before); a longer pattern with an operator is refused with a message. A subject with no value fails every operator, so `<=` and `<` never hold for a missing value, which matches the axis rule of no implicit zero and keeps the D-204 never-offered warning true (a comparison counts as a required read of its relation). On a relation with an axis the comparison is signed and the number must fit -10 to +10. A set relation or an entity-valued one is refused (`ComparisonNeedsProperty`); the number is a literal. It works where aggregates do: `if`, `else if`, `wait until`, and choice guards (the choice's explanation reads "needs Gold(Hero) >= 3"); it joins `and`, `or`, and parentheses (D-335). `when` triggers and `where` guards keep their forms. Equality stays the exact fact `Gold(Hero, 3)`.

**Format.** One new opcode, `query_compare` (0x36): operands mask (always subject and relation), flags (bits 0 to 1 the operator, bit 2 signed), and the value as u32; it pops the subject and relation and pushes 1 or 0. The fiber, the wait evaluator, and the choice-guard path (`eval_expr` over the parsed condition) each read it; `bytecode.validate` checks the operand length and flags. A reader from 1.12 or earlier refuses the package by `InvalidOpcode` at load, so none can run a comparison as an unknown instruction. Packages without a comparison are byte-identical. No section, no save change.

**Consequences.** Spec, guide task index, compatibility notes, and a compat fixture (`format-1-compare`) say so; seven conformance cases pin the operators, the missing value, the signed axis, the wait, the choice guard, and three refusals. Breaking the signed flag and an operator each made cases fail. No shipped script changes: the one `points of` (Grog) and the Paper Kingdom ladder are counts and totals, and the exact-value tests (`Volume(CupA, 0)`) are equality, which stays. Not part of this item: printing a stored number in a `say` line, and arithmetic on a number (`remember Gold(Hero, ...)` can only set a fixed value).

**Alternatives:** `<=`/`>=` only (no `>` or `<`, leaving a "greater than" to `>= N+1`); a missing value reading as 0 (`<= 3` would hold for someone with no Gold); refusing axes (negative values left to exact tests); lowering to existing opcodes (`query_has` with `points of`), which cannot say "at most" and misorders axes; `when` and `where` terms (a package format change like D-349).

**Correction (2026-12-16, P74-13).** The format note says a reader from 1.12 or earlier refuses the package by `InvalidOpcode` at load. The loader reports it as `InvalidBytecode`, its name for every `bytecode.validate` failure but size (`src/package.zig`). The decision is unchanged.

## D-351 Starter and Browser Page Friction From the Jam Game (2026-12-13, status: accepted; P72-05, extends D-194, D-275, D-332, D-333)
**Context.** Building The Purser's Ledger with the 1.9.0 starter (jam F1 to F15) left seven open items on `main`: a failed `bespoke init --engine ../x` named no path (F1); the starter's `zig build test` read scripts and art at run time, so Zig cached a passing run after a script broke (F2); every headless run ended with a rewind self-test from the proof era, printing "REWINDING TO TICK 2" then "Tick 3" (F3); the starter's `.gitignore` lacked `dist/` (F4); the packer refused to replace its own earlier output (F8); the browser HUD advertised `[-]/[+] speed` keys the page ignores (F9); and after `game over` the page showed the ending and nothing else, with the clock still counting (F10).

**Decision.** (Maintainer's choices, 2026-12-13.) F1: the error prints the path as typed and the directory it was read from (a relative `--engine` resolves from where init runs, not from the new project), and `InvalidEngineRoot` has a message. F2: the test run takes the compiled package as an input (`addFileInput`), reusing the dependency file D-194 already keeps for the web build, so an edit reruns the tests and a script error fails them; `tools/check_template_deps.sh` fails when a broken script still passes. F3: the footer is removed; host rewind tests cover it. F4 and F8: `dist/` joins the generated `.gitignore`, the READMEs show the pack command, and `pack_game_page.py --force` replaces an existing page while the default still refuses. F10: when a script's `game over` takes effect, the browser runtime shows the host's prompt once (`host.game_over_prompt`, as a banner or box) and `timer_ticks` stops the real-time clock; the typed RESTART, RESTORE, and UNDO, and the buttons, are as D-275 made them. F9: the speed keys stay desktop-only; the HUD line and footer drop them in a WebAssembly build.

**Consequences.** No format, save, or bytecode change. The F2 fix makes a fresh project's first `zig build test` also build the engine's compile tool. The template check broken once (without the input) failed on a cached pass. Not changed: the Studio play window and the proof pages keep their own clocks and key handling (they showed no game over before either); speed keys in the browser would need a wasm export for the interval and a page timer that re-arms, left out until asked. The jam repository's FRICTION.md is another Zone and is not edited.

**Alternatives:** `has_side_effects = true` on the test run (reruns when nothing changed); a `--rewind-check` flag for the footer; wiring `-` and `+` in the browser; buttons on the page instead of a prompt line; overwriting the packer's output by default.

## D-352 Speech Balloons (`speech: above`) (2026-12-13, status: accepted; P72-04, extends D-298, D-332, D-333)
**Context.** D-332 put `say` lines in the log or in boxes and deferred drawing a line over its speaker (P72-04), with placement at room edges, wrapping, and overlap between speakers open. The Purser's Ledger jam game asked for it.

**Decision.** (Maintainer's choices, 2026-12-13.) `speech: above` is a fourth value of the `speech:` declaration (byte 3 in the optional `SPCH` section), so a game opts in with one line and the default stays `log`. The window keeps up to four balloons (`display/balloons.zig`), each for its line's talk time (`talk.frames_for`, D-298) plus 30 display frames, counted on `animation_clock`; they live in the window, never in the world or a save. A balloon wraps to 360 pixels and three lines (then "..."), sits over the speaker's head and name label, slides inward at the stage's edges (a wide room's camera edge is taken off and put back), and is raised until it clears the balloons placed before it, so the newest is highest. A line whose speaker is not drawn on the stage when the balloon would appear (narration from the Scene, or a person in another room) is handed back to the host (`take_spilled`) and opens a timed message box, which is what the log would have shown if it were visible (D-333); the log keeps every line. The clock never waits for a balloon. Browser and desktop hosts (the Studio play window too; see Correction).

**Consequences.** No bytecode, save, or world change; the `SPCH` section gains a value, so a 1.10 to 1.13 reader refuses an `above` package with `InvalidSpeech` instead of running it wrongly, and a package without `above` is byte-identical. The Lamplighter's Round uses it, so its wasm golden changed on the Lamplighter's deck lines only (headless transcripts unchanged). Not changed: the balloon draws only a small stub for a tail, a walking speaker's balloon follows them each frame, and there are no per-speaker colours. A box drawn later covers a balloon.

**Alternatives:** a `speech: above` that also boxes every line (rejected as noisy); a queue showing one balloon at a time (rejected: it delays lines); drawing balloons in the Studio play window separately (not needed, see Correction).

**Correction (2026-12-13, P72-06).** The text above said the Studio play window was not covered. It is: `studio/play.zig` exports the engine's own `wasm.zig` runtime, so it takes `say_above`, `take_spilled`, and the timed boxes unchanged. Checked in Chrome on the built Studio page: the Lamplighter example drew balloons over Hobb and Nell at tick 6, with the log below.

**Correction (2026-12-13, release).** The Consequences said a 1.10 to 1.13 reader refuses an `above` package. The feature ships in 1.13.1 (the maintainer chose the number), so the readers that refuse it are 1.10 to 1.13.0. Also in 1.13.1: `Balloons.push` returns false for a speaker name it cannot hold (empty or over 32 bytes) and the host boxes the line instead of dropping it; whitespace-only text is dropped as handled; a cut balloon never ends inside a UTF-8 sequence.

## D-353 Stray Characters and Extra Fact Arguments Are Errors (2026-12-14, status: accepted; P74-01, extends D-271, D-037)
**Context.** The lexer skipped any character no token starts with, so `remember Rep(Player, 55 + 5)` checked and stored 55 (observed 2026-12-13); D-271 had already fixed the same fault for `!`. Codegen read two arguments of a fact pattern and ignored the rest, so `remember Inquired(Tamsin, Odell, 2)` stored `Inquired(Tamsin, Odell)` in the sword-fighting proof, and a declaration's parameter list was never counted.

**Decision.** (1) A character no token starts with is `UnexpectedCharacter` at its line and column; `+ * / %` add that scripts have no arithmetic, a control byte is named by its hex value, and a UTF-8 character is shown whole. (2) `.` is a token: the descriptive tail of a state sentence may hold it (the parser already skips that tail), and a stage direction (`Hero is not waiting in the scene.`) may end with one, as a shipped proof does; anywhere else the parser refuses it. (3) A `?` directly before a name stays the variable marker D-037 records, dropped as before; any other `?` is refused. A UTF-8 byte order mark is skipped wherever it appears, since editors write one and includes can place it mid-text (a Studio test caught this). (4) A fact pattern with a third argument is refused at that argument, after parsing, so `fire` and `act` cues keep their two targets; a pattern with more arguments than its relation's declaration lists is refused too. Undeclared relations (engine-reserved names, state words) are checked only for the third argument.

**Consequences.** No bytecode, package, or save change: everything refused here compiled to the same program without the stray text. A script that leaned on the skipping (a trailing `.` on a `remember`, a `'` outside quotes) now needs an edit; every shipped script, Studio example, and starter template checks as before except the sword-fighting proof, edited to the two-argument form it always compiled to. For three arguments the parser's message now comes before codegen's `a cue guard needs one or two arguments per fact`, which stays as a second check. Lone `-` and other ASCII punctuation are refused as well.

**Alternatives:** refuse only `+ * / %` (rejected: the next stray character would hide the same way); drop the full stop from the proofs instead of accepting it on stage directions (rejected: stage directions are meant to read as sentences, and user scripts may use it); refuse `?` outright (rejected: D-037 and Q-022 document `?item`).

## D-354 `forget` With Any Subject and the Opcode `forget_any` (2026-12-14, status: accepted, its opcode folded into `forget` by D-394; P74-02, extends D-172, keeps D-173)
**Context.** `forget Rel(_, X)` checked and forgot nothing: codegen resolved `_` in the subject as an entity named `_`. The object wildcard already worked. Q-042 makes a game's Reset Data a list of `forget` lines over kept relations, which needs the subject wildcard.

**Decision.** `_` as the subject of `forget` means every subject. `forget Rel(_, X)` forgets each `Rel` fact whose object is `X`; `forget Rel(_)` and `forget Rel(_, _)` forget every `Rel` fact. It compiles to a new opcode, `forget_any` (0x6F): operand `has_obj: u8`, 0 or 1 (validated), popping the object when 1 and then the relation; the VM calls `World.forget_any`. 0x67 to 0x6E stay reserved for P74-04 (Q-040).

**Consequences.** A package using the form needs this release's reader; a 1.13 or earlier reader refuses it at load as `InvalidBytecode`. Every other package compiles to the same bytes, and saves are unchanged. No shipped script used the form. A variable subject (`forget Rel(x, X)`) is unchanged.

**Alternatives:** refuse `_` in the subject (rejected: Reset Data needs it); a new value of `forget`'s flag byte (rejected: 1.x readers take any nonzero flag as "has object" and would run the package wrongly instead of refusing it, D-172 point 1); unrolling over every declared entity at compile time (rejected: misses entities interned at run time, such as typed names, and grows with the cast).

## D-355 Far Bytecode: Programs to 1 MiB Through Eight Twin Opcodes (2026-12-15, status: accepted, its twin opcodes replaced by D-394, the 1 MiB ceiling kept; P74-04, Q-040, amends D-189 points 2 and 3, extends D-172, keeps D-173)
**Context.** D-189 capped a program's bytecode at 65,535 bytes and a branch at 32,767, because absolute PC operands and jump offsets are 16 bits. A measured model of T.R.S. compiles to 114,626 bytes, and an inline layout of 74 events already passes the branch limit. Q-040 chose the design on 2026-12-13.

**Decision.**
1. Eight opcodes, 0x67 to 0x6E, are far twins of the near forms codegen emits: `wait_until_far`, `wait_until_jumps_far`, `interrupt_far`, `offer_choice_inspected_far`, `choices_end_far` (a u32 absolute target), `jump_far`, `jump_if_false_far` (an i32 offset), and `loop_far` (a u32 offset). Each reads its twin's other operands unchanged. `validate` and the VM check every far target as they check the near ones.
2. Far mode is program-wide. Codegen compiles near; if that fails with `BytecodeTooLarge` (past 65,535 bytes) or `JumpOffsetTooLarge` (a branch past 32 KiB), `compile_source_with` and `check_source` compile the whole program again with every jump and absolute target in its far form. Inside a wait-condition block, `and` and `or` stay near, because the condition evaluator reads near jumps only; such a condition past 32 KiB is still refused.
3. The ceiling is 1 MiB (`MAX_BYTECODE_LEN`); `MAX_NEAR_BYTECODE_LEN` keeps 65,535 for the near forms. The package writer and loader take `CODE` to 1 MiB.
4. The save reader caps a saved `waiting_cond` at the ceiling instead of `u16` (amends D-189 point 3); the PC is still checked against the loaded chunk. Saves need no new version: the field was always a u64.
5. The internal 16-bit PCs widen: `FiberState.waiting_cond` and `eval_condition`'s start become u32, `interrupt_entity` and `interrupt_entity_priority` take a `usize` handler PC, the dialogue lifecycle's body and end PCs are u32, and the five `when`-rule guards that refused a handler past 65,535 now refuse one past the ceiling.
6. The far rerun needs the World and SpatialSystem the near pass wrote into to be empty when the compile began: it replaces them with empty ones of the same size and compiles again. A caller that passed a World or SpatialSystem already holding names or places gets `FarProgramNeedsEmptyWorld` instead of losing them. Every engine host and the Studio compile into empty ones.
7. `-Dforce-far` compiles every script in far mode: the CLI's packages, the proofs that compile at run time, Signal 47's tests, and Harbour's builds. Under it every proof transcript, browser frame, Signal 47 walkthrough, and the Harbour route golden is unchanged.

**Consequences.** A program that fits compiles to the same bytes as before, and its package loads in any 1.x reader. A far package past 64 KiB is refused by a 1.13 or earlier reader with `BytecodeTooLarge` before decoding; a far package under 64 KiB (only `-Dforce-far` makes one) is refused as `InvalidBytecode`. A wait condition past 32 KiB keeps `JumpOffsetTooLarge`. The far rerun costs one more compile, only for programs past the near limits. The `compile_source_with` contract gains the empty-World condition above, enforced rather than documented alone.

**Alternatives:** one `far` prefix opcode (rejected by the maintainer in Q-040 for eight twins, which keep each opcode's operand layout fixed); 64 KiB segments with location-relative operands (rejected in Q-040); restoring the caller's World and SpatialSystem from a snapshot before the rerun (rejected: SpatialSystem has no snapshot, and every caller passes empty ones); rerunning into the same World (rejected: codegen's writes to the SpatialSystem are not all idempotent); far jumps in the condition evaluator (not taken: Q-040 kept conditions near).

## D-356 Fact Placeholders `{Rel(Subject)}` With Existing Opcodes (2026-12-15, status: accepted; P74-05, Q-041, extends D-227, keeps D-173)
**Context.** Q-041 asked for `{Rel(S)}` in `say` and `narrate`, a number or a thing by the relation's object kind, `?` for a missing value, and a refusal on signed relations until P74-23. `format_text`'s kinds byte has one bit per value and none spare, and `query_property` pushes 0 for a missing value, so the plain form cannot tell 0 from none. A relation's object kind is known only once the whole script is compiled (D-178).

**Decision.**
1. Each fact placeholder compiles to `query_has` on the subject and relation; when it holds, `query_property` and a one-value `format_text` render the value into a line entity; when it does not, the entity `?` is pushed. The outer `format_text` says the result as an entity. Only opcodes every 1.x reader has are used.
2. The inner `format_text`'s kinds byte starts as a number and becomes an entity after codegen when the relation holds things, the same settling step P74-03 added. A thing reads by its display name.
3. The relation must be a property (`PlaceholderNeedsProperty`); the placeholder takes one subject, a thing or a parameter, never `_` (`FactPlaceholderSubject`); a value on an axis is refused (`SignedPlaceholder`) until P74-23.

**Consequences.** A package using fact placeholders loads in any 1.x engine; no other script's bytes change. Each placeholder costs about 40 bytes of bytecode and interns its rendered value as an entity name each time it is said, as every templated line already interns the whole line. A value of 0 prints 0. P74-07, P74-10, P74-19, and P74-20 reuse this form.

**Alternatives:** a new opcode that renders a property or `?` (rejected: a far package already needs this release's reader, but a plain package using placeholders need not); reading a missing value as 0 (rejected by Q-041, which chose `?`); a separate code path per object kind chosen at emit time (rejected: the kind may be fixed by a line after the say).

## D-357 Declared Ranges on Number Properties (2026-12-15, status: accepted; P74-06, Q-041, extends D-144, keeps D-173)
**Context.** Q-041 asked for `property Rel(subject, value) from 0 to 100`: every write clamps, a negative minimum makes the relation signed, a required package section only when used, axes unchanged. `World`'s `ValueBound` (D-144) clamped as an i32 and every reader took any bound for an axis: dilemmas, appeals, drift, the `-10` to `10` literal encoding, and the signed compare and placeholder checks. An unsigned range clamped as an i32 would turn a value past 2^31 into its minimum.

**Decision.**
1. `ValueBound` holds i64 bounds and an `axis` flag. `World.bound_relation` lays an axis; `World.range_relation` lays a range. `World.axis_bound` returns only an axis, and dilemmas, appeals, drift, and the axis literal encoding read it. A relation has one bound: a second range that differs, or a range on an axis, is refused (`InvalidValueBound`).
2. A range whose minimum is below 0 is signed: both bounds fit an i32 and values are two's complement, as on an axis, so it compares signed and its value cannot be printed until P74-23 (`SignedPlaceholder`). A range from 0 or more is unsigned and reaches 4,294,967,295.
3. A literal outside the range is refused at check (`ValueOutOfRange`), in a `remember` and in a comparison, as an axis refuses one (maintainer, 2026-12-15). A value written at run time (a guard-bound copy, a host write, a loaded save, and later `raise`, `lower`, `roll`, and `pick`) clamps.
4. The parser accepts the range only on a `property` with two parameters; the bounds run low to high. The range fixes the relation as numbers.
5. The ranges ride in the required `RNGE` section, written only when a script declares one: a u32 count, then per range its relation (u16) and minimum and maximum (i64 each). The loader reads it after the axes and refuses a range on an axis, an unknown relation, or bounds `range_relation` refuses.

**Consequences.** Packages without a range are byte-identical; one with a range needs this release's reader. Unranged numbers are unchanged; no write path yet produces a value past 4,294,967,295, so saturation waits for P74-07. The inspector prints a signed range as a signed number. Bounds stay program data, copied by `clone` and branch snapshots, not saved (D-144).

**Alternatives:** clamping a literal silently (rejected by the maintainer: a typo such as 1000 for 100 would pass check); letting a range stand where a dilemma names an axis (rejected by the maintainer: dilemma maths assumes `-10` to `10`); a separate bounds table for ranges (rejected: every write already clamps through `ValueBound`, and one table keeps one clamp path).

## D-358 `raise`, `lower`, and `roll ... into` (2026-12-16, status: accepted; P74-07, Q-041, extends D-357, keeps D-173)
**Context.** Q-041 chose statement forms over expressions: `raise Rel(S) by N` and `lower`, by a literal or a property, an optional `scaled by X / N` rounding half away from zero, one new opcode; `roll NdM into Rel(S)` and `roll A to B into Rel(S)`; a missing value starting from 0 clamped into the range; unranged numbers unsigned and saturating. The 1.0 `add` and `sub` opcodes wrap, so they cannot carry a saturating change.

**Decision.**
1. One opcode, `adjust` (0x70), pops the subject, relation, amount, and scale numerator; its operands are a flags byte (lower, amount signed, scale signed) and a u32 divisor of at least 1. The VM computes in i128, so a product of two 32-bit values never overflows, rounds `amount * scale / divisor` half away from zero, and stores the result clamped into the relation's bound or saturated at 0 and `maxInt(u32)`, through `World.remember` with no expiry.
2. A subject with no value starts from 0 clamped into the bound, so a range `from 5 to 9` starts at 5 (maintainer, 2026-12-16). A property used as the amount or scale that the subject holds no value of counts as 0, as `query_property` reads it (maintainer).
3. An axis may be raised and lowered, clamped to -10 to 10 (maintainer); drift stays the dilemma's own mechanism.
4. `scaled by X / N`: X is a whole number or a property; N is a whole number from 1, so no division by zero reaches run time (maintainer). `/` lexes only while the parser reads the scale; everywhere else it stays a stray character (D-353).
5. `roll NdM into Rel(S)` compiles to `roll_dice` then `remember`; `roll A to B` to `roll_dice 1 (B - A + 1)`, `push A - 1`, the wrapping `add`, and `remember`, exact modulo 2^32 for signed spans as for unsigned ones. A span holds at most 255 values, and each end must be a value the relation can hold, as D-357 refuses other literals. `remember` clamps the stored value.
6. The target and any property amount are number properties with one named subject; a set relation, a relation that holds things, `_`, and a negative literal amount are refused at check.

**Consequences.** A package using `raise` or `lower` needs this release's reader; one using only `roll ... into` loads in any 1.x reader; other packages are byte-identical. `raise` writes with no expiry, so a value remembered `for N ticks` and then raised keeps no timer. The "never holds" warning counts these statements as writes.

**Alternatives:** lowering `raise` onto `add` and `sub` (rejected by Q-041: they wrap, and clamping needs a bound the 1.0 opcodes cannot read); `/` as a general token (rejected: it would let `Flag(/)` through as a name, undoing D-353); starting a missing value from 0 and clamping only the result (rejected by the maintainer: a raise on a range from 5 would be lost).

## D-359 A Property Compared With a Property (2026-12-16, status: accepted; P74-08, Q-041, amends D-350, keeps D-173)
**Context.** D-350 took a whole number on the right of a comparison. T.R.S. finds the worst of its stats, which needs `Rep(Player) >= Mask(Player)`. Q-041 chose a new `query_compare` flag bit, which 1.13 readers refuse. With ranges (D-357) the two sides can differ in sign: a signed range against an unsigned property.

**Decision.**
1. The right side of a comparison is a whole number or a property with one named subject (`Mask(Hero)`); `_` and a longer pattern are refused, and so is a bare name (`>= Scout`), at the name.
2. `query_compare` flags bit 3 says the right side is a property: the left's subject and relation are pushed first, then the right's, and the `value` operand is 0. Bit 4 says the right is signed; bit 2 keeps saying the left is. The VM reads each side by its own bit into i64, so mixed signs order truly. `validate` refuses bit 4 without bit 3, a nonzero value beside bit 3, and any bit past 4.
3. Either side missing a value fails every operator, as D-350 made the left. Both relations must be properties that hold numbers (`ComparisonNeedsProperty`), and both count as reads.
4. It works wherever D-350's form does: the fiber, the wait evaluator, choice guards, and `eval_expr`.

**Consequences.** A package comparing two properties needs this release's reader; every other package is byte-identical. The D-350 validator test that refused flag 8 now refuses 8 beside a value and refuses 0x20.

**Alternatives:** lowering to two `query_property` reads and `gte` (rejected: a missing value would read 0, and `gte` is unsigned); a new opcode (rejected by Q-041: a flag bit costs nothing in 1.x packages that do not use it); reading the right side by the left's sign (rejected: a signed range against an unsigned property would misorder).

## D-360 Kept Relations: Facts No Rollback Undoes (2026-12-16, status: accepted, first part; the profile store is D-361; P74-09, Q-042, amends D-168 point 1, D-275, D-277)
**Context.** T.R.S. keeps its Case Files, an NG+ unlock, and a portrait choice across every run, with a Reset Data action. Before this, UNDO, rewind, RESTORE, and RESTART rolled every fact back. Q-042 chose per-relation keeping with a named profile. Not every rollback passes through `World.restore_state`: the load from another build clears facts by hand, and a clone or branch is built by restoring into a fresh world. A restore also rebuilds entity and relation ids from the snapshot. The maintainer split P74-09 into two commits (2026-12-16): this one keeps facts across every rollback in memory; the second stores the profile (native file, browser storage, Studio memory, headless `--profile`).

**Decision.**
1. `kept relation Rel(...)` and `kept property Rel(...)` mark a relation kept. A script that keeps one names its store with `profile "<key>"` (`KeptNeedsProfile` otherwise). A key is 1 to 32 letters, digits, `-`, or `_`, so it can name a file and a storage key without leaving the saves folder (maintainer). A top-level `remember` on a kept relation is refused (`KeptInOpening`): the opening runs again at each new run. Reset Data is `forget` lines in a handler.
2. `World.kept_relations` holds the kept relations by name, as program data beside `value_bounds`. `restore_state` takes the kept facts by name before the snapshot replaces the names, drops the snapshot's kept facts, and lays the live ones back, re-interning each name, so a thing named at run time comes back. A timer keeps its remaining ticks from the restored clock. This one rule covers UNDO, RESTART, a same-build RESTORE, a rewind, and the browser scrub.
3. A fresh world has no kept list, so a restore into it takes the snapshot's kept facts. `World.clone` and the branch rebuild in `temporal_snapshot` copy the list after their restore. A branch therefore starts with the real world's kept facts, and its own kept writes stay in the branch; they reach the real world only through the branch's `keep` lines (D-235).
4. The load from another build keeps the live kept facts and skips the save's, by name, as point 2 does.
5. The required `KEPT` package section holds the profile key and the kept relations, written only when a script keeps one; the loader refuses a bad key, an unknown relation, or a repeat.

**Consequences.** D-168 point 1 now reads: a rewind restores everything except kept facts. D-275's RESTART, RESTORE, and UNDO, and D-277's browser load, keep kept facts likewise. A package without kept relations is byte-identical; one with them needs this release's reader. Until the second part lands, kept facts last only as long as the session: a new program load, an app restart, or a page reload drops them. The far-compile footprint counts kept relations as program data.

**Alternatives:** a kept subject (rejected by Q-042: per relation); a separate store outside World (rejected: against D-003 and D-007); keeping by relation id (rejected: a restore rebuilds ids); a flag each host passes to keep facts on its own restore calls (rejected: every host would have to remember it, and a fresh world needs the opposite).

## D-361 The Profile Keeps Kept Facts Between Sessions (2026-12-16, status: accepted; P74-09 second part, completes D-360)
**Context.** D-360 kept facts through every rollback but only for the session. The maintainer chose (2026-12-16): a profile file with caps and unknown entries kept and counted on the HUD, written at a tick's end when kept facts changed; `saves/<key>.profile` written atomically with a `.bak`; `bespoke run --profile <file>` headless; browser storage under `bespoke.profile.<key>` for game pages and proof decks; the Studio in memory. The profile is player-editable input, and a browser's storage arrives only after the module has started.

**Decision.**
1. `src/profile.zig` owns the format: `BSPF`, version 1, the key, then each kept fact by name (subject, relation, relation type, object kind, object name or value, ticks left), and a CRC32 of everything before it. A profile is at most 64 KiB and 4,096 entries; names are 1 to 255 bytes without control characters. `Profile.verify` checks all of it before `load` changes anything.
2. An entry the running program does not keep (another build's relation, or one whose type changed) is kept byte for byte, written back after the known ones, and counted on the developer HUD (`Profile: N unread`), so a newer build's facts outlive a run of an older one.
3. `VM.profile` names the host's profile; `host.tick` flushes it at the tick's end. The flush compares an order-independent digest of the kept facts and encodes only on a change. The profile reads the host's real world, never a branch.
4. A profile that cannot be read (damaged, from a newer version, another key, over the caps) makes the profile read only for the session: kept facts last for the session, and the stored one is never overwritten. The file store reads the `.bak` first. Kept facts that outgrow the caps stay in memory and are not written. The HUD shows `Profile: not saved` for both, and for a failed write.
5. The profile arrives after the opening and before the first tick on every host, because a browser page can hand it over only once the program has started and named its key. A script reads kept facts in routines and handlers.
6. Hosts: a game in the window uses `saves/<key>.profile`; a headless run keeps no profile unless `--profile <file>` names one, so a transcript never depends on an earlier run. The browser runtime exports `wasm_profile_key_ptr`, `wasm_profile_key_len`, `wasm_profile_reserve`, `wasm_profile_load`, `wasm_profile_changed`, `wasm_profile_ptr`, and `wasm_profile_len`; the proof decks, the `bespoke init` pages, and The Paper Kingdom's page store it. The browser module keeps the last profile through `wasm_init`, so the Studio, which wires no storage, keeps kept facts for as long as its page is open.

**Consequences.** The D-360 note that kept facts last only for the session no longer holds for these hosts. A proof host on the desktop wires no profile: no proof keeps a relation. Deleting the profile, or clearing the site's storage, starts it afresh; a game's own Reset Data is `forget` lines.

**Alternatives:** a write on every kept change (rejected: many writes in one tick; the tick end is the unit, D-270); loading before the opening (rejected: the browser cannot); overwriting an unreadable profile with an empty one (rejected: loses the player's data on a newer build or a stray byte); dropping unknown entries (rejected: an older build would erase a newer one's facts).

## D-362 Typed Free Text: `ask ... into` (2026-12-16, status: accepted; P74-10, Q-043, Q-046)
**Context.** T.R.S. asks the player to type a name, which later lines print. Typed words resolved only to known things. Q-043 chose a statement whose answer is the next typed line, stored as an entity. Q-046 left three points to this item; the maintainer settled them on 2026-12-16 with four answers: the prompt is narrated and shown in the command bar; answers are trimmed and checked, asking again on a bad one; one ask is open at a time; both `into Rel` and `into Rel(Subject)` are taken.

**Decision.**
1. `ask <Thing> "<prompt>" into Rel` stores on the thing asked; `into Rel(Subject)` stores on another subject. The relation must be a property holding things, with no range: a set relation, a number property, a range, or an axis is refused (`AskNeedsTextProperty`, or `MixedRelationObject` where a write already fixed numbers); `_` or a second argument is refused (`AskTargetSubject`). `ask` may stand wherever `wait` may. Only `ask` followed on its line by a name and quoted words is the statement. The prompt takes placeholders as a `say` line does.
2. One opcode, `ask` (0x71), pops the prompt, the relation, and the subject, and has no operands. It needs no far twin (P74-04): the routine resumes at the next instruction, so it carries no target. The relation is untrusted package input: one the world does not hold is refused at run time.
3. The open ask is World facts on `#Ask` (`#AskPrompt`, `#AskFiber`, `#AskSubject`, `#AskInto`), owned by `src/ask.zig`, so saves, rewinds, and UNDO carry it as they carry an open choice set (D-046). The routine waits in the choice set's fiber state, so a save has no new state; `VM.sync_dialogue` frees a routine whose ask a restored world does not hold, as it does for a choice set.
4. One ask is open at a time. A second routine's `ask` leaves its operands on the stack and runs again next tick, so its prompt is narrated only when it opens.
5. When an ask opens the VM narrates its prompt as a `Scene` line, so the log, the text page, and transcripts show it. While it is open the command bar shows the prompt in place of its help text, takes focus, and opens in a deck that has no bar of its own.
6. `host.run_command` hands the next typed line to the open ask first, ahead of SAVE, RESTORE, `hands off`, and every command; after `game over` a line picks an ending instead (`host.asking` is false then). The line is trimmed of leading and trailing spaces; inner spaces and letter case are kept. An empty line, a character outside printable ASCII, or more than 24 characters asks again with a reason (the phrases `AskTooLong` and `AskPlainText`) and takes no turn. The command bar ignores keys outside the set and stops at 24; Esc clears the line and asks again.
7. The answer is stored as an entity named `#text:<answer>`. A script's names cannot start with `#`, so an answer is never taken for a declared thing. Players read it exactly as typed: `entity_name` drops the prefix and derives nothing. A fact placeholder passes an answer through unchanged, so the line it goes into reads it once; a line that is one answer and nothing else is said as the answer's text. A kept relation (D-360) carries an answer by name, so a profile stores it with no format change.
8. The answer is a turn: the host records the turn first, so UNDO after `game over` returns to the open prompt, even under `hands off`. Under a realtime clock the clock holds while an ask is open: the window and the page's timer run no tick, and a headless run lets the schedule's seconds pass and types their lines, running no tick until a line answers.

**Consequences.** A package with `ask` needs this release's reader; an older one refuses it as invalid bytecode at load (P74-13). A package without it is byte-identical. A fact placeholder that renders an answer interns one entity fewer. Interpolated choice text (P74-20) must say an answer as its text, as `say` does.

**Alternatives:** a `<text>` slot in command frames (rejected by Q-043: old readers drop it silently); one entity per letter (rejected by the maintainer); a new fiber state for asks (rejected: a save format change for no gain over the choice set's state); cutting a long answer to 24 (rejected: Q-046, a cut is silent); a far twin opcode (not needed, point 2).


## D-363 One Rewind Overflow Pauses Recording Until a Load or Restart (2026-12-16, status: accepted; P74-14, extends D-238)

**Context.** D-238 skips a browser moment that outgrows its rewinding slot and says so in the banner. A run only grows its interned names and facts, so once one moment outgrew its slot every later one did too: each recorded moment serialized up to `SNAPSHOT_SLOT_BYTES` (128 KiB, D-331) into the scratch buffer for nothing and logged the same notice again, every tick (`src/wasm.zig`, `record_snapshot`).

**Decision.** (Roadmap item P74-14, as the maintainer wrote it.) The first moment that does not fit sets `snapshot_overflowed`, keeps the earlier moments, and shows the notice once. While the flag is set, `record_snapshot` returns before serializing anything. `load_deck` (a restart or a deck switch) and `restore_saved` (a load) clear it with the rest of the timeline, so the new run records again.

**Alternatives:** keep trying each tick and show the notice once (rejected: still serializes a slot's bytes every tick); resume after a rewind to a moment before the overflow (rejected for now: the run that outgrew its slot will outgrow it again, and the item names only a load or restart).

**Consequences.** A game past the slot keeps the rewind history it had before the overflow and logs one line instead of one a tick. A rewind into that history does not restart recording. The proof-deck test (`proofs/wasm_deck.zig`, D-238) still fails on the flag. A wasm test pins the single notice, the skipped moment, and both resets.

## D-364 A Dialogue Takes `raise`, `lower`, and `roll ... into` (2026-12-16, status: accepted; amends D-206 point 2, extends D-323; found by P74-16)

**Context.** D-206 point 2 limited a `dialogue` block to lines the Studio editor could show and write. D-323 then made the editor keep every dialogue line as text, validated by the compiler, and admitted staging lines on that ground. The P74-07 number writes (D-358) stayed outside: `raise Rep(who) by 3` in a dialogue's choice was refused with "belongs in a handler or routine". T.R.S. changes its stats in the choices of each event, and P74-16's generated port had to write every event as a block of a routine to compile.

**Decision.** (Maintainer's choice, 2026-12-16.) A dialogue's lines, and its choices' nested lines, take `raise`, `lower`, and `roll ... into`, as they take `remember` and `forget`. They change facts and do not route control, so D-323's line holds: walks, `face`, loops, branches, and `ask` stay in handlers and routines. `expand_talks` puts the lines where the `talk` stands, and dialogue parameters bind them as other lines (D-344), so nothing in bytecode, packages, or saves changes.

**Alternatives:** `raise` and `lower` only (rejected: `roll ... into` is the same kind of write, and leaving it out would be one more line to explain); keep D-206 and document the routine form (rejected: the editor reason no longer holds, and a game writes its conversations as dialogues).

**Consequences.** Every existing script compiles as before, since the parser only accepts more. The Studio dialogue editor keeps the new lines as text, as D-323 keeps staging lines; the tree map still shows choices only. A conformance case (`tests/conformance/d364-dialogue-number-writes/`) and a host test (`src/host.zig`, "D-364") pin the lines and a choice body through a parameter.

## D-365 Browser Rewind Moments Leave Out the Program's Names (2026-12-16, status: accepted; P74-15, Q-044, Q-046; amends D-331's rejected alternative)

**Context.** Every `say` and `narrate` string is an interned entity name (D-007), and every browser rewind moment wrote the whole name table. A T.R.S.-sized program's moment was 158 KB, 150 KB of it names, past D-331's 128 KiB slot from the first moment, so the browser kept no rewind (P74-16). D-331 rejected "splitting immutable string tables out of `World.save_state`" for now, to keep saves unchanged. The names a program interns at load never change: later ticks only append (a typed answer, a runtime name), and nothing renames or removes one.

**Decision.** (Maintainer's choices, 2026-12-16: browser moments only; a mismatch refuses with a notice.)
1. `World.save_state_after(writer, n)` writes the usual snapshot without the first `n` entity names (the header still counts them all), and `World.restore_state_after(reader, n)` takes those `n` from the live World and the rest from the snapshot. `World.names_checksum(n)` is a CRC-32 over the first `n` names with their lengths.
2. `load_deck` notes the names the program holds once it has started (`program_names`, `program_names_crc`, after the profile is read). Each moment starts with those two numbers; the primary world and an open branch world (a clone, so it opens with the same names) are written after them.
3. A scrub reads the two numbers and compares the checksum with the live names before restoring anything. A mismatch leaves the World as it is and shows "That moment belongs to an older build."
4. Saves, `RunSnapshot`, `World.clone`, and the native Timeline keep the full name table. The moment layout lives only in the browser ring, never in a file, so no package or save format changes.

**Alternatives:** the native Timeline too (about 175 KB a turn for T.R.S., uncapped; rejected for now: T.R.S. players need no rewind, so only the developer's browser rewind gains, and the Timeline has no slot to overflow); a silent refusal (rejected: a rewind that does nothing reads as a fault); per-game slot sizes (rejected in Q-044).

**Consequences.** A T.R.S.-sized moment is 5,211 bytes instead of 158,098, so all 32 slots fill and the developer's rewind works in the Studio and under F8. Every other game's moments shrink by its program's names. Tests: `src/world.zig` (the form and its refusal) and `src/wasm.zig` (a moment without the program's names, a later name dropped by a rewind, a refused checksum, and a branch world's moment); the P74-16 test now pins a full ring.

## D-366 Visible Truncation: One Table of Display Limits, `...` Where Text Is Cut, Warnings at Check (2026-12-17, status: accepted; P74-17, Q-045, Q-046)

**Context.** Script text reached its surfaces through buffers of 160, 256, and 512 bytes chosen one by one, and each copy cut a long line silently: a message box at 256, a balloon at 160, a choice and the panel's prompt at 160, the log and banner at 512, a filled-in line in the VM at 512. A ninth message box was ignored without a trace. `choice "Rep is {Rep(Player)}"` passed check and showed its braces. T.R.S. has long event text, so a cut it cannot see would lose story.

**Decision.** (Maintainer's choices, 2026-12-17: `...` as the marker; limits by surface; a dropped box logged and counted.)
1. `src/text_limits.zig` holds every limit by name (`BOX_TEXT` 256, `BALLOON_TEXT` 160, `LOG_LINE` 512, `CHOICE_TEXT` 160, `PROMPT_TEXT` 160, `RENDERED_LINE` 512, `SPEAKER_NAME` 32, `MESSAGE_QUEUE` 8). Each surface's buffer is sized from it.
2. Every copy into a surface goes through `text_limits.fit`, which keeps whole UTF-8 characters and ends a cut line in `...`; the VM's filled-in line does the same.
3. `bespoke check` warns when a `say` or `narrate` line's literal text (outside its placeholders, so the measure can only undercount) passes the surface the script's `speech:` style sends it to: the log under `log`, a box under `click` and `timed`, a balloon for a speaker's line under `above` and a box for narration there. A choice's text past 160 warns too. Each source line warns once.
4. `{...}` in choice text is refused at check (`ChoiceTextPlaceholder`) until P74-20 lets choices read facts.
5. A message past the queue of eight is dropped, never holding the clock (blocking would change tick semantics). `Beats.dropped` counts it and the developer HUD shows "Boxes dropped: N". Every `say` and `narrate` line is logged before its box is queued; a duel's exchange, which was not, goes through `queue_or_log`, which logs a dropped line.

**Alternatives:** an ellipsis glyph (rejected: the bitmap font may not draw it, and it is three bytes of UTF-8 anyway); one limit for every line (rejected: a `speech: log` game would get warnings for lines that show whole); blocking or growing the queue (rejected: blocking holds the clock, and a larger queue only moves the edge).

**Consequences.** No shipped script trips the new warnings or the refusal: Paper Kingdom's narration past 256 bytes plays under `speech: log`, which shows 512. The panel's 48 rows hold nine choices of 160 bytes and a 160-byte prompt, so a cut there cannot drop a row. Tests: `src/text_limits.zig`, `src/display/beats.zig`, `src/display/balloons.zig`, `src/display/renderer.zig`, `src/wasm.zig`, and `src/compiler.zig`, with two conformance cases in `tests/conformance/d366-visible-truncation/`.

## D-367 A Prompt for a Choice Set: `prompt "Heading": "Body"` on the Line Before Its Choices (2026-12-17, status: accepted; P74-18, Q-045, Q-046)

**Context.** A host-generated choice set could carry a prompt (`dialogue.open_generated`), but a script's set could not: T.R.S. shows each event's title and its question above the answers, and a port had to say them as lines that scroll away. The panel's prompt buffer held 160 bytes with a u8 length (D-366's table), about three rows.

**Decision.** (Maintainer's choices, 2026-12-17: both forms; the heading on its own row under the speaker; panel-sized limits.)
1. `prompt "Body"` or `prompt "Heading": "Body"` goes on the line directly before a choice set, in a routine, a handler, or a dialogue; anywhere else it is refused ("a 'prompt' goes on the line just before its choices"). It is matched only when a quoted string follows on the same line, so `prompt` stays usable as a word (a command's phrase, a name).
2. Heading and body are filled in as a `say` line is (D-227, D-338, D-356), so a placeholder reads a property.
3. One opcode, `choice_prompt` (0x72), with one flags byte (bit 0: a heading was pushed; other bits refused), runs after `choices_begin` and gives that set its prompt. It is emitted only for a set with a prompt, so every other package is byte-identical. Beginning a set clears the last one's prompt and heading.
4. The heading is the transient property `#DialogueHeading`, interned only by a set that has one, so a script without headings keeps its relation table, and its packages and saves, as before.
5. Limits (superseding D-366's 160-byte prompt and 48-row panel): the body holds 480 bytes (`text_limits.PROMPT_TEXT`, eight rows of 60 columns) with a u16 length, the heading 64 (`PROMPT_HEADING`); an `ask` prompt keeps 160 (`ASK_PROMPT`). The panel wraps a prompt to at most 12 rows and a heading to 2, and holds 52 rows. Past either limit, check warns and the text ends in `...` (D-366).
6. The panel draws the heading in the frame's dark accent between the speaker row and the body; the headless transcript prints `Prompt for <speaker>: [Heading] "Body"` before the choices, only for a set with a prompt.

**Alternatives:** the heading replacing the speaker row (rejected by the maintainer: the speaker is still named); a prompt statement that opens the set itself (rejected: a set already begins at its first choice, and a separate opener would add a second way to start one); a body of 160 bytes (rejected: T.R.S. event text runs longer).

**Consequences.** A package with a prompt needs this release's reader; an older one refuses it as invalid bytecode. Tests: `src/bytecode.zig`, `src/dialogue.zig`, `src/compiler.zig`, `src/display/dialogue_panel.zig`, `src/display/renderer.zig`, `src/wasm.zig`, with two conformance cases in `tests/conformance/d367-choice-prompt/`.

## D-368 A Declared Status Line: `status: "..."` per Game or Scene, Drawn in the HUD Band (2026-12-17, status: accepted; P74-19, extends D-333; Q-045, Q-046)

**Context.** T.R.S. keeps its three stats in a status line across the top of the screen. A BeSpoke game could show numbers only through `say` lines or the developer HUD, which a player does not see (D-333).

**Decision.** (Maintainer's choices, 2026-12-17: an overlay on the top band; 76 columns; by scene only, never changed while a scene runs; an optional section.)
1. `status: "<template>"` at column 1 is the game's line; indented under a scene it is that scene's own line, and there `status: none` shows nothing. The spelling follows the other top-level settings (`speech:`, `clock:`, `hearing:`). A plain word before a colon, so `status` stays usable as a word.
2. A placeholder is `{Rel(Subject)}` on a declared property and a declared thing, read as P74-05's are: a number, a thing's shown name (an `ask` answer's text), or `?` while missing. Other shapes, unknown names, and signed values are refused (`StatusPlaceholder`, `StatusRelation`, `StatusSubject`, `SignedPlaceholder`).
3. Width: 76 columns (`text_limits.STATUS_COLUMNS`), one scale-2 row inside the stage's margins. Check adds the template's own columns to each value's widest (a ranged number's widest bound, ten digits for an unranged one) and refuses a line past 76 (`StatusTooWide`). A thing-valued placeholder warns, since a name's width is not known; at run time a line past 76 ends in `...` (D-366).
4. The templates ride in an optional `STAT` section: an older reader runs the game without the line, which nothing in the simulation reads. Hosts carry them to the VM in `load_compiled_rules`, as `degradations` are; frame capture formats the current scene's line with lookups only (`src/status.zig`), so a frame never interns or writes the World.
5. The renderer draws it in the developer status line's 48-pixel band, over the art's top rows, when the developer HUD is off; F8 shows the developer line there instead. No room, walk box, or hit test moves. The headless transcript prints `Status: <line>` when the line changes, and `Status: (none)` when a scene turns it off.

**Alternatives:** a reserved strip that shortens the stage (rejected: it would move every room's coordinates in games that declare a line); a statement to hide and show the line (rejected for now: a scene's `none` covers cutscenes); a required section (rejected: the line is presentation only); 50 columns to leave room for party portraits (rejected: few games have both, and the portraits draw over the band's right end).

**Consequences.** A package without a status line is byte-identical. Party portraits, when a game has a party, draw over the right end of the band. Tests: `src/status.zig`, `src/compiler.zig`, `src/package.zig`, `src/display/renderer.zig`, and `src/wasm.zig`, with two conformance cases in `tests/conformance/d368-status-line/`.

## D-369 Choices Read Facts and List Matches in Declaration Order (2026-12-17, status: accepted; P74-20, supersedes D-366 item 4; Q-045, Q-046)

**Context.** T.R.S. shows its Case File, a growing list of kept entries, as pages of choices with More and Back (Q-045). A BeSpoke choice showed its text as written, D-366 refused `{...}` in it until this item, and a set offered only the choices written in the script. The `when` rules that bind a row take the first in name order, which puts S10 before S2.

**Decision.** (Maintainer's choices, 2026-12-17: one choice per match; `from` and `take`; declaration order.)
1. Choice text is filled in as the set opens, as a `say` line is (D-227, D-338, D-356). This lifts D-366's refusal of `{...}` in choice text. A filled choice compiles its text as `say` does and offers it with `offer_choice_text` (0x73), or its far twin `offer_choice_text_far` (0x74): a u16 or u32 body pc, the source index, and a flags byte. A choice without placeholders compiles as before.
2. A `where` pattern that names a lowercase variable no local binds makes the choice a listed one: `choice "{Label(f)}" where CaseFile(Player, f) from Page(Player) take 7`. One pattern may name one variable, as the subject or the object; other `where` patterns stay guards.
3. Order is ascending entity id, which is the order the script first names things (declaration order), so S2 comes before S10 whatever their names sort as. Numbers sort as numbers.
4. The compiler unrolls up to `take` offers. Each pushes the fixed argument and the index (`from` plus k), and `query_nth` (0x75) pushes the nth match or 0. The first 0 ends the list. Otherwise the text is filled with the match in the variable's slot, and the offer pops the text and the match.
5. The option keeps the match (`#DialogueBound`, interned only when used, and cleared when a plain choice reuses the option). Taking the choice pushes it again, so the body reads the variable as a local. Its slot is above a handler's eleven bound places (`bytecode.CUE_LOCAL_SLOTS`, checked against the VM's argument block at compile time) or above an empty routine stack, plus one for each enclosing listed choice. The body pops it when it ends.
6. Nine offers must fit at compile time. A listed choice without `take` offers what the set leaves, and only one may leave it out. A body whose stack belongs to another routine cannot place the slot, so a listed choice is refused there: an `interrupt with` body, or a `when` body that reads no variable (`ChoiceEachHere`).

**Alternatives:**
- Fixed slot facts that the script fills (rejected by the maintainer: a script cannot walk a set of facts in order to fill them).
- Engine-made More and Back (rejected: the script's own choices keep the page's wording and its effects in the script).
- Ordering by a name's trailing number (rejected: declaration order is stable and needs no parsing of names).
- Formatting expanded text in the VM from a template (rejected: two text paths would drift, and the unrolled code reuses every placeholder `say` has).

**Consequences.**
- A package with a filled or listed choice needs this release's reader; others are byte-identical.
- A match is a fiber stack value and an option fact, so saves and rewinds carry it with no format change.
- `query_nth` sorts the matches for one fixed argument on each call: about 200 entries, at most nine calls per set opening.
- Tests: `src/bytecode.zig`, `src/compiler.zig`, and `src/host.zig`, with four conformance cases in `tests/conformance/d369-listed-choices/`. D-366's refusal case is removed.

## D-370 Pick Draws One Match Into a Property (2026-12-17, status: accepted; P74-21, Q-045, Q-046)

**Context.** T.R.S. draws each turn's event in two stages: a zone, weighted 5 or 2 by the worst stat, then an event in that zone it has not shown. SCI does it with a loop that redraws both stages when the event was seen and accepts a repeat after a set number of tries, so the odds shift as events are seen. BeSpoke had dice (`roll ... into`) but no way to draw among a pattern's matches.

**Decision.** (Maintainer's choices, 2026-12-17: exact two-stage sampling; weights from a property; a missing weight counts as 0; a cap of 256.)
1. `pick v where Rel(...) [weighted by W(v)] into Rel(S)`. The pattern names a new lowercase variable once, as its subject or object, with at most one other argument: a thing, a handler's parameter, or a property's value (`Unseen(Current(Player), e)`). Two-stage sampling is two `pick` lines, each exact. A zone whose events are all seen drops out when the script sets its weight to 0.
2. Weights come only from a number property of each match. A missing weight is 0, and so is a negative one from a signed range, so `weighted by` opts matches in. A pick without it is uniform.
3. Matches are ascending ids, declaration order for things (D-369), so a draw depends only on the facts and the run's dice. The draw rolls once, 1 to the total weight, only when the total is above 0. With no weight anywhere the target is forgotten, so a stale value cannot pass for a fresh draw.
4. One opcode, `pick_into` (0x76): a u16 relation, a flags byte (`PICK_OBJECT`, `PICK_NO_FIXED`, `PICK_WEIGHTED`, `PICK_WEIGHT_SIGNED`), and a u16 weight relation, present exactly when weighted. Validation refuses other bits and a mismatched weight. The write goes through `World.remember`, so a range clamps it (D-357).
5. One enumerator, `VM.matches_of`, serves `pick` and listed choices. It reads at most `MAX_MATCHES` (256) distinct values and refuses the statement past that with `TooManyMatches`, rather than drawing from or listing a silent prefix. This also caps D-369's listed choices, which had no cap. A total weight past 2^32 - 1 is refused with `PickWeightTooLarge`.
6. The target is a property of one subject and never kept (`PickIntoKept`). A rewind restores the dice and replays the draw, but a kept fact does not roll back (D-360), so it would hold a draw the replayed run never made.

**Alternatives:**
- SCI's retry loop (rejected by the maintainer: its odds depend on the retry count, and it can still repeat).
- Inline weights (rejected: a property covers T.R.S., whose weights change with the worst stat, without new expression syntax).
- A missing weight of 1 (rejected: opting in keeps "out of the draw" one write).
- A cap of 4 (considered: it would refuse T.R.S.'s 34 events in a zone).

**Consequences.**
- A package with `pick` needs this release's reader; others are byte-identical.
- The draw uses the run's dice, which saves carry, so saves need no format change.
- Tests: `src/bytecode.zig`, `src/compiler.zig`, and two in `src/host.zig`: the weighted distribution over 700 draws, and the cap. Three conformance cases are in `tests/conformance/d370-pick/`.

## D-371 RESTART Fires Restarted, and Forget Everything About a Thing (2026-12-17, status: accepted; P74-22, Q-042, Q-046)

**Context.** P74-22 asked how a script starts a fresh run and what RESTART does with kept relations and the opening. T.R.S. has two menu items. Restart Game starts a new run and keeps the Case Files, the Extended Therapy unlock, the appearance, and the name. Reset Data erases those four. SCI's restart never deletes saved games. BeSpoke's RESTART already restores the start of play and keeps kept facts (D-275, D-360), and the opening refuses kept writes, since it runs again at each new run.

**Decision.** (Maintainer, 2026-12-17: restart keeps kept facts and saves; a cue for the new run; `forget everything about` belongs with Reset Data.)
1. RESTART is unchanged: it restores the run as play began and keeps kept facts. The opening does not run again. Saves are never touched; deleting one stays a player action in the host.
2. Once RESTART has restored the start of play, `host.run_turn`, the one path every host's RESTART takes (desktop, browser, Studio), fires `Restarted(<Player>)`. A script answers it with `on cue Restarted(who):`. The first run starts without it, so the cue marks a run that follows another.
3. `forget everything about <Subject>` compiles to one `forget Rel(Subject)` for each relation the script declares, kept ones included, with no new opcode. The World does not record which relations a script declared: `script_owned` marks only a name a newer release adopted (D-180). The compiler knows, though. A 1.0 author-facing relation (`Knows`, `Looks`, and the rest) stays, since the engine shares it. A name a later release adopted is the script's own once declared (D-180), so it goes. Engine bookkeeping is never declared, so it stays.

**Alternatives:**
- RESTART runs the opening again (rejected: it would run the opening's `remember` lines a second time, and nothing in T.R.S. needs it).
- RESTART also clears kept facts and saves (rejected: SCI and T.R.S. keep these separate).
- A `forget_subject` opcode that forgets every fact of the subject (rejected: it would take the engine's own facts too). An opcode with the script's relations as program data (rejected: it needs a package section that one `forget` per relation avoids).

**Consequences.**
- No format changes. A package with `forget everything about` loads in older readers. A script without an `on cue Restarted` handler behaves as before.
- `forget everything about` costs about ten bytes per declared relation at each use.
- Tests: two in `src/host.zig` (restarts and Reset Data; engine relations), one in `src/compiler.zig`, and `tests/conformance/d371-new-runs/`.

## D-372 Signed Values Print With a Minus Sign (2026-12-17, status: accepted; P74-23, Q-041, Q-046)

**Context.** A range below 0 (D-357) or an axis (D-144) stores two's complement. Printed unsigned, -5 would read 4294967291, so until now a placeholder on a signed relation was refused (`SignedPlaceholder`, D-356, P74-03, D-368). `format_text`'s kinds byte has one bit per value and none spare. T.R.S. never prints a signed value, but the maintainer kept the item.

**Decision.** (The maintainer took both suggestions, 2026-12-17.)
1. Signed values print wherever a placeholder fills: `say` and `narrate` lines, choice text and prompts, and the status line. They share one render path, so one rule holds.
2. A negative value prints its minus sign, `-2`. A positive one prints bare, `3`, never `+3`. No `+` form exists, since nothing needs it.
3. One opcode, `format_signed` (0x77, no operands), pops a value and pushes a text entity of it as a signed decimal. A fact placeholder and a guard-bound `{v}` on a signed relation emit it in place of the one-value `format_text`. Signedness comes from the declaration, which codegen sees before any body, so this needs no kind settled late. `SignedPlaceholder` is gone.
4. `status.format` prints a signed range's value as signed, and the status width check counts a negative end's minus sign.

**Correction to D-369 (2026-12-17).** A listed choice's variable in a routine sits in a slot below `CUE_BINDING_BASE`, which the compiler took for a cue argument, a thing. So `{n}` over a number relation printed the thing with that id, and a write of `n` fixed the target as a thing relation. `Codegen.pattern_bound` now counts a listed choice's variable as bound by a pattern.

**Alternatives:**
- A `+` sign for positive values, or `{+Rel(S)}` (not taken: T.R.S. prints none).
- A second kinds byte on `format_text` (rejected: it changes an opcode older readers know).
- Signs in `say` only (rejected: choices and the status line render the same placeholders).

**Consequences.**
- A package that prints a signed value needs this release's reader. Such a script was refused before, so no existing package changes.
- Tests: `src/bytecode.zig`, `src/status.zig`, `src/compiler.zig`, and `src/host.zig`, plus `tests/conformance/d372-signed-text/`.
## D-373 A Button May Wait While a Choice Set Is Open (2026-12-21, status: accepted; P74-26, amends D-221)

**Context.** D-221 has a button close an open dialogue offer before it fires its cue, which the Pip-Spitting Green relies on: Spit closes the judge's offer and spits. Closing forgets the set and the link to the routine waiting on it (`dialogue.clear_open`), so that routine never resumes. The T.R.S. port (P74-12) wanted SCI's menu bar (Case Files, Help, Reset Data) as buttons, and a press during an event would end the event mid-turn. The maintainer chose an opt-in word on 2026-12-21 over making every button leave the set open or making every button wait.

**Decision.**
1. `button <Cue>: "<Label>" [key <K>] [waits]`. A waiting button does nothing while a choice set is open: `host.press_button` returns false without firing, and `host.button_waits(world, compiled, index)` tells a host so, which then says nothing and takes no tick. Once no set is open it presses as D-221 says. An unmarked button keeps D-221.
2. The browser runtime exports `wasm_button_waiting(i)`; the showcase wrapper, the `bespoke init` page, and the Studio's play window disable the button while it is 1. The desktop window ignores the key.
3. The waiting buttons ride in a required `BTWT` section, a count then each button's index in `BTNS`, ascending. Required because a reader that skipped it would close the set and strand the routine; written only when a button waits, so every other package is byte-identical.

**Consequences.** No shipped script changes and no golden moves; the Green keeps D-221's close. Words after a button's key other than `waits` are now an error at the line rather than the start of the next statement. Pinned by host, package, and parser tests and a conformance case.

**Alternatives:** every button leaves the set open and fires alongside (rejected: reverses D-221 for the Green, and a button that opens its own set while one is open needs a further rule); every button waits (D-221's rejected alternative, rejected again: the Green's Spit could not be pressed during the judge's offer).

## D-374 A Verb Set's LooksAt Reads Look Lines (2026-12-21, status: accepted; P74-27, amends D-319)

**Context.** D-214's `look <Prop>: "<text>"` answers the stock LOOK when no `LooksAt` handler does. A `verbset` verb whose cue is `LooksAt` fell back only to `respond` tables and "Nothing happens.", so a game that swapped the stock bar for its own Look lost every look line. The T.R.S. port (P74-12) found it when it dropped WALK and TAKE; the maintainer called it a bug on 2026-12-21.

**Decision.** After `respond` tables, a verb set's `LooksAt` verb shows the prop's look line exactly as that host's stock LOOK does: the desktop as `Name: "text"` (sharing `look_line_reply` with the stock path), the browser as the text, or the prop's name in words when it has no line. Other verb set cues never read look lines.

**Consequences.** No package, save, or golden change. Pinned by a desktop and a browser test.

## D-375 An Unseen Player for First-Person Games (2026-12-21, status: accepted; P74-28)

**Context.** Every host drew the player with its name and walked it to what a click named. The T.R.S. port is first person (rm003.sc hides ego), and a transparent sprite still drew the player's name and walked it. The maintainer chose a `player` line word on 2026-12-21 over a general `Unseen(<Thing>)` fact.

**Decision.**
1. `player <Name> unseen`. `CompiledProgram.player_unseen` holds it; `host.player_unseen(compiled, actor)` is true for that player only.
2. Hosts set `DisplayBridge.player_unseen`, and the frame's `player_unseen` makes the renderer skip the player's sprite, token, and label, `hit_test_actor_in` skip it, and `player_on_stage` answer null, so every desktop approach acts at once. The desktop runner ignores `walk_player`; the browser treats every action as at range and ignores mark and floor walk clicks.
3. Typed lines do not walk an unseen player: `WalksTo` does nothing and an interactive verb acts in place.
4. An optional `UNSN` section (one byte, 1) carries it, refused without a `PLYR` player. Optional because a reader that skips it only draws and walks the player, which nothing in the simulation reads.

**Consequences.** Packages without the word are byte-identical. The player still has a spot and a mark, so scene and room logic is unchanged. Pinned by host, browser, package, and conformance tests.

**Alternatives:** an `Unseen(<Thing>)` fact for any cast member or prop (rejected for now: hiding is general but not walking needs its own rule, and nothing else asked for it); a transparent sprite (the port's first try; the name label and walks stayed).

## D-376 A Game May Centre Its Cards (2026-12-21, status: accepted; P74-30, amends D-080)

**Context.** Dialogue panels and click-through messages are centred across the stage and sit on its bottom edge, above the log and the bars (D-080). In the T.R.S. port's office a card covers the desk and leaves the room's top empty. The maintainer wanted the cards centred for T.R.S. only, not for every game, and chose the line `cards: centred` on 2026-12-21.

**Decision.** `cards: centred` or `cards: bottom` (the default), once a game. `CompiledProgram.cards_centred` holds it and both hosts copy it to `DisplayWindow.cards_centred`; `place_card` centres a card top to bottom in the frame, never above the timeline and never lower than the bottom placement, so it stays clear of the log and the bars. Both the dialogue panel and the message box, and the choice hit-tests that read the same rectangle, go through it. An optional `CRDS` section (one byte, 1) carries it.

**Consequences.** Packages and render goldens without the line are unchanged. Pinned by a renderer test, a package test, and conformance cases.

**Alternatives:** centre every game's cards (rejected by the maintainer: T.R.S. only).

## D-377 `\n` Breaks a Line of Text (2026-12-21, status: accepted; P74-24, amends D-366 and D-367)

**Context.** Text had no line break, so five T.R.S. strings that pause on blank lines were joined with a space. The roadmap item said a string ends at its script line; it does not. A quoted string could run over several lines, keeping the newline and the source's indentation in the text, where nothing drew them as a break. No script in the repository or the port used that, or a backslash in text. The maintainer chose the spelling and the treatment of small surfaces on 2026-12-21.

**Decision.**
1. `\n` in quoted text is a line break, and the only escape; every other backslash stays an ordinary character. The compiler applies it where it stores text (`text_limits.authored`), so the AST keeps the source's own slice for diagnostics and the Studio.
2. A string that runs onto the next script line reads as one space there, so wrapping the source never breaks the shown text.
3. Message boxes, prompts, and choices show breaks and empty rows. Balloons, the log, and a prompt's heading break the line and skip empty rows.
4. Text that shows on one row (names, button and verb labels, a verb's phrase, `status:`, an `ask` prompt) refuses a break at check.
5. Rows are display limits beside D-366's bytes: 12 for a box or prompt, 5 for a choice, 3 for a balloon, 2 for a heading. The panel used to drop rows past its limit silently; it now ends the last one in `...`. Check warns when a text's own breaks already pass the limit; wrapping depends on the panel's width, so check does not count it.
6. A break is a newline byte in text the package already carries: no section, opcode, or format change. An older reader draws a gap.
7. Transcripts print a break as `\n`, keeping one event per line.

**Consequences.** Goldens are unchanged. `MAX_ROWS` rises from 52 to 61 (choices from four rows to five, and the hint's row counted). Pinned by unit tests in `text_limits`, the panel, the balloons, the log, and the compiler, and by conformance cases.

**Alternatives:** break where the quoted string breaks (long text could then not be wrapped in the source for tidiness); a `|` marker (text could no longer show a bar).

## D-378 `me` and `self` Name the Player (2026-12-22, status: accepted; P74-25, extends D-057, D-214, and D-263)

**Context.** `look at me` and `hug me` answered `I don't know the word "me".`, and an alias on the player did nothing, because the actor is never in its own scope. The T.R.S. port wrote each self-verb as separate phrases. The maintainer chose on 2026-12-21 that every game understands the words, in every slot, with no opt-in.

**Decision.**
1. `me`, `self`, `myself`, and `yourself`, each alone in a slot, resolve to the actor when nothing in scope answers to the word (`Interpreter.resolve_phrase`). A thing named or aliased so wins, and a script's own frame wins because script frames match first.
2. The words are never "unknown", never become `it`, and never answer a which-one question, whose candidates do not include the player.
3. The built-in verbs treat a target as a thing, so `default_command_reply_into` answers nothing when either target is the actor: `take me` must not put the player in their own hands. `go to me` plans no walk. Handlers, `respond` lines, and rooms' hooks run as for any target.
4. `look <Player>: "text"` is accepted for the player and party members. They have no hotspot to carry examine text, so the parser adds the handler `on cue LooksAt(<Player>, <Player>): narrate "text"`, which every host and package already carries. As an exact handler it beats a general one; beside an unguarded exact handler it is refused with both named, since one could never run.

**Consequences.** No section, opcode, or format change. LOOK AT ME takes a tick, as a handler does and a prop's `look` line does not. A party member's line answers only their own LOOK AT ME, not another member's look at them. An `alias` on the player still does nothing.

**Alternatives:** an opt-in line (every game wants the words); putting the actor in scope (`take all` and GWIM would then consider the player).

## D-379 A Message Log That Fades and Hides (2026-12-22, status: accepted; P74-29, extends D-333)

**Context.** A `speech: log` game always shows the log (D-333), so the T.R.S. office kept its last lines over the room. The maintainer chose a script line, about ten seconds, and the L key with a page button on 2026-12-21, with a hidden log staying hidden until the player shows it.

**Decision.**
1. `log: fades` or `log: stays` (the default), once a game, held in `CompiledProgram.log_fades` and an optional `LOGF` section. `fades` under another `speech:` style is a compile error.
2. The log stays whole for `LOG_SHOW_FRAMES` (600) display frames after its newest line was first drawn and fades over `LOG_FADE_FRAMES` (60). Every line restarts the wait, one equal to the newest included, since it is an answer to something. The clock is `animation_clock`, so nothing reaches the World, a save, or a golden.
3. A faded log is still the place replies go: it opens no boxes and keeps its room in the layout, so an open card does not move as the log fades.
4. L, or the page's Log button (`wasm_toggle_log`, `wasm_log_state`), hides the log while any of it shows and otherwise brings it back. Hidden, it gives up its room, replies and `say` lines open message boxes, and a box holds the clock as under `speech: click`. New lines do not bring it back; the choice also survives a restart, and is not saved.
5. A script's own `key L` button keeps the key: buttons match first on every host. F8's developer HUD shows the log over the player's choice.

**Consequences.** Games without the line are unchanged. The Studio's play window and the proof pages have the key where they pass keys through, and no Log button.

**Alternatives:** fading in every `speech: log` game (changes finished games); a new line bringing a hidden log back (the player asked for it to be gone).

## D-380 The Clock Keys Belong to the Developer HUD (2026-12-22, status: accepted; extends D-333)

**Context.** D-333 hid the timeline and the key help from players but left the keys: Space paused, N stepped, and R rewound to the first tick. Playing the T.R.S. port, a line typed without first focusing the command bar ("turn on computer") rewound the run at its R. The maintainer chose on 2026-12-22 to turn the keys off for players.

**Decision.**
1. Space, N, and R do nothing unless `DisplayWindow.clock_keys` holds: the developer HUD shows, or the game opened with it. On the desktop the Left and Right arrows, which scrub and pause, follow the same rule; otherwise a player could pause with an arrow and have no key to resume.
2. A game that opens with the HUD keeps the keys when F8 hides it. The proof pages' and the Studio's Pause, Step, and Rewind buttons press these keys.
3. Space still closes a message box. H, I, F8, the desktop's P drawer and speed keys are unchanged, and `HINRS` stay reserved from script buttons, since the keys return under F8.

**Consequences.** A player pauses with I in the browser or P on the desktop. A run paused under F8 stays paused when F8 hides the HUD. Signal 47's parity check now presses F8 before R, and checks that R alone does nothing.

**Alternatives:** gating on the visible HUD alone (breaks the Studio's and proofs' buttons after F8); focusing the command bar on any letter (takes the script's button keys away).

## D-381 A Pause for Players (2026-12-23, status: accepted; corrects D-380)

**Context.** D-380 took Space from players. In the browser that left only the I inspector, a developer's tool, to stop the clock. On the desktop it left a fault: the P menu and a load both set the host's pause, and only Space cleared it, so in 1.15.1 a player who opened the menu could not go on. D-380's line that a player pauses with P on the desktop was wrong. The maintainer asked for a pause button ("Most games have a pause button") and took the suggested choices.

**Decision.**
1. P and a Pause button on the page pause and resume. The canvas shows a "Paused" sign with a Resume button. The desktop keeps its P menu as the sign, and closing the menu resumes.
2. The pause stops the clock, the music (which goes on from where it stood), and the display clock that art, talk, and timed boxes count on. Clicks, commands, and buttons wait.
3. It is window state, apart from the developer's pause: no turn, no fact, not saved. A new game or a restart starts running.
4. A `clock: turns` game offers none in the browser. Its clock already waits for the player, so the declaration it has serves, and no new line turns the pause off. An ended game offers none either.
5. P is not reserved. A script button that holds P keeps it, and the page's button still pauses.
6. A load pauses only where Space can run the clock again (`clock_keys`). Under those keys Space also ends a player's pause, since the Studio's and the proofs' Pause buttons press it.

**Consequences.** Two exports, `wasm_pause_state` and `wasm_toggle_pause`. The Harbour, whose page owns its clock, stops its own timer. A page copied from an older starter gets the P key with a rebuilt module, and the button when its page is updated.

**Alternatives:** showing the desktop's save menu in the browser (the page keeps one typed save, D-277); a script line to hide the pause (the turn clock already says it); one pause shared with the developer's (closing the P menu would end a developer's pause).

## D-382 BeSpoke 2.0 Is About the Player's Experience (2026-12-23, status: accepted; answers Q-047)

**Context.** Twenty-seven releases since 1.0 added forms without removing any, as the 1.x promise requires (D-172, D-173). The maintainer asked for a 2.0 in place of further minor releases and chose the player's experience as its theme over a language cleanup.

**Decision.**
1. The browser keeps a few save slots, as the desktop does; typed SAVE writes the first.
2. A script may reword the game menu through its phrases and leave entries out. It may not lay the menu out its own way in 2.0.
3. The engine's page script is built into each game's page, so a packed page stays one file.
4. `log: fades` becomes the default. Cards stay at the bottom.
5. 2.0 reads neither 1.x packages nor 1.x saves, and refuses each by name. It reads 1.x profiles, so a player keeps kept facts.
6. A 1.16 release ships first, with warnings for the spellings 2.0 removes (D-108).

**Consequences.** A player partway through a 1.x game loses that session when the game moves to 2.0, and a package is rebuilt from its script. Phase 76 holds the work. 1.x behaviour is unchanged until 2.0 ships.

**Alternatives:** leading with the language cleanup; one browser save; a page script loaded from its own file (breaks the single-file page); reading 1.x saves (carries six save versions and every section into the new format).

## D-383 1.16 Warns at Each Spelling 2.0 Removes (2026-12-23, status: accepted; P76-01, follows D-108, D-347, D-382)

**Context.** D-347 kept ten alternate spellings with no warning, since removing them would break 1.x scripts and a check held four warnings. D-382 removes them in 2.0, and D-108 asks for a release that warns first.

**Decision.** The parser notes each alternate where it reads it, and `check_source` reports them after every other warning, so old spellings never crowd out a possible mistake. Each message names the spelling, the release that removes it, and its replacement. A check keeps 32 warnings and counts the rest in `warnings_dropped`. A comma between facts warns in a cue guard's and a choice's `where` as well as in `when`, since one parser reads all three. A score's `while` keeps `!`, its only negation. `during Name:` does not warn: D-347 does not list it.

**Consequences.** No syntax, bytecode, package, or save change. `bespoke check` still exits 0 on a script with warnings. The conformance cases and compatibility fixtures keep the old spellings, which 1.x still accepts. No shipped script uses one.

**Alternatives:** one warning per spelling with a count (hides where the others are); a separate list for old spellings (each host would read two).

## D-384 One Game Menu, Drawn by the Engine in Both Hosts (2026-12-23, status: accepted; P76-02, follows D-381, D-382, amends D-277, D-011)

**Context.** The desktop's P opened a save manager with a developer's State tab in it, and the browser had a "Paused" sign and a typed SAVE with one slot. A player met two different games, and neither let them restart or read how to play.

**Decision.** `src/display/menu.zig` holds one `GameMenu`: what it offers, its rows, and what a key or click picks. The window draws it, and each host carries the choice out. The entries are Resume, Save, Load, Restart, Sound, and Help, and on the desktop Quit; State shows only with the developer HUD. An entry shows only where the host can do it.
- **P or the page's Menu button opens it in every game with a stage,** `clock: turns` and ended games included. A text-first page with a turn clock has none (`P76-04`).
- **Four slots in both hosts.** The first is the desktop's quick save (F5, F9) and the browser's typed SAVE, under the storage key it already had. `MAX_SLOTS` stays 8 for hosts that save by number.
- **Saving over a game and Restart ask first,** with Back selected. A save keeps the menu open and says so; a load closes it. Damaged slots stay listed and load nothing.
- **Restart is RESTART (D-275, D-371) at any time:** back to the start of play, then `Restarted`, with kept facts and saves untouched. A browser deck whose host runs part of the game (`on_act`, `on_choice`) loads whole again, since that part is in no save.
- **Rewording and leaving out are `phrase` lines.** `phrase MenuSave: "Keep"` rewords; `phrase MenuSave: ""` leaves the entry out, with its keys and typed word. `MenuResume` and `MenuBack` must keep some text. `MenuHelpText` replaces the whole Help page.
- **Sound in the browser is the page's.** The menu asks, and the page turns its own sound on inside the same click or key, since a browser starts sound from nothing else.

**Consequences.** No syntax, section, or save version. Pages made before this keep working: `wasm_saves_enable(1)` keeps one slot, and `wasm_pause_state` and `wasm_toggle_pause` now read and flip the menu. Desktop slots 4 to 8 are no longer on screen; their files stay.

**Alternatives:** a menu in each page's HTML (two menus again, and none on the desktop); a `menu:` block in the script (new syntax for what a phrase already does); eight slots (more rows than fit at a size a finger can press).

## D-385 A Music and an Effects Volume, Kept Outside the Run (2026-12-23, status: accepted; P76-03, follows D-384, D-381)

**Context.** A page offered sound on or off, and `bespoke run` offered no volume. Both forgot the choice at the end of a visit.

**Decision.** The menu's Sound opens a page: the on and off switch, Music, Effects, and Back. Each volume has ten steps above silence.
- **A player's volume scales the game's mix and never replaces it** (`AudioBridge.player`, a `PlayerSound`). Step 10, the default, is the mix as it was, sample for sample, so a player can turn a game down but not past what its author set.
- **It belongs to the player, not the run.** No save, rewind, restart, or `Restarted` handler touches it, and a script cannot read it.
- **Held music plays while the Sound page is open,** or a player would set its volume in silence. The synthesizer's state is kept when the page opens and put back when it closes, so the game's music goes on from its pause and a marked score stays with its clock (D-300). Effects need nothing: each step clicks at the new volume.
- **Kept for each game.** The desktop writes `sound.txt` beside the saves, three lines a player can read and edit; a page keeps the same three in `localStorage` under `bespoke-sound:<path>`. Both are untrusted: a value that is not a step is passed over.
- **Sound that was on last time comes back at the first click or key** in a browser, which allows none before one.
- **A game with no music has no Music row.** `phrase MenuSound: ""` leaves the whole page out, and an empty `MenuMusic` or `MenuEffects` leaves out one row.

**Consequences.** No syntax, section, or save version. Three new exports, `wasm_set_volumes`, `wasm_music_volume`, and `wasm_effects_volume`. A page that calls none of them still has working volumes for the visit.

**Alternatives:** one master volume (a player who turns down the music loses the cues); a volume for all games on a site (games are mixed differently); storing it in the profile (D-360 is the game's kept facts, and only games that keep some have one).

## D-386 One Page Script, Supplied by the Engine (2026-12-24, status: accepted; P76-04, follows D-382, D-384, amends D-063, D-191)

**Context.** `bespoke init` copied a whole page into each game, script and all, so a page improvement reached a made game only by hand. The repository held five copies of that script (the starter, the text starter, the proofs, The Paper Kingdom, Lantern Watch), which had drifted: only the stage pages had the menu and kept their sound settings, and only one recalled earlier commands.

**Decision.** The engine ships one page script, `src/page.js`. A game's page holds its title, words, style, and an empty `<script data-bespoke="<name>.wasm"></script>` tag.
- **`bespoke page <index.html> -o <built.html>` fills the tag,** and a generated project's `zig build web` runs it. A game gets the script with the engine it is built on, and the page stays one file.
- **The script finds parts by `id` and leaves out what a page leaves out.** One script serves a stage page, a text-first page, and a page with both. A page with a command line is text-first.
- **A page's own touches go in `window.bespokePage`,** seven functions the script calls at set moments. The proofs' keys, The Paper Kingdom's headings, and Lantern Watch's low-pass sound use them. Parts and touches are listed in `docs/API.md` and are supported names (D-108).
- **Text-first pages have what stage pages have:** the menu, four saves, kept sound and volumes, and the script's buttons. The engine draws the menu on the page's picture, which shows while the menu is open, in a game with no picture too. Typing a command closes the menu, and closing it returns the reader to their place.
- **A deck hears of a load** (`on_load`), so its transcript can say so. The menu's Restart loads a deck that answers typed lines whole again, since its `setup` prints the opening.
- **Ctrl and Cmd shortcuts belong to the browser.** Ctrl+R reloads and no longer reaches the game as R.
- **The loader is one fixed line** in the built page, which the packer, the Studio's export, and the site builder replace with the module itself. `tools/page_script.py` does the same fill for those builders without a compiled engine, and a test holds the two to the same bytes.

**Consequences.** No syntax, section, or save version. Nothing breaks: a page made before this has its own script and keeps working. It moves over by replacing that script with the tag and adding the build step (`docs/AUTHORING.md`, section 1). New phrase `HelpTyped`. The Harbour page keeps its own controls: its host is its own Zig module with `harbour_*` exports, not `WasmRuntime`, so the script has nothing to drive. The Studio's play window and tracker keep their own code, since they are tools with panes and stepping, not game pages.

**Alternatives:** a script file served beside the page (two files, and a page opened from disk loses it); the script inside the module (a page must run code it fetched as data, which a content policy may refuse); a template that `init` rewrites on demand (it would overwrite the author's words and style); custom elements (a second way to name parts, for no gain).

## D-387 The Phone Panel (2026-12-24, status: accepted; P76-05, follows D-382, D-384, D-386)

**Context.** The window is one 1280x720 frame, drawn once for both hosts (D-097), and a page shrinks it to fit. On a 375 px screen Signal 47's picture is 362 px wide: a 16-pixel row of its text is 4.6 CSS px tall and a menu row about 17, so a player can neither read the game nor hit its rows. A tap on the drawn command bar brings up no keyboard, since no field holds the focus.

**Decision.** Settle a readable minimum, and under it say the same things in the page's own text.
- **A row of drawn text must measure at least 9 CSS px,** which is a picture 720 px wide. Under that the page shows the phone panel beneath the picture. A narrow window on a desktop gets it too. A device with only a finger (`hover: none`, `pointer: coarse`) has the panel at any width, since nothing else brings up its keyboard: a phone held sideways, or a tablet.
- **The panel holds the window's words and buttons:** the menu, the log, an open dialogue and its choices, a message box, the verbs, what is carried, the party, the notes, a hint, and a field for typed commands. Its text is 16 px, below which a phone's browser zooms in on a field, and its controls are at least 44 px (P42-06).
- **The engine supplies the rows, and the page draws them.** `src/phone_panel.zig` lists what the window shows, in the window's wording and with the script's phrases; pressing a row does what a click on the drawn thing does. The page holds no rule about what a game offers.
- **A finger's tap reaches a little.** A tap on the picture that meets nothing acts on the nearest thing within 22 CSS px, half of the 44 px a control must measure. A tap on a drawn dialogue does nothing, since its choices are too small to aim at and are in the panel.
- **The picture is unchanged.** No golden moves, and a wide screen with a mouse has no panel.
- **A text-first page** already has its words and a real field, so the panel shows there only with the menu, or beside a picture that takes clicks.

**Consequences.** No syntax, section, or save version. Four new exports (`docs/API.md`) and five new phrases (`HelpTap`, `TouchContinue`, `TouchType`, `TouchSend`, `TouchHint`). A game gets the panel when it is rebuilt with the engine's page script; a page with its own copy of the script stays as it was. The words appear twice on a phone, once too small to read. Held sideways, a phone's picture can be taller than its screen (Signal 47's is 782 by 440 px on 812 by 375), so the player scrolls to the panel. The Harbour page has real text and controls of its own.

**Alternatives:** larger text in the frame (at three times the size the band, verbs, and menu no longer fit, and both hosts would move); a second frame laid out for phones (two layouts to keep, and every game's art to place twice); hiding the drawn words on a phone (the art is composed around them, and the frame would differ by device); page controls written by hand in each page (the five drifted scripts D-386 ended).

## D-388 The Message Log Fades Unless a Script Says It Stays (2026-12-24, status: accepted; P76-06, carries out D-382, amends D-379)

**Context.** D-382 made `log: fades` the 2.0 default: a game whose script says nothing about its log should leave the room clear once its words are read. D-379 left it off so that finished 1.x games would not change.

**Decision.**
1. A `speech: log` game with no `log:` line fades. `log: stays` keeps the old behaviour whole: always up, no key, no page button. `log: fades` may still be written. Cards stay at the bottom.
2. The compiler decides, and the package says. `LOGF` is written for each game that fades, so a package without it means what it meant in 1.x: the log stays. A 1.x package changes only when its script is compiled again.
3. **An ended game's log does not fade.** After `game over` the ending and the RESTART prompt are only in the log, and no line will come to bring them back.
4. The Help page says what L does (`HelpLog`) in a game that fades, since the desktop window has no Log button. A script's own `key L` button leaves the line out.
5. The page script hides its Menu and Log buttons by `display` as well as `hidden`, which a page's own `button { display: ... }` outranks.

**Consequences.** The first change on `main` that alters a finished game without its script changing, so the next release from `main` is 2.0 (or a preview of it); a 1.16 fix would be built from the `v1.16.0` tag. No golden moves: goldens draw a window no host has told to fade, and proofs open with the developer HUD, which always shows the log. The showcase games and the concerts take the new default. Every plain package grows by ten bytes until P76-09 folds the section in. L now hides the log in every game with a command bar, where a player may type "look" before pressing Enter (Q-048, settled in D-389).

**Alternatives:** writing the section for `log: stays` instead (a 1.x package would start to fade under a new engine, against D-106); a `bespoke check` note on scripts with no `log:` line (nearly every script, for a change most want); fading an ended game's log and leaving the screen to P76-07's ending card (blank until then, and for any game that leaves the card out).

## D-389 L Only Brings the Log Back Where a Player Types (2026-12-24, status: accepted; answers Q-048, amends D-379, D-388)

**Context.** L hid and showed a fading log (D-379), and D-388 gave every `speech: log` game one. A player who typed "look" before pressing Enter switched the log off, and replies opened boxes until they pressed L again. The maintainer chose on 2026-12-24 that L should only bring the log back in games with typed commands.

**Decision.** In a game with a command bar, L brings a faded or hidden log back whole and hides nothing. The page's Log button still does both, and names L only while the log is off. In a game with no command bar L stays the switch D-379 made it. Help says the part that holds everywhere: L brings back what was said.

**Consequences.** `bespoke run` gives every game a command bar, so its window has no way to hide the log; it fades by itself. T.R.S. gets this at its next engine pin.

**Alternatives:** no key at all (nothing on the desktop would bring a faded log back); a Log entry in the game menu (a second home for the page's button; it can still be added if desktop players ask to hide the log).

## D-390 Every Game Opens on a Card and Ends on One (2026-12-25, status: accepted; P76-07, carries out D-382)

**Context.** A game began the moment its page loaded, with no title, no way to pick up the last save but the menu, and no sound, since a browser plays none before a click. It ended on a line of text that asked for a typed RESTART, RESTORE, or UNDO, which a player with a mouse or a finger may never have typed before. The maintainer chose on 2026-12-25 that the script names its game and that the ending offers Undo.

**Decision.**
1. `title "Signal 47"` names the game, 1 to 48 characters, stored in an optional `TITL` section. A game without the line still gets its card, named by the page's title or by its file or folder; `title: none` leaves the card out.
2. The opening card holds Continue (the newest save that reads, when there is one), Start, the sound switch, Help, and on the desktop Quit. The world is loaded behind it and its clock waits.
3. The ending card holds what `game over` said, Undo while there is a move to take back, Restart, and Load. It waits a second and a half after the last words are read, and P brings it at once. Restart does not ask, since nothing is left to lose.
4. Both are pages of the game menu, not new screens, so every way of playing reaches them. Only a pick leaves a card.
5. A click, a button, a choice, and a note are moves that UNDO takes back, on the card and typed. Before, UNDO after a click went back to before the last typed line.
6. On a page with an opening card, a player who has never chosen has sound on from Start. The kept choice wins from then on.
7. A text-first page tells its opening and its ending in its transcript, and a page with a Start button of its own has its opening; neither gets a card. `bespoke run --dev-hud` starts at once.

**Consequences.** One optional section, no opcode or save version, and no change to a tick, a transcript, or a save's layout. Two new exports, `wasm_use_cards` and `wasm_card`; a page that never calls the first is as it was. A browser save now carries its place in the order of saves as its time. The desktop's clock stops once a game is over, as the browser's has since D-351. The card needs `game over`: a story that stops without saying so, as Signal 47 does, still has no ending card.

**Alternatives:** the title from the page or file alone (a script could not name its game in both hosts); no Undo on the card (the typed prompt offered it, so a clicking player would lose it); sound off until the player asks, as before (Start is the click the browser wants, and the switch is on the card).

## D-391 Signal 47 Ends With `game over`, Once Its Finale Has Started (2026-12-27, status: accepted; follows D-390)

**Context.** Signal 47's four endings spoke their last lines and left the game running, so it had no ending card. The world's clock stops at `game over` (D-351, D-390). Said straight after the last line, it stops the storm music from reaching the mark it leaves at, and the finale never plays.

**Decision.** Each ending says `game over` with a closing sentence of its own, from the one handler that `BroadcastSent(Operator)` starts. That handler holds the player's input, turns the sky to the aurora, waits eight ticks, and then ends the game. The storm music changes within five ticks at any moment of the broadcast.

**Consequences.** The four goldens gain the closing line. A command typed after an ending gets the ending's prompt, not the Operator's refusal. The native test's clock stops at `game over` as both hosts' clocks do, and it checks that the finale is the score sounding by then. The refusals the script keeps for a broadcast already sent no longer have a way to be heard; they stay as guards.

**Alternatives:** `game over` as each ending's last line (the finale never starts); keep the music's clock running after the end, in the engine (a general change to what `game over` stops, for one script's timing).

## D-392 2.0 Refuses the Second Spellings, and `bespoke upgrade` Rewrites Them (2026-12-27, status: accepted; P76-08, ends D-347's accepted alternates, follows D-383)

**Context.** D-347 chose one spelling per pair and kept the other working. 1.16 warned at each of the ten (D-383), which is the release the deprecation policy asks for before a removal (D-108). A 1.x script can hold dozens of them, across several files.

**Decision.**

1. Each old spelling is an error at the old word, of kind `RemovedSpelling`, and its message names the replacement. The words `verb`, `currently`, `being`, and `resume` stay reserved, so the parser still knows what it met and can say so.
2. `bespoke upgrade <main script>` rewrites the script and the files it includes. The compiler's own parser finds the changes: in an upgrading mode it reads each old form as 1.x did and notes the bytes to change. A `!` in a sentence or a score, or `verb` in a verb set, is therefore never touched.
3. The rewrite is saved only when the new text, under 2.0's rules, compiles to the same package bytes as the old text under 1.x's. Otherwise nothing is written, and the command says why. `--dry-run` lists the changes and writes nothing.
4. It changes spellings only. It does not add `log: stays`, which would hide 2.0's new default (D-388) from the author.
5. A score's `while !Fact` stays, beside `while not Fact`. D-383 kept it as a score's only negation, which was wrong: `not` has always worked there. 1.16 gave no warning for it, though, so D-108 rules out removing it in 2.0 (Q-049). `during Name:` stays: D-347 does not list it.

**Consequences.** Several 1.x mistakes in one script show one at a time, as every compile error does; the first message points at the command. A comment between `say Scene:` and words on the next line cannot be kept by the rewrite, so such a script is refused and changed by hand. The sources in `tests/fixtures/compat/` keep the old spellings: they record what built the 1.x packages, and no test compiles them. The 88 repository scripts that used an old spelling were rewritten with the command, and the compiler from before this change built the same package from each before and after.

**Alternatives:** a text search and replace (it would change words inside quotes, comments, and scores); keep reading the old forms with a warning for good (two spellings to teach and test in every later form); drop the four words from the language (the error could then only say "expected a name").

## D-393 No Compatibility Promise Until the Engine Has Outside Users (2026-12-28, status: accepted; suspends D-106 and D-108, amends D-172, D-382, and D-392, answers Q-049)

**Context.** Phase 76 was spending its effort on people who do not exist: a tool to rewrite 1.x scripts, a plan to put that tool in the Studio, and readers for six save versions. The maintainer asked why, since nobody else uses the engine, and chose to drop all of it. D-174 is the precedent: 0.x files were dropped because nobody had made a game with them.

**Decision.**

1. An engine reads the package format and the save version it writes, and no other. Each file keeps its version number, so another version is refused by name and never misread.
2. A spelling, host API name, or file format may change in any release, with no warning release first. The changelog still says what changed.
3. `bespoke upgrade` and the parser mode behind it are deleted. The second spellings stay errors that name what to write; the error is now `WrongSpelling`, since a writer needs the right word and not the history.
4. A score's `while` takes only `not` (Q-049). `!Name` inside a part's notes is a music mark and stays.
5. `tests/fixtures/compat/` is deleted. Its scripts move to `tests/fixtures/sections/`, where the tests build each package afresh.
6. Profiles keep their promise (D-361): T.R.S. players have unlocks in them, and an unlock cannot be rebuilt from a script.

**Consequences.** A save made by an earlier build with another layout does not load. No test holds bytes written by an earlier build, so nothing fails when a layout changes and its version number does not; `docs/COMPATIBILITY.md` states the rule. P76-11 is dropped, and P76-09 may replace the package format outright, with no order it must keep.

**Revisit when** someone outside this repository ships a game on the engine, or asks to.

**Alternatives:** finish the 2.0 plan as written (work for no reader); drop the version numbers too (an old file would load as garbage).

## D-394 Package Format 2: Whole Sections, and One 32-Bit Form per Opcode (2026-12-31, status: accepted; P76-09, replaces D-172's flags and D-187's format, amends D-189, D-354, and D-355)

**Context.** Format 1 grew for five weeks by adding to it: 62 sections in all, 37 of them carrying what a later version added to an earlier section's subject (a sprite's direction loops in one, its talk loops in another), each marked required or optional so that an older reader could refuse or skip it. The bytecode grew the same way: nine far twins with 32-bit addresses, and four opcodes that only meant "the earlier one, with more". No older reader is kept (D-393), so nothing uses the arrangement.

**Decision.**

1. A package is `BSP1` format 2. It replaces format 1, which is refused by name.
2. There are 26 sections, and each holds everything about its subject: a sprite with all its loops, a score with its layers, jumps, and fades, a clause with its negation and `or` branch, a relation with its range and whether it is kept. `SCRN` is new and holds what the screen shows; `WALK` holds the floor. `docs/COMPATIBILITY.md` lists them.
3. A section header is a tag and a length. There is no flags byte: a section a reader does not know is refused (`UnknownSection`), as is one that appears twice.
4. A package still writes only the sections its program uses, and a browser build still links only their readers (D-187). A section absent means its subject's defaults, so a plain game writes `NAME` and `CODE` alone.
5. Every address in the bytecode is 32 bits. The far twins, the second compile pass, `JumpOffsetTooLarge`, `FarProgramNeedsEmptyWorld`, and `-Dforce-far` are gone; a long wait condition compiles. The 1 MiB ceiling stays (D-355).
6. One opcode per action: `forget` takes a flags byte (an object, any subject), `transition_scene` a mark that may be none, `offer_choice` the source index, and `wait_until` any condition. Opcode numbers 0x05, 0x45, 0x55, 0x66 to 0x6F, and 0x74 are retired and refused.
7. Saves stay `BSV1` version 6 and profiles `BSPF` version 1.

**Consequences.** Every `.bspk` must be rebuilt from its script. A save from an earlier build is refused unless the script declares a `save version`, as for any rebuilt game (D-162), since its bytecode differs. Code grows by two bytes for each jump. Adding to a section's subject now changes that section, so it raises the format number.

**Alternatives:** keep the sections and drop only the flags byte (the reader would still join 37 of them to their subjects); one section for the whole program (a browser build could not leave readers out); keep 16-bit jumps with the far twins (two forms of nine opcodes, and a compile that may run twice, to save a few bytes).

## D-395 The 2.0 Games Run from Their Own Projects (2027-01-01, status: accepted; P76-10, corrects a consequence of D-394)

**Context.** P76-10 asks that T.R.S. and Signal 47 run on 2.0 from their own projects. T.R.S. has one (`../trs_bespoke/`). Signal 47 lives in this repository, where its tests and page use the engine's own build, so nothing showed that it works the way a made game does, with the engine as a dependency. Moving both over as an author would is also the nearest thing to an outside tester the repository can supply.

**Decision.**

1. Signal 47 stays in `scenarios/`, where the Studio, the showcase, and the engine's tests use it. `tools/check_signal_47_project.py` makes a project with `bespoke init`, moves the game in, and runs its tests, browser build, and bundled executable; CI runs it after the template check. A second copy in a repository of its own would drift.
2. What stopped the move is fixed in the engine rather than in the games. A path that misses names the one to write when the file is under `scripts/`. `bespoke run` and a generated host print the script's error and nothing after it: `run_file` and `run_bytes` return `error.Refused` once they have said why. A bare word that is neither a command nor a file is an unknown command.
3. A generated project's tests run every time. They may read files Zig does not see, and a cached pass after an edit to one is a false one; the cost is the seconds the tests take.

**Consequences.** D-394 says a save from an earlier build is refused unless the script declares a `save version`. An absent line means version 1 (D-162), so a game that never declared one keeps its saves across builds: facts by name, routines restarted. A T.R.S. 1.1.0 save loads on 2.0 that way. Its opening routine now takes a session under way back to its question, as any game whose saves outlive a build must.

**Alternatives:** Signal 47 in a sibling repository (a second copy to keep true); an include that also looks beside the script (two meanings for one path, D-256); listing every file the tests read as a build input (the author must remember to).

## D-396 The 2.0 Preview Is One Zip, Made from a Pushed Commit and Stamped (2027-01-02, status: accepted; P76-10, corrects D-333)

**Context.** P76-10 asks that one person outside the project make a small game with a 2.0 preview and report what stopped them. The release downloads are not enough to start from: the Linux archives lack the source `bespoke init` needs, and the Studio, the only way to work on Windows or macOS, is in none of them. Making a game from the first draft as a tester would found one fault: the Studio's exported stage page ran on the Play window's deck, so a player saw the developer's status line and timeline that D-333 took from games.

**Decision.**

1. `tools/package_preview.py` writes one zip: a start page, a report form, `studio.html`, the two Linux commands, and the engine source a project, the tutorial, and `zig build` read. The repository's own paperwork stays out. A zip opens on every system and keeps the commands runnable.
2. It packs a commit on `origin/main`, never the working tree, because the start page links to the guides on GitHub at that commit and a made project's CI fetches it.
3. The version, `2.0.0-preview.N`, is stamped into the copy. The repository keeps its released number, so no document claims a release that has not happened. A number is used once.
4. The start page offers three ways to work and one idea for a game, and does not teach: what the guides fail to explain is what the tester is there to find.
5. An exported stage page has a deck of its own in `studio/play.zig`, without the developer HUD. F8 still shows it.

**Consequences.** `studio_smoke.js` checks the exported page for the developer's status line. The preview is not a GitHub release and is handed over by the maintainer. `docs/runbooks/outside-tester.md` holds the procedure and what to record.

**Alternatives:** a GitHub pre-release with a `v2.0.0-preview.1` tag (public, and it invites more than the one tester asked for; the zip can become one later); raising the version on `main` (every document and the starter's CI pin would name a build nobody can fetch); sending only the Studio (leaves the command and `bespoke init` untried).

## Open questions

Questions requiring maintainer or stakeholder input. This is their one home: HANDOFF and the roadmap refer to them by ID. Numbers are permanent; an answered question stays, with the answer and its date.

- **Q-001** ~~Spatial topology representation: Should the default spatial model in the spine be a discrete 2D tile grid, a room/waypoint node graph, or a hybrid?~~ Answered 2026-11-04: Room/waypoint node graph adopted for graphical adventure game priority; 2D tile grids deferred, D-005. Revisited 2026-11-10: an optional grid overlay complements the graph, D-054.
- **Q-002** ~~Fact query indexing: At what scale does linear scanning over `MultiArrayList(Fact)` need to be augmented with sparse bitsets or entity-indexed hash tables?~~ Answered 2026-11-04: Linear scan over SoA columns adopted as baseline; cache-efficient and preserves zero-overhead `memcpy` saves, D-006. Revisited 2026-11-17: keep linear scans for 1.0, and reopen on representative profiling evidence (D-117).
- **Q-003** ~~Continuous numerical stats representation: Should continuous/metered stats be stored in a dedicated numeric table/struct per entity, or represented as ternary relational facts?~~ Answered 2026-11-04: Unified ternary facts with functional property auto-overwrite adopted, D-007.
- **Q-004** ~~Time-branch helpers that claim more than they do (raised 2026-11-13, session 58).~~ Answered 2026-11-13: implement them, D-073. Correction: the question said the two checks had no caller outside unit tests; `proofs/darko_puzzle.zig` asserts both in its headless run. `validate_novikov_consistency` ignores its `candidate_action` argument; it and `TemporalHypervisor.is_teleologically_justified` have no caller outside their unit tests; `check_loop_closure` looks up the proof-derived relation name `VortexReady`; `CausalDecayTracker` returns an `f32`. Options: implement the checks the names promise, keep them as documented stubs, or remove them and the `VortexReady` alias (the Middlesex Anomaly uses `LoopClosed`). See Claims vs. code in `ARCHITECTURE.md`.
- **Q-005** ~~Third-party names and text in public material (raised 2026-11-13, session 58).~~ Answered 2026-11-13: rewrite each commercial source as a generalized original, one at a time with the maintainer; Phase 35 in `ROADMAP.md`. Several proofs reuse titles, character names, and places from commercial games and a film (Monkey Island, Gabriel Knight 3, Broken Sword, Day of the Tentacle, Indiana Jones and the Fate of Atlantis, Loom, Donnie Darko), and the Insult Sword Fighting script contains the original game's insult and comeback lines verbatim. The showcase gallery publishes those scripts. Should the public site and the proofs keep these names and lines, rename them to original ones, or keep them in the repository but leave them off the published site? Renaming changes scripts, goldens, and render hashes.
- **Q-006** ~~Cue `where` guards that compile and do nothing (raised 2026-11-13, session 58; recorded under Claims vs. code since 2026-11-08).~~ Answered 2026-11-13: implement them, D-072. The parser accepts `on cue X(...) where ...:` and the handler runs whether or not the guard holds, with no warning. Should the compiler reject the guard until it is implemented, warn, or should the guard be implemented? `script_spec.md` opens with this form.
- **Q-007** ~~The showcase's Manual link on the published site (raised 2026-11-13, session 58).~~ Answered 2026-11-13: the maintainer uploads by hand; `export` stays and `upload` is gone (D-074). The live site serves the manual at `docs/manual.html` beside `index.html`, and the page links there. Opened from the repository over `file://`, `site/index.html` links `docs/manual.html`, so it looks for `site/docs/manual.html`, which does not exist, and `tools/deploy_site.py export` writes only the page and its companion pages, so the link also breaks on Neocities. Options: export the manual beside the page, link the repository's copy, or drop the link from the published page.
- **Q-008** ~~One presentation for desktop and browser (raised 2026-11-14 by the maintainer).~~ Answered 2026-11-14: unify at 1280x720, Phase 36 before P35-05, D-097. The desktop window draws with SDL render calls at 1280x720, and each proof's scene art lives in `proofs/art.zig` as `Theme` hooks written against `DisplayWindow`. The browser draws its own simpler stage into a 640x360 pixel buffer (`WasmCanvas`, D-022, chosen to avoid an SDL2/Emscripten port) and shares only the scripts, the inspector capture (D-070), the dialogue layout (D-077), and the synthesizer (D-071). No decision chose two looks; they grew apart. One path: a single software canvas both sides draw into, with SDL only presenting it, taking input, and playing sound, and proof art written once against that canvas. Cost: porting `renderer.zig` and `art.zig` to the canvas, one hit-test path, a larger wasm file, and every render and browser golden changing once. Should the presentations be unified, and at which resolution?
- **Q-009** ~~The license for 1.0 (raised 2026-11-15).~~ Answered 2026-11-15 by the maintainer: the license is the MIT license, with a preamble that encourages disclosing agentic use. The grant and the warranty disclaimer are MIT's wording. It is the license used across the maintainer's software; the preamble's "BoneAmanita" was a name left from another project and now reads "The BeSpoke Engine". AI disclosure cannot be enforced, so the notice condition is now MIT's (the copyright notice and the permission notice), and keeping the acknowledgment and disclosing agentic use are strongly encouraged in a separate section. The copyright line reads "Copyright © 2026 OopisMcGoopis.com" (maintainer, 2026-11-15).
- **Q-010** ~~Where releases live (raised 2026-11-15).~~ Answered 2026-11-16: GitHub Releases on the existing repository hosts version tags, notes, and artifacts; the showcase stays a hand upload, D-105.
- **Q-011** ~~Fiber limits and older saves (P39-02, raised 2026-11-17).~~ Answered 2026-11-17. Reclaim halted fibers at the spawn limit and preserve older save restore under D-106 (D-109).
- **Q-012** ~~Linux downloads for 0.2.0 (P42-01, raised 2026-11-17).~~ Answered 2026-11-18: ship a static CLI plus a separate SDL2 desktop build (D-119).
- **Q-013** ~~Mark discs and people painting the message band's first rows (raised 2026-11-18, session 96).~~ Answered 2026-11-18 (session 97): the affected marks move up one world unit. The Observatory's six working-floor marks and The Living Village's cottages mark sit at world y 8, one unit above their grid row, while their props stay on the row at y 9; a mark disc there ends on row 492 and a person on 494. The render check now measures marks and people by their drawn boxes, and its canary covers both.
- **Q-014** ~~Proof stages below 1280x720 (raised 2026-11-18, session 98).~~ Answered 2026-11-18 (session 99): a short window shows the whole 1280x720 frame scaled down. `DisplayWindow.init_offscreen_scaled(width, height, logical_width, logical_height)` draws the logical frame, so layout, probes and hit tests all read one 1280x720 frame, then copies it into the smaller pixels with nearest-neighbour sampling after each frame. `width` and `height` stay logical, `frame_hash` covers the shown pixels, and a native sub-720 layout is still not attempted. The P43-03 sweep therefore still measures only 1280x720 and 1920x1080: a 640x360 pass would draw this same frame and repeat the check rather than measure anything new. The guard test pins the drawing size, the window size, and the band's rows 252 to 291 in the shown image. The desktop window follows the same rule: it is resizable, keeps drawing at 1280x720, and SDL's logical size centres the frame in the window at one aspect ratio, with its mouse events already in frame coordinates (D-125).
- **Q-015** ~~An embedded scripting language for modders (raised 2026-11-18).~~ Rejected 2026-12-02: out of scope; embedding Lua breaks the zero-dependency core (D-008), and BeSpoke scripts already cover data-driven rules, values, red lines, and dilemma tiers directly.
- **Q-016** ~~Holmesian or Doylian hints (raised 2026-11-18, for P44-01).~~ Answered 2026-11-18 by the maintainer: Holmesian first, Doylian fallback (D-126). A Doylian hint speaks from the author's side: it searches the whole goal graph and may point at a need whose prerequisites the player has not met or a place the character has never seen, so it always unsticks the player and can leak. A Holmesian hint speaks from inside the story: it considers only frontier needs (those whose prerequisites the player already holds) and phrases them as a deduction from facts the player character knows, so it never names what the character could not know, and it needs per-character knowledge (P44-05). One option makes the Holmesian frontier the default search and falls back to Doylian tiers only when the frontier is empty; another makes the choice per game or per goal.
- **Q-017** ~~The form of a per-scene clearance budget (P43-08, raised 2026-11-19, session 108). The band check passes a prop whose marker ends one pixel above the band, though its name then flips and its prompt has nowhere to sit. P43-08 asks for each scene's smallest clearance so a crowded room shows up before it fails. Options: record the clearance in `proofs/golden/render.txt` and fail under a fixed floor; report it without failing; or let each proof declare its own minimum, which puts a number in every proof layout.~~ Answered 2026-11-19 by the maintainer: record each scene's smallest clearance in the render golden and fail under a fixed floor of 8 pixels, counting art, marks, and stage strings, with the 1280x720 pass standing for both window sizes (D-133). The floor is one number for every scene rather than a schedule per proof, so a crowded room is a failure to fix rather than a scene to allow.
- **Q-018** ~~Answering a dialogue by number key after a typed command (raised 2026-11-21, session 118, P42-06). D-057 keeps the command bar focused after Enter submits, so after `talk to pilot` the options appear while every key is still text: pressing `1` types into the bar, and Enter then reports `I don't know the word "1".` The player must press Esc before a number key answers; a click on an option works either way. `docs/AUTHORING.md` says "click one or press its number key" without the Esc. Options: let number keys answer an open choice set while the bar is focused and empty; leave the bar when a choice set opens; or keep D-057 as written and document Esc in the guide and the bar's hint.~~ Answered 2026-11-21 by the maintainer: the number key answers straight after a submitted command (D-142).
- **Q-019** ~~Pixel art formats for Phase 46 (raised 2026-11-21, D-151).~~ Answered 2026-11-21 by the maintainer: one 256-colour palette per game with index 0 transparent, art at 320x180 scaled 4x, and animation timed in 60 Hz display frames (D-152). The question asked for the palette scheme and colour count, the base resolution and scale, and the animation clock.
- **Q-020** ~~A second cue handler with the same signature silently replaces the first (raised 2026-11-21, session 128, P46-05).~~ Answered 2026-11-22 by the maintainer: ordered fall-through (D-160). `CompiledProgram.cue_handler_entries` is keyed by signature, so in `on cue Uses(Nell, Lamp) where Lit(Lamp):` followed by `on cue Uses(Nell, Lamp):` only the last is reachable; D-072's fall-through moves to a broader signature form (`Uses(Nell, lamp)`, then `Uses(actor, lamp)`), never to another handler with the same signature. The compiler gives no diagnostic, so the earlier handler and its guard are dead code. In a package the dead guard's `handler_pc` names no entry, and `load_package` refuses the file with `InvalidCueGuard`, so such a script compiles from source but not from its own package. Options: make a repeated signature a compile error; keep every handler of a signature in source order and let a failed guard fall through to the next one before broader forms, which is what authors write; or keep the rule and diagnose only a guard that can never run. The Lamplighter's script avoids it with one handler per cue and nested `if` lines.
- **Q-021** ~~What a save promises across a game's own updates (raised 2026-11-22, session 128, P48-04).~~ Answered 2026-11-22 by the maintainer with Peter Spicer's review (D-162). A `.sav` holds raw entity and relation ids, fiber bytecode positions, and stacks, and records nothing about the program that wrote it; bytecode carries entity ids as constants, so a patched build can load an old save into shifted ids and resume fibers inside different code with no check. Options: record a program fingerprint and refuse mismatches; identify facts and routines by name with declared resume points so saves survive patches; or both. Blocks 1.0.
- **Q-022** ~~Names as identifier, display text, and command words, and variables in languages without letter case (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 (D-163, D-177). On-screen names derive from identifiers (D-093), unquoted identifiers are ASCII, and under D-161 only a lowercase ASCII first letter writes a variable. Open: a separate display or translated name (perhaps through `alias`), a case-independent variable marker (`?item` already parses in cue parameters), and refusing names that differ only in case. The variable marker blocks 1.0; the rest can follow it.
- **Q-023** ~~Engine relations share the author's namespace (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 by the maintainer with Peter Spicer's review (D-164). About two dozen engine relations (`Chose`, `DecisionState`, `DriftHolding`, `PendingAppeal`, `EvidenceSeen`, `AgendaState`, `GridSeeded`, `SceneScore`, and others) use ordinary capitalised names, and a script that declares one shares it with no warning; every later engine feature adds to the list. Open: a namespace authors cannot type for bookkeeping, and a documented set of reserved relations with fixed meanings (`Knows`, `Believes`, `PathActive`). Blocks 1.0.
- **Q-024** ~~Art that follows facts, palettes, resolution, and art size (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 by the maintainer with Peter Spicer's review (D-165, D-166, D-177). Only walking changes a sprite's frame; fact-driven art (the Lamplighter's lamp) needs a Zig theme, which the Phase 47 studio's authors will not write. Open: the script form for fact-driven frames, palettes per scene or state, whether 320x180 is a 1.x promise, and how a many-room game fits the shared module (the Lamplighter's two rooms are 125,943 bytes of package inside a module every page carries).
- **Q-025** ~~Which built-in numbers are promises (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 (D-167, D-177). Behaviour numbers (axes -10 to +10, tiers at 7 and 3, drift 5 points per step and 2 steps per dilemma, three hint tiers, one spellbook) and capacity ceilings (16 goals, 32 decisions, 8 options, 64 axes, 3 cue parameters, 8 guard variables, 4,096 fibers) are engine constants. Open: which are guaranteed, whether behaviour numbers become author settings with today's defaults, and whether ceilings are promised only never to shrink. Which numbers are promises blocks 1.0; author settings can follow it.
- **Q-026** ~~What rewind and saves restore of chance and routines (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 by the maintainer with Peter Spicer's review (D-168). `roll` draws from one generator per VM, seeded 42 at VM creation and never saved or snapshotted; `host.Timeline` snapshots hold the world and temporal envelope but not fibers, so a rewind steps facts back while routines continue, and the same action can roll differently. Open: rewind as undo or as try again, whether rewind restores routines, a declared seed, and a separate stream for branch worlds. Blocks 1.0.
- **Q-027** ~~Source order across files and how often a `when` rule fires (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 (D-169, D-170, D-171, D-173). A game is one file, and D-160 makes source order part of a handler's meaning; a `when` rule keeps one flag for the whole rule, so it fires once however many rows match. Open: the include rule and its order, whether bound `when` bodies (deferred by D-161) fire per matching row (saved state per binding), mods adding handlers, and a reference test suite for D-160 and D-161. Blocks 1.0.
- **Q-028** ~~Package sections, the version baseline, and the browser exports (raised 2026-11-22, P48-04).~~ Answered 2026-11-22 (D-172, D-174, D-175, D-176). `.bspk` versions 16 to 28 were each a fixed-order append, and a reader refuses any newer version, so a 1.1 package will not load in 1.0 even when it uses nothing new; 1.0 would carry all 28 versions. The `wasm_*` exports are called by `tools/proof_page.js` and by the starter page (`src/scaffold/index.html.tmpl`) but listed nowhere. Open: tagged, skippable sections; a clean baseline with a converter; whether the exports are supported; and `host` entry points for hints, decisions, and dilemmas so no host reads `CompiledProgram` tables. Blocks 1.0.
- **Q-029** ~~Which player actions take a turn under a turn clock (raised 2026-11-24 from Peter Spicer's notes on classic parser adventures, P48-22). Today a typed command that fires a cue steps one tick at once, even while paused, in the stock window (`src/runner.zig`) and the browser (`src/wasm.zig`); a reply-only command (an unknown word, "You don't see that here.", a refused appeal) takes no tick, and walking or clicking advances only with the realtime clock. Open: does every command take a turn, every understood one, or only one that acts on the world; do `look`, `inventory`, saves, and hints take one; does a click or a walk take one in a hybrid game; and may a script mix the clocks (paused while reading, realtime in a chase).~~ Answered 2026-11-25 by Peter Spicer and the maintainer (D-188): every resolved command takes a turn, engine actions none, a walk runs until it arrives, and a game is turn-based or realtime.
- **Q-030** ~~Who steps a script's `society` (raised 2026-11-28, P50-04).~~ Answered 2026-11-28 by the maintainer: `host.tick` steps it (D-219). A script declares a society, but nothing in the engine runs it: a host builds `host.ScriptSociety` and calls `step(vm)` after each `host.tick` (`docs/API.md`). The Harbour's host does; the stock browser runtime and the Studio's play window do not, so in the Studio the Dispatcher never finishes the watch handover and the packet cannot clear. The Living Village and The Larkspur Observatory declare societies too, stepped by their proof hosts. Options: `host.tick` steps every declared society, so a host that steps its own stops (an API change); the stock runtimes step them, and `host.tick` stays as it is; or a script opts in with a line in the `society` block.
- **Q-031** ~~Untrusted `.sav` `fiber_count`, `rule_count`, and `agent_count` caps vs. D-106 older-save restore (raised 2026-11-30, session 137).~~ Answered 2026-12-01 by the maintainer: add the high restore ceiling, keeping D-106 (D-236). Waypoint ids stay unchecked against the graph, for the reason D-236 point 4 gives.
- **Q-032** ~~Studio browser persistence vs. D-151 item 6 (raised 2026-11-30, session 137).~~ Answered 2026-12-01 by the maintainer: amend D-151 item 6 and the docs to match the Studio (D-237).
- **Q-033** ~~May the Studio rewrite a script's `frames WxH` (raised 2026-12-01, P52-11).~~ Answered 2026-12-01 by the maintainer: yes, and only the `frames` values of the image line being edited, kept with the re-sliced pixels as one edit the compiler checks (D-240).
- **Q-034** ~~Who owns palette edits when a script declares `palette:` (raised 2026-12-01, P52-06, P52-07).~~ Answered 2026-12-01 by the maintainer: the declaration stays the author's and the editor edits pixels; Remap always, Spread and Mix only where no palette is declared, and cycling is a preview (D-241).
- **Q-035** ~~A stray `!` in a script (raised 2026-12-04, session 149, P58-05).~~ Answered 2026-12-04 by the maintainer: make the engine match what the spec promises, D-271. The lexer reads `!=` and skips a lone `!` without an error, so `on cue X where !Lit(Hero):` compiles as `where Lit(Hero)`: the guard holds exactly when the author meant it not to. The P57-05 scenario-craft patterns in `docs/script_spec.md` use `where !X, !Y`, and one uses `else:`, which the parser rejects. Should the lexer reject a stray `!` (authors put the negation in the handler body, as The Paper Kingdom does), or should negated `where` guards become part of the language? Either way the spec examples are corrected with the answer.
- **Q-036** ~~Converting the graphical showcases to P59 forms (raised 2026-12-04, P59-06).~~ Answered 2026-12-04 by the maintainer: either, depending on context (D-276). In The Paper Kingdom a `respond` line or `look` line reads exactly as the handler it replaced, since every line is text. In the graphical games and proof decks (Sunken Vault, The Long Gallery, The Lantern Watch, The Cinder Table, and others), a one-line `say Scene:` handler shows as stage narration after the tick, while a `respond` or `look` reply shows on the banner at once. Converting them simplifies the scripts but changes how those lines appear and moves the proof goldens. Should they convert (accepting the banner), stay as handlers, or should a reply be shown as narration in graphical hosts?
- **Q-037** ~~The music clock against clock speed and turns (raised 2026-12-07, P63-01, D-300).~~ Answered 2026-12-07 by the maintainer: a tick holds a fixed second of music whatever the speed, option (a); in a `clock: turns` game the music runs on its own, as today, its marks fire no cues, and no position is saved (D-300 point 1). The world music clock steps a score's position each tick, so it needs to know how much music a tick holds. A player may run the world from 10 Hz to 0.33 Hz (D-028), and a `clock: turns` game ticks only when the player acts (D-188). Options: (a) a tick holds a fixed second of music whatever the speed, so at other speeds the synthesizer and the world drift apart and resynchronize at marks; (b) the music's tempo follows the clock speed, so a game run at 2x plays its music at twice the tempo; (c) the position steps by the real time a tick took, which a save records, at the cost of runs at different speeds deciding jumps on different ticks. For turns: the clock may stand still between turns, so marks wait for the player, or the music runs on its own and its marks fire no cues in a turn-based game. P63-02 needs an answer before it starts.
- **Q-038** ~~Homepage placement for The Harbour and The Sunken Vault (raised 2026-12-09, P66-06).~~ Answered 2026-12-09 by the maintainer (D-317). Keep Signal 47 as the main feature and give both games direct links under More games.
- **Q-039** ~~WALK on a door's picture (raised 2026-12-12, session 162).~~ Answered 2026-12-12: walk through it, D-337. In Signal 47, a WALK click on the Observation Deck's door picture walks the Operator to the door's `walk to` point and stops there, the banner still reading "Walking to Relay Hall Door..."; the scene changes only when the player clicks the door's floor mark. D-094 and D-220 make a walk to a prop a walk to act, which never exits, and WALK fires no cue. Should a WALK click on a prop whose `walk to` point is an exit mark leave through it, should the banner clear on arrival, or does the script answer it (a `GoesTo` handler)? `scenarios/signal_47/game_test.zig` walked to the mark until this was settled.
- **Q-040** ~~Larger programs (raised 2026-12-13, P74-04).~~ Answered 2026-12-13 by the maintainer: eight twin opcodes (0x67 to 0x6E), the five emitted absolute-PC forms and `jump`, `jump_if_false`, and `loop`, with program-wide far mode on overflow, near jumps kept inside wait-condition blocks, a 1 MiB ceiling, and `BytecodeTooLarge` (or `InvalidBytecode` for a far package under 64 KiB) as the older reader's refusal; a D-NNN amending D-189 lands with P74-04. Correction found while refining it: codegen emits five absolute-PC opcodes, not six (plain `offer_choice` and `call` are never emitted), and an inline layout of 74 events already passes the i16 branch limit, which is why the jumps joined far mode. The question as raised: A whole program's bytecode is capped at 65,535 bytes (`src/bytecode.zig:179`, D-189 point 2), and a measured model of T.R.S.'s events compiles to 114,626 bytes. Most of the format is already 32-bit: CODE's length, every entry table PC, and saved fiber PCs. Sixteen bits remain in six emitted absolute-PC operands (`wait_until`, `wait_until_jumps`, `interrupt`, `offer_choice`, `offer_choice_inspected`, `choices_end`), in internal narrowings (`Fiber.waiting_cond`, `eval_condition`, `interrupt_entity`, `dialogue.offer`), and in the save reader's u16 cap on `waiting_cond` (D-189 point 3). Options: (a) far forms of those operands, as six opcodes or one `far` prefix, emitted only past 65,535, with a higher ceiling; packages at or under 64 KiB stay byte-identical and an older reader refuses a larger one with `BytecodeTooLarge` before decoding it, as D-308 refused wide rooms; (b) a package format 2, which D-187 point 1 rules out while sections or opcodes can express the change; (c) 64 KiB segments that read u16 operands relative to the executing block, with no new opcode, at the cost of an operand meaning that depends on location; (d) denser code (fused `remember` and `say` opcodes reach about 82 to 87 KB, still over) or events as data rows. Recommended: (a) with one prefix opcode and a 1 MiB ceiling, which fits T.R.S. about 9 times over. To decide: amend D-189; the ceiling; prefix or six opcodes; whether relative jumps (i16, 32 KiB per branch) widen too; whether `BytecodeTooLarge` is an acceptable refusal or a marker section should name the feature.
- **Q-041** ~~The arithmetic forms (raised 2026-12-13, P74-05 to P74-08).~~ Answered 2026-12-13 by the maintainer: statement forms with declared ranges, and a property allowed on the right of a comparison; effect bundles not taken. (1) `property Rel(subject, value) from A to B` on the property line; every write clamps through `World.bound_relation`; a negative minimum makes the relation signed, as axes are; axes stay as they are. (2) `raise Rel(S) by N` and `lower Rel(S) by N`, by a literal or a property, with an optional `scaled by X / N` rounding half away from zero; one new opcode. (3) `roll NdM into Rel(S)` and `roll A to B into Rel(S)`, both, with roll's 255-side limit. (4) `Rel(S) OP Rel(T)` through a new `query_compare` flag bit, which 1.13 readers refuse as `InvalidBytecode`; amends D-350's literal-only right side. (5) A missing value: `raise` and `lower` start from 0 clamped into the range; a `{Rel(S)}` placeholder prints `?`; comparisons keep D-350 (a missing value fails). (6) An unranged number stays unsigned and saturates at 0 and 4,294,967,295, never wrapping. Consequence: until P74-23 prints signed values, a placeholder on a signed relation is refused at check rather than printing its bit pattern. Signed display was kept as P74-23. Decision records land with P74-05 to P74-08. The question as raised: D-350 added comparison only. Options weighed: statement forms (`raise Rep(Player) by 6`, `lower`, `scaled by Boost(Player) / 4` rounding half away from zero, one new `adjust` opcode) with declared ranges (`property Rep(subject, value) from 0 to 100`, a required section, clamping through the existing `World.bound_relation`); general expressions in value positions (larger, and the existing 0x20 to 0x23 opcodes cannot be reused because 1.x readers run them as unsigned wrapping); lowering onto 1.0 opcodes (no format change, about twice the bytecode, and per-statement clamps); and declared effect bundles as data (`effect Breathe: Rep -6, Mask +3`, about 6 bytes per use, a new section). Recommended: statement forms plus ranges, effect bundles left for later. To decide: what `raise` does when the subject has no value (start from 0, warn, or stop) and what `{Rel(S)}` prints then (D-350 says a missing value fails every comparison, while `query_property` pushes 0); whether unranged numbers stay unsigned and saturate; whether rounding is fixed or named; where the range is written and whether axes become sugar for -10 to 10; the roll-into spelling and whether 255 sides suffice; whether a comparison may take a property on the right, which reopens D-350 (a new `query_compare` flag bit is refused by 1.13 readers as `InvalidBytecode`); and whether signed values print now (needs a new opcode; `format_text` has no spare bit).
- **Q-042** ~~Kept relations (raised 2026-12-13, P74-09).~~ Answered 2026-12-14 by the maintainer: (1) per relation, `kept relation Rel(...)`, with a `profile "<key>"` line naming the store, required once any relation is kept; a required KEPT section; no new opcode. (2) A kept write inside a branch world stays in the branch and reaches the profile only through the branch's `keep` patterns (D-168 point 4, D-235). (3) An entry this build does not know stays in the file untouched and is written back, with a count on the developer HUD; a runtime-interned value (a typed name) is re-bound by name. (4) A top-level `remember` on a kept relation is a compile error. (5) Natively the file is `saves/<key>.profile`, beside the save slots, written atomically with a `.bak` as saves are. (6) The Studio play window keeps the profile in memory only. (7) Reset Data is `forget` lines (P74-02 fixes the subject wildcard). (8) Caps of 64 KiB and 4,096 entries; the file is untrusted input, checked for magic, version, checksum, and caps. What RESTART does with the opening moved to P74-22 (Q-046). Every rollback path needs its own rule and test: same-build restore, the cross-build load (`src/save.zig:1695`), branch clone (`World.clone`), browser scrub, and rewind moments (P74-15). A D-NNN amending D-168 point 1, D-275, and D-277 lands with P74-09. The question as raised: T.R.S. keeps 109 Case Files slots, an NG+ unlock, and a portrait choice across every run and app restart, with a Reset Data action. Today nothing survives RESTART, and UNDO, rewind, and RESTORE roll every fact back. Options: (A) `kept relation Unlocked(profile, thing)` plus a `profile "<key>"` line, facts living in World and preserved across every restore, flushed at tick end when changed, refused by older readers through a required section; (B) a kept subject entity, every fact about it kept; (C) a separate store with its own statements and opcodes, outside World (against D-003 and D-007); (D) a save-file section, which fails the requirement because it persists only when a slot is written. Recommended: (A). Review found that not every rollback passes through `World.restore_state`: the cross-build load (`src/save.zig:1695`) clears facts directly and `World.clone` builds a branch through `restore_state` on an empty world, so each path needs its own rule and test; and a kept fact holding a runtime-interned entity (a typed name) must be re-bound by name after every restore, since entity ids are rebuilt from the snapshot. To decide: per relation or per subject; what names the store (a script line, the project name, or the page path); branch worlds (stay in the branch, write through, or refused); a top-level `remember` on a kept relation (refused, or a default when the profile lacks it); unknown entries on load (dropped, kept for a later build, or counted); native location (beside `saves/` or a per-user directory); the Studio play window (memory only or stored); whether RESTART re-runs the opening; Reset Data as `forget` lines or a new statement; caps (64 KiB and 4,096 entries suggested). This amends D-168 point 1, D-275, and D-277.
- **Q-043** ~~Typed free text (raised 2026-12-13, P74-10).~~ Answered 2026-12-14 by the maintainer: option (A). (1) `ask Player "What is your name?" into PlayerName`, allowed wherever a routine or handler may `wait`; the next submitted line is the answer, ahead of typed SAVE and every other command; one new opcode (with its far twin under P74-04). (2) The answer is stored as a `#text:` entity, so saves and rewind carry it with no format change; a kept answer is re-bound by name after a restore (Q-042 point 3). (3) Printable ASCII (32 to 126) only, at most 24 characters for every `ask`; the current byte-wide `wasm_on_char` suffices and no browser export is added. (4) An empty answer or Esc asks again; the script never sees an empty value. (5) A realtime clock holds while the prompt is open. (6) The answer is a turn: UNDO returns to the open prompt. (7) A missing value prints `?`, as in Q-041. Left for P74-10 to settle when it starts (Q-046): what a key outside the set does (ignored is the default), leading and trailing spaces, and how the prompt reads on the desktop window and the browser page. Settled 2026-12-16 in D-362. The question as raised: Typed free text. Typed words resolve only to known entities. Options: (A) `ask Player "What is your name?" into PlayerName`, a prompt the next submitted line answers ahead of typed SAVE and other commands, stored as a `#text:` entity so saves and rewind carry it with no format change, one new opcode; (B) a `<text>` slot in command frames, which old readers drop silently (`src/command.zig:719`) unless a required section guards it; (C) one entity per letter, which works today and is the workaround the maintainer declined. Recommended: (A). To decide: the syntax and where `ask` may appear; the character set (printable ASCII, or what the font draws, which needs a new browser export because `wasm_on_char` takes a byte); the length cap (24 suggested, or per `ask`); an empty answer or Esc (ask again, store nothing, or a default); whether a realtime clock holds while the prompt is open; whether the answer is an UNDO-able turn; and what a missing value prints.
- **Q-044** ~~Prose and browser rewind (raised 2026-12-13, P74-11).~~ Answered 2026-12-13 by the maintainer: rewind moments leave out program names below a load-time watermark (P74-15, amending D-331), and the overflow notice shows once per run (P74-14). T.R.S. players need no rewind (the game has no undo and the player HUD hides the scrubber); the developer does, in the Studio and under F8. The question as raised: Every `say` and `narrate` string is an entity name, every browser rewind snapshot holds every name, and the slot is 128 KiB (D-331). About 160 KB of prose overflows every slot, so the page shows "This moment is too large to keep for rewinding." and keeps no rewind; natively the Timeline has no fixed slot. Taking the program's immutable strings out of `World.save_state` is the alternative D-331 rejected "for now". Options: accept no browser rewind for large games, leave immutable names out of snapshots (amends D-331), or raise or size the slot per game. Also stale: `docs/SECURITY.md` said the browser World arena is 256 KiB; it has been 1 MiB since the change in `docs/CHANGELOG.md` (corrected 2026-12-13).
- **Q-045** ~~The port's other needs (raised 2026-12-13, P74-11).~~ Answered 2026-12-13 by the maintainer: every need becomes engine work: a choice-set prompt (P74-18), a declared status line (P74-19), visible truncation with `{...}` refused in choice text (P74-17), interpolated choice text (P74-20), `pick ... into` (P74-21), a new-run form (P74-22), and signed numbers in text (P74-23). Probes had shown runs and Restart Game work as script flow and that T.R.S. never prints a signed number; the maintainer kept both items anyway. A paging engine for long lists was not taken: interpolated choice text gives 7 entries plus More and Back per page. The question as raised: Not covered by Q-040 to Q-044, and not yet chosen as engine work: a uniform pick from a set of facts with a no-repeat pool (today a roll and a 196-way chain); a choice set with its own prompt line (`dialogue.begin` takes none, `src/dialogue.zig:188`); a status line a script writes; a list or paged menu (a set offers at most nine written choices); a new-run form, since RESTART restores the start snapshot and does not re-run the opening (`src/host.zig:414-420`); and lines longer than the 512-byte render buffer and 160-byte choice buffer, which truncate silently. For each: an engine form, a script workaround in the port, or a design change in the game.
- **Q-046** ~~Details for P74-14 to P74-23 (raised 2026-12-13).~~ Answered item by item, the last on 2026-12-17 (D-365 to D-372). P74-15: whether the watermark also covers the native Timeline (today about 175 KB per recorded turn for T.R.S., uncapped), and whether a changed program prefix refuses the rewind with a notice. Settled 2026-12-16 in D-365: browser moments only, and a notice. P74-17: the marker (`...` as balloons use, or a glyph), whether limits differ by surface (`speech: above` 160, boxes 256, text-template narration unchecked), and what a dropped ninth message does (log, dev-HUD count; blocking would change tick semantics). Settled 2026-12-17 in D-366: `...`, by surface, logged and counted. P74-18: the spelling (`prompt "..."`, or a heading form such as `prompt "Title": "Body"`) and whether the heading replaces the speaker row. Settled 2026-12-17 in D-367: both forms, the heading on its own row. P74-19: overlay on the art's top rows or a reserved strip, a required or optional section, a template or labelled fields, a width cap (80 columns suggested), and whether a script can hide it at run time. Settled 2026-12-17 in D-368: an overlay, optional, a template, 76 columns, by scene only. P74-20: the order of entries (T.R.S. needs index order; name order puts S10 before S2). Settled 2026-12-17 in D-369: declaration order, one choice per match, `from` and `take`. P74-21: exact two-stage sampling or SCI's rejection loop (they differ once events are seen), inline weights or a weight property only, what a value with no weight counts as, the candidate cap. Settled 2026-12-17 in D-370: exact two-stage, a weight property, 0, and 256. P74-22: whether RESTART re-runs the opening (it would re-run top-level `remember` lines over kept facts) or fires an engine cue such as `Restarted`, and whether `forget everything about <Subject>` is part of it. Settled 2026-12-17 in D-371: a `Restarted` cue; the opening does not run again; `forget everything about` is the Reset Data form. P74-23: where signed values print, and whether ranged relations print signed by default. Settled 2026-12-17 in D-372: wherever a placeholder fills, with a minus sign and no `+`.
- **Q-047** ~~What 2.0 breaks, and what its shell holds (raised 2026-12-23, Phase 76).~~ Answered 2026-12-23 by the maintainer: every suggestion below taken, as D-382. The question as raised: (1) How many saves the browser keeps: one, as typed SAVE does today (D-277), or the desktop's numbered slots; suggested: a few slots in both, with typed SAVE writing the first. (2) Whether a script may restyle or reword the menu, or leave out entries such as Save; suggested: words through the existing phrases, and entries left out by a script line, with no custom layout in 2.0. (3) Whether the engine's page script is built into each game's page at build time or loaded from beside it; suggested: built in, so a packed page stays one file that opens anywhere. (4) Which defaults change; suggested: `log: fades` becomes the default and cards stay at the bottom, since T.R.S. centred its cards by its own taste. (5) Whether 2.0 reads 1.x packages and saves; suggested: neither, with a plain refusal, while profiles are kept, since a package rebuilds from its script.
- **Q-048** ~~Whether L should hide the log in a game with typed commands (raised 2026-12-24, P76-06).~~ Answered 2026-12-24 by the maintainer: it only brings the log back, as D-389. L was chosen for T.R.S. (D-379) and now works in every game whose log fades. A player who types "look" without pressing Enter first hides the log, and later replies open boxes until they press L again; D-380 took Space, N, and R from players for the same reason. Suggested: where a game has a command bar, L only brings a faded or hidden log back, and the page's Log button hides it.
- **Q-049** ~~Whether a score's `while` should take only `not` (raised 2026-12-27, P76-08).~~ Answered 2026-12-28 by the maintainer: yes, now, as D-393. It reads `!Storm(Harbour)` and `not Storm(Harbour)` alike, so scores still have two spellings after D-392. Signal 47, Harbour, the reference, and the Studio's tracker write `!`. Suggested: keep both in 2.0, teach `not`, and warn at `!` from a 2.x release; `!Mark` inside a part's notes is a different thing and stays.
