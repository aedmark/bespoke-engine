# Supported Zig API

This is the compatibility contract for Zig hosts built against the `bespoke` module (P38-03, D-107). A public Zig declaration is supported only when this page lists it. Other `pub` declarations remain reachable for engine tests and proofs, but may move without deprecation.

The preferred host boundary is `bespoke.host.Session`. The lower-level types below remain supported for custom clocks, interfaces, tests, and browser decks. Struct storage fields are internal unless this page explicitly names a field; use methods instead.

## Root conveniences

New code may use these short names:

`World`, `EntityId`, `SpatialSystem`, `VM`, `CompiledProgram`, `DisplayBridge`, and `compile_source`.

Everything else uses its namespace. Older root aliases such as `run_file`, `SaveManager`, and `TemporalHypervisor` are reachable conveniences, not supported names.

## Compiler and packages

| Namespace | Supported surface |
| --- | --- |
| `compiler` | `compile_source`, `compile_source_with`, `check_source`, `check_source_with`, `compile_reading`, `check_reading`, and `Spellings` (which spellings a compile reads; `.old` also reads the ones 2.0 removed, D-392), `FileSource`, `script_palette`, `ScriptPalette` (P46-04), `art_sources`, `ArtSources`, `ArtImage`, and `ArtAnimation` (P47-02, D-196), `room_sources`, `SceneRoom`, `RoomPlace`, `RoomGrid`, `RoomGridPlace`, and `ScriptLines` (P47-03, P47-12, D-200, D-201), `cast_sources`, `CastSources`, `CastScene`, `CastName`, `CastAxis`, `CastValue`, and `CastCode` (P47-05, D-202), `dilemma_sources`, `DilemmaSources`, `DilemmaInfo`, `DecisionInfo`, and `RedLineInfo` (P47-13, D-203), `score_sources` and `ScoreInfo` (P55-01), `dialogue_sources`, `Conversation`, and `DialogueNode` (P47-04, D-204), `writer_sources`, `WriterSources`, `WriterLine`, and `WriterDecl` (P47-09, D-205), `CheckResult` and its `message` / `diagnostic` / `kind` / `file` methods (`kind`, P48-18; `file`, the included file a diagnostic is in, P48-15) and `warnings` / `warning_count` / `warnings_dropped` fields (32 warnings kept, D-383), `CheckWarning` and its `file` method, `check_source_against` (P48-10), `includes` with `expand`, `Expanded`, `Segment`, `Place`, and `Failure` (P48-15, D-185), `Diagnostic`, `CompiledProgram`, `CompiledProgram.deinit`, and `CompiledProgram.identity` (P48-08) |
| `package` | `PACKAGE_MAGIC`, `PRE_1_0_MAGIC`, `PACKAGE_FORMAT`, `PackageHeader`, `Section` and its `tag` / `flags` / `from_tag`, `SECTION_TAGS`, `SectionSet`, `ALL_SECTIONS`, `SECTION_REQUIRED`, `save_package`, `load_package`, `load_package_linked` (only the readers a build needs), `sections_in` (a package's sections when the module is built), `save_package_file`, `load_package_file`, `version_from_bytes`, `is_pre_1_0`, `format_unsupported_version`, `PRE_1_0_MESSAGE` (P48-17, D-187; `Section.flags`, P49-01) |
| `reserved` | `Release`, `LANGUAGE`, `AuthorRelation`, `AUTHOR_FACING`, `newer_than_language`, `engine_may_use`, `is_bookkeeping` (P48-10, D-180) |
| `phrase` | `Key`, `Entry`, `ENTRIES`, `Arg`, `Error`, `find`, `entry`, `text`, `validate`, `render`, `fill` (P48-09, D-179) |
| `image` | `ART_WIDTH`, `ART_HEIGHT`, `SCALE`, `MAX_COLOURS`, `Colour`, `Pixel` and its `opaque_colour`, `TRANSPARENT`, `from_indices`, `Image` and its `columns`, `frame_count`, `frame_pixel`, and `validate` methods, `Art` and its `is_empty`, `find`, `backdrop_for`, `sprite_for`, `validate`, `dupe`, and `deinit_owned` methods, `Anim`, `Step`, `Backdrop`, `Sprite` and its `frame_at` method, `Area` and `Art.area_for` (P46-05), `Look` and its `frame_at` method, `Part`, `MAX_PART_OFFSET`, `frame_in`, `Art.look_named` and `Art.part_for` (P48-11), `ColourCycle`, `ColourMap`, `MAX_CYCLES`, and `DEFAULT_CYCLE_INTERVAL` (P49-01, D-190), `LayerKind`, `LayerRule`, `Layer` and its `rule_at`, `covers`, and `has` methods, `Art.layers`, `Art.layer_for`, and `MAX_LAYER_RULES` (P60-02, D-279), `Scaler` and its `percent_at` and `valid` methods, `Art.scalers`, `Art.scaler_for`, `MIN_SCALE`, and `MAX_SCALE` (P60-03, D-280), `Direction` and its `four_way`, `eight_way`, `horizontal`, `entity_name`, and `from_entity_name`, `Pose`, `Pick`, `pick`, `bit`, `MirrorSet`, `LEGACY_ANIM_COUNT`, `Anim.walk`, `Anim.stand`, `Anim.words`, and the `mirror` field of `Sprite` and `Look` (P60-04, D-281), `ArtPoint`, `WalkArea` and its `valid` method, `Art.walk_areas`, `MAX_WALK_POINTS`, and `MAX_WALK_AREAS` (P60-05, D-282), the limits `MAX_IMAGES`, `MAX_SHEET_SIDE`, `MAX_SHEET_PIXELS`, `MAX_ART_PIXELS`, `MAX_NAME`, and `MAX_BINDINGS`, `Error` (P46-01, P46-03). Pixels are RGBA with alpha 0 or 255, and `Art` holds no palette (P48-12, D-166, D-182) |
| `png` | `MAX_FILE`, `Error`, `Rgba` and its `deinit`, `decode` (P46-04) |
| `qoi` | `Error`, `HEADER_LEN`, `encode`, `decode`, `header_size`: standard QOI streams of `image.Pixel`, as the package stores art (P48-12, D-182) |
| `art_import` | `MapError`, `PixelError`, `Where`, `map`, `to_pixels` (P48-12), `CodeError`, `assign_codes`, `free_codes`, `write_palette_lines`, `write_image_block` (P46-04) |
| `runner` | `RunConfig` (its `input`, `no_audio`, and `print_facts` fields, P48-18), `CheckOptions`, `check_file_with`, `check_file`, `compile_file`, `compile_file_with` and `CompileOptions` (its `deps` field, P49-06, D-194), `run_file`, `run_bytes`, `import_art`, `ImportOptions`, `ScriptFiles` (with `for_root` and `for_script_or_root`, D-256) (P46-04) |

`compile_source` and `compile_source_with` take an empty `World` and `SpatialSystem`. A program past 64 KiB of bytecode, or with a branch past 32 KiB, compiles a second time in far mode (P74-04, D-355) into empty ones of the same size that replace them; if they held names or places when the compile began, it fails with `FarProgramNeedsEmptyWorld` rather than drop them.

`CompiledProgram` owns its compiled data and must outlive every VM using it. Its fields, bytecode chunk, routine maps, and declaration tables are internal. Use `host.init_vm`, `host.start_script`, and `host.start_routine` instead of reading those tables.

## World and spatial state

| Namespace | Supported surface |
| --- | --- |
| `world` | `DEFAULT_ARENA_SIZE`, `EntityId`, `RelationKind`, `RelationType`, `ObjectKind` (P48-08), `Fact`, `PatternTerm`, `PatternClause`, `VariableBindings`, `World`, `QueryIterator` |
| `spatial` | `WaypointId`, `Point2D`, `Waypoint`, `Hotspot`, `SpatialSystem`, `SpatialSystem.Portal`, `SpatialSystem.TransferPolicy`, `Exit` (the type behind `host.Exit`), `art_to_world` (P47-11, D-199), and `world_to_art` (P47-03, D-200) |

Supported `World` methods are `init`, `deinit`, `intern_entity`, `intern_relation`, `intern_relation_kind`, `declare_object_kind`, `object_kind` (P48-08, D-178), `set_display_name`, `display_text`, `set_phrase`, `phrase_override` (P48-09, D-179), `claim_relation` (P48-10), `lookup_entity`, `lookup_relation`, `get_entity_name`, `get_relation_meta`, `fact_count`, `remember`, `forget`, `transfer_item`, `has_fact`, `find_first`, `get_property`, `query`, `find_first_match`, `find_first_match_from`, `has_multi_match`, `find_all_matches`, `get_recently_expired`, `save_state`, `restore_state`, and `clone`. `EntityId.to_int` / `from_int`, `RelationKind.to_int` / `from_int`, `QueryIterator.next`, and `VariableBindings.get` / `set` are supported.

Supported `SpatialSystem` methods are `init`, `deinit`, `add_grid`, `grid_in_room`, `find_grid`, `waypoint_cell`, `agent_cell`, `clear_hotspots`, `register_portal`, `get_portal_in_room`, `add_hotspot`, `find_hotspot_at`, `find_hotspot_at_in_room`, `count_hotspots_in_room`, `transition_actor`, `register_entity`, `walk_to`, `walk_to_with_world`, `walk_to_act` (the walk over to act on something, which ends without an arrival; D-220), `walk_to_spot` and `on_mark` (a walk on past its mark to a walk area's spot, and whether an agent stands on its mark; D-282), `walk_floor` (a walk through a route's turns across the floor to a mark or a spot; D-285), `set_floors` and `floor_in_room` (each room's floor, taken from the art when a program compiles or loads; D-287), `waypoint_blocked`, `is_moving`, `has_arrived`, `get_position`, `get_current_waypoint`, `can_transfer_item`, `can_access_portal`, and `can_transfer_item_with_world`. Its graph, agent, hotspot, grid, and portal storage fields are internal.

## VM and host kit

| Namespace | Supported surface |
| --- | --- |
| `vm` | `VM`, `FiberId`, tick interval constants and `step_tick_interval_slower` / `step_tick_interval_faster` |
| `dice` | `Dice` with `init`, `roll`, `write`, and `read`, `DEFAULT_SEED`, `ENCODED_LEN`, `branch_seed` (P48-14, D-184) |
| `bout` | `Bout`, `deal_knowledge`, `mark_dealt`, `is_dealt` (D-226); a host that deals by its own rules calls `mark_dealt` before the first tick |
| `host` | `Session`, `Exit`, `AppealOutcome`, `CommandReply`, `Interpreted`, `Ending`, `Endings`, `RunSnapshot`, `SpeechLine`, `SpeechLog`, `ScriptSoundtrack`, `ScriptSociety`, and the functions listed below (among them `society`) |
| `dialogue` | `View`, `Selection`, `view` |
| `ask` | `Ask`, `view`, `is_open`, `Check`, `check`, `trimmed`, `plain_char`, `text_of`, `MAX_ANSWER`, `TEXT_PREFIX` (P74-10, D-362); a host answers through `host.answer_ask` |
| `command` | `Interpreter`, `WordList`, `Command` |
| `spell` | `Book`, `Spell`, `Word`, `Kind`, `Refusal`, `Outcome`, `MAX_BOOKS`, `DEFAULT_WORDS_PER_KIND`, `MAX_WORDS_PER_KIND`, `DEFAULT_SPELLS`, `MAX_SPELLS` (the `MAX_` names are the safety caps a `limit` may reach and the default ceilings are `DEFAULT_`, P48-13, D-183), `resolve`, `named`, `named_text`, `knows`, `check`, `cast`, `combine` |
| `decision` | `Decision`, `Option`, `Pick`, `Clause`, `Choices`, `Stage`, `Status`, `DEFAULT_DECISIONS`, `MAX_DECISIONS`, `MAX_CLAUSES`, `DEFAULT_OPTIONS`, `MAX_OPTIONS`, `MAX_PICKS`, `MAX_POINTS`, `validate`, `seed`, `triggered`, `stage_of`, `chosen`, `score_of`, `step` |
| `hint` | `Hint`, `Tier` (with `fromInt`, `number`, `generated`, and `label`), `Path` (the rest of `hint` is internal, P48-19, D-176) |
| `dilemma` | `Stage`, `Status` (P48-19, D-176), and `Tier`, `TIER_COUNT`, `DEFAULT_STRONG_AT`, `DEFAULT_MODERATE_AT`, and `tier_in` (P47-13, D-203); the rest of `dilemma` is internal |
| `value` | `KnownValue` (the rest of `value` is internal, P48-19, D-176) |

Supported direct VM methods are `fire_cue`, `select_path`, `weave_draft`, `weave_notes`, `set_dialogue_speaker`, `open_generated_dialogue`, `dialogue_view`, `choose`, `sync_dialogue`, `transition_to_scene`, `evaluates_belief`, `assert_belief`, and `reject_belief`. Construct a VM with `host.init_vm`; advance it with `host.tick` or `Session.advance`, never bare `VM.step_tick`.

Supported host functions are `init_vm`, `initialize_subsystems`, `start_script`, `start_routine`, `run_initial_statements`, `place_cast`, `player_actor`, `tick`, `run_command`, `interpret_command`, `dispatch_command`, `command_words`, `speech_lines`, `format_speech_line`, `speech_this_tick`, `act`, `present`, `appeal`, `cast`, `restart_routines`, `combine`, `hint`, `decision`, `dilemma`, `known_value`, `has_state`, `place_waypoint`, `add_exit_marks`, `take_exit_here`, `take_any_exit_here` (a host's exits, then the script's room-block exits; P47-11, D-199), `press_button` (P50-24, D-221), `button_waits` (P74-26, D-373: whether a press would wait for an open choice set), `player_unseen` (P74-28, D-375: whether an actor is a first-person player the hosts never draw or walk), `switch_player` (makes a `party` member the player and moves the stage to their scene; P50-25, D-222), `open_branch` (the script branch now open, read from the branch world; P50-13, D-235), `offer_spell_menu` and `answer_spell_menu` (open the spellbook's word menu on USE or TALK at its `at` prop, and answer a selection from `VM.choose` with the next step, a cast, a close, or a reply; the cue does not fire when the menu answers; P50-20, D-231), `answer_duel` (plays the player's answer in the duel under way, opens the next round or fires `WinsDuel`, and returns the round's lines; P50-11, D-226), and `follow_transition` (after each tick, places the player in the room a script's `transition` named; P49-07, D-208).

`host.present(vm, compiled, actor, evidence, person)` records `Presented(person, evidence)` as a set fact and fires `Presents(actor, person, evidence)`; it returns whether a handler answered (P44-03). The record holds one row per distinct piece of evidence. The default typed frames `present <thing> to <thing>` and `show <thing> to <thing>` use the same action.

`host.appeal(vm, compiled, actor, person, value)` appeals to `person`'s value on the axis the entity `value` names and returns `AppealOutcome`: `.made`, `.unknown_value` when the actor does not know `<Axis> of <person>`, or `.no_dilemma` when no open dilemma of that person lists the value (P45-05, D-149). A made appeal counts at the dilemma's next weighing, records `Appealed(person, value)`, and fires `Appeals(actor, person, value)`. The default typed frame `appeal to <thing>` uses the same action for the first such person in the speaker's room.

A script's branch worlds (D-235) run in `VM.hypervisor`: a host that snapshots or draws the branch attaches its own `TemporalHypervisor` there before the first tick, as the browser runtime does; otherwise `host.tick` creates one the VM owns. `host.tick` swaps `VM.world` to the branch while it is open and back when it closes, so a host reads the world the player is in from `VM.world` (or the hypervisor's `active_world`). `host.BRANCH_TICKS_LEFT_RELATION`, `BRANCH_EXPIRED_RELATION`, `BRANCH_RESOLVES_CUE`, and `BRANCH_EXPIRES_CUE` name its facts and cues. `host.cast(vm, compiled, caster, name, target)` resolves a spell in the script's book, checks every word against what the caster knows, and fires the cue named after the spell only when the combination is accepted; it returns `spell.Outcome`, either the resolved spell or a `Refusal` (P44-04). `host.combine(vm, compiled, caster, power, element, form, target)` takes the same path for a player who builds a phrase from three words instead of naming a spell, and returns the same `spell.Outcome`. `interpret_command` reads a typed `cast <Spell>` or `combine <three words>` in a game with a spellbook as the command `host.CAST_COMMAND_CUE` (`Casts`), which `dispatch_command` casts at `CompiledProgram.spell_prop`, the book's `at` prop (D-231). Words come from `Knows` or `Believes` about the caster, and `Rejects` overrides both.

`host.tick` steps declared decisions after agendas and fires each winner's cue for the next tick (P44-05). `decision.chosen(world, decision)` reports the option at the open decision point, or null between points; `decision.stage_of` reports `Idle` or `Done`, and `decision.score_of(world, option)` reports what an option's offered lines total now. A host that runs a table itself may call `decision.seed` once before play and `decision.step` with the compiled declarations after a tick; the choice is the set fact `Chose(Decision, Option)` and the stage is the property `DecisionState`, so save, rewind, and branch restore need no decision snapshot. Scoring reads facts and draws no random number. The trigger lines and option scores are the script's; the engine only offers, sums, and fires.

A run's dice (P48-14, D-168, D-184): `VM.set_seed(seed)` starts them, before the first tick, and `VM.dice` is a supported field holding the seed and the generator; `Session.seed(seed)` does the same for a session and restarts its timeline. A `Session` in a real window seeds from the clock when it starts; a headless window keeps 42. `TemporalHypervisor.run_seed` is the seed a branch's dice are mixed from, which a session copies from the VM, and `TemporalHypervisor.active_dice()` is the branch's generator while one is live, which `host.tick` binds as `VM.branch_dice` while a script's branch is open (a host that binds the VM to a branch itself does the same). A session's rewind restores the whole run, dice included, unless the program's `rewinds_reroll` is set.

A turn clock (P48-22, D-188): `CompiledProgram.turn_clock` is true for `clock: turns`. `CommandReply.turn` says a typed line resolved to an action and so takes a turn, whether or not a handler answered. Under a turn clock `Session.clock_runs()` is true only while the player walks, so `tick_due` waits for the player, and a host calls `Session.take_turn()` after a resolved command or a click that acts; engine actions never do.

A turn settles (D-270, D-274): a turn host ticks again while `host.settle_more(vm, compiled, settled)` holds, counting the extra ticks this turn in `settled`. It holds while the last tick queued handlers, up to `MAX_SETTLE_TICKS`, and while a script's `hands off` holds, up to `MAX_HANDS_OFF_TICKS`; never after `game over`, nor in a realtime game. `turn_unsettled` remains, for the queued-handler half alone.

Input locks and endings (P59-04, P59-05, D-274, D-275): `host.hands_off(world)`, `host.game_over(world)`, and `host.input_locked(world)` read the script's lock. `run_command` and `interpret_command` refuse a locked line, and `press_button` and `act` do nothing; a host's own click paths ask `input_locked` first. After `game over`, `run_command` sets `CommandReply.ending` (`Ending.restart`, `.restore`, `.undo`) for a line that picks one, and answers `game_over_prompt(vm)` otherwise. `host.Endings` keeps the run as play began (`begin`) and before the last turn; `host.run_turn` is `run_command` that records the turn and carries out RESTART and UNDO, leaving RESTORE to a host that sets `VM.offers_restore` and loads its own save. `RunSnapshot` is one whole-run snapshot in memory. `ending_choice(input)` reads an ending from a line.

Typed answers (P74-10, D-362): `host.asking(world)` is true while an `ask` waits for a line and the game is not over; a host holds its realtime clock then. `run_command`, and so `run_turn`, hands the line to the ask first, ahead of `hands off` and every command; a host that reads a line another way calls `host.answer_ask(vm, line)` first, which returns null when no ask is open, a reply with `text` that asks again, or `turn` and `fired` once the answer is stored. `run_turn` records the turn before an answer, so UNDO returns to the open prompt.

All public methods on `Session`, `SpeechLog`, and `ScriptSoundtrack` are supported. `Session` is the preferred owner of ticking, pause, rewind, save/load actions, dialogue selection, frame refresh, and temporal active-world routing. Their storage fields are internal.

`host.tick` steps every society a script declares, once a tick after its rules and weaves, and `initialize_subsystems` seeds each society's starting facts the first time it runs on a world, never over facts a save restored (D-219). `host.society(vm, compiled, index)` returns the VM's instance of the society declared `index`-th in source order, for a host that reads its chronicle or drives a catalyst through it; the VM owns it. `ScriptSociety` remains for hosts written against 1.2: `init` seeds the starting facts as before, and `step` does nothing, since `host.tick` has already stepped the society. The wrapper's fields and the society's chronicle are internal (P41-02).

`host.hint(world, compiled, actor, tier, buf)` returns the active hint (`?hint.Hint`) for `actor` at `tier`, falling back to the highest authored tier below `tier`, or null when every need of every declared goal holds (P48-19, D-176). `host.decision(world, entity)` reports a decision's stage and chosen option (`decision.Status`), `host.dilemma(world, entity)` reports a dilemma's stage and chosen outcome (`dilemma.Status`), and `host.known_value(world, observer, character, axis)` reports `character`'s value on `axis` and whether `observer` knows it (`value.KnownValue`). None takes an internal `CompiledProgram` table; all other `hint`, `value`, and `dilemma` declarations stay internal.

## Display and sound

| Namespace | Supported surface |
| --- | --- |
| `display` | `DisplayBridge`, `RenderFrame`, `DisplayWindow`, `UserAction`, `StatusHook`, `RenderEntity`, `RenderWaypoint`, `RenderHotspot`, `RenderInventoryItem`, `RenderDialogue`, `Theme`, `Canvas` (with `draw_image(image, frame, x, y)` and `draw_image_cycled(image, frame, x, y, colour_map)`, P46-02, P49-01; P48-12 dropped its palette argument), `DisplayWindow.set_art` and `DisplayWindow.animation_clock` (P46-03), `Color`, `current_score_entity`, `DisplayWindow.show_engine_facts` and `DisplayWindow.shown_facts`, `capture_debug_facts`, `story_fact_count`, `is_engine_relation` (P48-10), `RenderLook` and `look_of`, the look each thing's `Looks` fact names (P48-11), `WalkSpot` and `DisplayWindow.take_walk_spot`, the spot a WALK click on a walk area picked beside its `walk_player` action (P60-05, D-282) |
| `audio` | `AudioBridge`, `PlayerSound`, `Sound`, `Soundtrack`, `SoundEffectKind`, `ChiptuneSynth` |

All public methods on `DisplayBridge`, `RenderFrame`, and `DisplayWindow` (including `init_with_audio`) are supported, plus `DisplayWindow.show_stage_chrome`. `DisplayBridge.capture_scene(world, spatial, vm, scene)` fills a frame from a named room without moving the VM (P44-06); `capture_frame` is the same call with the VM's scene. The frame is labelled as that room and carries its `#SceneScore`, so the renderer, theme, and audio treat it as that room. Capture is read-only: the VM's scene, fibers, and rules are untouched, and a host that shows a watched view keeps interaction off it. `Theme` is a host configuration record, so its callback, key, thumbnail, and soundtrack fields are supported. The frame's storage layout and the `display.renderer`, `font`, `text_layout`, `dialogue_panel`, `beats`, and `state_graph` implementation namespaces are internal. A theme or status callback uses the documented types but must not depend on unlisted renderer helpers.

## Saves and branch worlds

| Namespace | Supported surface |
| --- | --- |
| `save` | `SAVE_MAGIC`, `SAVE_VERSION`, `MIN_SAVE_VERSION`, `MAX_SLOTS`, `QUICKSAVE_SLOT`, `SaveError` (with `SaveFromOtherBuild` and `SaveNotTranslatable`, P48-08, and `SaveFromBeforeOne`, P48-17), `PRE_1_0_SAVE_MAGIC`, `ProgramIdentity` and its `known` method, `format_build_mismatch`, `SaveOptions`, `SaveMetadata`, `SaveSlotInfo`, `LoadResult`, `ThumbnailPainter`, `SaveManager`, `MAX_RESTORE_FIBERS`, `MAX_RESTORE_RULES`, `MAX_RESTORE_AGENTS`, `write_save_state`, `write_save_state_with_temporal`, `read_save_state`, `read_save_state_with_temporal`, `read_save_state_for`, `read_save_state_with_temporal_for`, `inspect_save_stream`, `version_from_bytes`, and `format_unsupported_version` |
| `profile` | `Profile` (`init`, `deinit`, `key`, `load`, `verify`, `flush`, and the fields `world`, `sink`, `changed`, `unknown_count`, `read_only`, `over_cap`, `write_failed`, `bytes`), `Sink`, `FileStore` (`init`, `for_key`, `load`, `sink`, `write`, `path`), `MAGIC`, `VERSION`, `MAX_BYTES`, `MAX_ENTRIES`, `valid_key` (P74-09, D-361). A host sets `VM.profile` and `Profile.world` after `host.start_script`; `host.tick` writes it |
| `hypervisor` | `TemporalHypervisor`, `BranchCollapseState`, `HypervisorStepResult`, `DreamFact`, `TeleologicalDependency`, `validate_novikov_consistency`, `format_countdown` |

`SaveManager.program`, `SaveManager.last_load_restarted_routines`, `SaveMetadata.program`, and `SaveMetadata.routines_restarted` are supported fields (P48-08, D-162): a host sets the first to `compiled.identity()` so its saves name the build and its loads refuse another's. After a load whose `routines_restarted` is true, call `host.restart_routines`; `host.Session` and the stock window do both themselves. All public `SaveManager`, `SaveMetadata`, `SaveSlotInfo`, `ThumbnailPainter`, and `TemporalHypervisor` methods are supported. Hypervisor storage fields are internal. D-044's tangent, vortex, artifact, and singularity aliases were removed in P38-03; use branch, convergence, keystone, and budget-expiry names.

## Browser decks

Supported `wasm` declarations are `Deck`, `ScriptDeckOptions`, `WasmRuntime`, `WasmVerb`, `VerbCues`, `Exit`, `RgbaColor`, `BrowserEventKind`, `BrowserInputEvent`, `BrowserActionTag`, `script_deck`, `script_deck_with`, and `export_runtime`. The fields of `Deck` (including `keyed` and `stage_chrome`), `ScriptDeckOptions` (including `stage_chrome`), `VerbCues`, `Exit`, and `BrowserInputEvent` are supported host configuration; `WasmRuntime` fields are not. `Deck.keyed = false` keeps a deck off the `[1]` to `[9]` keys, for a deck only `wasm_init` names (D-207); `Deck.stage_chrome = false` hides stage HUD, verb, and timeline chrome for text-first parser pages, and its menu's Help says to type. `on_load(rt, reply)` (`P76-04`, `D-386`) runs after the game menu loads a saved game, with the sentence the player would read, so a deck that keeps a transcript can say it. The menu's Restart loads a deck with an `on_typed` hook whole again, so its `setup` prints the opening.

A deck callback receives `*WasmRuntime`, but only these methods are supported: `set_banner`, `get_banner`, `active_world`, `spatial_system`, `virtual_machine`, `compiled_program`, `player`, `set_player`, `queue_message`, `queue_or_log` (queues a line not yet logged, logging it instead when the queue of eight is full; D-366), `answer`, `attach_hypervisor`, `clock`, `bind`, `step_tick`, `run_turn` (`host.run_turn` with the deck's endings, for an `on_typed` hook; D-275), `record_snapshot`, `scrub_to_tick`, `deck_action`, `submit_command`, `trigger_catalyst`, `capture`, and `render_frame`. Runtime fields are internal.

Prefer `script_deck` or `script_deck_with` for a script-backed game. A custom `Deck.load` callback may call `load_program`, or `load_package_bytes` for a `.bspk` package handed over at run time, which links every package section reader and copies what it needs from the bytes (P47-06, D-195); direct `WasmRuntime.init` and `deinit` are supported for an embedding host.

## Browser module exports

A page that loads a BeSpoke WebAssembly module may call these exports (D-175, D-176, D-191). They are the ones the page and smoke test from `bespoke init` and browser feature queries depend on: `wasm_init`, `wasm_step_tick`, `wasm_get_tick`, `wasm_get_fact_count`, `wasm_render_frame`, `wasm_toggle_dev_hud` (F8 on the generated page: shows or hides the developer HUD, D-333), `wasm_log_state` (the message log's switch in a game whose log fades, which is any `speech: log` game without `log: stays`: 0 none, 1 on, 2 hidden by the player) and `wasm_toggle_log` (flips it; the L key may only turn it on, P74-29, D-379, D-389), `wasm_pause_state` (the game menu: 0 when the page has none, 1 while the game runs, 2 while the menu is open) and `wasm_toggle_pause` (opens or closes it, as the P key does, P75-02, P76-02, D-384), `wasm_use_cards` (turns on the opening and ending cards; the page writes its own title at `wasm_query_ptr` for a game whose script gives none, passes its length, and passes 0 when it begins the game again on the same page; call it after the saves and volumes are in place; 1 when the opening card is up) and `wasm_card` (the card that is up: 0 none, 1 the opening, 2 the ending; `wasm_pause_state` is 2 meanwhile, and the menu cannot be closed but by a pick, P76-07, D-390), `wasm_set_sound` (the page says whether its sound is on, which gives the menu a Sound entry), `wasm_set_volumes` (the music and effects volumes the page kept, 0 to 10; call it after each `wasm_init`), `wasm_music_volume` and `wasm_effects_volume` (the volumes as the menu left them, for the page to keep, P76-03, D-385), and `wasm_sound_asked` (1 once after the menu's sound switch was picked; ask inside the click or key just sent, D-384), `wasm_set_animation_clock`, `wasm_set_tick_progress` (how far through the tick the page's clock stands, in thousandths; people and the camera glide between ticks while a page calls it before each draw, D-312), `wasm_framebuffer_ptr`, `wasm_framebuffer_len`, `wasm_on_pointer_down`, `wasm_on_pointer_move`, `wasm_on_right_click`, `wasm_on_key_down`, `wasm_message_pending` (1 while a message box waits; the generated smoke check closes boxes with Enter, D-332), `wasm_on_char`, `wasm_command_bar_focused`, `wasm_submit_command`, `wasm_audio_render`, `wasm_audio_sample_rate`, `wasm_query_ptr`, `wasm_query_len`, `wasm_hint`, `wasm_decision`, `wasm_dilemma`, `wasm_known_value`, `wasm_party_count` (how many members the script's `party` lists; the number keys switch between them while no dialogue is open, D-222), and the script's buttons (P50-24, D-221): `wasm_button_count`, `wasm_button_label` (writes the label to the query buffer and returns its length), `wasm_button_key` (an uppercase letter, or 0), `wasm_button_waiting` (1 while a button declared `waits` would ignore a press because a choice set is open; the pages show it disabled, P74-26, D-373), `wasm_player_unseen` (1 when the game is first person, `player <Name> unseen`; the `bespoke init` page then words its help for clicking things, P74-28, D-375), and `wasm_press_button` (fires the button's cue for the player and takes the tick; a waiting button does nothing), and the save slots (P59-07, D-277, D-384): `wasm_saves_enable` (the number of saved games the page keeps, 1 to 4, once its storage works; it turns on Save, Load, and typed SAVE and RESTORE), `wasm_save_changed` (the number of a slot written since the last call, which it selects; 0 when there is none), `wasm_save_select` (selects slot 1 to 4 for the calls that follow; slot 1 at first), `wasm_save_ptr` and `wasm_save_len` (the selected slot's bytes, a `BSV1` save), and `wasm_save_reserve` (room in the selected slot for a stored save the page hands back; 0 when too large), and the profile (P74-09, D-361): `wasm_profile_key_ptr` and `wasm_profile_key_len` (the game's profile key; empty when it keeps no relation), `wasm_profile_reserve` and `wasm_profile_load` (the page hands the stored profile over after `wasm_init`; 1 when it read), `wasm_profile_changed` (1 once after a tick changed kept facts), and `wasm_profile_ptr` and `wasm_profile_len` (the profile's bytes), and touch (P76-05, D-387): `wasm_on_tap` (a finger's tap at a frame pixel: it acts on what is there, or on the nearest thing within the reach given, at most 96 frame pixels), `wasm_panel_rows` (writes the phone panel's rows and returns their length in bytes), `wasm_panel_ptr` (where they are; [the layout](#the-phone-panel)), and `wasm_panel_press` (does what a click on that row's drawn thing does). `tests/test_browser_exports.py` fails when one of them is not exported, or when the page script or a generated smoke check calls an export this list omits.

Every other `wasm_*` export is internal: the showcase pages' deck, verb, dialogue, inspector, and message calls, and `wasm_load_scenario`, `wasm_on_touch`, and `wasm_scrub_to_tick`. A script never learns which platform runs it; a capability that differs by platform reaches scripts, if ever, as a feature fact (D-175).

`wasm_init(scenario, seed_low, seed_high)` takes the run's seed as two 32-bit halves (P48-14, D-184). Zeros, as a page that passes only the scenario sends, mean seed 42; the generated page and the showcase pages pass the clock, so each new game rolls differently and keeps its seed through rewinds.

## The page script

`bespoke page <index.html> -o <built.html>` builds the engine's page script (`src/page.js`) into a game's page (`P76-04`, `D-386`). The page holds its title, its words, its style, and one empty tag that names its module:

```html
<script data-bespoke="my_game.wasm"></script>
```

The command fills that tag and changes nothing else; it refuses a page with no such tag, with two, or with a name that is not a plain `.wasm` file name. `zig build web` in a `bespoke init` project runs it, so a game gets the script of the engine it is built with. The built page fetches its module beside it, or `tools/pack_game_page.py` packs both into one file.

The script loads the game, ticks and draws it, keeps four saves, the profile, and the sound settings in the page's storage, plays sound, and passes on keys, clicks, and typed commands. Ctrl and Cmd shortcuts stay the browser's.

### Parts

The script finds its parts by `id`. A page may leave out any of them, and what needs that part is left out too.

| Part | What it is |
| --- | --- |
| `#stage` | The 1280x720 `canvas` the game is drawn on. `data-deck` picks a deck of a module that holds several. On a page with a command line the picture is only looked at, unless `tabindex="0"` lets it take keys and clicks. |
| `#controls` | Where the script puts its buttons: Menu, Log in a game whose log fades, and the game's own |
| `#script-buttons` | An element inside `#controls` for the game's own `button` lines and Log, to place them |
| `#sound` | The sound button, which reads "Sound: on" or "Sound: off" |
| `#help` | The line that says how to play; its `data-first-person` replaces the words when the player is `unseen`, and its `data-phone` while the phone panel shows |
| `#picture-wrap` | The element around `#stage` on a text-first page. It shows while the menu is open even when the picture is hidden or the game has none; `data-folded` starts it hidden. |
| `#picture-toggle` | A button that shows and hides the picture, worded by `data-show` and `data-hide` |
| `#transcript` | The story so far; it follows new lines unless the player has scrolled up |
| `#turns` | An element in the transcript that takes one paragraph a line, of class `story`, `command`, or `hint` |
| `#room-name` | Takes the scene's name |
| `#turn-count` | Takes the count of turns |
| `#command-form` | The `form` a player types commands in; its presence makes the page text-first |
| `#command` | The form's text field; Up and Down bring back earlier commands |
| `#hint-btn` | A button that asks for a hint, stronger each time |
| `#start` | A button the game waits for before it begins; write it `disabled`, and the script enables it once the module has loaded |
| `#game-status` | Says why a game could not start; cleared when it does |
| `#phone-panel` | Where the phone panel goes; without it the script puts one after `#stage` |

### The phone panel

The frame is 1280 pixels wide and shrinks with the screen. Once a 16-pixel row of its text would measure under 9 CSS pixels (a picture under 720 wide), or on a device with only a finger, whose keyboard the drawn command bar cannot bring up, the script sets the class `bespoke-phone` on `<html>` and shows the phone panel: the window's words and buttons again, as page text of 16 px and controls of at least 44 px (P76-05, D-387). A text-first page has its words already, so there the panel shows only with the menu, or when the picture takes clicks.

A page's plain rules for `#phone-panel`, its `button`, and its `input` win over the panel's own colours and fonts; the least sizes hold. Each row has a class of its kind, such as `phone-verb`, `phone-choice`, or `phone-log`, and each group of rows one such as `phone-part-verbs`. Use `.bespoke-phone` to hide what a phone does not need.

`wasm_panel_rows` writes one row after another: a kind (`Kind` in `src/phone_panel.zig`), flags (1 picked, 2 waiting), an argument, a value, the text's length as two bytes, low first, and the text in UTF-8. A page passes a row's kind and argument back to `wasm_panel_press`, with a value for a volume. Skip a kind you do not know; more may come.

### Exports of a text-first game

A text-first deck exports what the page cannot read from the World: `game_text_ptr`, `game_text_len`, and `game_text_clear` (new transcript lines, one a line), `game_scene_ptr` and `game_scene_len` (the scene's name), `game_has_picture` (1 when there is one), `game_turn_count` (when it is not the tick), and `game_restart_requested` (1 to load the page again after a command). The page uses those a module has. `bespoke init --template text` writes all but the last in `src/web.zig`.

### Touches

A script tag before the engine's may set `window.bespokePage` to an object with any of these. `page` holds `w` (the module's exports), `draw()`, `press(code)`, `newGame()`, `toggleSound()`, and, to read, `running`, `soundOn`, and `playing`.

| Touch | When, and what it returns |
| --- | --- |
| `began(page)` | After each new game begins |
| `ready(page)` | Once, when the page is set up, whether or not the game waits for `#start` |
| `drawn(page)` | At each redraw, with the picture shown or not |
| `line(text, kind)` | Before a line goes into the transcript; returns `[text, kind]` |
| `label(button, text, key)` | Labels a button in place of `Text [K]` |
| `key(event, page)` | A key the menu, the command bar, and the game's buttons did not take; returns true when it is dealt with |
| `mix(audio, node)` | The sound's node in its `AudioContext`; returns the node to connect to the speakers |

`tests/test_page_script.py` fails when the script knows a part or a touch these tables omit, or the tables list one it does not know.

## Stability rule

Supported names, signatures, and behavior follow the [deprecation policy](CONTRIBUTING.md#deprecation-policy) (P38-04, D-108). Internal declarations may change without a compatibility promise. [COMPATIBILITY.md](COMPATIBILITY.md) governs file compatibility.
