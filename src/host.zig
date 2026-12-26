//! Host kit: shared plumbing for programs that drive the engine (P32-16, D-033).
//!
//! Every proof of concept, and any game built on BeSpoke, needs the same few things around
//! the VM: tick and re-dispatch weaves, read what the script said this tick, run top-level
//! statements, record a timeline for rewind, and run an interactive loop that handles pause,
//! single-step, scrub, rewind, and save actions. These used to be copied into each proof with
//! drifting behaviour. They live here once, named by function, with no game content.
const std = @import("std");
const ListWriter = @import("list_writer.zig").ListWriter;
const world_mod = @import("world.zig");
const vm_mod = @import("vm.zig");
const spatial_mod = @import("spatial.zig");
const display_mod = @import("display.zig");
const codegen = @import("compiler/codegen.zig");
const phrase_mod = @import("phrase.zig");
const dialogue_mod = @import("dialogue.zig");
const ask_mod = @import("ask.zig");
const hypervisor_mod = @import("hypervisor.zig");
const temporal_mod = @import("temporal_snapshot.zig");
const save_mod = @import("save.zig");
const dice_mod = @import("dice.zig");
const container_mod = @import("container.zig");
const grid_mod = @import("grid.zig");
const agency_mod = @import("agency.zig");
const mover_mod = @import("mover.zig");
const layers_mod = @import("layers.zig");
const facing_mod = @import("facing.zig");
const command_mod = @import("command.zig");
const spell_mod = @import("spell.zig");
const decision_mod = @import("decision.zig");
const dilemma_mod = @import("dilemma.zig");
const value_mod = @import("value.zig");
const hint_mod = @import("hint.zig");
const audio_mod = @import("audio.zig");
const mml_mod = @import("mml.zig");
const music_clock = @import("music_clock.zig");
const camera_mod = @import("camera.zig");
const shake_mod = @import("shake.zig");
const society_mod = @import("society.zig");
const bout_mod = @import("bout.zig");
const draft_mod = @import("draft.zig");
const parser_mod = @import("compiler/parser.zig");
const reserved_mod = @import("reserved.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;
const VM = vm_mod.VM;
const SpatialSystem = spatial_mod.SpatialSystem;
const CompiledProgram = codegen.CompiledProgram;
const TemporalHypervisor = hypervisor_mod.TemporalHypervisor;

/// Builds the VM half of a custom host without exposing `CompiledProgram` storage. The returned
/// VM borrows `world`, `spatial`, and `compiled`; deinitialize it before any of them (P38-03,
/// D-107). Call `start_script` to seed and launch the program, or drive it explicitly.
pub fn init_vm(
    allocator: std.mem.Allocator,
    world: *World,
    spatial: *SpatialSystem,
    compiled: *const CompiledProgram,
) !VM {
    var vm = VM.init(allocator, world, &compiled.chunk);
    errdefer vm.deinit();
    vm.spatial = spatial;
    try vm.load_compiled_rules(compiled);
    return vm;
}

/// Cue id the compiler emits for `say` statements (D-009).
pub const SAY_CUE_ID: u16 = 2;

/// A script-declared society, as 1.2 hosts held one. `host.tick` now steps every declared
/// society itself (D-219), so `step` does nothing and the type stays for hosts written
/// against 1.2. Initializing reseeds the members' starting facts, as it always did.
pub const ScriptSociety = struct {
    core: society_mod.Society,
    world: *World,

    /// Selects a declaration by zero-based source order.
    pub fn init(world: *World, compiled: *const CompiledProgram, index: usize) !ScriptSociety {
        if (index >= compiled.societies.items.len) return error.SocietyNotDeclared;
        return .{ .core = try society_mod.Society.init(world, compiled.societies.items[index].config), .world = world };
    }

    /// Does nothing: `host.tick` has already stepped the society (D-219). Stepping it here too
    /// would run its needs, trades, and justice twice a tick.
    pub fn step(self: *ScriptSociety, vm: *VM) !void {
        if (vm.world != self.world) return error.SocietyWorldMismatch;
    }
};

/// The script's society declared `index`-th in source order, as `host.tick` steps it (D-219).
/// A host reads its chronicle or drives a catalyst through it. Its facts are seeded by
/// `initialize_subsystems` (which `start_script` and `host.tick` call), not here.
pub fn society(vm: *VM, compiled: *const CompiledProgram, index: usize) !*society_mod.Society {
    if (index >= compiled.societies.items.len) return error.SocietyNotDeclared;
    if (vm.societies.items.len < compiled.societies.items.len) {
        vm.societies.clearRetainingCapacity();
        for (compiled.societies.items) |declaration| {
            try vm.societies.append(vm.allocator, try society_mod.Society.configure(vm.world, declaration.config));
        }
    }
    return &vm.societies.items[index];
}

/// Steps every declared society once, after the tick's rules and weaves, where hosts stepped
/// them before D-219, so a society reacts to the same facts it always saw.
fn step_societies(vm: *VM, compiled: *const CompiledProgram) !void {
    if (compiled.societies.items.len == 0) return;
    const sp = vm.spatial orelse return error.SocietyNeedsSpatialSystem;
    _ = try society(vm, compiled, 0);
    for (vm.societies.items) |*s| try s.step(vm.world, sp, vm);
}

/// Seeds script-declared subsystems into a world. Repeated calls preserve restored fact state.
pub fn initialize_subsystems(world: *World, compiled: *const CompiledProgram) !void {
    for (compiled.degradations.items) |declaration| {
        _ = try container_mod.ContainerSystem.init(world, declaration.config);
    }
    for (compiled.grids.items) |declaration| try grid_mod.seed(world, declaration);
    try agency_mod.seed(world, compiled.agendas.items);
    try decision_mod.seed(world, compiled.decisions.items);
    try dilemma_mod.seed(world, compiled.dilemmas.items);
    // A society's starting facts go in once: a restored save already holds them (D-219).
    for (compiled.societies.items) |declaration| {
        if (society_mod.Society.is_seeded(world, declaration.config)) continue;
        const fresh = try society_mod.Society.configure(world, declaration.config);
        try fresh.seed(world, declaration.config);
    }
}

/// One engine lifecycle tick: initialize declared subsystems, step the VM, advance subsystem
/// rules, then re-dispatch weaves queued by scripts (D-029). Hosts should tick through this,
/// never `step_tick` alone, or declared simulation rules and in-script weaves will not run.
pub fn tick(vm: *VM, compiled: *const CompiledProgram) !usize {
    try initialize_subsystems(vm.world, compiled);
    // A duel's deal and tiers go in once, from the game's dice (D-226).
    try vm.deal_duels(compiled);
    // Where each actor stands, as hosts may have moved them between ticks (D-229).
    try update_stands_at(vm);
    // A host may change scene between ticks (a doorway taken after a walk): settle it first,
    // so this tick's handlers already read `Here` for the new scene (D-217).
    try fire_scene_events(vm, compiled);
    try vm.step_tick();
    // Every handler started from here on runs on the next tick (D-270).
    const spawns_after_step = vm.cue_spawns;
    for (compiled.degradations.items) |declaration| {
        const system = try container_mod.ContainerSystem.init(vm.world, declaration.config);
        try system.step(vm.world, vm.spatial);
    }
    // Grid automata run after the VM tick has pruned expired fires and smoke (D-055). Hazard
    // states follow, so scripts react to them on the next tick. Programs without grids skip
    // both, keeping their relation tables unchanged.
    if (compiled.grids.items.len > 0) {
        for (compiled.grids.items) |declaration| try grid_mod.step(vm.world, declaration);
        if (vm.spatial) |sp| try sp.update_grid_hazards(vm.world);
    }
    // Agendas see this tick's facts, cell hazards included (D-056). Pursuers then move, and
    // each interception becomes `Intercepts(Actor, Target, Agenda)`, whose handler runs next
    // tick like any fired cue.
    if (compiled.agendas.items.len > 0) {
        try agency_mod.step(vm.world, vm.spatial, vm.allocator, compiled.agendas.items);
        if (vm.spatial) |sp| {
            var met: [agency_mod.MAX_AGENDAS]agency_mod.Interception = undefined;
            const n = try agency_mod.pursue(vm.world, sp, compiled.agendas.items, &met);
            for (met[0..n]) |m| _ = try vm.fire_cue(compiled, "Intercepts", m.actor, m.target, m.agenda);
        }
    }
    // Movers step after agendas, so an actor an agenda pursues with is left to it (D-278). A
    // chase that caught its target fires `Catches(Actor, Target)`, run next tick.
    if (vm.spatial) |sp| {
        var caught: [mover_mod.MAX_MOVERS]mover_mod.Catch = undefined;
        const n = try mover_mod.step(vm.world, sp, &vm.dice, &caught);
        for (caught[0..n]) |c| _ = try vm.fire_cue(compiled, mover_mod.CATCHES_CUE, c.actor, c.target, null);
    }
    // Layer triggers (P60-02, D-279): a walker whose feet entered a trigger colour this tick
    // fires `Steps(Walker, Prop)`, run next tick. Read after every mover and agenda planned its
    // walk, from the positions this tick's step reached.
    if (compiled.art.layers.len > 0) if (vm.spatial) |sp| {
        var entries: [layers_mod.MAX_STEPS]layers_mod.Entry = undefined;
        const n = try layers_mod.step(vm.world, sp, &compiled.art, &entries);
        for (entries[0..n]) |e| _ = try vm.fire_cue(compiled, layers_mod.STEPS_CUE, e.walker, e.prop, null);
    };
    // Decisions run after agendas, so an arriving actor can decide on the tick it arrives
    // (P44-05). The chosen option's cue runs on the next tick like any fired cue.
    if (compiled.decisions.items.len > 0) {
        const choices = try decision_mod.step(vm.world, compiled.decisions.items, compiled.red_lines.items);
        for (choices.slice()) |choice| {
            const cue_name = vm.world.get_entity_name(choice.cue) orelse continue;
            _ = try vm.fire_cue(compiled, cue_name, choice.actor, choice.option, null);
        }
    }
    // Dilemmas weigh after decisions (P45-03). The tier's line is spoken this tick, as a `say`
    // would be, so `SpeechLog` reads it after the tick; the action's cue runs on the next tick.
    if (compiled.dilemmas.items.len > 0) {
        const outcomes = try dilemma_mod.step(vm.world, vm.spatial, compiled.dilemmas.items);
        for (outcomes.slice()) |outcome| {
            try vm.emitted_cues.append(.{
                .cue_id = SAY_CUE_ID,
                .args = .{ outcome.actor.to_int(), outcome.line.to_int(), 0, 0 },
                .arg_count = 2,
            });
            const cue_name = vm.world.get_entity_name(outcome.cue) orelse continue;
            _ = try vm.fire_cue(compiled, cue_name, outcome.actor, outcome.action, null);
        }
    }
    try step_music_clock(vm, compiled);
    try step_camera(vm, compiled);
    // A screen shake counts down after the camera (P64-04, D-310).
    try shake_mod.step(vm.world);
    try fire_scene_events(vm, compiled);
    const woven = try vm.dispatch_pending_weaves(compiled);
    try update_stands_at(vm);
    try update_faces(vm);
    // Cues a script's `fire` queued this tick; their handlers run on the next (D-223).
    _ = try vm.dispatch_pending_fires(compiled);
    // Paths, routines, and duels a script's `choose path`, `start`, and `duel` asked for this
    // tick (D-225, D-226).
    _ = try vm.dispatch_pending_runs(compiled);
    try step_societies(vm, compiled);
    // A script's branch world steps, closes, or tears after everything else in the tick, as the
    // proofs' hosts stepped it; one `open branch` asked for opens last (D-235).
    try step_branches(vm, compiled);
    vm.queued_handlers = @intCast(vm.cue_spawns - spawns_after_step);
    // Kept facts this tick changed go to the profile (P74-09, D-360).
    if (vm.profile) |p| _ = try p.flush();
    return woven;
}

/// Drains `vm.pending_echoes` into `audio` as `.play_motif` events (P69-02, D-328).
/// Hosts call this right after `tick`; once drained, `vm.pending_echoes` is empty.
pub fn flush_echoes(vm: *VM, compiled: *const CompiledProgram, audio: *audio_mod.AudioBridge) void {
    for (vm.pending_echoes.items) |item| {
        switch (item) {
            .draft => |draft_ent| {
                const notes = compiled.draft_notes_for(vm.world, draft_ent) orelse continue;
                var raw: [draft_mod.DRAFT_LEN]u8 = undefined;
                for (notes, 0..) |n, i| raw[i] = @intFromEnum(n);
                audio.enqueue_motif(raw);
            },
            .notes => |raw| audio.enqueue_motif(raw),
        }
    }
    vm.pending_echoes.clearRetainingCapacity();
}

/// The camera over a wide room (P64-02, D-308), stepped after the walkers so it follows where
/// they stand at the end of the tick. The player is the script's first routine's actor, unless
/// a party switch or `camera follows` named another.
fn step_camera(vm: *VM, compiled: *const CompiledProgram) !void {
    const sp = vm.spatial orelse return;
    const scene = vm.current_scene orelse return;
    // The party member played, once a switch names one; else the script's first actor.
    const player: ?EntityId = camera_mod.player_of(vm.world) orelse if (player_actor(compiled)) |name| vm.world.lookup_entity(name) else null;
    try camera_mod.step(vm.world, sp, scene, compiled.art.room_width(scene), player);
}

/// The world's music clock (P63-02, D-300): the score playing steps one second, takes the
/// armed jump at a mark it passes (P63-03, D-302), and each mark it passes fires
/// `MusicAt(Score, Mark)`, run next tick. A turn game's music runs on its own, so its clock
/// never steps (Q-037); the world still writes which jumps are armed, for the synthesizer.
fn step_music_clock(vm: *VM, compiled: *const CompiledProgram) !void {
    for (compiled.scores.items) |score| {
        if (score.clock.has_marks()) break;
    } else return;
    const playing = display_mod.current_score_entity(vm.world, vm.current_scene);
    var fired = music_clock.Firings{};
    _ = try music_clock.step(vm.world, compiled.scores.items, playing, &fired, compiled.turn_clock);
    // A second may pass marks of two scores: one being left at a mark, or jumped out of, and
    // the next (P63-05, D-304).
    for (fired.slice(), 0..) |m, k| {
        const score = &compiled.scores.items[fired.score_of(k)];
        const name = score.clock.marks[m];
        const mark = vm.world.lookup_entity(name) orelse try vm.world.intern_entity(name);
        const score_id = vm.world.lookup_entity(score.name) orelse try vm.world.intern_entity(score.name);
        _ = try vm.fire_cue(compiled, music_clock.MUSIC_AT_CUE, score_id, mark, null);
    }
}

/// The most extra ticks one turn settles (D-270). A chain of handlers that each `fire` the
/// next answers within the turn up to this depth; past it, the rest wait for the next turn, so
/// a script that fires every tick cannot hold a turn open.
pub const MAX_SETTLE_TICKS: usize = 8;

/// True when a turn game (D-188) has handlers the last `tick` queued for the next one: a
/// `fire`, an `on enter` or `on leave`, an interception or a decision (D-270). A turn host ticks
/// again, up to `MAX_SETTLE_TICKS` times, while this holds, so `fire Surveys(Hero)` after a
/// move describes the new room in the same turn. A realtime game never settles.
pub fn turn_unsettled(vm: *const VM, compiled: *const CompiledProgram) bool {
    return compiled.turn_clock and vm.queued_handlers > 0;
}

/// The most extra ticks one turn runs while `hands off` holds (P59-04, D-274): a scripted beat
/// plays out within the turn that started it, and a beat that never says `hands on` hands the
/// player back the clock after this many.
pub const MAX_HANDS_OFF_TICKS: usize = 240;

/// Whether a turn host ticks again after `settled` extra ticks this turn: while handlers are
/// queued (D-270), up to `MAX_SETTLE_TICKS`, and while `hands off` holds (D-274), up to
/// `MAX_HANDS_OFF_TICKS`. Never once the game is over, and never in a realtime game, whose
/// clock runs on its own. Every turn host's loop asks this.
pub fn settle_more(vm: *const VM, compiled: *const CompiledProgram, settled: usize) bool {
    if (!compiled.turn_clock or game_over(vm.world)) return false;
    if (hands_off(vm.world) and settled < MAX_HANDS_OFF_TICKS) return true;
    return vm.queued_handlers > 0 and settled < MAX_SETTLE_TICKS;
}

/// Engine bookkeeping for `hands off` (D-274) and `game over` (D-275): a fact of the stage's
/// `Scene` entity. A `#` name no script can write, held in the world, so a save, a rewind, and
/// an undo carry it.
pub const HANDS_OFF_RELATION = codegen.HANDS_OFF_RELATION;
pub const GAME_OVER_RELATION = codegen.GAME_OVER_RELATION;

fn flag_holds(world: *const World, name: []const u8) bool {
    const rel = world.lookup_relation(name) orelse return false;
    return world.has_fact(null, rel, null);
}

/// True while a script's `hands off` holds: hosts refuse typed commands, clicks, and buttons.
pub fn hands_off(world: *const World) bool {
    return flag_holds(world, HANDS_OFF_RELATION);
}

/// True once a script has said `game over`: hosts take only an ending choice.
pub fn game_over(world: *const World) bool {
    return flag_holds(world, GAME_OVER_RELATION);
}

/// True when the player may not act: `hands off` or `game over`.
pub fn input_locked(world: *const World) bool {
    return hands_off(world) or game_over(world);
}

/// What a player picks after `game over` (D-275); the host carries it out.
pub const Ending = enum { restart, restore, undo };

/// The ending a typed line picks, by its first word, or null.
pub fn ending_choice(input: []const u8) ?Ending {
    var it = std.mem.tokenizeAny(u8, input, " \t\r\n");
    const word = it.next() orelse return null;
    var lower: [16]u8 = undefined;
    if (word.len > lower.len) return null;
    const w = std.ascii.lowerString(&lower, word);
    if (std.mem.eql(u8, w, "restart")) return .restart;
    if (std.mem.eql(u8, w, "restore")) return .restore;
    if (std.mem.eql(u8, w, "undo")) return .undo;
    return null;
}

/// Whether an `ask` waits for the next typed line (P74-10, D-362). After `game over` a line
/// picks an ending instead, so no ask is said to be open then. A realtime clock holds while
/// this is true.
pub fn asking(world: *const World) bool {
    return !game_over(world) and ask_mod.is_open(world);
}

/// Answers the open ask with a typed line (P74-10, D-362), or null when none is open. The line
/// is trimmed; an empty one, one with a character outside printable ASCII, or one past
/// `ask.MAX_ANSWER` characters asks again with a reason and takes no turn. An answer is stored,
/// the asking routine resumes at the next tick, and the line is a turn.
pub fn answer_ask(vm: *VM, input: []const u8) !?CommandReply {
    if (!asking(vm.world)) return null;
    const open_ask = ask_mod.view(vm.world).?;
    const text = ask_mod.trimmed(input);
    switch (ask_mod.check(text)) {
        .empty => return .{ .text = if (open_ask.prompt.len > 0) open_ask.prompt else null },
        .too_long => return .{ .text = phrase_mod.text(vm.world, .ask_too_long) },
        .not_plain => return .{ .text = phrase_mod.text(vm.world, .ask_plain_text) },
        .ok => {},
    }
    const fiber = (try ask_mod.answer(vm.world, text)) orelse return null;
    vm.resume_asked(fiber);
    return .{ .fired = true, .turn = true };
}

/// A typed line that is only SAVE or RESTORE (any case), for a host that keeps a save slot
/// (P59-07, D-277). A longer line, such as `save the cat`, is the script's to read.
pub const SaveWord = enum { save, restore };

pub fn save_word(input: []const u8) ?SaveWord {
    const word = std.mem.trim(u8, input, " \t\r\n.");
    if (std.ascii.eqlIgnoreCase(word, "save")) return .save;
    if (std.ascii.eqlIgnoreCase(word, "restore")) return .restore;
    return null;
}

/// The prompt a game that is over answers any other line with.
pub fn game_over_prompt(vm: *const VM) []const u8 {
    return phrase_mod.text(vm.world, if (vm.offers_restore) .game_over_prompt else .game_over_prompt_no_saves);
}

/// A whole run as a save holds it (P59-05, D-275), kept in memory for RESTART and UNDO.
pub const RunSnapshot = struct {
    bytes: std.array_list.Managed(u8),
    held: bool = false,

    pub fn init(allocator: std.mem.Allocator) RunSnapshot {
        return .{ .bytes = std.array_list.Managed(u8).init(allocator) };
    }

    pub fn deinit(self: *RunSnapshot) void {
        self.bytes.deinit();
    }

    pub fn record(self: *RunSnapshot, vm: *const VM) !void {
        self.bytes.clearRetainingCapacity();
        var lw = ListWriter.init(&self.bytes);
        _ = try save_mod.write_save_state(self.bytes.allocator, &lw.writer, vm.world, vm.spatial, vm, .{});
        self.held = true;
    }

    /// Restores the run recorded last; false when none is held.
    pub fn restore(self: *const RunSnapshot, vm: *VM) !bool {
        if (!self.held) return false;
        var stream: std.Io.Reader = .fixed(self.bytes.items);
        _ = try save_mod.read_save_state(self.bytes.allocator, &stream, vm.world, vm.spatial, vm);
        vm.queued_handlers = 0;
        return true;
    }
};

/// What a host keeps to carry out RESTART and UNDO after `game over` (P59-05, D-275): the run
/// as play began, and the run before the last turn, one turn deep as the classic parser games
/// kept it. RESTORE is the host's own load, since only a host knows where its saves are.
pub const Endings = struct {
    start: RunSnapshot,
    turn: RunSnapshot,

    pub fn init(allocator: std.mem.Allocator) Endings {
        return .{ .start = RunSnapshot.init(allocator), .turn = RunSnapshot.init(allocator) };
    }

    pub fn deinit(self: *Endings) void {
        self.start.deinit();
        self.turn.deinit();
    }

    /// Records the run as play begins; call once the opening has settled.
    pub fn begin(self: *Endings, vm: *const VM) !void {
        try self.start.record(vm);
        self.turn.held = false;
    }

    /// Carries out RESTART or UNDO and returns the line to show; null for RESTORE, which the
    /// host carries out itself.
    pub fn carry_out(self: *Endings, vm: *VM, ending: Ending) !?[]const u8 {
        switch (ending) {
            .restart => {
                _ = try self.start.restore(vm);
                self.turn.held = false;
                return "";
            },
            .undo => {
                if (!try self.turn.restore(vm)) return phrase_mod.text(vm.world, .no_undo);
                self.turn.held = false;
                return phrase_mod.text(vm.world, .undone);
            },
            .restore => return null,
        }
    }
};

fn fire_restarted(vm: *VM, compiled: *const CompiledProgram, actor: EntityId) !void {
    _ = try vm.fire_cue(compiled, RESTARTED_CUE, actor, null, null);
}

/// The menu's Restart (P76-02, D-384): what RESTART does after `game over`, at any time. The
/// host redraws and starts its timeline again, as it does after a typed RESTART.
pub fn restart_run(vm: *VM, compiled: *const CompiledProgram, endings: *Endings, actor: EntityId) !void {
    _ = try endings.carry_out(vm, .restart);
    try fire_restarted(vm, compiled, actor);
}

/// What the script's `game over` said (P76-07, D-390), for the ending card; read on the tick
/// that ended the game. Null while the game goes on.
pub fn ending_text(world: *const World, lines: []const SpeechLine) ?[]const u8 {
    if (!game_over(world)) return null;
    // `game over` halts its handler after saying its text as the stage, so its line is the last
    // the stage says unless another handler narrates in the same tick.
    var i = lines.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, lines[i].speaker, "Scene")) return lines[i].text;
    }
    return "";
}

/// What the game menu reads from the game (P76-02, D-384); a host calls it before each event
/// and draw. `program` is null for a host that runs no script.
pub fn sync_menu(menu: *@import("display/menu.zig").GameMenu, world: *const World, program: ?*const CompiledProgram, player: EntityId) void {
    menu.world = world;
    menu.over = game_over(world);
    const p = program orelse return;
    menu.turns = p.turn_clock;
    menu.buttons = p.buttons.items;
    menu.unseen = player_unseen(p, player);
}

/// `run_command` for a host that offers RESTART and UNDO (P59-05, D-275): records the run
/// before a line that may take a turn, and carries out RESTART and UNDO itself, leaving
/// `reply.ending` set so the host can redraw (and, for RESTORE, load).
pub fn run_turn(
    vm: *VM,
    compiled: *const CompiledProgram,
    interp: *command_mod.Interpreter,
    endings: *Endings,
    actor: EntityId,
    input: []const u8,
    buf: []u8,
) !CommandReply {
    // An answer to an ask is a turn UNDO returns to, even under `hands off` (P74-10, D-362).
    if (asking(vm.world) or !input_locked(vm.world)) try endings.turn.record(vm);
    var reply = try run_command(vm, compiled, interp, actor, input, buf);
    if (reply.ending) |ending| {
        if (try endings.carry_out(vm, ending)) |text| {
            reply.text = if (text.len == 0) null else text;
            if (ending == .restart) try fire_restarted(vm, compiled, actor);
        } else if (!vm.offers_restore) {
            // RESTORE where the host keeps no saves asks again (D-275).
            reply.ending = null;
            reply.text = game_over_prompt(vm);
        }
    }
    return reply;
}

/// The engine's countdown for an open branch, a property of its name in the branch world:
/// `BranchTicksLeft(<Branch>, <N>)` (P50-13, D-235). Hosts draw it; scripts may read it.
pub const BRANCH_TICKS_LEFT_RELATION = "BranchTicksLeft";
/// Written in the real world when a branch tears: `BranchExpired(<Branch>)` (D-235).
pub const BRANCH_EXPIRED_RELATION = "BranchExpired";
/// Fired in the real world after a branch closes: `BranchResolves(<Branch>)` (D-235).
pub const BRANCH_RESOLVES_CUE = "BranchResolves";
/// Fired in the real world after a branch tears: `BranchExpires(<Branch>)` (D-235).
pub const BRANCH_EXPIRES_CUE = "BranchExpires";
/// Fired after RESTART has put the run back at the start of play: `Restarted(<Player>)`
/// (P74-22, D-371). The opening does not run again, so kept facts stay as they are; this is
/// where a script does what differs on a new run.
pub const RESTARTED_CUE = "Restarted";
/// The most facts one branch's `keep` lines copy back (D-235).
const MAX_KEPT_FACTS: usize = 32;

/// The VM's hypervisor, created and owned by the VM when its host attached none (D-235).
fn branch_hypervisor(vm: *VM) !*TemporalHypervisor {
    if (vm.hypervisor) |hv| return hv;
    const hv = try vm.allocator.create(TemporalHypervisor);
    hv.* = TemporalHypervisor.init(vm.allocator, vm.world);
    // A branch's seed is mixed from the run's seed (D-184); a host that attached its own
    // hypervisor set this when it seeded the run, and the run's generator is the truth here.
    hv.run_seed = vm.dice.seed;
    vm.hypervisor = hv;
    vm.owns_hypervisor = true;
    return hv;
}

/// One `keep` match, with its names copied out of the branch: the branch arena is freed when
/// the loop closes, so nothing may point into it after that moment (D-235).
const KeptFact = struct {
    relation: world_mod.RelationKind,
    object_or_value: u32,
    subject_at: usize,
    subject_len: usize,
    /// The object's name when the relation holds entities: an entity the branch interned since
    /// the fork has an id the real world has never seen, so the name is what travels.
    object_at: usize = 0,
    object_len: usize = 0,
};

/// Writes a closed branch's `keep` matches into the real world, by name (D-235). The branch
/// shares the primary's ids for everything that existed when it forked, but an entity it
/// interned since (a line it said, a name it made) does not, so copying that id raw would
/// write a fact about whatever the primary holds there instead.
fn copy_kept_facts(primary: *World, names: []const u8, kept: []const KeptFact) !void {
    for (kept) |f| {
        const subject = try primary.intern_entity(names[f.subject_at..][0..f.subject_len]);
        const object: u32 = if (f.object_len > 0)
            (try primary.intern_entity(names[f.object_at..][0..f.object_len])).to_int()
        else
            f.object_or_value;
        try primary.remember(subject, f.relation, object, 0);
    }
}

/// The script branch now open: the one whose countdown the branch world keeps. The branch
/// world itself is snapshot state, so a rewind or a load finds it without host bookkeeping.
pub fn open_branch(vm: *const VM, compiled: *const CompiledProgram) ?hypervisor_mod.Branch {
    const hv = vm.hypervisor orelse return null;
    if (!hv.branch_active) return null;
    const branch_world = &(hv.branch_world orelse return null);
    const rel = branch_world.lookup_relation(BRANCH_TICKS_LEFT_RELATION) orelse return null;
    for (compiled.branches.items) |b| if (branch_world.has_fact(b.name, rel, null)) return b;
    return null;
}

fn set_ticks_left(world: *World, branch: EntityId, ticks: u64) !void {
    const rel = try world.intern_relation_kind(BRANCH_TICKS_LEFT_RELATION, .property, .number);
    try world.remember(branch, rel, @intCast(@min(ticks, std.math.maxInt(u32))), 0);
}

/// Opens, steps, and closes a script's branch world (P50-13, D-235). While a branch is open the
/// VM runs in it (`vm.world`); when the loop closes the hypervisor writes the keystone and the
/// `carry` facts into the real world, this copies back what the `keep` lines match, and
/// `BranchResolves` fires there; when the budget runs out, `BranchExpired` is written and
/// `BranchExpires` fires. A second `open branch` while one is open does nothing.
fn step_branches(vm: *VM, compiled: *const CompiledProgram) !void {
    if (compiled.branches.items.len == 0) return;
    if (open_branch(vm, compiled)) |b| {
        const hv = vm.hypervisor.?;
        const branch_world = hv.active_world();
        // The branch is gone once it collapses, so what `keep` matches, and the names those
        // matches need, are gathered first.
        var names = std.array_list.Managed(u8).init(vm.allocator);
        defer names.deinit();
        var kept: [MAX_KEPT_FACTS]KeptFact = undefined;
        var kept_len: usize = 0;
        for (b.keep[0..b.keep_len]) |pattern| {
            const rel: world_mod.RelationKind = @enumFromInt(pattern.relation);
            const entity_object = branch_world.object_kind(rel) == .entity;
            var q = branch_world.query(if (pattern.any_subject) null else EntityId.from_int(pattern.subject), rel, if (pattern.any_object) null else pattern.object);
            while (q.next()) |row| {
                if (kept_len == kept.len) break;
                const subject_name = branch_world.get_entity_name(row.subject) orelse continue;
                var fact = KeptFact{
                    .relation = rel,
                    .object_or_value = row.object_or_value,
                    .subject_at = names.items.len,
                    .subject_len = subject_name.len,
                };
                try names.appendSlice(subject_name);
                if (entity_object) if (branch_world.get_entity_name(EntityId.from_int(row.object_or_value))) |object_name| {
                    fact.object_at = names.items.len;
                    fact.object_len = object_name.len;
                    try names.appendSlice(object_name);
                };
                kept[kept_len] = fact;
                kept_len += 1;
            }
        }
        // The real world sat still while the branch ran; when the branch goes it takes up the
        // branch's clock, so a host's timeline never runs backwards (D-071).
        const branch_clock = branch_world.current_tick;
        // `VM.step_tick` stepped the branch arena earlier in this tick; settling it here must
        // not advance it again (D-235).
        switch (try hv.step_tick_after_world(vm.spatial)) {
            .loop_resolved => {
                vm.world = hv.primary_world;
                vm.branch_dice = null;
                vm.world.current_tick = @max(vm.world.current_tick, branch_clock);
                try copy_kept_facts(vm.world, names.items, kept[0..kept_len]);
                _ = try vm.fire_cue(compiled, BRANCH_RESOLVES_CUE, b.name, null, null);
            },
            .budget_expired => {
                vm.world = hv.primary_world;
                vm.branch_dice = null;
                vm.world.current_tick = @max(vm.world.current_tick, branch_clock);
                const rel = try vm.world.intern_relation(BRANCH_EXPIRED_RELATION, .set);
                try vm.world.remember(b.name, rel, 0, 0);
                _ = try vm.fire_cue(compiled, BRANCH_EXPIRES_CUE, b.name, null, null);
            },
            else => {
                try set_ticks_left(hv.active_world(), b.name, hv.ticks_remaining());
                // A branch's rolls never move the present's (D-184).
                vm.branch_dice = hv.active_dice();
            },
        }
    }
    const name = vm.pending_branch orelse return;
    vm.pending_branch = null;
    const b = for (compiled.branches.items) |candidate| {
        if (candidate.name == name) break candidate;
    } else return;
    const hv = try branch_hypervisor(vm);
    if (hv.branch_active) return;
    hv.primary_world = vm.world;
    // Interned before the fork, so the real world and the branch share the relation ids.
    _ = try vm.world.intern_relation_kind(BRANCH_TICKS_LEFT_RELATION, .property, .number);
    hv.dream_residue_facts.clearRetainingCapacity();
    for (b.carry[0..b.carry_len]) |f| try hv.add_dream_residue(.{ .subject = EntityId.from_int(f.subject), .relation = @enumFromInt(f.relation), .object_or_value = f.object });
    _ = try hv.fork_branch(b.ticks, b.receiver, b.keystone);
    if (vm.spatial) |sp| {
        if (vm.world.get_entity_name(b.mark)) |mark| if (sp.graph.find_waypoint_in_room(b.scene, mark)) |wp| hv.set_convergence_target(wp);
    }
    vm.world = hv.active_world();
    vm.branch_dice = hv.active_dice();
    try set_ticks_left(vm.world, b.name, b.ticks);
}

/// The relation the engine keeps for where each actor stands at rest (D-229).
pub const STANDS_AT_RELATION = "StandsAt";

/// Keeps one `StandsAt(<Actor>, <Mark>)` fact for each actor standing on a mark, and none for
/// one walking (P50-16, D-229). Only for a script that reads `StandsAt` and has not declared its
/// own (D-180), so every other game's facts are unchanged.
fn update_stands_at(vm: *VM) !void {
    const rel = vm.world.lookup_relation(STANDS_AT_RELATION) orelse return;
    if (!reserved_mod.engine_may_use(vm.world, STANDS_AT_RELATION)) return;
    const sp = vm.spatial orelse return;
    var it = sp.agents.iterator();
    while (it.next()) |entry| {
        const actor = entry.key_ptr.*;
        const agent = entry.value_ptr;
        // Resting on a walk area's spot off the marks is standing on none (D-282).
        const want: ?EntityId = if (agent.is_moving or !sp.on_mark(agent)) null else if (sp.graph.get_waypoint(agent.current_wp)) |wp| vm.world.lookup_entity(wp.name) else null;
        const have: ?u32 = blk: {
            var q = vm.world.query(actor, rel, null);
            break :blk if (q.next()) |fact| fact.object_or_value else null;
        };
        if (want != null and have != null and have.? == want.?.to_int()) continue;
        if (have != null) _ = vm.world.forget(actor, rel, null);
        if (want) |mark| try vm.world.remember(actor, rel, mark.to_int(), 0);
    }
}

/// Keeps `Faces(<Actor>, <Direction>)` for walking people and for this tick's `face` lines
/// (P60-04, D-281). Only for a program that interned `Faces`; see `facing.zig`.
fn update_faces(vm: *VM) !void {
    const sp = vm.spatial orelse return;
    var turns: [facing_mod.MAX_WALKERS]facing_mod.Turn = undefined;
    var n: usize = 0;
    for (vm.emitted_cues.items) |cue| {
        if (cue.cue_id != facing_mod.FACE_CUE_ID or cue.arg_count != 2 or n == turns.len) continue;
        turns[n] = .{ .actor = EntityId.from_int(cue.args[0]), .target = EntityId.from_int(cue.args[1]) };
        n += 1;
    }
    try facing_mod.step(vm.world, sp, turns[0..n]);
}

/// The relation the engine keeps for scenes the player has left (D-216).
pub const VISITED_RELATION = "Visited";
/// The relation the engine keeps for the scene on stage: one fact at a time (D-217).
pub const HERE_RELATION = "Here";

/// After a scene change, fires `LeavesScene` for the scene left and `EntersScene` for the
/// scene entered, whose handlers run on the next tick, leave first (D-216). The scene left is
/// remembered as `Visited`, so an `on enter` handler's `if not Visited(<Scene>)` means a first
/// visit. Only for a script that reads `Visited` and has not declared its own (D-180), so every
/// other game's facts are unchanged.
fn fire_scene_events(vm: *VM, compiled: *const CompiledProgram) !void {
    if (!vm.scene_changed) return;
    const left = vm.scene_left;
    const entered = vm.scene_entered;
    vm.scene_changed = false;
    vm.scene_left = null;
    vm.scene_entered = .none;
    if (left) |l| if (l == entered) return;
    // `Here` moves with the stage (D-217), before any handler runs, so a leave or enter
    // handler already reads the scene now on stage. A region moves only at its edge: walking
    // between two of its rooms neither leaves nor enters it (P59-03, D-273).
    if (vm.world.lookup_relation(HERE_RELATION)) |here| {
        if (reserved_mod.engine_may_use(vm.world, HERE_RELATION)) {
            if (left) |l| _ = vm.world.forget(l, here, 0);
            for (compiled.regions.items) |rg| if (region_left(rg, left, entered)) {
                _ = vm.world.forget(rg.entity, here, 0);
            };
            for (compiled.regions.items) |rg| if (region_entered(rg, left, entered)) {
                try vm.world.remember(rg.entity, here, 0, 0);
            };
            if (entered != .none) try vm.world.remember(entered, here, 0, 0);
        }
    }
    // Handlers queue nested: the room's leave, its regions' leaves, the new regions' enters,
    // then the new room's enter.
    if (left) |l| {
        _ = try vm.fire_cue(compiled, parser_mod.SCENE_LEAVE_CUE, l, null, null);
        if (vm.world.lookup_relation(VISITED_RELATION)) |visited| {
            if (reserved_mod.engine_may_use(vm.world, VISITED_RELATION)) try vm.world.remember(l, visited, 0, 0);
        }
    }
    for (compiled.regions.items) |rg| if (region_left(rg, left, entered)) {
        _ = try vm.fire_cue(compiled, parser_mod.SCENE_LEAVE_CUE, rg.entity, null, null);
    };
    for (compiled.regions.items) |rg| if (region_entered(rg, left, entered)) {
        _ = try vm.fire_cue(compiled, parser_mod.SCENE_ENTER_CUE, rg.entity, null, null);
    };
    if (entered != .none) _ = try vm.fire_cue(compiled, parser_mod.SCENE_ENTER_CUE, entered, null, null);
}

fn region_left(rg: codegen.Region, left: ?EntityId, entered: EntityId) bool {
    const l = left orelse return false;
    return rg.holds(l) and !(entered != .none and rg.holds(entered));
}

fn region_entered(rg: codegen.Region, left: ?EntityId, entered: EntityId) bool {
    if (entered == .none or !rg.holds(entered)) return false;
    return if (left) |l| !rg.holds(l) else true;
}

/// Fires a room hook (`BeforeAct`, `AfterAct`, `NotHere`) for the most specific handler that
/// matches: the room with the target, the room alone, then each region holding the room in
/// source order, with the target and alone (P59-03, D-273). True when one fired.
fn fire_room_hook(vm: *VM, compiled: *const CompiledProgram, cue: []const u8, actor: EntityId, room: EntityId, target: ?EntityId) !bool {
    if (target != null and (try vm.fire_cue(compiled, cue, actor, room, target)) != null) return true;
    if ((try vm.fire_cue(compiled, cue, actor, room, null)) != null) return true;
    for (compiled.regions.items) |rg| if (rg.holds(room)) {
        if (target != null and (try vm.fire_cue(compiled, cue, actor, rg.entity, target)) != null) return true;
        if ((try vm.fire_cue(compiled, cue, actor, rg.entity, null)) != null) return true;
    };
    return false;
}

/// Whether some handler would answer a room hook in `room` or one of its regions.
fn room_hook_matches(world: *const World, compiled: *const CompiledProgram, cue: []const u8, actor: EntityId, room: EntityId, target: ?EntityId) bool {
    if (compiled.select_cue_match(world, cue, actor, room, target) != null or
        compiled.select_cue_match(world, cue, actor, room, null) != null) return true;
    for (compiled.regions.items) |rg| if (rg.holds(room)) {
        if (compiled.select_cue_match(world, cue, actor, rg.entity, target) != null or
            compiled.select_cue_match(world, cue, actor, rg.entity, null) != null) return true;
    };
    return false;
}

/// What a typed line did (P26-02, D-057). `text` is a reply to show now; when `fired` is set,
/// the cue's handler speaks after the next tick, like any fired cue.
pub const CommandReply = struct {
    text: ?[]const u8 = null,
    fired: bool = false,
    walking: bool = false,
    /// The parser resolved the line to an action, so it takes a turn under a turn clock
    /// (D-188), whether or not a handler answered; a refusal takes none.
    turn: bool = false,
    /// After `game over`, the ending the line picked; the host carries it out (D-275).
    ending: ?Ending = null,
};

/// Interprets one typed line for `actor` and dispatches it: `interpret_command` then
/// `dispatch_command`. Hosts that must check a command before it runs (a proof whose actions
/// depend on where the actor stands) call the two halves themselves.
pub fn run_command(
    vm: *VM,
    compiled: *const CompiledProgram,
    interp: *command_mod.Interpreter,
    actor: EntityId,
    input: []const u8,
    buf: []u8,
) !CommandReply {
    // A game that is over takes only an ending; a scripted beat takes nothing (D-274, D-275).
    if (game_over(vm.world)) {
        if (ending_choice(input)) |ending| return .{ .ending = ending };
        return .{ .text = game_over_prompt(vm) };
    }
    // An open ask takes the line ahead of every command, `hands off` included (P74-10, D-362).
    if (try answer_ask(vm, input)) |reply| return reply;
    if (hands_off(vm.world)) return .{ .text = phrase_mod.text(vm.world, .hands_off) };
    if (std.mem.trim(u8, input, " \t\r\n").len == 0) {
        if ((try vm.fire_cue(compiled, "Continues", actor, null, null)) != null) return .{ .turn = true };
        return .{};
    }
    return switch (interpret_command(vm, compiled, interp, actor, input, buf)) {
        .reply => |text| .{ .text = text },
        .command => |command| blk: {
            var reply = try dispatch_command(vm, compiled, actor, command);
            reply.turn = true;
            break :blk reply;
        },
    };
}

pub const Interpreted = union(enum) {
    /// Show this and do nothing else (an empty line gives an empty reply).
    reply: ?[]const u8,
    command: command_mod.Command,
};

/// Value axes are words the player can say anywhere, though they are not things in a room.
fn include_values(world: *const World, compiled: *const CompiledProgram, scope: *command_mod.Scope, actor: EntityId) void {
    for (compiled.axes.items) |axis| {
        const name = (world.get_relation_meta(axis.relation) orelse continue).name;
        if (world.lookup_entity(name)) |entity| scope.include(entity, actor);
    }
}

fn command_room(vm: *VM, actor: EntityId) ?EntityId {
    var room: ?EntityId = vm.current_scene;
    if (vm.spatial) |sp| {
        if (sp.get_current_waypoint(actor)) |wp| {
            if (sp.graph.get_waypoint(wp)) |w| room = w.room;
        }
    }
    return room;
}

/// Interprets one typed line (P26-02, D-057). Nouns resolve in the actor's room (its
/// waypoint's room, else the VM's current scene) and its holdings.
pub fn interpret_command(
    vm: *VM,
    compiled: *const CompiledProgram,
    interp: *command_mod.Interpreter,
    actor: EntityId,
    input: []const u8,
    buf: []u8,
) Interpreted {
    const world = vm.world;
    if (game_over(world)) return .{ .reply = game_over_prompt(vm) };
    if (hands_off(world)) return .{ .reply = phrase_mod.text(world, .hands_off) };
    if (interpret_spell_line(vm, compiled, actor, input, buf)) |spelled| return spelled;
    const room = command_room(vm, actor);
    const frames = command_mod.FrameList.build(compiled.commands.items);
    var scope = command_mod.Scope.gather(world, vm.spatial, room, actor);
    include_values(world, compiled, &scope, actor);
    interp.sync_holdings(world, actor);
    const outcome = interp.interpret(world, compiled.aliases.items, frames.slice(), &scope, input);
    return switch (outcome) {
        .command => |c| .{ .command = c },
        .not_here, .unknown_word => blk: {
            if (room) |r| {
                if (command_mod.find_absent_target(world, vm.spatial, compiled.aliases.items, frames.slice(), &scope, input)) |target| {
                    if (room_hook_matches(world, compiled, "NotHere", actor, r, target)) {
                        break :blk .{ .command = .{ .cue = "NotHere", .a = r, .b = target } };
                    }
                }
            }
            break :blk .{ .reply = outcome.message(world, buf) };
        },
        else => .{ .reply = outcome.message(world, buf) },
    };
}

/// Presents `evidence` to `person` for `actor` (P44-03). The engine records `Presented(person,
/// evidence)` before dispatching, so rules and readouts observe every presentation as World
/// state even when no handler answers. The script's `Presents(actor, person, evidence)` handler
/// decides what the character reveals, with `Knows`/`Believes`/`Rejects` naming what they know.
/// The parameters take evidence before person, the reverse of the cue's target order.
/// Returns whether a handler answered.
pub fn present(
    vm: *VM,
    compiled: *const CompiledProgram,
    actor: EntityId,
    evidence: EntityId,
    person: EntityId,
) !bool {
    const presented = try vm.world.intern_relation_kind("Presented", .set, .entity);
    try vm.world.remember(person, presented, evidence.to_int(), 0);
    return (try vm.fire_cue(compiled, "Presents", actor, person, evidence)) != null;
}

pub const AppealOutcome = enum { made, unknown_value, no_dilemma };

/// Appeals to `person`'s value on the axis `value` names, for `actor` (P45-05, D-149). The actor
/// must know that value (`Knows(actor, "<Axis> of <person>")`, `Rejects` overriding); an appeal
/// to an unknown value is refused and changes nothing. An accepted appeal is recorded for the
/// next weighing of the person's dilemma that lists it, adds the history fact
/// `Appealed(person, value)` a goal can name, and fires `Appeals(actor, person, value)`.
pub fn appeal(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, person: EntityId, value: EntityId) !AppealOutcome {
    const world = vm.world;
    const axis = value_mod.axis_of_entity(world, value) orelse return .no_dilemma;
    const dilemma_entity = dilemma_mod.appeal_target(world, compiled.dilemmas.items, person, value) orelse return .no_dilemma;
    var buf: [128]u8 = undefined;
    const name = value_mod.known_value_name(world, axis, person, &buf) catch return .unknown_value;
    const known = world.lookup_entity(name) orelse return .unknown_value;
    if (!hint_mod.knows(world, actor, known)) return .unknown_value;
    try dilemma_mod.record_appeal(world, dilemma_entity, value);
    try world.remember(person, try world.intern_relation_kind("Appealed", .set, .entity), value.to_int(), 0);
    _ = try vm.fire_cue(compiled, "Appeals", actor, person, value);
    return .made;
}

/// The person a typed `appeal to <value>` addresses: the first dilemma actor in the speaker's
/// room whose open dilemma lists an appeal to that value.
fn appeal_person(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, value: EntityId) ?EntityId {
    const room = command_room(vm, actor);
    for (compiled.dilemmas.items) |decl| {
        const person = decl.dilemma.actor;
        if (dilemma_mod.appeal_target(vm.world, compiled.dilemmas.items, person, value) == null) continue;
        if (vm.spatial) |sp| {
            const wp = sp.get_current_waypoint(person) orelse continue;
            const here = (sp.graph.get_waypoint(wp) orelse continue).room;
            if (room != null and here != room.?) continue;
        }
        return person;
    }
    return null;
}

/// Casts a spell for `caster` (P44-04). The spell's words are checked against what the caster
/// knows, and only an accepted combination fires the cue named after the spell, with the caster
/// and `target` as its arguments. A refused combination changes nothing, so a fizzle cannot
/// leak state the player has not earned. The text is matched against the book's spell names
/// ignoring ASCII case; the name of the first book is the one a script declares.
pub fn cast(
    vm: *VM,
    compiled: *const CompiledProgram,
    caster: EntityId,
    name: []const u8,
    target: EntityId,
) !spell_mod.Outcome {
    const book = spellbook(compiled) orelse return .{ .refused = .no_such_spell };
    const spell = spell_mod.named_text(book, vm.world, name) orelse return .{ .refused = .no_such_spell };
    return dispatch_spell(vm, compiled, caster, spell, target);
}

/// Combines three words for `caster` (P44-04), for a host that lets the player build a phrase
/// instead of naming a spell. The refusal and dispatch rules match `cast`.
pub fn combine(
    vm: *VM,
    compiled: *const CompiledProgram,
    caster: EntityId,
    power: EntityId,
    element: EntityId,
    form: EntityId,
    target: EntityId,
) !spell_mod.Outcome {
    const book = spellbook(compiled) orelse return .{ .refused = .no_such_spell };
    const spell = spell_mod.resolve(book, power, element, form) orelse return .{ .refused = .no_such_spell };
    return dispatch_spell(vm, compiled, caster, spell, target);
}

/// Returns the hint for `actor` at `tier` (or the highest authored tier below `tier` when no
/// tier matches directly), writing generated text into `buf` (P48-19, D-176). Returns null when
/// every need of every declared goal holds or no goal is declared.
pub fn hint(
    world: *const World,
    compiled: *const CompiledProgram,
    actor: EntityId,
    tier: hint_mod.Tier,
    buf: []u8,
) !?hint_mod.Hint {
    return hint_mod.query(compiled.goals.items, world, actor, tier, buf);
}

/// Reports a declared decision's current stage and chosen option (`Chose(decision, option)`),
/// read from World facts (P48-19, D-176). `stage` is null before seeding or for another entity.
pub fn decision(world: *const World, entity: EntityId) decision_mod.Status {
    return .{
        .stage = decision_mod.stage_of(world, entity),
        .chosen = decision_mod.chosen(world, entity),
    };
}

/// Reports a declared dilemma's current stage and chosen outcome (`Chose(dilemma, action)`),
/// read from World facts (P48-19, D-176). `stage` is null before seeding or for another entity.
pub fn dilemma(world: *const World, entity: EntityId) dilemma_mod.Status {
    return .{
        .stage = dilemma_mod.stage_of(world, entity),
        .outcome = dilemma_mod.chosen(world, entity),
    };
}

/// Reports `character`'s value on `axis` and whether `observer` knows `<Axis> of <character>`
/// (`Knows` or `Believes`, with `Rejects` overriding) (P48-19, D-176). When `axis` is not a
/// declared value axis or `character` holds no value on it, `value` is null.
pub fn known_value(
    world: *const World,
    observer: EntityId,
    character: EntityId,
    axis: EntityId,
) value_mod.KnownValue {
    const relation = value_mod.axis_of_entity(world, axis) orelse return .{};
    const raw = world.get_property(character, relation);
    const val: ?i32 = if (raw) |r| @bitCast(r) else null;
    var known = false;
    if (observer != .none) {
        var buf: [128]u8 = undefined;
        if (value_mod.known_value_name(world, relation, character, &buf)) |name| {
            if (world.lookup_entity(name)) |entry| known = hint_mod.knows(world, observer, entry);
        } else |_| {}
    }
    return .{ .known = known, .value = val };
}

fn spellbook(compiled: *const CompiledProgram) ?*const spell_mod.Book {
    if (compiled.spellbooks.items.len == 0) return null;
    return &compiled.spellbooks.items[0].book;
}

/// Action ids of the spellbook's word menu (D-231). The top bit tags the menu, bits 24 to 25
/// hold the stage just answered (0 steps back), and the low three bytes the chosen words'
/// indexes in the book plus one, so the menu keeps no state outside the offer itself, which
/// is World facts and so survives a save and a rewind.
const SPELL_MENU_TAG: u32 = 0x8000_0000;

fn spell_action(stage: u32, p: u32, e: u32, f: u32) u32 {
    return SPELL_MENU_TAG | (stage << 24) | (p << 16) | (e << 8) | f;
}

/// What USE or TALK on the spellbook's prop did, or what a menu answer did (D-231).
pub const SpellMenu = union(enum) {
    /// The next step of the menu is open.
    opened,
    /// A full triple named a spell the caster knows: its cue fired at the prop, and the host
    /// takes the tick that answers it.
    cast,
    /// The caster stepped back; the menu is closed.
    closed,
    /// Show this; nothing changed.
    reply: []const u8,
};

fn spell_word_name(world: *const World, entity: EntityId, buf: []u8) []const u8 {
    return @import("display/dialogue_panel.zig").entity_name(world, entity, buf) orelse phrase_mod.text(world, .thing_fallback);
}

/// Opens the word menu's step for `kind` (power, element, form), offering the words of that
/// kind the caster knows, in the book's order, and a way to step back.
fn open_spell_step(vm: *VM, compiled: *const CompiledProgram, caster: EntityId, kind: spell_mod.Kind, p: u32, e: u32, buf: []u8) !SpellMenu {
    const book = spellbook(compiled) orelse return .{ .reply = phrase_mod.text(vm.world, .nothing_happens) };
    const world = vm.world;
    var choices: [dialogue_mod.MAX_CHOICES]dialogue_mod.Choice = undefined;
    var names: [dialogue_mod.MAX_CHOICES][64]u8 = undefined;
    var n: usize = 0;
    for (book.words, 0..) |word, i| {
        if (word.kind != kind or !spell_mod.knows(world, caster, word.entity)) continue;
        if (n + 1 >= choices.len) break;
        const index: u32 = @intCast(i + 1);
        const action = switch (kind) {
            .power => spell_action(1, index, 0, 0),
            .element => spell_action(2, p, index, 0),
            .form => spell_action(3, p, e, index),
        };
        choices[n] = .{ .text = spell_word_name(world, word.entity, &names[n]), .action = action };
        n += 1;
    }
    if (n == 0) {
        var who: [64]u8 = undefined;
        const caster_name = spell_word_name(world, caster, &who);
        return .{ .reply = phrase_mod.render(world, .spell_no_words, &.{.{ .slot = "caster", .value = caster_name }}, buf) catch phrase_mod.text(world, .nothing_happens) };
    }
    choices[n] = .{ .text = phrase_mod.text(world, .spell_step_back), .action = spell_action(0, 0, 0, 0) };
    n += 1;
    var pn: [64]u8 = undefined;
    var en: [64]u8 = undefined;
    const power_name = if (p > 0) spell_word_name(world, book.words[p - 1].entity, &pn) else "";
    const element_name = if (e > 0) spell_word_name(world, book.words[e - 1].entity, &en) else "";
    var prompt_buf: [160]u8 = undefined;
    const prompt = phrase_mod.render(world, switch (kind) {
        .power => .spell_power,
        .element => .spell_element,
        .form => .spell_form,
    }, &.{ .{ .slot = "power", .value = power_name }, .{ .slot = "element", .value = element_name } }, &prompt_buf) catch "";
    _ = try vm.open_generated_dialogue(compiled.spell_prop, prompt, choices[0..n]);
    return .opened;
}

/// Opens the spellbook's word menu when `cue` is `Uses` or `TalksTo` on the book's `at` prop
/// (D-231): power, then element, then form, each offering the words the caster knows. Null
/// when the action is not one the menu answers, so the host fires the cue as usual. The cue
/// does not fire when the menu answers.
pub fn offer_spell_menu(vm: *VM, compiled: *const CompiledProgram, caster: EntityId, cue: []const u8, target: ?EntityId, buf: []u8) !?SpellMenu {
    if (compiled.spell_prop == .none or target == null or target.? != compiled.spell_prop) return null;
    if (!std.mem.eql(u8, cue, "Uses") and !std.mem.eql(u8, cue, "TalksTo")) return null;
    if (spellbook(compiled) == null) return null;
    return try open_spell_step(vm, compiled, caster, .power, 0, 0, buf);
}

/// Answers the word menu with the selection the host took from `VM.choose` (D-231). Null when
/// the selection is not the menu's. The last step combines the three words at the prop.
pub fn answer_spell_menu(vm: *VM, compiled: *const CompiledProgram, caster: EntityId, selection: dialogue_mod.Selection, buf: []u8) !?SpellMenu {
    if (compiled.spell_prop == .none or selection.speaker != compiled.spell_prop) return null;
    if (selection.is_scripted() or selection.action & SPELL_MENU_TAG == 0) return null;
    const book = spellbook(compiled) orelse return null;
    const stage = (selection.action >> 24) & 0x3;
    const p = (selection.action >> 16) & 0xFF;
    const e = (selection.action >> 8) & 0xFF;
    const f = selection.action & 0xFF;
    // Untrusted: an offer read back from a save names words the book has.
    for ([_]u32{ p, e, f }) |index| if (index > book.words.len) return .closed;
    return switch (stage) {
        0 => .closed,
        1 => try open_spell_step(vm, compiled, caster, .element, p, 0, buf),
        2 => try open_spell_step(vm, compiled, caster, .form, p, e, buf),
        else => blk: {
            if (p == 0 or e == 0 or f == 0) break :blk .closed;
            const words = [3]EntityId{ book.words[p - 1].entity, book.words[e - 1].entity, book.words[f - 1].entity };
            switch (try combine(vm, compiled, caster, words[0], words[1], words[2], compiled.spell_prop)) {
                .cast => break :blk .cast,
                .refused => {
                    var names: [3][64]u8 = undefined;
                    break :blk .{ .reply = phrase_mod.render(vm.world, .spell_fizzles, &.{
                        .{ .slot = "power", .value = spell_word_name(vm.world, words[0], &names[0]) },
                        .{ .slot = "element", .value = spell_word_name(vm.world, words[1], &names[1]) },
                        .{ .slot = "form", .value = spell_word_name(vm.world, words[2], &names[2]) },
                    }, buf) catch phrase_mod.text(vm.world, .nothing_happens) };
                },
            }
        },
    };
}

/// The cue a typed `cast` or `combine` resolves to (D-231); `dispatch_command` casts the spell
/// its first argument names at the spellbook's prop.
pub const CAST_COMMAND_CUE = "Casts";

/// Holds a rendered spellbook reply that `dispatch_command` returns (D-231); the phrases it
/// returns otherwise are static text. A host reads a reply before it runs the next command,
/// and the stock hosts run one command at a time on one thread.
var command_reply_buf: [512]u8 = undefined;

/// The spellbook word or spell a typed word names, by identifier or display name, ignoring
/// ASCII case.
fn typed_spell_entity(world: *const World, book: *const spell_mod.Book, token: []const u8, want_spell: bool) ?EntityId {
    var buf: [64]u8 = undefined;
    if (want_spell) {
        for (book.spells) |spell| {
            const name = world.get_entity_name(spell.entity) orelse continue;
            if (std.ascii.eqlIgnoreCase(name, token) or std.ascii.eqlIgnoreCase(spell_word_name(world, spell.entity, &buf), token)) return spell.entity;
        }
        return null;
    }
    for (book.words) |word| {
        const name = world.get_entity_name(word.entity) orelse continue;
        if (std.ascii.eqlIgnoreCase(name, token) or std.ascii.eqlIgnoreCase(spell_word_name(world, word.entity, &buf), token)) return word.entity;
    }
    return null;
}

/// Reads `cast <Spell>` and `combine <Power> <Element> <Form>` for a game with a spellbook
/// (D-231). Null for any other line, which the command parser then reads. A combination that
/// names no spell, or a word the caster does not know, replies and changes nothing; the book's
/// prop must be in the caster's room when it has one.
fn interpret_spell_line(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, input: []const u8, buf: []u8) ?Interpreted {
    const book = spellbook(compiled) orelse return null;
    const world = vm.world;
    var tokens: [5][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, input, " \t,.;:");
    while (it.next()) |tok| {
        if (n == tokens.len) return null;
        tokens[n] = tok;
        n += 1;
    }
    if (n == 0) return null;
    const casting = std.ascii.eqlIgnoreCase(tokens[0], "cast");
    if (!casting and !std.ascii.eqlIgnoreCase(tokens[0], "combine")) return null;
    if (compiled.spell_prop != .none) {
        const room = command_room(vm, actor);
        if (vm.spatial) |sp| if (room) |r| {
            var here = false;
            for (sp.hotspots.items) |hs| {
                if (hs.entity == compiled.spell_prop and hs.room == r) here = true;
            }
            if (!here) return .{ .reply = phrase_mod.text(world, .not_here) };
        };
    }
    if (casting) {
        if (n != 2) return .{ .reply = phrase_mod.text(world, .not_understood) };
        const spell = typed_spell_entity(world, book, tokens[1], true) orelse return .{ .reply = phrase_mod.render(world, .unknown_word, &.{.{ .slot = "word", .value = tokens[1] }}, buf) catch phrase_mod.text(world, .not_understood) };
        return .{ .command = .{ .cue = CAST_COMMAND_CUE, .a = spell } };
    }
    if (n != 4) return .{ .reply = phrase_mod.text(world, .spell_combine_how) };
    var words: [3]EntityId = undefined;
    for (tokens[1..4], 0..) |tok, i| {
        words[i] = typed_spell_entity(world, book, tok, false) orelse return .{ .reply = phrase_mod.render(world, .unknown_word, &.{.{ .slot = "word", .value = tok }}, buf) catch phrase_mod.text(world, .not_understood) };
    }
    // The words count in any order the player types them; the book reads them by kind.
    var ordered: [3]EntityId = .{ .none, .none, .none };
    for (words) |w| for (book.words) |word| if (word.entity == w) {
        ordered[word.kind.index()] = w;
    };
    var caster_buf: [64]u8 = undefined;
    for (words) |w| if (!spell_mod.knows(world, actor, w)) {
        var word_buf: [64]u8 = undefined;
        return .{ .reply = phrase_mod.render(world, .spell_word_unknown, &.{
            .{ .slot = "caster", .value = spell_word_name(world, actor, &caster_buf) },
            .{ .slot = "word", .value = spell_word_name(world, w, &word_buf) },
        }, buf) catch phrase_mod.text(world, .nothing_happens) };
    };
    const spell = if (ordered[0] != .none and ordered[1] != .none and ordered[2] != .none) spell_mod.resolve(book, ordered[0], ordered[1], ordered[2]) else null;
    if (spell) |found| return .{ .command = .{ .cue = CAST_COMMAND_CUE, .a = found.entity } };
    var names: [3][64]u8 = undefined;
    return .{ .reply = phrase_mod.render(world, .spell_fizzles, &.{
        .{ .slot = "power", .value = spell_word_name(world, words[0], &names[0]) },
        .{ .slot = "element", .value = spell_word_name(world, words[1], &names[1]) },
        .{ .slot = "form", .value = spell_word_name(world, words[2], &names[2]) },
    }, buf) catch phrase_mod.text(world, .nothing_happens) };
}

fn dispatch_spell(vm: *VM, compiled: *const CompiledProgram, caster: EntityId, spell: spell_mod.Spell, target: EntityId) !spell_mod.Outcome {
    const cue = vm.world.get_entity_name(spell.entity) orelse return .{ .refused = .no_such_spell };
    const outcome = spell_mod.check(vm.world, caster, spell);
    switch (outcome) {
        .refused => return outcome,
        .cast => {
            _ = try vm.fire_cue(compiled, cue, caster, target, null);
            return outcome;
        },
    }
}

/// Runs an interpreted command. `BeforeAct` intercepts before the action (`Inventory` and
/// `NotHere` exempt); `WalksTo` starts a world-aware walk to a mark or agent waypoint;
/// `Presents` records the presentation; anything unhandled answers "Nothing happens." After
/// non-intercepted commands (other than `Inventory` and `NotHere`), `AfterAct(actor, room [, target])`
/// fires against the actor's current room without overwriting any command reply text.
pub fn dispatch_command(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, command: command_mod.Command) !CommandReply {
    const skip_hooks = std.mem.eql(u8, command.cue, "Inventory") or std.mem.eql(u8, command.cue, "NotHere");
    if (!skip_hooks) {
        if (command_room(vm, actor)) |room| {
            if (try fire_room_hook(vm, compiled, "BeforeAct", actor, room, command.a)) return .{ .fired = true };
        }
    }
    var reply = try dispatch_command_body(vm, compiled, actor, command);
    if (!skip_hooks) {
        if (command_room(vm, actor)) |room| {
            if (try fire_room_hook(vm, compiled, "AfterAct", actor, room, command.a)) reply.fired = true;
        }
    }
    return reply;
}

fn dispatch_command_body(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, command: command_mod.Command) !CommandReply {
    const world = vm.world;
    var reply = CommandReply{};
    var blocked = false;
    if (std.mem.eql(u8, command.cue, "NotHere")) {
        const room = command.a orelse return reply;
        reply.fired = try fire_room_hook(vm, compiled, "NotHere", actor, room, command.b);
        return reply;
    }
    // An unseen player never walks (D-375): a typed walk does nothing, and a verb acts in place.
    const walks = !player_unseen(compiled, actor);
    // Nor does anyone walk to themself, `go to me` (D-378).
    const to_self = (if (std.mem.eql(u8, command.cue, "WalksTo")) command.a else approach_target(command)) == actor;
    if (!walks or to_self) {} else if (std.mem.eql(u8, command.cue, "WalksTo")) {
        if (vm.spatial) |sp| {
            // A prop's walk-to point on a floor ends the walk on it (D-295).
            if (prop_spot(sp, command_room(vm, actor), command.a)) |r| {
                reply.walking = try sp.walk_to_spot(world, actor, r.mark, r.spot.?, false);
                blocked = !reply.walking;
            } else if (walk_target(world, sp, command_room(vm, actor), command.a)) |dest| {
                reply.walking = try sp.walk_to_with_world(world, actor, dest);
                blocked = !reply.walking;
            }
        }
    } else if (is_interactive_cue(command.cue)) {
        if (vm.spatial) |sp| {
            const approach = approach_target(command);
            if (prop_spot(sp, command_room(vm, actor), approach)) |r| {
                const spot = r.spot.?;
                const here = sp.agents.get(actor);
                const there = if (here) |h| !h.is_moving and @abs(h.pos.x - spot.x) <= 1 and @abs(h.pos.y - spot.y) <= 1 else true;
                if (!there) {
                    const ok = try sp.walk_to_spot(world, actor, r.mark, spot, false);
                    if (ok and sp.is_moving(actor)) reply.walking = true;
                }
            } else if (walk_target(world, sp, command_room(vm, actor), approach)) |dest| {
                if (sp.get_current_waypoint(actor) != dest) {
                    const ok = try sp.walk_to_act(world, actor, dest);
                    if (ok and sp.is_moving(actor)) reply.walking = true;
                }
            }
        }
    }
    if (std.mem.eql(u8, command.cue, "Appeals")) {
        // An appeal answers for itself: refused appeals reply here, so "Nothing happens." is
        // never the answer to a value the player named.
        const value = command.a orelse return reply;
        const person = appeal_person(vm, compiled, actor, value) orelse {
            reply.text = phrase_mod.text(world, .appeal_nobody);
            return reply;
        };
        switch (try appeal(vm, compiled, actor, person, value)) {
            .made => reply.fired = true,
            .unknown_value => reply.text = phrase_mod.text(world, .appeal_unknown_value),
            .no_dilemma => reply.text = phrase_mod.text(world, .appeal_nobody),
        }
        return reply;
    }
    if (std.mem.eql(u8, command.cue, CAST_COMMAND_CUE)) {
        // A typed cast (D-231): the spell fires at the spellbook's prop, or replies why not.
        const book = spellbook(compiled) orelse return reply;
        const spell = spell_mod.named(book, command.a orelse return reply) orelse return reply;
        const target: ?EntityId = if (compiled.spell_prop != .none) compiled.spell_prop else null;
        switch (try dispatch_spell(vm, compiled, actor, spell, target orelse .none)) {
            .cast => reply.fired = true,
            .refused => {
                var who: [64]u8 = undefined;
                var what: [64]u8 = undefined;
                reply.text = phrase_mod.render(world, .spell_unlearned, &.{
                    .{ .slot = "caster", .value = spell_word_name(world, actor, &who) },
                    .{ .slot = "spell", .value = spell_word_name(world, spell.entity, &what) },
                }, &command_reply_buf) catch phrase_mod.text(world, .nothing_happens);
            },
        }
        return reply;
    }
    if (offer_spell_menu(vm, compiled, actor, command.cue, command.a, &command_reply_buf) catch null) |menu| {
        // `use crucible` typed opens the word menu as a click does (D-231).
        switch (menu) {
            .reply => |text| reply.text = text,
            else => reply.fired = true,
        }
        return reply;
    }
    if (std.mem.eql(u8, command.cue, "Presents")) {
        if (command.a) |evidence| {
            if (command.b) |person| reply.fired = try present(vm, compiled, actor, evidence, person);
        }
    } else if (command.extra_len > 0) {
        var w: std.Io.Writer = .fixed(&command_reply_buf);
        var item_buf: [192]u8 = undefined;
        var name_buf: [64]u8 = undefined;
        var idx: usize = 0;
        const count = command.target_count();
        while (idx < count) : (idx += 1) {
            const target = command.target_at(idx) orelse continue;
            const sub = command_mod.Command{ .cue = command.cue, .a = target, .b = command.b };
            const sub_fired = table_answers_first(vm, compiled, actor, sub.cue, sub.a, sub.b) == null and
                (try vm.fire_cue(compiled, sub.cue, actor, sub.a, sub.b)) != null;
            if (sub_fired) {
                reply.fired = true;
                continue;
            }
            const sub_text = command_mod.response_for(compiled.responses.items, sub.cue, sub.a, sub.b) orelse
                (try default_command_reply_into(vm, actor, sub, &item_buf)) orelse
                (if (!reply.walking) phrase_mod.text(world, if (blocked) .cannot_get_there else .nothing_happens) else continue);
            if (w.end > 0) w.writeByte(' ') catch break;
            w.print("{s}: {s}", .{ entity_label(world, target, &name_buf), sub_text }) catch break;
        }
        if (w.end > 0) reply.text = w.buffered();
        return reply;
    } else if (table_answers_first(vm, compiled, actor, command.cue, command.a, command.b) == null) {
        reply.fired = (try vm.fire_cue(compiled, command.cue, actor, command.a, command.b)) != null;
    }
    if (!reply.fired) {
        var scratch: [384]u8 = undefined;
        // A prop's `respond` line answers before the engine's default, so a table can refuse a
        // verb the engine would otherwise carry out (P59-02, D-272).
        const answer = command_mod.response_for(compiled.responses.items, command.cue, command.a, command.b) orelse
            try default_command_reply_into(vm, actor, command, if (command.inferred) &scratch else &command_reply_buf);
        if (answer) |text| {
            if (command.inferred) {
                if (command.a) |inferred_entity| {
                    var name_buf: [64]u8 = undefined;
                    var w: std.Io.Writer = .fixed(&command_reply_buf);
                    w.print("(the {s}) {s}", .{ entity_label(world, inferred_entity, &name_buf), text }) catch {};
                    reply.text = w.buffered();
                    return reply;
                }
            }
            reply.text = text;
            return reply;
        }
        if (!reply.walking) {
            reply.text = phrase_mod.text(world, if (blocked) .cannot_get_there else .nothing_happens);
        }
    }
    return reply;
}

/// A `respond` line that answers before any handler (P59-02, D-272): its prop's line, when no
/// handler names one of the command's objects itself. A handler that names an object wins
/// over the table; the table wins over handlers that reach the objects through variables.
pub fn table_answers_first(vm: *const VM, compiled: *const CompiledProgram, actor: EntityId, cue: []const u8, a: ?EntityId, b: ?EntityId) ?[]const u8 {
    const hit = command_mod.response_hit(compiled.responses.items, cue, a, b) orelse return null;
    if (compiled.handler_names_target(vm.world, cue, actor, a, b)) return null;
    return hit.text;
}

fn is_interactive_cue(cue: []const u8) bool {
    const cues = [_][]const u8{
        "Opens",    "Closes",    "Takes",      "TakesFrom", "PutsIn",
        "PutsOn",   "SwitchesOn", "SwitchesOff", "Uses",    "TalksTo",
        "Presents", "Reads",     "Flips",
    };
    for (cues) |c| if (std.mem.eql(u8, cue, c)) return true;
    return false;
}

fn approach_target(command: command_mod.Command) ?EntityId {
    if (std.mem.eql(u8, command.cue, "PutsIn") or
        std.mem.eql(u8, command.cue, "PutsOn") or
        std.mem.eql(u8, command.cue, "Presents") or
        std.mem.eql(u8, command.cue, "TakesFrom"))
    {
        return command.b orelse command.a;
    }
    return command.a orelse command.b;
}

fn entity_label(world: *const World, entity: EntityId, buf: []u8) []const u8 {
    return @import("display/dialogue_panel.zig").entity_name(world, entity, buf) orelse "something";
}

fn has_rel_fact(world: *const World, entity: EntityId, rel_name: []const u8) bool {
    const rel = world.lookup_relation(rel_name) orelse return false;
    var q = world.query(entity, rel, null);
    return q.next() != null;
}

fn is_openable(world: *const World, entity: EntityId) bool {
    return has_rel_fact(world, entity, command_mod.OPENABLE_RELATION) or
        has_rel_fact(world, entity, command_mod.CLOSED_RELATION) or
        has_rel_fact(world, entity, command_mod.LOCKED_RELATION);
}

fn is_container(world: *const World, entity: EntityId) bool {
    return is_openable(world, entity) or has_rel_fact(world, entity, command_mod.CONTAINS_RELATION);
}

fn is_supporter(world: *const World, entity: EntityId) bool {
    return has_rel_fact(world, entity, command_mod.SUPPORTER_RELATION) or has_rel_fact(world, entity, command_mod.SUPPORTS_RELATION);
}

fn holder_box(world: *const World, item: EntityId) ?EntityId {
    const rel = world.lookup_relation(command_mod.CONTAINS_RELATION) orelse return null;
    var q = world.query(null, rel, item.to_int());
    if (q.next()) |fact| return fact.subject;
    return null;
}

fn holder_surface(world: *const World, item: EntityId) ?EntityId {
    const rel = world.lookup_relation(command_mod.SUPPORTS_RELATION) orelse return null;
    var q = world.query(null, rel, item.to_int());
    if (q.next()) |fact| return fact.subject;
    return null;
}

fn enclosing_closed_box(world: *const World, item: EntityId) ?EntityId {
    var cur = item;
    var hop: usize = 0;
    while (hop < 4) : (hop += 1) {
        if (holder_box(world, cur)) |box| {
            if (command_mod.is_closed(world, box)) return box;
            cur = box;
            continue;
        }
        cur = holder_surface(world, cur) orelse break;
    }
    return null;
}

fn is_worn_by(world: *const World, actor: EntityId, item: EntityId) bool {
    const rel = world.lookup_relation(command_mod.WORN_RELATION) orelse return false;
    var q = world.query(actor, rel, item.to_int());
    return q.next() != null;
}

fn clear_worn(world: *World, actor: EntityId, item: EntityId) void {
    forget_any(world, actor, command_mod.WORN_RELATION, item.to_int());
}

fn held_by_anyone(world: *const World, item: EntityId) bool {
    for (command_mod.HOLD_RELATIONS) |rel_name| {
        const rel = world.lookup_relation(rel_name) orelse continue;
        var q = world.query(null, rel, item.to_int());
        if (q.next() != null) return true;
    }
    return false;
}

fn actor_holds(world: *const World, actor: EntityId, item: EntityId) bool {
    for (command_mod.HOLD_RELATIONS) |rel_name| {
        const rel = world.lookup_relation(rel_name) orelse continue;
        if (world.has_fact(actor, rel, item.to_int())) return true;
    }
    return false;
}

fn forget_any(world: *World, subject: ?EntityId, rel_name: []const u8, object_value: ?u32) void {
    const rel = world.lookup_relation(rel_name) orelse return;
    var pass: usize = 0;
    while (pass < 16) : (pass += 1) {
        var q = world.query(subject, rel, object_value);
        const f = q.next() orelse break;
        _ = world.forget(f.subject, rel, f.object_or_value);
    }
}

fn take_into_inventory(world: *World, actor: EntityId, item: EntityId) !void {
    forget_any(world, null, command_mod.CONTAINS_RELATION, item.to_int());
    forget_any(world, null, command_mod.SUPPORTS_RELATION, item.to_int());
    forget_any(world, item, command_mod.LOCATION_RELATION, null);
    const carries = try world.intern_relation(command_mod.HOLD_RELATIONS[0], .set);
    try world.remember(actor, carries, item.to_int(), 0);
}

fn write_rel_list(world: *const World, subject: EntityId, rel_name: []const u8, w: *std.Io.Writer) bool {
    const rel = world.lookup_relation(rel_name) orelse return false;
    var q = world.query(subject, rel, null);
    var count: usize = 0;
    var name_buf: [64]u8 = undefined;
    while (q.next()) |fact| {
        const item = EntityId.from_int(fact.object_or_value);
        if (count > 0) w.writeAll(", ") catch return true;
        w.writeAll(entity_label(world, item, &name_buf)) catch return true;
        count += 1;
    }
    return count > 0;
}

fn write_contents_list(world: *const World, box: EntityId, w: *std.Io.Writer) bool {
    return write_rel_list(world, box, command_mod.CONTAINS_RELATION, w);
}

fn write_supports_list(world: *const World, surface: EntityId, w: *std.Io.Writer) bool {
    return write_rel_list(world, surface, command_mod.SUPPORTS_RELATION, w);
}

fn default_command_reply(vm: *VM, actor: EntityId, command: command_mod.Command) !?[]const u8 {
    return default_command_reply_into(vm, actor, command, &command_reply_buf);
}

fn default_command_reply_into(vm: *VM, actor: EntityId, command: command_mod.Command, out_buf: []u8) !?[]const u8 {
    const world = vm.world;
    var w: std.Io.Writer = .fixed(out_buf);
    var name_a: [64]u8 = undefined;
    var name_b: [64]u8 = undefined;
    // The engine's own verbs treat a target as a thing: `take me` must not put the player in
    // their own hands (P74-25, D-378). A script handler or `respond` line has answered by now.
    if (command.a == actor or command.b == actor) return null;

    if (std.mem.eql(u8, command.cue, "LooksAt")) {
        const target = command.a orelse return null;
        const base = look_text(vm, command.a);
        const container = is_container(world, target);
        const supporter = is_supporter(world, target);
        const switchable = has_rel_fact(world, target, command_mod.SWITCHABLE_RELATION);
        if (!container and !supporter and !switchable) return base;
        if (base) |text| {
            w.writeAll(text) catch {};
        } else {
            w.print("{s}:", .{entity_label(world, target, &name_a)}) catch {};
        }
        if (switchable) {
            w.writeAll(if (has_rel_fact(world, target, command_mod.ON_RELATION)) " It is switched on." else " It is switched off.") catch {};
        }
        if (container) {
            if (has_rel_fact(world, target, command_mod.LOCKED_RELATION)) {
                w.writeAll(" It is locked.") catch {};
            } else if (command_mod.is_closed(world, target)) {
                if (command_mod.is_transparent(world, target)) {
                    const snap = w.end;
                    w.writeAll(" It is closed. Inside: ") catch {};
                    if (write_contents_list(world, target, &w)) {
                        w.writeByte('.') catch {};
                    } else {
                        w.end = snap;
                        w.writeAll(" It is closed and empty.") catch {};
                    }
                } else {
                    w.writeAll(" It is closed.") catch {};
                }
            } else {
                const snap = w.end;
                w.writeAll(" Inside: ") catch {};
                if (write_contents_list(world, target, &w)) {
                    w.writeByte('.') catch {};
                } else {
                    w.end = snap;
                    w.writeAll(" It is open and empty.") catch {};
                }
            }
        }
        if (supporter) {
            const snap = w.end;
            w.writeAll(" On it: ") catch {};
            if (write_supports_list(world, target, &w)) {
                w.writeByte('.') catch {};
            } else {
                w.end = snap;
                if (!container and !switchable and base == null) w.writeAll(" Nothing on it.") catch {};
            }
        }
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Surveys")) {
        return format_survey_reply(vm, actor, &w);
    }

    if (std.mem.eql(u8, command.cue, "Waits")) {
        w.writeAll("Time passes.") catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Listens")) {
        if (command.a) |target| {
            w.print("You hear nothing unusual from the {s}.", .{entity_label(world, target, &name_a)}) catch {};
        } else {
            w.writeAll("You hear nothing out of the ordinary.") catch {};
        }
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Smells")) {
        if (command.a) |target| {
            w.print("The {s} smells like nothing in particular.", .{entity_label(world, target, &name_a)}) catch {};
        } else {
            w.writeAll("You smell nothing unusual.") catch {};
        }
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Sits")) {
        if (command.a) |target| {
            const prep: []const u8 = if (is_container(world, target) and !is_supporter(world, target)) "in" else "on";
            w.print("You sit {s} the {s}.", .{ prep, entity_label(world, target, &name_a) }) catch {};
        } else {
            w.writeAll("You sit down.") catch {};
        }
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Stands")) {
        w.writeAll("You stand up.") catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Lies")) {
        if (command.a) |target| {
            w.print("You lie down on the {s}.", .{entity_label(world, target, &name_a)}) catch {};
        } else {
            w.writeAll("You lie down.") catch {};
        }
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Opens")) {
        const box = command.a orelse return null;
        if (!is_openable(world, box)) return null;
        const bname = entity_label(world, box, &name_a);
        if (has_rel_fact(world, box, command_mod.LOCKED_RELATION)) {
            w.print("The {s} is locked.", .{bname}) catch {};
            return w.buffered();
        }
        if (!command_mod.is_closed(world, box)) {
            w.print("The {s} is already open.", .{bname}) catch {};
            return w.buffered();
        }
        forget_any(world, box, command_mod.CLOSED_RELATION, null);
        w.print("You open the {s}. ", .{bname}) catch {};
        const snap = w.end;
        w.writeAll("Inside: ") catch {};
        if (write_contents_list(world, box, &w)) {
            w.writeByte('.') catch {};
        } else {
            w.end = snap;
            w.writeAll("It is empty.") catch {};
        }
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Closes")) {
        const box = command.a orelse return null;
        if (!is_openable(world, box)) return null;
        const bname = entity_label(world, box, &name_a);
        if (command_mod.is_closed(world, box)) {
            w.print("The {s} is already closed.", .{bname}) catch {};
            return w.buffered();
        }
        const closed_rel = try world.intern_relation(command_mod.CLOSED_RELATION, .set);
        try world.remember(box, closed_rel, 0, 0);
        w.print("You close the {s}.", .{bname}) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "TakesFrom")) {
        const item = command.a orelse return null;
        const box = command.b orelse return null;
        const container = is_container(world, box);
        const supporter = is_supporter(world, box);
        if (!container and !supporter) return null;
        const iname = entity_label(world, item, &name_a);
        const bname = entity_label(world, box, &name_b);
        if (container and command_mod.is_closed(world, box)) {
            w.print("The {s} is closed.", .{bname}) catch {};
            return w.buffered();
        }
        const contains_rel = world.lookup_relation(command_mod.CONTAINS_RELATION);
        const supports_rel = world.lookup_relation(command_mod.SUPPORTS_RELATION);
        const in_box = container and contains_rel != null and world.has_fact(box, contains_rel.?, item.to_int());
        const on_surface = supporter and supports_rel != null and world.has_fact(box, supports_rel.?, item.to_int());
        if (!in_box and !on_surface) {
            const prep: []const u8 = if (supporter and !container) "on" else "in";
            w.print("The {s} isn't {s} the {s}.", .{ iname, prep, bname }) catch {};
            return w.buffered();
        }
        if (enclosing_closed_box(world, box)) |closed| {
            w.print("The {s} is closed.", .{entity_label(world, closed, &name_b)}) catch {};
            return w.buffered();
        }
        try take_into_inventory(world, actor, item);
        w.print("You take the {s} from the {s}.", .{ iname, bname }) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Takes")) {
        const item = command.a orelse return null;
        const iname = entity_label(world, item, &name_a);
        if (actor_holds(world, actor, item)) {
            w.print("You already have the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        if (enclosing_closed_box(world, item)) |box| {
            w.print("The {s} is closed.", .{entity_label(world, box, &name_b)}) catch {};
            return w.buffered();
        }
        if (holder_box(world, item) orelse holder_surface(world, item)) |holder| {
            const bname = entity_label(world, holder, &name_b);
            try take_into_inventory(world, actor, item);
            w.print("You take the {s} from the {s}.", .{ iname, bname }) catch {};
            return w.buffered();
        }
        if (held_by_anyone(world, item)) {
            w.print("Someone else is holding the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        if (command_room(vm, actor)) |r| if (command_mod.is_distant_at(world, item, r)) {
            w.print("You can't reach the {s} from here.", .{iname}) catch {};
            return w.buffered();
        };
        if (has_rel_fact(world, item, command_mod.LOCATION_RELATION) or has_rel_fact(world, item, "Portable")) {
            try take_into_inventory(world, actor, item);
            w.print("You take the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        return null;
    }

    if (std.mem.eql(u8, command.cue, "Inventory")) {
        var held: [command_mod.MAX_SCOPE]EntityId = undefined;
        var count: usize = 0;
        for (command_mod.HOLD_RELATIONS) |rel_name| {
            const rel = world.lookup_relation(rel_name) orelse continue;
            var q = world.query(actor, rel, null);
            while (q.next()) |fact| {
                const item = EntityId.from_int(fact.object_or_value);
                var dup = false;
                for (held[0..count]) |prev| if (prev == item) {
                    dup = true;
                    break;
                };
                if (!dup and count < held.len) {
                    held[count] = item;
                    count += 1;
                }
            }
        }
        if (count == 0) {
            w.writeAll("You are carrying nothing.") catch {};
            return w.buffered();
        }
        w.writeAll("You are carrying: ") catch {};
        for (held[0..count], 0..) |item, i| {
            if (i > 0) w.writeAll(", ") catch break;
            w.writeAll(entity_label(world, item, &name_a)) catch break;
            if (is_worn_by(world, actor, item)) w.writeAll(" (worn)") catch break;
            if ((!command_mod.is_closed(world, item) or command_mod.is_transparent(world, item)) and has_rel_fact(world, item, command_mod.CONTAINS_RELATION)) {
                const snap = w.end;
                w.writeAll(" (containing ") catch break;
                if (write_contents_list(world, item, &w)) {
                    w.writeByte(')') catch break;
                } else {
                    w.end = snap;
                }
            }
        }
        w.writeByte('.') catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Drops")) {
        const item = command.a orelse return null;
        const iname = entity_label(world, item, &name_a);
        if (!actor_holds(world, actor, item)) {
            w.print("You aren't carrying the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        if (is_worn_by(world, actor, item)) {
            clear_worn(world, actor, item);
            w.print("(first taking off the {s}) ", .{iname}) catch {};
        }
        for (command_mod.HOLD_RELATIONS) |rel_name| forget_any(world, actor, rel_name, item.to_int());
        if (command_room(vm, actor)) |room| {
            const at_rel = try world.intern_relation(command_mod.LOCATION_RELATION, .set);
            try world.remember(item, at_rel, room.to_int(), 0);
        }
        w.print("You drop the {s}.", .{iname}) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "PutsIn")) {
        const item = command.a orelse return null;
        const box = command.b orelse return null;
        const iname = entity_label(world, item, &name_a);
        const bname = entity_label(world, box, &name_b);
        const holds_item = actor_holds(world, actor, item);
        if (!holds_item) {
            if (enclosing_closed_box(world, item)) |closed| {
                w.print("The {s} is closed.", .{entity_label(world, closed, &name_b)}) catch {};
                return w.buffered();
            }
            if (!can_implicit_take(world, item, box)) {
                w.print("You aren't carrying the {s}.", .{iname}) catch {};
                return w.buffered();
            }
        }
        if (!is_container(world, box) or item == box) {
            w.print("You can't put the {s} in the {s}.", .{ iname, bname }) catch {};
            return w.buffered();
        }
        if (command_mod.is_closed(world, box)) {
            w.print("The {s} is closed.", .{bname}) catch {};
            return w.buffered();
        }
        if (!holds_item) {
            try take_into_inventory(world, actor, item);
            w.print("(first taking the {s}) ", .{iname}) catch {};
        } else if (is_worn_by(world, actor, item)) {
            clear_worn(world, actor, item);
            w.print("(first taking off the {s}) ", .{iname}) catch {};
        }
        for (command_mod.HOLD_RELATIONS) |rel_name| forget_any(world, actor, rel_name, item.to_int());
        forget_any(world, item, command_mod.LOCATION_RELATION, null);
        const contains_rel = try world.intern_relation(command_mod.CONTAINS_RELATION, .set);
        try world.remember(box, contains_rel, item.to_int(), 0);
        w.print("You put the {s} in the {s}.", .{ iname, bname }) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "PutsOn")) {
        const item = command.a orelse return null;
        const surface = command.b orelse return null;
        const iname = entity_label(world, item, &name_a);
        const sname = entity_label(world, surface, &name_b);
        const holds_item = actor_holds(world, actor, item);
        if (!holds_item) {
            if (enclosing_closed_box(world, item)) |closed| {
                w.print("The {s} is closed.", .{entity_label(world, closed, &name_b)}) catch {};
                return w.buffered();
            }
            if (!can_implicit_take(world, item, surface)) {
                w.print("You aren't carrying the {s}.", .{iname}) catch {};
                return w.buffered();
            }
        }
        if (!is_supporter(world, surface) or item == surface) {
            w.print("You can't put the {s} on the {s}.", .{ iname, sname }) catch {};
            return w.buffered();
        }
        if (!holds_item) {
            try take_into_inventory(world, actor, item);
            w.print("(first taking the {s}) ", .{iname}) catch {};
        } else if (is_worn_by(world, actor, item)) {
            clear_worn(world, actor, item);
            w.print("(first taking off the {s}) ", .{iname}) catch {};
        }
        for (command_mod.HOLD_RELATIONS) |rel_name| forget_any(world, actor, rel_name, item.to_int());
        forget_any(world, item, command_mod.LOCATION_RELATION, null);
        const supports_rel = try world.intern_relation(command_mod.SUPPORTS_RELATION, .set);
        try world.remember(surface, supports_rel, item.to_int(), 0);
        w.print("You put the {s} on the {s}.", .{ iname, sname }) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Wears")) {
        const item = command.a orelse return null;
        const iname = entity_label(world, item, &name_a);
        if (!actor_holds(world, actor, item)) {
            w.print("You aren't carrying the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        if (!has_rel_fact(world, item, command_mod.WEARABLE_RELATION)) {
            w.print("You can't wear the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        if (is_worn_by(world, actor, item)) {
            w.print("You are already wearing the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        const worn_rel = try world.intern_relation(command_mod.WORN_RELATION, .set);
        try world.remember(actor, worn_rel, item.to_int(), 0);
        w.print("You put on the {s}.", .{iname}) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "Removes")) {
        const item = command.a orelse return null;
        const iname = entity_label(world, item, &name_a);
        if (!is_worn_by(world, actor, item)) {
            w.print("You aren't wearing the {s}.", .{iname}) catch {};
            return w.buffered();
        }
        clear_worn(world, actor, item);
        w.print("You take off the {s}.", .{iname}) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "SwitchesOn")) {
        const target = command.a orelse return null;
        if (!has_rel_fact(world, target, command_mod.SWITCHABLE_RELATION)) return null;
        const tname = entity_label(world, target, &name_a);
        if (has_rel_fact(world, target, command_mod.ON_RELATION)) {
            w.print("The {s} is already on.", .{tname}) catch {};
            return w.buffered();
        }
        const on_rel = try world.intern_relation(command_mod.ON_RELATION, .set);
        try world.remember(target, on_rel, 0, 0);
        if (has_rel_fact(world, target, command_mod.LIGHT_SOURCE_RELATION)) {
            const lit_rel = try world.intern_relation(command_mod.LIT_RELATION, .set);
            try world.remember(target, lit_rel, 0, 0);
        }
        w.print("You turn the {s} on.", .{tname}) catch {};
        return w.buffered();
    }

    if (std.mem.eql(u8, command.cue, "SwitchesOff")) {
        const target = command.a orelse return null;
        if (!has_rel_fact(world, target, command_mod.SWITCHABLE_RELATION)) return null;
        const tname = entity_label(world, target, &name_a);
        if (!has_rel_fact(world, target, command_mod.ON_RELATION)) {
            w.print("The {s} is already off.", .{tname}) catch {};
            return w.buffered();
        }
        forget_any(world, target, command_mod.ON_RELATION, null);
        if (has_rel_fact(world, target, command_mod.LIGHT_SOURCE_RELATION)) {
            forget_any(world, target, command_mod.LIT_RELATION, null);
        }
        w.print("You turn the {s} off.", .{tname}) catch {};
        return w.buffered();
    }

    return null;
}

fn can_implicit_take(world: *const World, item: EntityId, dest_box: EntityId) bool {
    if (held_by_anyone(world, item)) return false;
    if (enclosing_closed_box(world, item) != null) return false;
    if (holder_box(world, item)) |src| return src != dest_box;
    if (holder_surface(world, item)) |src| return src != dest_box;
    return has_rel_fact(world, item, command_mod.LOCATION_RELATION) or has_rel_fact(world, item, "Portable");
}

fn format_survey_reply(vm: *VM, actor: EntityId, w: *std.Io.Writer) ?[]const u8 {
    const world = vm.world;
    const room = command_room(vm, actor) orelse return null;
    if (!command_mod.is_room_lit(world, vm.spatial, room, actor)) {
        w.writeAll("It is pitch dark. You can't see a thing.") catch {};
        return w.buffered();
    }
    var name_buf: [64]u8 = undefined;
    w.print("{s}.", .{entity_label(world, room, &name_buf)}) catch {};

    if (vm.spatial) |sp| {
        var cast_count: usize = 0;
        var it = sp.agents.iterator();
        while (it.next()) |entry| {
            const person = entry.key_ptr.*;
            if (person == actor) continue;
            const wp = sp.graph.get_waypoint(entry.value_ptr.current_wp) orelse continue;
            if (wp.room != room) continue;
            w.writeAll(if (cast_count == 0) " With you: " else ", ") catch break;
            w.writeAll(entity_label(world, person, &name_buf)) catch break;
            cast_count += 1;
        }
        if (cast_count > 0) w.writeByte('.') catch {};

        var hs_count: usize = 0;
        for (sp.hotspots.items) |hs| {
            if (hs.room != room or held_by_anyone(world, hs.entity) or holder_box(world, hs.entity) != null or holder_surface(world, hs.entity) != null) continue;
            w.writeAll(if (hs_count == 0) " Hotspots here: " else ", ") catch break;
            w.writeAll(entity_label(world, hs.entity, &name_buf)) catch break;
            if (has_rel_fact(world, hs.entity, command_mod.LOCKED_RELATION)) {
                w.writeAll(" (locked)") catch {};
            } else if (is_openable(world, hs.entity) and command_mod.is_closed(world, hs.entity)) {
                w.writeAll(" (closed)") catch {};
            }
            hs_count += 1;
        }
        if (world.lookup_relation(command_mod.LOCATION_RELATION)) |at_rel| {
            var q = world.query(null, at_rel, room.to_int());
            while (q.next()) |fact| {
                const e = fact.subject;
                if (e == actor or held_by_anyone(world, e) or holder_box(world, e) != null or holder_surface(world, e) != null) continue;
                var listed = false;
                for (sp.hotspots.items) |hs| if (hs.room == room and hs.entity == e) {
                    listed = true;
                    break;
                };
                if (listed) continue;
                w.writeAll(if (hs_count == 0) " Hotspots here: " else ", ") catch break;
                w.writeAll(entity_label(world, e, &name_buf)) catch break;
                hs_count += 1;
            }
        }
        if (hs_count > 0) w.writeByte('.') catch {};

        for (sp.hotspots.items) |hs| {
            if (hs.room != room) continue;
            if ((!command_mod.is_closed(world, hs.entity) or command_mod.is_transparent(world, hs.entity)) and has_rel_fact(world, hs.entity, command_mod.CONTAINS_RELATION)) {
                const snap = w.end;
                w.print(" Inside {s}: ", .{entity_label(world, hs.entity, &name_buf)}) catch break;
                if (write_contents_list(world, hs.entity, w)) {
                    w.writeByte('.') catch break;
                } else {
                    w.end = snap;
                }
            }
            if (has_rel_fact(world, hs.entity, command_mod.SUPPORTS_RELATION)) {
                const snap = w.end;
                w.print(" On {s}: ", .{entity_label(world, hs.entity, &name_buf)}) catch break;
                if (write_supports_list(world, hs.entity, w)) {
                    w.writeByte('.') catch break;
                } else {
                    w.end = snap;
                }
            }
        }
    }
    return w.buffered();
}

/// A prop's own LOOK text (`look <Thing>: "text"`), or null when it has only its name.
fn look_text(vm: *VM, thing: ?EntityId) ?[]const u8 {
    const sp = vm.spatial orelse return null;
    const target = thing orelse return null;
    for (sp.hotspots.items) |hs| {
        if (hs.entity != target) continue;
        if (std.mem.eql(u8, hs.examine_text, hs.name)) return null;
        return hs.examine_text;
    }
    return null;
}

/// Fills `out` with the words the command bar may complete for `actor`: frame words and the
/// name and alias words of everything in scope (P26-03). Call after each tick or refresh.
pub fn command_words(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, out: *command_mod.WordList) void {
    const room = command_room(vm, actor);
    const frames = command_mod.FrameList.build(compiled.commands.items);
    var scope = command_mod.Scope.gather(vm.world, vm.spatial, room, actor);
    include_values(vm.world, compiled, &scope, actor);
    command_mod.completion_words(vm.world, compiled.aliases.items, frames.slice(), &scope, out);
    // A spellbook's typed casts (D-231): the two verbs, the words the caster knows, and the
    // spells whose words they all know, so completion never names a word not yet learned.
    const book = spellbook(compiled) orelse return;
    out.add("combine");
    out.add("cast");
    var lower: [command_mod.MAX_COMPLETION_LEN]u8 = undefined;
    for (book.words) |word| if (spell_mod.knows(vm.world, actor, word.entity)) {
        const name = vm.world.get_entity_name(word.entity) orelse continue;
        if (name.len <= lower.len) out.add(std.ascii.lowerString(&lower, name));
    };
    for (book.spells) |spell| if (spell_mod.check(vm.world, actor, spell) == .cast) {
        const name = vm.world.get_entity_name(spell.entity) orelse continue;
        if (name.len <= lower.len) out.add(std.ascii.lowerString(&lower, name));
    };
}

/// The waypoint a `WalksTo` or interactive command target names: an agent's current
/// waypoint, a matching mark in the room, the nearest mark to a room hotspot, or the enclosing
/// container's nearest mark (D-260).
/// A typed command's walk to a prop with a walk-to point in a room with a floor (P62-02,
/// D-295): where it goes, as clicks walk there. Null otherwise, for `walk_target`.
fn prop_spot(sp: *const SpatialSystem, room: ?EntityId, target: ?EntityId) ?SpatialSystem.PropReach {
    const r = sp.prop_reach(room orelse return null, target orelse return null) orelse return null;
    return if (r.spot != null) r else null;
}

fn walk_target(world: *const World, sp: *const SpatialSystem, room: ?EntityId, target: ?EntityId) ?spatial_mod.WaypointId {
    var cur = target orelse return null;
    var hop: usize = 0;
    while (hop < 4) : (hop += 1) {
        if (sp.get_current_waypoint(cur)) |wp| return wp;
        if (world.get_entity_name(cur)) |name| {
            if (room) |r| {
                if (sp.graph.find_waypoint_in_room(r, name)) |wp| return wp;
            } else if (sp.graph.find_waypoint(name)) |wp| return wp;
        }
        if (room) |r| {
            // A prop: the mark nearest its walk-to point, its area's foot, or its spot, as
            // drawn, the mark a click picks (D-158, D-295).
            if (sp.prop_reach(r, cur)) |reach| return reach.mark;
        }
        cur = holder_box(world, cur) orelse holder_surface(world, cur) orelse break;
    }
    return null;
}

/// A program's script scores as a playable soundtrack (P28-03, D-062): one `Music` per score,
/// named after it, in declaration order. Register `&soundtrack` with
/// `AudioBridge.set_soundtrack`; the audio thread then reads this value, so it must not move or
/// be deinitialised while registered. The frame's `current_score` picks the track by name.
pub const ScriptSoundtrack = struct {
    allocator: std.mem.Allocator,
    parsed: []mml_mod.Score,
    fm_patches: []audio_mod.FmPatch = &.{},
    sid_patches: []audio_mod.SidPatch = &.{},
    scores: []audio_mod.MmlScore,
    music: []audio_mod.Music,
    soundtrack: audio_mod.Soundtrack,

    pub fn init(allocator: std.mem.Allocator, compiled: *const codegen.CompiledProgram) !ScriptSoundtrack {
        const patch_decls = compiled.fm_patches.items;
        const fm_patches = try allocator.alloc(audio_mod.FmPatch, patch_decls.len);
        errdefer allocator.free(fm_patches);
        const fm_names = try allocator.alloc([]const u8, patch_decls.len);
        defer allocator.free(fm_names);
        for (patch_decls, 0..) |decl, i| {
            fm_patches[i] = decl.patch;
            fm_names[i] = decl.name;
        }
        const sid_decls = compiled.sid_patches.items;
        const sid_patches = try allocator.alloc(audio_mod.SidPatch, sid_decls.len);
        errdefer allocator.free(sid_patches);
        const sid_names = try allocator.alloc([]const u8, sid_decls.len);
        defer allocator.free(sid_names);
        for (sid_decls, 0..) |decl, i| {
            sid_patches[i] = decl.patch;
            sid_names[i] = decl.name;
        }
        const resolver = mml_mod.InstrumentResolver{ .fm_names = fm_names, .sid_names = sid_names };

        const decls = compiled.scores.items;
        const parsed = try allocator.alloc(mml_mod.Score, decls.len * mml_mod.PART_COUNT);
        var parsed_made: usize = 0;
        errdefer {
            for (parsed[0..parsed_made]) |*p| p.deinit();
            allocator.free(parsed);
        }
        const scores = try allocator.alloc(audio_mod.MmlScore, decls.len);
        errdefer allocator.free(scores);
        const music = try allocator.alloc(audio_mod.Music, decls.len);
        errdefer allocator.free(music);
        for (decls, 0..) |decl, i| {
            scores[i] = .{ .fm_patches = fm_patches, .sid_patches = sid_patches, .jumps = decl.clock.jumps, .mark_ticks = decl.clock.mark_ticks, .layers = decl.clock.layers, .leave_at_mark = decl.clock.leave_at_mark, .fades = decl.clock.fades };
            for (decl.parts, 0..) |text, part| {
                // Compiled and loaded scores were validated already; a failure here is a bug in
                // that validation, reported rather than played.
                var diag = mml_mod.Diagnostic{};
                const slot = &parsed[i * mml_mod.PART_COUNT + part];
                slot.* = mml_mod.parse_with(allocator, text, mml_mod.part_kind(part), resolver, &diag) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidScore => return error.InvalidScoreConfig,
                };
                parsed_made += 1;
                // A mark learns its index in the score's clock, so the synthesizer can match it
                // to the score's jumps (P63-03, D-302).
                for (slot.events) |*e| switch (e.*) {
                    .mark => |*m| m.index = @intCast(decl.clock.mark_index(m.name(text)) orelse 0),
                    else => {},
                };
                scores[i].parts[part] = audio_mod.MmlTrack.of(slot);
            }
            music[i] = .{ .name = decl.name, .score = &scores[i] };
        }
        return .{
            .allocator = allocator,
            .parsed = parsed,
            .fm_patches = fm_patches,
            .sid_patches = sid_patches,
            .scores = scores,
            .music = music,
            .soundtrack = .{ .tracks = music },
        };
    }

    pub fn has_scores(self: *const ScriptSoundtrack) bool {
        return self.music.len > 0;
    }

    pub fn deinit(self: *ScriptSoundtrack) void {
        for (self.parsed) |*p| p.deinit();
        self.allocator.free(self.parsed);
        self.allocator.free(self.fm_patches);
        self.allocator.free(self.sid_patches);
        self.allocator.free(self.scores);
        self.allocator.free(self.music);
    }
};

/// Collects `say` lines into one string. `VM.step_tick` clears `emitted_cues` at the start of
/// every tick, so speech must be collected after each tick; a cue index taken before a tick is
/// meaningless after it (the bug this replaces in the old per-proof readers).
pub const SpeechLog = struct {
    writer: std.Io.Writer,
    count: usize = 0,
    last_speaker: u32 = 0,

    pub fn init(buf: []u8) SpeechLog {
        return .{ .writer = .fixed(buf) };
    }

    /// Appends every `say` cue emitted during the most recent tick.
    pub fn collect(self: *SpeechLog, world: *const World, vm: *const VM) void {
        self.collect_from(world, vm, null);
    }

    /// Appends the `say` cues of the most recent tick, optionally only those by `speaker`.
    /// Lines read `Speaker: "line"`; consecutive lines by the same speaker drop the repeated
    /// name (`Hero: "a"  "b"  Other: "c"`), so every line stays attributed to whoever said it.
    /// Text that does not fit the buffer is dropped rather than failing the tick.
    pub fn collect_from(self: *SpeechLog, world: *const World, vm: *const VM, speaker: ?EntityId) void {
        for (vm.emitted_cues.items) |cue| {
            if (cue.cue_id != SAY_CUE_ID or cue.arg_count < 2) continue;
            if (speaker) |only| if (cue.args[0] != only.to_int()) continue;
            // The speaker reads as words, as names do everywhere on screen (D-093): `HarbourClerk`
            // speaks as "Harbour Clerk".
            var name_buf: [48]u8 = undefined;
            const name = @import("display/dialogue_panel.zig").entity_name(world, EntityId.from_int(cue.args[0]), &name_buf) orelse phrase_mod.text(world, .someone);
            const text = world.get_entity_name(EntityId.from_int(cue.args[1])) orelse "";
            const w = &self.writer;
            if (self.count > 0) w.writeAll("  ") catch return;
            if (self.count == 0 or cue.args[0] != self.last_speaker) w.print("{s}: ", .{name}) catch return;
            w.print("\"{s}\"", .{text}) catch return;
            self.last_speaker = cue.args[0];
            self.count += 1;
        }
    }

    pub fn message(self: *SpeechLog) ?[]const u8 {
        return if (self.count > 0) self.writer.buffered() else null;
    }
};

/// Milliseconds on the awake clock, read through the window's `Io` (Zig 0.16+). A session runs
/// only in a desktop or offscreen window, which is always made with one.
fn now_ms(window: *const display_mod.DisplayWindow) i64 {
    return std.Io.Timestamp.now(window.io.?, .awake).toMilliseconds();
}

/// One `say` line from the most recent tick: the speaker's entity name and the line.
pub const SpeechLine = struct { speaker: []const u8, text: []const u8 };

/// The `say` lines of the most recent tick, one entry per line, for hosts that show each line
/// on its own (D-080) instead of joined like `SpeechLog`. Slices borrow World names. Returns
/// how many it wrote, stopping when `out` is full.
pub fn speech_lines(world: *const World, vm: *const VM, out: []SpeechLine) usize {
    var n: usize = 0;
    for (vm.emitted_cues.items) |cue| {
        if (n == out.len) break;
        if (cue.cue_id != SAY_CUE_ID or cue.arg_count < 2) continue;
        out[n] = .{
            .speaker = world.get_entity_name(EntityId.from_int(cue.args[0])) orelse "Someone",
            .text = world.get_entity_name(EntityId.from_int(cue.args[1])) orelse "",
        };
        n += 1;
    }
    return n;
}

/// Formats one `SpeechLine` for a stage banner or message log: `Scene` narration prints plain
/// without a speaker prefix or quotes (matching text-first templates), while actor speech
/// resolves display names and formats `{s}: "{s}"`.
pub fn format_speech_line(world: *const World, line: SpeechLine, buf: []u8) []const u8 {
    if (std.mem.eql(u8, line.speaker, "Scene")) return line.text;
    var name_buf: [48]u8 = undefined;
    const speaker = if (world.lookup_entity(line.speaker)) |id|
        @import("display/dialogue_panel.zig").entity_name(world, id, &name_buf) orelse line.speaker
    else
        line.speaker;
    return std.fmt.bufPrint(buf, "{s}: \"{s}\"", .{ speaker, line.text }) catch line.text;
}

/// What the script said during the most recent tick, formatted like `SpeechLog`. Call it right
/// after a tick; the next tick clears the cues it reads.
pub fn speech_this_tick(world: *const World, vm: *const VM, buf: []u8) ?[]const u8 {
    var log = SpeechLog.init(buf);
    log.collect(world, vm);
    return log.message();
}

/// The cue the engine fires when a duel ends: `WinsDuel(<Winner>, <Loser>)` (D-078, D-226).
pub const DUEL_WON_CUE = "WinsDuel";

/// Plays the player's answer `action` in the duel under way (P50-11, D-226): the bout resolves
/// the round and opens the next, or ends the duel and fires `WinsDuel(winner, loser)`, whose
/// handler runs on the next tick. Returns the round's lines for the host to show, or null when
/// no duel is under way. `buf` holds the points line.
pub fn answer_duel(vm: *VM, compiled: *const CompiledProgram, action: u32, buf: []u8) !?bout_mod.Bout.Result {
    for (0..compiled.duels.items.len) |i| {
        const b = try vm.duel_bout(compiled, i);
        if (b.player == .none or b.opponent() == null) continue;
        const result = try b.choose(vm, action, buf);
        if (result.winner) |winner| {
            _ = try vm.fire_cue(compiled, DUEL_WON_CUE, winner, result.loser, null);
        } else try b.open(vm);
        return result;
    }
    return null;
}

/// The cue fired when the player switches to a party member (P50-25, D-222):
/// `Switches(<Member>)`, answered on the next tick like any fired cue.
pub const SWITCH_CUE = "Switches";
/// The unary relation whose fact puts a character in the active party (P68-03, D-321).
pub const IN_PARTY_RELATION = "InParty";

/// Returns the active playable party members into `out` (P68-03, D-321): when `InParty` exists
/// in `world`, declared `party` members holding `InParty` (or `compiled.player` when no `party`
/// line exists) appear first, followed by any remaining `InParty` subjects sorted by entity id.
/// When `InParty` does not exist in `world`, returns `compiled.party.items` unchanged.
pub fn active_party(
    world: *const World,
    compiled: *const CompiledProgram,
    out: *[display_mod.MAX_PARTY_MEMBERS]EntityId,
) []EntityId {
    const rel = world.lookup_relation(IN_PARTY_RELATION) orelse {
        const n = @min(compiled.party.items.len, out.len);
        @memcpy(out[0..n], compiled.party.items[0..n]);
        return out[0..n];
    };
    var count: usize = 0;
    if (compiled.party.items.len > 0) {
        for (compiled.party.items) |member| {
            if (count == out.len) break;
            if (!world.has_fact(member, rel, null)) continue;
            if (std.mem.indexOfScalar(EntityId, out[0..count], member) != null) continue;
            out[count] = member;
            count += 1;
        }
    } else if (compiled.player != .none and world.has_fact(compiled.player, rel, null)) {
        out[count] = compiled.player;
        count += 1;
    }
    var extra: [64]EntityId = undefined;
    var extra_n: usize = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        if (slice.items(.relation)[i] != rel) continue;
        const member = slice.items(.subject)[i];
        if (std.mem.indexOfScalar(EntityId, out[0..count], member) != null) continue;
        if (std.mem.indexOfScalar(EntityId, extra[0..extra_n], member) != null) continue;
        if (extra_n < extra.len) {
            extra[extra_n] = member;
            extra_n += 1;
        }
    }
    std.mem.sort(EntityId, extra[0..extra_n], {}, struct {
        fn less(_: void, a: EntityId, b: EntityId) bool {
            return a.to_int() < b.to_int();
        }
    }.less);
    for (extra[0..extra_n]) |member| {
        if (count == out.len) break;
        out[count] = member;
        count += 1;
    }
    return out[0..count];
}

pub fn is_in_party(world: *const World, compiled: *const CompiledProgram, member: EntityId) bool {
    var buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
    return std.mem.indexOfScalar(EntityId, active_party(world, compiled, &buf), member) != null;
}

/// Makes `member` of the active party the one the player plays (P50-25, D-222, P68-03): the stage
/// moves to the scene the member stands in, so `on leave` and `on enter` run on the next tick,
/// and `Switches(<Member>)` fires. No tick passes. The host keeps `member` as its player and
/// tells its display bridge (`set_active_character`).
pub fn switch_player(vm: *VM, compiled: *const CompiledProgram, member: EntityId) !void {
    if (!is_in_party(vm.world, compiled, member)) return error.NotInParty;
    if (vm.spatial) |sp| if (sp.get_current_waypoint(member)) |wp| if (sp.graph.get_waypoint(wp)) |w| {
        if (vm.current_scene == null or vm.current_scene.? != w.room) try vm.transition_to_scene(w.room);
    };
    // A program with a wide room records who is played, so a camera in any wide room the
    // member walks into follows them, not the script's first actor (D-308).
    if (has_wide_room(&compiled.art)) try camera_mod.set_player(vm.world, member);
    // In a wide room the camera follows the member now played (D-308).
    if (vm.current_scene) |scene| if (compiled.art.room_width(scene) > @import("image.zig").ART_WIDTH) {
        const camera = try vm.world.intern_entity(camera_mod.CAMERA_ENTITY);
        try vm.world.remember(camera, try vm.world.intern_relation_kind(camera_mod.ORDER_RELATION, .property, .number), camera_mod.pack_order(.follows, 0), 0);
        try vm.world.remember(camera, try vm.world.intern_relation_kind(camera_mod.ON_RELATION, .property, .entity), member.to_int(), 0);
    };
    _ = try vm.fire_cue(compiled, SWITCH_CUE, member, null, null);
}

/// If `InParty` removed `current_player` while other `InParty` members remain, switches control
/// to the first remaining member and returns them (P68-03, D-321). Returns null when no switch
/// is needed or when no `InParty` member remains.
pub fn reconcile_party_player(vm: *VM, compiled: *const CompiledProgram, current_player: EntityId) !?EntityId {
    if (vm.world.lookup_relation(IN_PARTY_RELATION) == null) return null;
    var buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
    const members = active_party(vm.world, compiled, &buf);
    if (members.len == 0) return null;
    if (std.mem.indexOfScalar(EntityId, members, current_player) != null) return null;
    const next = members[0];
    try switch_player(vm, compiled, next);
    return next;
}

/// Whether any room's backdrop is wider than one screen (D-308).
fn has_wide_room(art: *const @import("image.zig").Art) bool {
    for (art.backdrops) |b| if (art.room_width(b.scene) > @import("image.zig").ART_WIDTH) return true;
    return false;
}

/// Whether pressing the script's `index`-th button now would do nothing because it waits
/// (P74-26, D-373): it is declared `waits` and a choice set is open. A host shows such a button
/// disabled and ignores a press of it, saying nothing and taking no tick.
/// True when `actor` is the unseen player of a first-person game (`player <Name> unseen`,
/// D-375): hosts never draw it or let a click hit it, and it never walks, by click or by a typed
/// line, so it acts on what it names from where it stands.
pub fn player_unseen(compiled: *const CompiledProgram, actor: EntityId) bool {
    return compiled.player_unseen and actor != .none and actor == compiled.player;
}

pub fn button_waits(world: *const World, compiled: *const CompiledProgram, index: usize) bool {
    if (index >= compiled.buttons.items.len) return false;
    return compiled.buttons.items[index].waits and dialogue_mod.view(world) != null;
}

/// Presses the script's `index`-th `button` for `actor` (P50-24, D-221): an open dialogue offer
/// closes, as for any action of the player's own, and the button's cue fires with `actor`. A
/// button declared `waits` does nothing while a set is open, so a routine waiting on the set is
/// never stranded (P74-26, D-373); check `button_waits` first to tell that apart from a cue no
/// handler answers. Returns whether a handler answered; the host then takes a tick, as for a
/// typed command.
pub fn press_button(vm: *VM, compiled: *const CompiledProgram, actor: EntityId, index: usize) !bool {
    if (index >= compiled.buttons.items.len) return error.UnknownButton;
    if (input_locked(vm.world)) return false;
    if (button_waits(vm.world, compiled, index)) return false;
    if (dialogue_mod.view(vm.world)) |open| try dialogue_mod.clear_open(vm.world, open.speaker);
    return (try vm.fire_cue(compiled, compiled.buttons.items[index].cue, actor, null, null)) != null;
}

/// Turns the player and a resting person toward each other (P61-04, D-284), as a host does
/// when the player's verb (other than LOOK) reaches a person. A no-op for a program without
/// `Faces` (D-281), or when either is not a person.
pub fn face_each_other(world: *World, spatial: *const SpatialSystem, player: EntityId, person: EntityId) !void {
    try facing_mod.face_each_other(world, spatial, player, person);
}

/// Fires a cue for `actor` (and an optional target), runs one tick, and returns what the
/// script said in reply, if anything.
pub fn act(
    world: *World,
    vm: *VM,
    compiled: *const CompiledProgram,
    cue: []const u8,
    actor: EntityId,
    target: ?EntityId,
    buf: []u8,
) !?[]const u8 {
    var log = SpeechLog.init(buf);
    if (input_locked(world)) return null;
    _ = try vm.fire_cue(compiled, cue, actor, target, null);
    _ = try tick(vm, compiled);
    log.collect(world, vm);
    return log.message();
}

/// Runs the script's top-level statements to completion on a root fiber. Bounded so a script
/// whose top level waits forever cannot hang the host.
pub fn run_initial_statements(world: *World, vm: *VM, compiled: *const CompiledProgram) !void {
    const init_pc = compiled.initial_entry orelse return;
    const root_ent = try world.intern_entity("SimulationRoot");
    const fid = try vm.spawn_routine(root_ent, init_pc);
    var guard: usize = 0;
    while (!vm.routine_has_halted(fid) and guard < 64) : (guard += 1) {
        _ = try tick(vm, compiled);
    }
}

/// A stable 64-bit digest of the World's fact table (P34-01). Each fact contributes its
/// subject's name, its relation's name, its object or value, and its expiry tick, so the digest
/// does not depend on interning order; the per-fact hashes are sorted before they are combined,
/// so it does not depend on table order either. A golden that records it changes whenever any
/// fact does, including one no transcript line prints.
pub fn fact_digest(allocator: std.mem.Allocator, world: *const World) !u64 {
    const slice = world.facts.slice();
    const rows = try allocator.alloc(u64, world.facts.len);
    defer allocator.free(rows);
    for (rows, 0..) |*row, i| {
        var h = std.hash.Wyhash.init(0);
        h.update(world.get_entity_name(slice.items(.subject)[i]) orelse "");
        h.update(&[_]u8{0});
        const meta = world.get_relation_meta(slice.items(.relation)[i]);
        h.update(if (meta) |m| m.name else "");
        h.update(&[_]u8{0});
        h.update(std.mem.asBytes(&slice.items(.object_or_value)[i]));
        h.update(std.mem.asBytes(&slice.items(.expires_at_tick)[i]));
        row.* = h.final();
    }
    std.mem.sort(u64, rows, {}, std.sort.asc(u64));
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(rows));
}

/// Puts each cast member on the first mark of its scene (D-065), so a person the script lists
/// can be seen, named, and talked to before any routine moves them. An actor the host already
/// placed keeps its place, so call this after placing actors by hand and before starting
/// routines. Repeated calls change nothing.
pub fn place_cast(spatial: *SpatialSystem, compiled: *const CompiledProgram) !void {
    for (compiled.cast.items) |place| {
        if (spatial.agents.contains(place.actor)) continue;
        try spatial.register_entity(place.actor, place.mark, speed_of(compiled, place.actor));
    }
}

/// The name a script uses for the whole stage rather than a person (D-094).
pub const STAGE_ACTOR = "Scene";

/// Walking speed for cast members placed by `place_cast`; the same speed the stock runner
/// gives routine actors.
pub const CAST_SPEED: u32 = 10;

/// An actor's walking speed: the script's `speed` line for it (D-215), else `CAST_SPEED`.
pub fn speed_of(compiled: *const CompiledProgram, actor: EntityId) u32 {
    for (compiled.speeds.items) |s| if (s.actor == actor) return s.speed;
    return CAST_SPEED;
}

/// The actor a host's clicks and typed commands act for: the actor of the first top-level routine in source
/// order (P29-02, D-064). Routines compile in source order, so the lowest entry wins; this holds
/// for packages too, which keep entry addresses. Path initializers are skipped; path routines
/// compile after every top-level routine, so they are chosen only when no top-level routine
/// exists. Null when the script declares no routine.
pub fn player_actor(compiled: *const CompiledProgram) ?[]const u8 {
    var best_pc: usize = std.math.maxInt(usize);
    var best: ?[]const u8 = null;
    var it = compiled.routine_entries.iterator();
    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        if (std.mem.startsWith(u8, name, codegen.PATH_ROUTINE_PREFIX)) continue;
        if (entry.value_ptr.* >= best_pc) continue;
        best_pc = entry.value_ptr.*;
        best = compiled.routine_entities.get(name);
    }
    return best;
}

/// Starts a compiled script the way every stock host does (P29-03, D-066): runs the top-level
/// statements, places the cast (D-065), then starts every routine on its actor, putting any
/// actor still unplaced on the script's first mark. Returns the player (`player_actor`, else an
/// entity named `Player`). Call once, after `vm.load_compiled_rules`.
pub fn start_script(world: *World, spatial: *SpatialSystem, vm: *VM, compiled: *const CompiledProgram) !EntityId {
    try draft_mod.resolve_world_drafts(world, compiled.drafts.items, vm.active_dice().seed);
    if (world.lookup_relation(IN_PARTY_RELATION)) |rel| {
        if (compiled.party.items.len > 0) {
            for (compiled.party.items) |member| try world.remember(member, rel, 0, 0);
        } else {
            const starter: EntityId = if (compiled.player != .none)
                compiled.player
            else if (player_actor(compiled)) |name|
                try world.intern_entity(name)
            else
                .none;
            if (starter != .none) try world.remember(starter, rel, 0, 0);
        }
    }
    try run_initial_statements(world, vm, compiled);
    try place_cast(spatial, compiled);
    try spawn_script_routines(world, spatial, vm, compiled);
    // A top-level `transition` picks the room the game opens on; the cast lists have already
    // placed everyone, so the player is not carried there (D-208).
    vm.script_transition = null;
    vm.script_transition_mark = null;
    // A script's own `player` line comes first (D-214), then the first routine's actor.
    if (compiled.player != .none) return compiled.player;
    return world.intern_entity(player_actor(compiled) orelse "Player");
}

/// Starts every top-level routine again after a load from another build of the game (P48-08,
/// D-162), which keeps the facts and restores no fiber. Initial statements and cast placement
/// do not run again: the loaded facts are the story so far. Path routines are the host's to
/// restart, as they were the host's to start (D-052).
pub fn restart_routines(world: *World, spatial: *SpatialSystem, vm: *VM, compiled: *const CompiledProgram) !void {
    try spawn_script_routines(world, spatial, vm, compiled);
}

fn spawn_script_routines(world: *World, spatial: *SpatialSystem, vm: *VM, compiled: *const CompiledProgram) !void {
    const first_mark: ?spatial_mod.WaypointId = if (spatial.graph.waypoints.items.len > 0) spatial.graph.waypoints.items[0].id else null;
    // Paths compile after every top-level routine (initializer first, then its routines), so an
    // entry at or past the first initializer belongs to a path. A path's initializer runs when
    // `VM.select_path` chooses it, and its routines when the host starts them (D-052); started
    // here, every path would lock the others' gates, and a muted routine whose guard had not run
    // yet would run its body once its path was chosen.
    var first_path_pc: usize = std.math.maxInt(usize);
    var paths_it = compiled.routine_entries.iterator();
    while (paths_it.next()) |entry| {
        if (std.mem.startsWith(u8, entry.key_ptr.*, codegen.PATH_ROUTINE_PREFIX)) first_path_pc = @min(first_path_pc, entry.value_ptr.*);
    }
    var it = compiled.routine_entries.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.* >= first_path_pc) continue;
        const actor_name = compiled.routine_entities.get(entry.key_ptr.*) orelse "Player";
        const actor = try world.intern_entity(actor_name);
        // `Scene` names the whole stage (`say ... to Scene`, scene-wide `animate`); a routine
        // on it, such as the weather, runs without a body on a mark, so no one is drawn there.
        if (first_mark) |mark| {
            if (!std.mem.eql(u8, actor_name, STAGE_ACTOR) and !spatial.agents.contains(actor)) try spatial.register_entity(actor, mark, speed_of(compiled, actor));
        }
        _ = try vm.spawn_routine(actor, entry.value_ptr.*);
    }
}

/// Starts one named routine for one named actor. If the script did not place that actor through
/// `cast:`, the actor starts on the graph's first waypoint at `speed` (P38-03, D-107). This is
/// the supported test/custom-host boundary for routine lookup; program tables remain internal.
pub fn start_routine(
    world: *World,
    spatial: *SpatialSystem,
    vm: *VM,
    compiled: *const CompiledProgram,
    routine: []const u8,
    actor_name: []const u8,
    speed: u32,
) !vm_mod.FiberId {
    const entry = compiled.routine_entries.get(routine) orelse return error.UnknownRoutine;
    const actor = try world.intern_entity(actor_name);
    if (!spatial.agents.contains(actor)) {
        if (spatial.graph.waypoints.items.len == 0) return error.NoWaypoints;
        try spatial.register_entity(actor, spatial.graph.waypoints.items[0].id, speed);
    }
    return vm.spawn_routine(actor, entry);
}

/// True when `subject` holds the state `state` (a `X is state` fact), regardless of value.
pub fn has_state(world: *const World, subject: EntityId, state: []const u8) bool {
    const rel = world.lookup_relation(state) orelse return false;
    return world.has_fact(subject, rel, null);
}

/// Moves a waypoint to world coordinates, for hosts that lay out compiler-generated marks.
pub fn place_waypoint(spatial: *SpatialSystem, wp_id: u16, x: i32, y: i32) void {
    if (spatial.graph.get_waypoint(wp_id)) |wp| spatial.graph.waypoints.items[wp.id - 1].pos = .{ .x = x, .y = y };
}

/// World snapshots indexed by position, for scrubbing and rewind (D-011, D-033).
///
/// Scrubbing restores a past snapshot without discarding later ones, so the player can scrub
/// back and forth freely. The future is discarded only when the clock advances from a past
/// point (`discard_after`), which records a divergent timeline.
pub const Timeline = struct {
    pub const Snapshot = struct {
        world: std.array_list.Managed(u8),
        temporal: ?std.array_list.Managed(u8) = null,
        /// A whole run, written by the save's own serializer: the world, walking agents, the
        /// VM's fibers, scene, and rule edges, the dice, and the temporal state (D-184). Set by
        /// `record_run`; `world` is then empty.
        run: bool = false,

        pub fn deinit(self: *Snapshot) void {
            self.world.deinit();
            if (self.temporal) |*temporal| temporal.deinit();
        }
    };

    snapshots: std.array_list.Managed(Snapshot),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Timeline {
        return .{ .snapshots = std.array_list.Managed(Snapshot).init(allocator), .allocator = allocator };
    }

    pub fn deinit(self: *Timeline) void {
        for (self.snapshots.items) |*snapshot| snapshot.deinit();
        self.snapshots.deinit();
    }

    pub fn len(self: *const Timeline) usize {
        return self.snapshots.items.len;
    }

    /// Index of the newest snapshot (0 when only the initial state is recorded).
    pub fn last_index(self: *const Timeline) usize {
        return if (self.snapshots.items.len == 0) 0 else self.snapshots.items.len - 1;
    }

    pub fn record(self: *Timeline, world: *const World) !void {
        try self.record_with_temporal(world, null);
    }

    /// Records the world and, when supplied, the complete temporal hypervisor state.
    pub fn record_with_temporal(
        self: *Timeline,
        world: *const World,
        hypervisor: ?*const TemporalHypervisor,
    ) !void {
        var snapshot = Snapshot{ .world = std.array_list.Managed(u8).init(self.allocator) };
        errdefer snapshot.deinit();
        var lw1 = ListWriter.init(&snapshot.world);
        try world.save_state(&lw1.writer);
        if (hypervisor) |live| {
            var temporal = std.array_list.Managed(u8).init(self.allocator);
            errdefer temporal.deinit();
            var lw2 = ListWriter.init(&temporal);
            try temporal_mod.TemporalSnapshot.write(live, &lw2.writer);
            snapshot.temporal = temporal;
        }
        try self.snapshots.append(snapshot);
    }

    /// Restores snapshot `index` (clamped to the newest) into `world`, keeping later snapshots.
    /// Returns the index restored, or null when the timeline is empty.
    pub fn restore(self: *const Timeline, world: *World, index: usize) !?usize {
        return self.restore_with_temporal(world, null, index);
    }

    /// Restores the world and temporal hypervisor together. When a hypervisor is supplied, the
    /// snapshot must contain a temporal envelope; a world-only snapshot would desynchronize it.
    pub fn restore_with_temporal(
        self: *const Timeline,
        world: *World,
        hypervisor: ?*TemporalHypervisor,
        index: usize,
    ) !?usize {
        if (self.snapshots.items.len == 0) return null;
        const i = @min(index, self.snapshots.items.len - 1);
        const snapshot = &self.snapshots.items[i];
        var world_stream: std.Io.Reader = .fixed(snapshot.world.items);
        try world.restore_state(&world_stream);

        if (hypervisor) |live| {
            const temporal_bytes = &(snapshot.temporal orelse return error.MissingTemporalSnapshot);
            var temporal_stream: std.Io.Reader = .fixed(temporal_bytes.items);
            var temporal = try temporal_mod.TemporalSnapshot.read(self.allocator, world, &temporal_stream);
            defer temporal.deinit();
            try temporal.validate(world);
            try temporal.apply(live);
        }
        return i;
    }

    /// Records the whole run, as a save holds it, so a rewind restores routines and dice
    /// exactly as they were (D-168, D-184).
    pub fn record_run(self: *Timeline, world: *const World, spatial: ?*const SpatialSystem, vm: *const VM, hypervisor: ?*const TemporalHypervisor) !void {
        var snapshot = Snapshot{ .world = std.array_list.Managed(u8).init(self.allocator), .run = true };
        errdefer snapshot.deinit();
        var lw = ListWriter.init(&snapshot.world);
        _ = try save_mod.write_save_state_with_temporal(self.allocator, &lw.writer, world, spatial, vm, hypervisor, .{});
        try self.snapshots.append(snapshot);
    }

    /// Restores run snapshot `index` (clamped). With `keep_dice`, the script's `rewinds reroll`,
    /// the run's generator is left where it is, and so is a live branch's when the snapshot
    /// is inside the same branch, so the same action can roll differently.
    pub fn restore_run(
        self: *const Timeline,
        world: *World,
        spatial: ?*SpatialSystem,
        vm: *VM,
        hypervisor: ?*TemporalHypervisor,
        index: usize,
        keep_dice: bool,
    ) !?usize {
        if (self.snapshots.items.len == 0) return null;
        const i = @min(index, self.snapshots.items.len - 1);
        const snapshot = &self.snapshots.items[i];
        if (!snapshot.run) return error.NotARunSnapshot;
        const run_dice = vm.dice;
        const branch_dice = if (hypervisor) |hv| hv.branch_dice else null;
        var stream: std.Io.Reader = .fixed(snapshot.world.items);
        if (hypervisor) |hv| {
            _ = try save_mod.read_save_state_with_temporal(self.allocator, &stream, world, spatial, vm, hv);
        } else {
            _ = try save_mod.read_save_state(self.allocator, &stream, world, spatial, vm);
        }
        if (keep_dice) {
            vm.dice = run_dice;
            if (hypervisor) |hv| {
                if (hv.branch_dice != null and branch_dice != null and hv.branch_dice.?.seed == branch_dice.?.seed) {
                    hv.branch_dice = branch_dice;
                }
            }
        }
        if (hypervisor) |hv| {
            vm.bind_world(hv.active_world());
            vm.branch_dice = hv.active_dice();
        } else {
            vm.bind_world(world);
            vm.branch_dice = null;
        }
        return i;
    }

    /// Drops the newest run snapshot and restores the one before it.
    pub fn step_back_run(self: *Timeline, world: *World, spatial: ?*SpatialSystem, vm: *VM, hypervisor: ?*TemporalHypervisor, keep_dice: bool) !?usize {
        if (self.snapshots.items.len < 2) return null;
        self.discard_after(self.snapshots.items.len - 2);
        return try self.restore_run(world, spatial, vm, hypervisor, self.snapshots.items.len - 1, keep_dice);
    }

    /// Drops every snapshot after `index`.
    pub fn discard_after(self: *Timeline, index: usize) void {
        if (index + 1 >= self.snapshots.items.len) return;
        for (self.snapshots.items[index + 1 ..]) |*snapshot| snapshot.deinit();
        self.snapshots.shrinkRetainingCapacity(index + 1);
    }

    /// Drops every recorded snapshot, leaving the timeline empty.
    pub fn reset(self: *Timeline) void {
        for (self.snapshots.items) |*snapshot| snapshot.deinit();
        self.snapshots.clearRetainingCapacity();
    }

    /// Drops the newest snapshot and restores the one before it. Returns the index restored.
    pub fn step_back(self: *Timeline, world: *World) !?usize {
        return self.step_back_with_temporal(world, null);
    }

    pub fn step_back_with_temporal(self: *Timeline, world: *World, hypervisor: ?*TemporalHypervisor) !?usize {
        if (self.snapshots.items.len < 2) return null;
        self.discard_after(self.snapshots.items.len - 2);
        return try self.restore_with_temporal(world, hypervisor, self.snapshots.items.len - 1);
    }
};

/// Interactive loop scaffold (D-033). A host owns its loop and its game-specific actions; the
/// session handles the actions every game shares and the timing of ticks:
///
///     while (true) {
///         const action = window.poll_events(session.frame());
///         if (action == .quit) break;
///         if (!try session.handle_common(action)) switch (action) { ...game actions... };
///         if (session.tick_due()) { ...pre-tick rules...; _ = try session.advance(); ...post-tick... }
///         session.render();
///     }
///
/// `cursor` is the timeline index the world currently shows. Advancing from a past cursor
/// discards the newer snapshots first.
/// A doorway between scenes (D-094, D-100), defined beside the spatial graph so compiled
/// programs can carry a script's own (D-199). Desktop hosts and browser decks share one list
/// per game, and the program's exits are taken after it (`take_exit_here`).
pub const Exit = spatial_mod.Exit;

/// Adds the doorway marks `exits` ask for that the script did not declare.
pub fn add_exit_marks(world: *World, spatial: *SpatialSystem, exits: []const Exit) !void {
    for (exits) |exit| {
        const at = exit.add_at orelse continue;
        const scene = world.lookup_entity(exit.scene) orelse return error.UnknownScene;
        if (spatial.graph.find_waypoint_in_room(scene, exit.mark) != null) continue;
        var nearest: ?u16 = null;
        var best: i64 = std.math.maxInt(i64);
        for (spatial.graph.waypoints.items) |wp| {
            if (wp.room != scene) continue;
            const dx: i64 = wp.pos.x - at.x;
            const dy: i64 = wp.pos.y - at.y;
            if (dx * dx + dy * dy < best) {
                best = dx * dx + dy * dy;
                nearest = wp.id;
            }
        }
        const id = try spatial.graph.add_waypoint(scene, at.x, at.y, exit.mark);
        if (nearest) |n| try spatial.graph.connect(n, id, null);
    }
}

/// Takes the exit on the mark `player` stands on, if one leads out of the scene on stage.
/// Returns the exit taken.
pub fn take_exit_here(world: *const World, spatial: *SpatialSystem, vm: *VM, exits: []const Exit, player: EntityId) !?Exit {
    if (exits.len == 0) return null;
    const agent = spatial.agents.get(player) orelse return null;
    // A player resting on a walk area's spot is not on the doorway's mark (D-282).
    if (!spatial.on_mark(&agent)) return null;
    const here = spatial.graph.get_waypoint(agent.current_wp) orelse return null;
    // A script that never names its opening scene plays in the player's room, as the browser
    // shows it (D-071); the command line keeps no scene of its own, so read the room (D-199).
    const scene = vm.current_scene orelse here.room;
    const scene_name = world.get_entity_name(scene) orelse return null;
    for (exits) |exit| {
        if (!std.mem.eql(u8, exit.scene, scene_name) or !std.mem.eql(u8, exit.mark, here.name)) continue;
        const to = world.lookup_entity(exit.to_scene) orelse return null;
        try vm.transition_to_scene(to);
        _ = try spatial.transition_actor(player, to, spatial.graph.find_waypoint_in_room(to, exit.to_mark));
        return exit;
    }
    return null;
}

/// Brings the player along after a tick in which the script's `transition to scene` moved the
/// stage to a room the player is not standing in (P49-07, D-208): the player is placed on that
/// room's first mark, so typed commands and clicks act in the room the window shows. A player
/// with no place on the map (the stage actor `Scene`) and a room with no marks are left alone.
/// Returns true when the player moved. Call after every tick, beside the exit check.
pub fn follow_transition(vm: *VM, spatial: *SpatialSystem, player: EntityId) !bool {
    const scene = vm.script_transition orelse return false;
    const mark = vm.script_transition_mark;
    vm.script_transition = null;
    vm.script_transition_mark = null;
    if (player == .none) return false;
    const wp = spatial.get_current_waypoint(player) orelse return false;
    // `at Mark` names the arrival point (D-214): the player goes there even within the room.
    if (mark) |m| {
        const name = vm.world.get_entity_name(m) orelse return false;
        const target = spatial.graph.find_waypoint_in_room(scene, name) orelse return false;
        if (target == wp) return false;
        return spatial.transition_actor(player, scene, target);
    }
    const here = (spatial.graph.get_waypoint(wp) orelse return false).room;
    if (here == scene) return false;
    if (spatial.graph.get_first_waypoint_in_room(scene) == null) return false;
    return spatial.transition_actor(player, scene, null);
}

/// Takes an exit on the mark `player` stands on: the host's own `exits` first, then the
/// exits the script declares in its room blocks (P47-11, D-199). Returns the exit taken.
pub fn take_any_exit_here(world: *const World, spatial: *SpatialSystem, vm: *VM, exits: []const Exit, compiled: *const CompiledProgram, player: EntityId) !?Exit {
    if (try take_exit_here(world, spatial, vm, exits, player)) |exit| return exit;
    return take_exit_here(world, spatial, vm, compiled.exits.items, player);
}

/// The doorway a WALK on `prop` leaves through (D-337), taken: when the prop's `walk to` point
/// stands on an exit's own mark in the scene on stage, and the player has stopped there, the
/// click meant "go through", as a WALK on that mark does (D-094). A prop with no `walk to` line,
/// or one whose point is off the mark, leads nowhere, so a WALK on a prop beside a doorway
/// never leaves by accident. The host's exits come first, then the script's (D-199).
pub fn take_prop_exit(world: *const World, spatial: *SpatialSystem, vm: *VM, exits: []const Exit, compiled: *const CompiledProgram, player: EntityId, prop: EntityId) !?Exit {
    if (player == .none) return null;
    const scene = vm.current_scene orelse return null;
    const reach = spatial.prop_reach(scene, prop) orelse return null;
    if (!reach.walk_to) return null;
    const mark = spatial.graph.get_waypoint(reach.mark) orelse return null;
    if (reach.stand.x != mark.pos.x or reach.stand.y != mark.pos.y) return null;
    if (spatial.is_moving(player)) return null;
    const here = spatial.get_position(player) orelse return null;
    if (here.x != reach.stand.x or here.y != reach.stand.y) return null;
    const scene_name = world.get_entity_name(scene) orelse return null;
    for ([_][]const Exit{ exits, compiled.exits.items }) |list| for (list) |exit| {
        if (!std.mem.eql(u8, exit.scene, scene_name) or !std.mem.eql(u8, exit.mark, mark.name)) continue;
        const to = world.lookup_entity(exit.to_scene) orelse return null;
        try vm.transition_to_scene(to);
        _ = try spatial.transition_actor(player, to, spatial.graph.find_waypoint_in_room(to, exit.to_mark));
        return exit;
    };
    return null;
}

pub const Session = struct {
    world: *World,
    spatial: *SpatialSystem,
    vm: *VM,
    compiled: *const CompiledProgram,
    bridge: *display_mod.DisplayBridge,
    window: *display_mod.DisplayWindow,
    hypervisor: ?*TemporalHypervisor = null,
    timeline: Timeline,
    cursor: usize = 0,
    is_paused: bool = false,
    step_requested: bool = false,
    last_tick_ms: i64,
    /// The game's doorways and who walks through them (D-100); empty, none are taken.
    exits: []const Exit = &.{},
    player: ?EntityId = null,

    /// Records the initial state as snapshot 0 and publishes the first frame.
    pub fn init(
        allocator: std.mem.Allocator,
        world: *World,
        spatial: *SpatialSystem,
        vm: *VM,
        compiled: *const CompiledProgram,
        bridge: *display_mod.DisplayBridge,
        window: *display_mod.DisplayWindow,
    ) !Session {
        return initWithHypervisor(allocator, world, spatial, vm, compiled, bridge, window, null);
    }

    /// Initializes a session whose timeline and game menu must carry temporal hypervisor state.
    pub fn initWithHypervisor(
        allocator: std.mem.Allocator,
        world: *World,
        spatial: *SpatialSystem,
        vm: *VM,
        compiled: *const CompiledProgram,
        bridge: *display_mod.DisplayBridge,
        window: *display_mod.DisplayWindow,
        hypervisor: ?*TemporalHypervisor,
    ) !Session {
        var s = Session{
            .world = world,
            .spatial = spatial,
            .vm = vm,
            .compiled = compiled,
            .bridge = bridge,
            .window = window,
            .hypervisor = hypervisor,
            .timeline = Timeline.init(allocator),
            .last_tick_ms = now_ms(window),
        };
        // A new game in a real window rolls from the clock, so players get variety; a headless
        // window, as tests and goldens use, keeps the VM's seed (D-184). A host that wants a
        // particular run calls `seed` afterwards.
        if (!window.is_headless) {
            if (window.io) |io| s.vm.set_seed(@truncate(@as(u96, @bitCast(std.Io.Timestamp.now(io, .real).toNanoseconds()))));
        }
        if (hypervisor) |hv| hv.run_seed = vm.dice.seed;
        s.sync_active_world();
        // The script's own art draws in this window (P46-03); a game without art keeps its theme.
        window.set_art(&compiled.art);
        // Saves from this window name this build, and loads refuse another's (P48-08, D-162).
        window.save_manager.program = compiled.identity();
        // Names on screen read the script's `name` lines (P48-09, D-179).
        @import("display/dialogue_panel.zig").use_display_names(world);
        try initialize_subsystems(s.active_world(), compiled);
        try s.record_snapshot();
        s.refresh();
        return s;
    }

    pub fn deinit(self: *Session) void {
        const dp = @import("display/dialogue_panel.zig");
        dp.clear_display_names_for(self.world);
        dp.clear_display_names_for(self.active_world());
        self.timeline.deinit();
    }

    pub fn frame(self: *const Session) *const display_mod.RenderFrame {
        return self.bridge.get_frame();
    }

    /// Returns the arena that receives gameplay actions. Temporal sessions route actions to a
    /// live branch; ordinary sessions and resolved branches use the primary world.
    pub fn active_world(self: *Session) *World {
        if (self.hypervisor) |hypervisor| return hypervisor.active_world();
        return self.world;
    }

    /// Rebinds the VM after a branch fork, temporal restore, or collapse. This is idempotent and
    /// may be called after a host advances its hypervisor outside `Session.advance`.
    pub fn sync_active_world(self: *Session) void {
        self.vm.bind_world(self.active_world());
        self.vm.branch_dice = if (self.hypervisor) |hv| hv.active_dice() else null;
    }

    /// Starts the run's dice from `seed` and records it as the run's (D-168, D-184): a branch
    /// opened later mixes its seed from this one. The timeline restarts here, since earlier
    /// snapshots rolled from another seed.
    pub fn seed(self: *Session, run_seed: u64) !void {
        self.vm.set_seed(run_seed);
        if (self.hypervisor) |hv| hv.run_seed = run_seed;
        self.timeline.reset();
        try self.record_snapshot();
        self.cursor = 0;
    }

    fn current_world(self: *const Session) *const World {
        return if (self.hypervisor) |hypervisor|
            if (hypervisor.branch_active and hypervisor.branch_world != null) &hypervisor.branch_world.? else self.world
        else
            self.world;
    }

    /// The open dialogue, reconstructed from World facts, or null (P32-30, D-046).
    pub fn dialogue_view(self: *const Session) ?dialogue_mod.View {
        return dialogue_mod.view(self.current_world());
    }

    fn active_player_entity(self: *const Session, w: *const World) EntityId {
        if (self.player) |p| return p;
        if (player_actor(self.compiled)) |name| {
            if (w.lookup_entity(name)) |e| return e;
        }
        return w.lookup_entity("Player") orelse .none;
    }

    /// The hint for the session's player at `tier`, or null when all goals hold (P48-19, D-176).
    pub fn hint(self: *const Session, tier: hint_mod.Tier, buf: []u8) !?hint_mod.Hint {
        const w = self.current_world();
        return @import("host.zig").hint(w, self.compiled, self.active_player_entity(w), tier, buf);
    }

    /// A decision's stage and chosen option in the active world (P48-19, D-176).
    pub fn decision(self: *const Session, entity: EntityId) decision_mod.Status {
        return @import("host.zig").decision(self.current_world(), entity);
    }

    /// A dilemma's stage and outcome in the active world (P48-19, D-176).
    pub fn dilemma(self: *const Session, entity: EntityId) dilemma_mod.Status {
        return @import("host.zig").dilemma(self.current_world(), entity);
    }

    /// A character's value on `axis` and whether the session's player knows it (P48-19, D-176).
    pub fn known_value(self: *const Session, character: EntityId, axis: EntityId) value_mod.KnownValue {
        const w = self.current_world();
        return @import("host.zig").known_value(w, self.active_player_entity(w), character, axis);
    }

    /// Selects an offered choice. Scripted choices resume the suspended fiber and advance one
    /// tick so the chosen body runs; generated choices record the selection for the host.
    pub fn choose_dialogue(self: *Session, index: usize) !?dialogue_mod.Selection {
        const selection = (try self.vm.choose(index)) orelse return null;
        if (selection.is_scripted()) {
            _ = try self.advance();
        } else {
            try self.record_now();
        }
        return selection;
    }

    /// Captures and publishes the current state.
    pub fn refresh(self: *Session) void {
        self.sync_active_world();
        @import("display/dialogue_panel.zig").use_display_names(self.active_world());
        self.bridge.capture_frame(self.active_world(), self.spatial, self.vm);
        self.bridge.set_max_history_tick(self.timeline.last_index());
        self.bridge.swap();
        const w = self.active_world();
        @import("host.zig").sync_menu(&self.window.menu, w, self.compiled, self.active_player_entity(w));
    }

    /// Handles pause, single-step, scrub, rewind, and save/load actions. Returns true when the
    /// action was consumed; the host handles everything else.
    pub fn handle_common(self: *Session, action: display_mod.UserAction) !bool {
        const restoring = switch (action) {
            .quick_load, .load_slot => true,
            else => false,
        };
        if (self.window.handle_save_action_with_temporal(action, self.world, self.spatial, self.vm, self.bridge, &self.is_paused, self.hypervisor)) {
            if (!restoring or self.window.save_manager.last_load_succeeded) {
                self.sync_active_world();
                self.vm.sync_dialogue();
            }
            if (restoring and self.window.save_manager.last_load_succeeded) {
                if (self.window.save_manager.last_load_restarted_routines) {
                    // A save from another build kept its facts but no routine (D-162).
                    try restart_routines(self.world, self.spatial, self.vm, self.compiled);
                }
                // A loaded save has no persisted timeline. Start a new one from the loaded state
                // so a later rewind cannot jump into the pre-load future.
                self.timeline.reset();
                try self.record_snapshot();
                self.cursor = 0;
                self.window.cut_motion();
            }
            self.refresh();
            return true;
        }
        switch (action) {
            .toggle_pause => self.is_paused = !self.is_paused,
            .step_tick => self.step_requested = true,
            .scrub_to_tick => |target| {
                if (try self.jump_to(target)) |i| {
                    var buf: [64]u8 = undefined;
                    const text = std.fmt.bufPrint(&buf, "Time-travel: tick {d} of {d} (paused)", .{ i, self.timeline.last_index() }) catch "Time-travel";
                    self.window.set_cue_banner(text, 90);
                }
            },
            .rewind => {
                if (try self.timeline.step_back_run(self.world, self.spatial, self.vm, self.hypervisor, self.compiled.rewinds_reroll)) |i| {
                    self.cursor = i;
                    self.window.cut_motion();
                    self.sync_active_world();
                    self.vm.sync_dialogue();
                    self.refresh();
                    self.window.set_cue_banner("Stepped back one snapshot.", 60);
                }
            },
            else => return false,
        }
        return true;
    }

    /// Shows snapshot `index` (clamped), pauses, and keeps the future for further scrubbing.
    /// Hosts with their own rewind gesture (jump to the opening, say) call this before
    /// `handle_common` sees the action. Returns the index shown.
    pub fn jump_to(self: *Session, index: usize) !?usize {
        const i = (try self.timeline.restore_run(self.world, self.spatial, self.vm, self.hypervisor, index, self.compiled.rewinds_reroll)) orelse return null;
        self.cursor = i;
        self.window.cut_motion();
        self.sync_active_world();
        self.vm.sync_dialogue();
        self.is_paused = true;
        self.refresh();
        return i;
    }

    /// True when the clock should advance now: the interval elapsed while running, or a single
    /// step was requested. Consumes the step request and restarts the interval.
    pub fn tick_due(self: *Session) bool {
        const now = now_ms(self.window);
        const due = self.step_requested or (!self.is_paused and !self.window.holds_clock() and self.clock_runs() and now - self.last_tick_ms >= self.window.current_tick_interval_ms);
        if (due) {
            self.step_requested = false;
            self.last_tick_ms = now;
        }
        return due;
    }

    /// Whether the clock may advance on its own: always for a realtime game, and for a turn
    /// game only while the player walks, so a walk passes time and stops with them (D-188).
    pub fn clock_runs(self: *const Session) bool {
        if (!self.compiled.turn_clock) return true;
        const p = self.player orelse return false;
        return self.spatial.is_moving(p);
    }

    /// Asks for one tick now, as a player action that takes a turn does under a turn clock
    /// (D-188): a resolved typed command (`CommandReply.turn`) or a click that acts on
    /// something. Engine actions (save, load, rewind, scrub, hints) never call it.
    pub fn take_turn(self: *Session) void {
        self.step_requested = true;
    }

    /// Advances one host tick, records it, and publishes the frame; in a turn game it then
    /// settles the turn, ticking again while handlers wait for the next tick (D-270). Returns
    /// the weaves re-dispatched. Advancing from a scrubbed-back cursor first discards the newer
    /// future.
    pub fn advance(self: *Session) !usize {
        var dispatched = try self.advance_once();
        var settled: usize = 0;
        while (settle_more(self.vm, self.compiled, settled)) : (settled += 1) {
            dispatched += try self.advance_once();
        }
        return dispatched;
    }

    fn advance_once(self: *Session) !usize {
        self.timeline.discard_after(self.cursor);
        self.sync_active_world();
        const walking_before = if (self.player) |p| self.spatial.is_moving(p) else false;
        const dispatched = try tick(self.vm, self.compiled);
        if (self.bridge.audio_bridge) |ab| flush_echoes(self.vm, self.compiled, ab);
        if (self.compiled.turn_clock) {
            if (self.player) |p| if (self.spatial.is_moving(p)) {
                self.is_paused = false;
            };
        }
        // A plain walk that ended on a doorway this tick leaves through it; a walk to act on
        // something (D-092) does not, though the mark beside a prop may be a doorway.
        if (walking_before and self.window.approach == null) {
            if (self.player) |p| if (!self.spatial.is_moving(p)) {
                _ = try self.leave_through(p);
            };
        }
        // After the exit check: a player set down on a doorway mark stays there (D-208).
        // A walk to act on something in the room left behind is dropped with it.
        if (self.player) |p| if (try follow_transition(self.vm, self.spatial, p)) {
            self.window.approach = null;
        };
        try self.record_snapshot();
        self.cursor = self.timeline.last_index();
        self.refresh();
        return dispatched;
    }

    /// Walks the player to `wp`, as a WALK click asks. Already standing on a doorway mark, the
    /// player leaves through it at once. Returns false when there is no way there.
    pub fn walk_player(self: *Session, wp: u16) !bool {
        const p = self.player orelse return false;
        // `walk_to` reports false for a walk to the mark the player already stands on, which
        // is how a click on a doorway underfoot asks to leave. A walk over to act on something
        // ends without arriving (D-220).
        // A click on a walk area's floor walks on past the mark to its spot (D-282).
        const spot = self.window.take_walk_spot();
        const ok = if (spot) |s|
            try self.spatial.walk_to_spot(null, p, wp, s.spot, s.direct)
        else if (self.window.approach != null) try self.spatial.walk_to_act(null, p, wp) else try self.spatial.walk_to(p, wp);
        // A walk the player asks for resumes a paused clock, whatever the clock (D-283).
        if (self.spatial.is_moving(p)) self.is_paused = false;
        if (!self.spatial.is_moving(p) and try self.leave_through(p)) {
            try self.record_now();
            return true;
        }
        return ok;
    }

    fn leave_through(self: *Session, p: EntityId) !bool {
        const exit = (try take_any_exit_here(self.active_world(), self.spatial, self.vm, self.exits, self.compiled, p)) orelse return false;
        var name_buf: [48]u8 = undefined;
        var buf: [80]u8 = undefined;
        const name = @import("display/dialogue_panel.zig").named(self.active_world(), exit.to_scene, &name_buf);
        self.window.set_cue_banner(phrase_mod.render(self.active_world(), .arrive_scene, &.{.{ .slot = "scene", .value = name }}, &buf) catch exit.to_scene, 0);
        self.refresh();
        return true;
    }

    /// Records the current state as a new snapshot without ticking, for host actions that change
    /// the world between ticks (a woven phrase, a REPL command).
    pub fn record_now(self: *Session) !void {
        self.timeline.discard_after(self.cursor);
        try self.record_snapshot();
        self.cursor = self.timeline.last_index();
        self.refresh();
    }

    /// Every snapshot is the whole run (D-184), so a rewind or a scrub is a load from memory.
    fn record_snapshot(self: *Session) !void {
        try self.timeline.record_run(self.world, self.spatial, self.vm, self.hypervisor);
    }

    pub fn render(self: *Session) void {
        // The window glides people and the camera between the last two ticks (D-312).
        if (self.window.io != null) self.window.set_tick_elapsed(now_ms(self.window) - self.last_tick_ms, self.is_paused);
        self.window.render_frame(self.bridge.get_frame(), self.is_paused);
    }
};

// --- Tests (P32-16) ---

const testing = std.testing;

test "P32-16: SpeechLog collects every say line of a tick, speaker first" {
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const chunk_mod = @import("bytecode.zig");
    var chunk = chunk_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const hero = try world.intern_entity("Hero");
    const a = try world.intern_entity("First line.");
    const b = try world.intern_entity("Second line.");
    try vm.emitted_cues.append(.{ .cue_id = SAY_CUE_ID, .args = .{ hero.to_int(), a.to_int(), 0, 0 }, .arg_count = 2 });
    try vm.emitted_cues.append(.{ .cue_id = 7, .args = .{ 0, 0, 0, 0 }, .arg_count = 0 });
    try vm.emitted_cues.append(.{ .cue_id = SAY_CUE_ID, .args = .{ hero.to_int(), b.to_int(), 0, 0 }, .arg_count = 2 });

    var buf: [128]u8 = undefined;
    var log = SpeechLog.init(&buf);
    try testing.expect(log.message() == null);
    log.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"First line.\"  \"Second line.\"", log.message().?);

    const other = try world.intern_entity("Other");
    const c = try world.intern_entity("Third line.");
    try vm.emitted_cues.append(.{ .cue_id = SAY_CUE_ID, .args = .{ other.to_int(), c.to_int(), 0, 0 }, .arg_count = 2 });
    var buf2: [128]u8 = undefined;
    var mixed = SpeechLog.init(&buf2);
    mixed.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"First line.\"  \"Second line.\"  Other: \"Third line.\"", mixed.message().?);
    var buf3: [128]u8 = undefined;
    var only = SpeechLog.init(&buf3);
    only.collect_from(&world, &vm, other);
    try testing.expectEqualStrings("Other: \"Third line.\"", only.message().?);

    var tiny: [8]u8 = undefined;
    var small = SpeechLog.init(&tiny);
    small.collect(&world, &vm); // overflow is dropped, never an error
}

test "D-080: speech_lines gives each say line of a tick on its own" {
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const chunk_mod = @import("bytecode.zig");
    var chunk = chunk_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const hero = try world.intern_entity("Hero");
    const other = try world.intern_entity("Other");
    const a = try world.intern_entity("First line.");
    const b = try world.intern_entity("Second line.");
    try vm.emitted_cues.append(.{ .cue_id = SAY_CUE_ID, .args = .{ hero.to_int(), a.to_int(), 0, 0 }, .arg_count = 2 });
    try vm.emitted_cues.append(.{ .cue_id = 7, .args = .{ 0, 0, 0, 0 }, .arg_count = 0 });
    try vm.emitted_cues.append(.{ .cue_id = SAY_CUE_ID, .args = .{ other.to_int(), b.to_int(), 0, 0 }, .arg_count = 2 });

    var lines: [4]SpeechLine = undefined;
    try testing.expectEqual(@as(usize, 2), speech_lines(&world, &vm, &lines));
    try testing.expectEqualStrings("Hero", lines[0].speaker);
    try testing.expectEqualStrings("First line.", lines[0].text);
    try testing.expectEqualStrings("Other", lines[1].speaker);
    try testing.expectEqualStrings("Second line.", lines[1].text);
    try testing.expectEqual(@as(usize, 1), speech_lines(&world, &vm, lines[0..1]));
}

test "P32-16: act fires a cue, ticks, and returns the scripted reply" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Hero, Lamp
        \\relation Lit(thing, state)
        \\remember Lit(Lamp, Hero)
        \\on cue LooksAt(Hero, Lamp):
        \\  say Hero: "It glows."
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();

    try run_initial_statements(&world, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const lamp = world.lookup_entity("Lamp").?;
    try testing.expect(has_state(&world, lamp, "Lit"));
    try testing.expect(!has_state(&world, hero, "Lit"));

    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("Hero: \"It glows.\"", (try act(&world, &vm, &compiled, "LooksAt", hero, lamp, &buf)).?);
    // A second act still hears its reply: speech is read after the tick, not by a stale index.
    try testing.expectEqualStrings("Hero: \"It glows.\"", (try act(&world, &vm, &compiled, "LooksAt", hero, lamp, &buf)).?);
}

test "P48-08: a patched build with the same save version loads the facts and restarts routines" {
    const compiler = @import("compiler.zig");
    const v1 =
        \\save version 2
        \\scene: Yard
        \\cast: Scout
        \\props: Lamp, Coin
        \\marks: Gate
        \\when Lit(Lamp) and Holds(Scout, Coin):
        \\  remember Ended(Scout)
        \\routine Rounds(Scout):
        \\  wait 2 ticks
        \\  remember Lit(Lamp)
        \\  remember Holds(Scout, Coin)
        \\  wait 50 ticks
    ;
    // The patch adds an entity first, which renumbers every other, and a new routine line.
    const v2 =
        \\save version 2
        \\entity Wren
        \\scene: Yard
        \\cast: Scout
        \\props: Lamp, Coin
        \\marks: Gate
        \\when Lit(Lamp) and Holds(Scout, Coin):
        \\  remember Ended(Scout)
        \\routine Rounds(Scout):
        \\  remember Patched(Scout)
        \\  wait 2 ticks
        \\  remember Lit(Lamp)
        \\  remember Holds(Scout, Coin)
        \\  wait 50 ticks
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    {
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, v1);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        for (0..6) |_| _ = try tick(&vm, &compiled);
        try testing.expect(world.has_fact(world.lookup_entity("Scout").?, world.lookup_relation("Ended").?, null));
        var lw = ListWriter.init(&bytes);
        _ = try save_mod.write_save_state(testing.allocator, &lw.writer, &world, &spatial, &vm, .{ .program = compiled.identity() });
    }

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, v2);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var stream: std.Io.Reader = .fixed(bytes.items);
    const meta = try save_mod.read_save_state_for(testing.allocator, &stream, &world, &spatial, &vm, compiled.identity());
    try testing.expect(meta.routines_restarted);
    try testing.expectEqual(@as(usize, 0), vm.fibers.items.len);
    const scout = world.lookup_entity("Scout").?;
    const coin = world.lookup_entity("Coin").?;
    const ended = world.lookup_relation("Ended").?;
    try testing.expect(world.has_fact(scout, world.lookup_relation("Holds").?, coin.to_int()));
    try testing.expect(world.has_fact(scout, ended, null));

    // The ending already held when the save was made, so the rule counts as fired: with its
    // fact removed it must not come back.
    _ = world.forget(scout, ended, null);
    try restart_routines(&world, &spatial, &vm, &compiled);
    for (0..4) |_| _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(scout, ended, null));
    // The patched routine ran from its start.
    try testing.expect(world.has_fact(scout, world.lookup_relation("Patched").?, null));
}

test "P23-01: host lifecycle initializes and advances declared degradation" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\degradation TestProfile:
        \\  substance TestReagent
        \\  stage Sound 1
        \\  stage Etched 1
        \\  stage Failed 0
        \\  vessel TestVial 4 3 Sound
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();

    try initialize_subsystems(&world, &compiled);
    const vial = world.lookup_entity("TestVial").?;
    const stage_rel = world.lookup_relation("ContainerStage").?;
    try testing.expectEqual(world.lookup_entity("Sound").?.to_int(), world.get_property(vial, stage_rel).?);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(world.lookup_entity("Etched").?.to_int(), world.get_property(vial, stage_rel).?);
}

test "P32-16: Timeline scrubs without losing the future and discards it only on divergence" {
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var tl = Timeline.init(testing.allocator);
    defer tl.deinit();

    const flag = try world.intern_relation("Flag", .property);
    const e = try world.intern_entity("E");
    for (0..4) |i| {
        try world.remember(e, flag, @intCast(i), 0);
        try tl.record(&world);
    }
    try testing.expectEqual(@as(usize, 3), tl.last_index());

    try testing.expectEqual(@as(?usize, 1), try tl.restore(&world, 1));
    try testing.expectEqual(@as(?u32, 1), world.get_property(e, flag));
    try testing.expectEqual(@as(usize, 4), tl.len()); // future kept while scrubbing
    try testing.expectEqual(@as(?usize, 3), try tl.restore(&world, 99)); // clamped

    tl.discard_after(1);
    try testing.expectEqual(@as(usize, 2), tl.len());
    try testing.expectEqual(@as(?usize, 0), try tl.step_back(&world));
    try testing.expectEqual(@as(?u32, 0), world.get_property(e, flag));
    try testing.expectEqual(@as(?usize, null), try tl.step_back(&world));
}

test "P31-04: Timeline restores the hypervisor branch and countdown with the world" {
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const engine = try world.intern_entity("Engine");
    var hypervisor = TemporalHypervisor.init(testing.allocator, &world);
    defer hypervisor.deinit();
    _ = try hypervisor.fork_branch(10, hero, engine);

    var timeline = Timeline.init(testing.allocator);
    defer timeline.deinit();
    _ = try hypervisor.step_tick(null);
    _ = try hypervisor.step_tick(null);
    try timeline.record_with_temporal(&world, &hypervisor);
    try testing.expectEqual(@as(u64, 2), hypervisor.ticks_elapsed);

    _ = try hypervisor.step_tick(null);
    _ = try hypervisor.step_tick(null);
    try timeline.record_with_temporal(&world, &hypervisor);
    try testing.expectEqual(@as(u64, 4), hypervisor.ticks_elapsed);

    try testing.expectEqual(@as(?usize, 0), try timeline.restore_with_temporal(&world, &hypervisor, 0));
    try testing.expectEqual(@as(u64, 2), hypervisor.ticks_elapsed);
    try testing.expectEqual(@as(u64, 2), hypervisor.branch_world.?.current_tick);
    try testing.expect(hypervisor.branch_active);

    var plain = Timeline.init(testing.allocator);
    defer plain.deinit();
    try plain.record(&world);
    try testing.expectError(error.MissingTemporalSnapshot, plain.restore_with_temporal(&world, &hypervisor, 0));
}

test "D-235: a script branch advances one tick per host tick from the run's dice" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Hall
        \\cast: Hero
        \\props: Key
        \\marks: Gate, Altar
        \\player Hero
        \\branch Trial:
        \\  for Hero
        \\  keystone Key
        \\  converge at Hall Altar
        \\  lasts 50 ticks
        \\open branch Trial
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    vm.set_seed(7);
    // `start_script` ticks once to run the opening statements; `open branch` forks the branch as
    // that tick ends.
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hv = vm.hypervisor orelse return error.TestExpectedBranch;
    try testing.expect(hv.branch_active);
    const branch = &hv.branch_world.?;
    try testing.expectEqual(@as(u64, 1), branch.current_tick);
    // The branch's seed is the run's and the tick's, and the VM rolls from it while open.
    try testing.expectEqual(dice_mod.branch_seed(7, 1), hv.branch_dice.?.seed);
    try testing.expect(vm.branch_dice == hv.active_dice());

    // One host tick advances the branch world once: `VM.step_tick` stepped it, and settling the
    // branch must not step it a second time.
    const before = vm.dice;
    for (0..3) |_| _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u64, 4), hv.branch_world.?.current_tick);
    try testing.expectEqual(before.prng.s, vm.dice.prng.s);
}

test "D-235: a kept fact reaches the real world on the entity its name means there" {
    var primary = try World.init(testing.allocator, 256 * 1024);
    defer primary.deinit();
    const hero = try primary.intern_entity("Hero");
    const remark = try primary.intern_relation_kind("Remark", .set, .entity);
    var hv = TemporalHypervisor.init(testing.allocator, &primary);
    defer hv.deinit();
    _ = try hv.fork_branch(10, hero, hero);
    const branch = &hv.branch_world.?;

    // The two worlds diverge after the fork: id 2 is a different entity in each.
    const second = try primary.intern_entity("Second");
    const branch_only = try branch.intern_entity("BranchOnly");
    const speaker = try branch.intern_entity("BranchSpeaker");
    try testing.expectEqual(second.to_int(), branch_only.to_int());
    try branch.remember(speaker, remark, branch_only.to_int(), 0);

    var names = std.array_list.Managed(u8).init(testing.allocator);
    defer names.deinit();
    try names.appendSlice("BranchSpeaker");
    const object_at = names.items.len;
    try names.appendSlice("BranchOnly");
    var kept = [_]KeptFact{.{
        .relation = remark,
        .object_or_value = branch_only.to_int(),
        .subject_at = 0,
        .subject_len = "BranchSpeaker".len,
        .object_at = object_at,
        .object_len = "BranchOnly".len,
    }};
    try copy_kept_facts(&primary, names.items, &kept);

    const here_speaker = primary.lookup_entity("BranchSpeaker") orelse return error.TestExpectedEntity;
    const here_object = primary.lookup_entity("BranchOnly") orelse return error.TestExpectedEntity;
    try testing.expect(primary.has_fact(here_speaker, remark, here_object.to_int()));
    try testing.expect(!primary.has_fact(second, remark, second.to_int()));
}

const START_SCRIPT =
    \\scene: Hall
    \\cast: Hero
    \\marks: Gate
    \\routine Pace(Hero):
    \\  wait 50 ticks
    \\on cue Go(Hero):
    \\  start Pace
;

/// Fibers still running the routine entered at `entry`, as `dispatch_pending_runs` counts them.
fn running_routine_fibers(vm: *const VM, entry: usize) usize {
    var n: usize = 0;
    for (vm.fibers.items) |f| {
        if (f.routine_entry == entry and f.state != .halted) n += 1;
    }
    return n;
}

test "D-236: a save and load keep `start` from beginning a routine twice" {
    const compiler = @import("compiler.zig");

    var world = try World.init(testing.allocator, 512 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, START_SCRIPT);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);

    const entry = compiled.routine_entries.get("Pace").?;
    try testing.expectEqual(@as(usize, 1), running_routine_fibers(&vm, entry));

    // `on cue Go` says `start Pace`; the routine is already running, so the cue adds nothing.
    const hero = world.lookup_entity("Hero").?;
    _ = try vm.fire_cue(&compiled, "Go", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(usize, 1), running_routine_fibers(&vm, entry));

    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    _ = try save_mod.write_save_state(testing.allocator, &lw.writer, &world, &spatial, &vm, .{});

    // A second build of the same script, loaded from the save, is where a lost `routine_entry`
    // used to show: the restored fiber looked new, and `start` began the routine again.
    var world2 = try World.init(testing.allocator, 512 * 1024);
    defer world2.deinit();
    var spatial2 = SpatialSystem.init(testing.allocator);
    defer spatial2.deinit();
    var compiled2 = try compiler.compile_source(testing.allocator, &world2, &spatial2, START_SCRIPT);
    defer compiled2.deinit();
    var vm2 = try init_vm(testing.allocator, &world2, &spatial2, &compiled2);
    defer vm2.deinit();
    _ = try start_script(&world2, &spatial2, &vm2, &compiled2);
    var reader: std.Io.Reader = .fixed(bytes.items);
    _ = try save_mod.read_save_state(testing.allocator, &reader, &world2, &spatial2, &vm2);

    const entry2 = compiled2.routine_entries.get("Pace").?;
    try testing.expectEqual(@as(usize, 1), running_routine_fibers(&vm2, entry2));
    // The restored fiber is the same paused routine, not a fresh one at its first line.
    try testing.expect(vm2.fibers.items[0].state == .waiting_ticks);
    try testing.expectEqual(vm.fibers.items[0].pc, vm2.fibers.items[0].pc);

    const hero2 = world2.lookup_entity("Hero").?;
    _ = try vm2.fire_cue(&compiled2, "Go", hero2, null, null);
    _ = try tick(&vm2, &compiled2);
    try testing.expectEqual(@as(usize, 1), running_routine_fibers(&vm2, entry2));
}

test "P25-02: host lifecycle spreads a scripted fire to an actor and fires a hazard rule" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\relation Scorched(actor)
        \\scene: Gallery
        \\marks: GalleryEnd, GalleryStand
        \\
        \\grid GalleryFloor in Gallery:
        \\  size 3 1
        \\  cell 10
        \\  flammable 1 0 2 1
        \\  burning 0 0
        \\  place GalleryEnd 0 0
        \\  place GalleryStand 2 0
        \\  burn 4
        \\  spread 1
        \\  dissipate 3
        \\
        \\when Hero is InBurningCell:
        \\  remember Scorched(Hero)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.load_compiled_rules(&compiled);
    try initialize_subsystems(&world, &compiled);

    const hero = try world.intern_entity("Hero");
    try spatial.register_entity(hero, spatial.graph.find_waypoint("GalleryStand").?, 5);
    const scorched = world.lookup_relation("Scorched").?;
    const grid = spatial.grid_in_room(world.lookup_entity("Gallery").?).?;

    // Tick 1 lights cell 1, tick 2 lights the hero's cell 2, tick 3's rules see the hazard.
    _ = try tick(&vm, &compiled);
    try testing.expect(grid_mod.has_attribute(&world, grid, .{ .x = 1, .y = 0 }, .burning));
    try testing.expect(!world.has_fact(hero, scorched, null));
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hero, world.lookup_relation("InBurningCell").?, null));
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hero, scorched, null));
    try testing.expect(world.has_fact(hero, world.lookup_relation("InSmokeCell").?, null));
}

test "P66-06: scripted pours transfer volume and refuse to fill an occupied vessel" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Keeper
        \\degradation Corrosion:
        \\  substance Liquid
        \\  stage Sound 8
        \\  stage Failed 0
        \\  vessel Jug 10 6 Sound
        \\  vessel Mug 10 0 Sound
        \\  vessel Filled 10 2 Sound
        \\on cue Transfers(Keeper, source, target):
        \\  pour source into target
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try vm.load_compiled_rules(&compiled);
    try initialize_subsystems(&world, &compiled);
    const keeper = world.lookup_entity("Keeper").?;
    const jug = world.lookup_entity("Jug").?;
    const mug = world.lookup_entity("Mug").?;
    const filled = world.lookup_entity("Filled").?;
    _ = (try vm.fire_cue(&compiled, "Transfers", keeper, jug, mug)).?;
    _ = try tick(&vm, &compiled);
    const volume = world.lookup_relation("Volume").?;
    const exposure = world.lookup_relation("ContainerExposure").?;
    try testing.expectEqual(@as(?u32, 0), world.get_property(jug, volume));
    try testing.expectEqual(@as(?u32, 6), world.get_property(mug, volume));
    try testing.expect(!world.has_fact(jug, exposure, null));
    const deadline = world.find_first(mug, exposure, null).?.expires_at_tick;
    try testing.expectEqual(world.current_tick + 8, deadline);

    _ = (try vm.fire_cue(&compiled, "Transfers", keeper, mug, filled)).?;
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?u32, 6), world.get_property(mug, volume));
    try testing.expectEqual(@as(?u32, 2), world.get_property(filled, volume));
    try testing.expectEqual(deadline, world.find_first(mug, exposure, null).?.expires_at_tick);
}

test "P33-01: host lifecycle seeds agendas and starts pursuit when an omission holds" {
    const compiler = @import("compiler.zig");
    const agency = @import("agency.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\relation Investigated(who, place)
        \\relation Warned(who)
        \\agenda WarnOff:
        \\  actor Keeper
        \\  target Hero
        \\  cooldown 5
        \\  requires Investigated(Hero, Shed)
        \\  unless Warned(Hero)
        \\
        \\on cue Snoops(Hero, Shed):
        \\  remember Investigated(Hero, Shed)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try vm.load_compiled_rules(&compiled);
    try initialize_subsystems(&world, &compiled);

    const warn_off = world.lookup_entity("WarnOff").?;
    try testing.expectEqual(agency.Stage.idle, agency.stage_of(&world, warn_off).?);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(agency.Stage.idle, agency.stage_of(&world, warn_off).?);

    _ = try vm.fire_cue(&compiled, "Snoops", world.lookup_entity("Hero").?, world.lookup_entity("Shed").?, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(agency.Stage.pursuing, agency.stage_of(&world, warn_off).?);

    // The encounter (P33-02) resolves it; the cooldown holds it idle although the trigger holds.
    try agency.resolve(&world, compiled.agendas.items[0].agenda);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(agency.Stage.idle, agency.stage_of(&world, warn_off).?);
}

test "P33-02: host lifecycle walks a pursuer to its target and fires Intercepts" {
    const compiler = @import("compiler.zig");
    const agency = @import("agency.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Estate
        \\cast: Keeper, Hero
        \\marks: Lodge, Lawn, Boathouse
        \\
        \\relation Investigated(who, place)
        \\relation Warned(who)
        \\agenda WarnOff:
        \\  actor Keeper
        \\  target Hero
        \\  requires Investigated(Hero, Boathouse)
        \\  unless Warned(Hero)
        \\
        \\on cue Snoops(Hero, Boathouse):
        \\  remember Investigated(Hero, Boathouse)
        \\
        \\on cue Intercepts(Keeper, Hero, WarnOff):
        \\  remember Warned(Hero)
        \\  say Keeper: "The boathouse is no place for guests."
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.load_compiled_rules(&compiled);
    try initialize_subsystems(&world, &compiled);
    const keeper = world.lookup_entity("Keeper").?;
    const hero = world.lookup_entity("Hero").?;
    try spatial.register_entity(keeper, spatial.graph.find_waypoint("Lodge").?, 10);
    try spatial.register_entity(hero, spatial.graph.find_waypoint("Boathouse").?, 10);

    _ = try vm.fire_cue(&compiled, "Snoops", hero, world.lookup_entity("Boathouse").?, null);
    var spoke = false;
    var ticks: usize = 0;
    var buf: [128]u8 = undefined;
    while (!spoke) : (ticks += 1) {
        try testing.expect(ticks < 20);
        _ = try tick(&vm, &compiled);
        if (speech_this_tick(&world, &vm, &buf)) |line| spoke = std.mem.indexOf(u8, line, "boathouse") != null;
    }
    try testing.expectEqual(spatial.graph.find_waypoint("Boathouse").?, spatial.get_current_waypoint(keeper).?);
    try testing.expect(world.has_fact(hero, world.lookup_relation("Warned").?, null));
    // Warned ends the omission, so the agenda stays idle after its encounter.
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(agency.Stage.idle, agency.stage_of(&world, world.lookup_entity("WarnOff").?).?);
}

test "P26-02: typed lines fire script cues, walk, and reply when nothing answers" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Galley
        \\cast: Cook, Mate
        \\props: Ladle, Kettle, Grog, Mug
        \\marks: Stove, Hatch
        \\
        \\command Pours: "pour <thing> into <thing>"
        \\alias Kettle: "pot"
        \\
        \\on cue LooksAt(Cook, Kettle):
        \\  say Cook: "Soot and old soup."
        \\
        \\on cue Pours(Cook, Grog, Mug):
        \\  say Cook: "Mind the fumes."
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    const galley = world.lookup_entity("Galley").?;
    try vm.transition_to_scene(galley);
    const cook = world.lookup_entity("Cook").?;
    const stove = spatial.graph.find_waypoint("Stove").?;
    try spatial.register_entity(cook, stove, 10);
    try spatial.register_entity(world.lookup_entity("Mate").?, stove, 10);
    const carries = try world.intern_relation("Carries", .set);
    try world.remember(cook, carries, world.lookup_entity("Grog").?.to_int(), 0);

    var interp = command_mod.Interpreter{};
    var buf: [128]u8 = undefined;
    var speech: [128]u8 = undefined;

    var reply = try run_command(&vm, &compiled, &interp, cook, "examine the pot", &buf);
    try testing.expect(reply.fired and reply.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Cook: \"Soot and old soup.\"", speech_this_tick(&world, &vm, &speech).?);

    reply = try run_command(&vm, &compiled, &interp, cook, "pour grog into mug", &buf);
    try testing.expect(reply.fired);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Cook: \"Mind the fumes.\"", speech_this_tick(&world, &vm, &speech).?);

    reply = try run_command(&vm, &compiled, &interp, cook, "examine ladle", &buf);
    try testing.expectEqualStrings("Nothing happens.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, cook, "go to hatch", &buf);
    try testing.expect(reply.walking and reply.text == null);
    try testing.expectEqual(spatial.graph.find_waypoint("Hatch").?, spatial.agents.get(cook).?.target_wp.?);

    reply = try run_command(&vm, &compiled, &interp, cook, "talk to the xyzzy", &buf);
    try testing.expectEqualStrings("I don't know the word \"xyzzy\".", reply.text.?);
}

test "P44-03: a presentation records Presented and reveals only what the character knows" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Study
        \\cast: Hero, Pell
        \\props: Slip, Log
        \\marks: Desk
        \\
        \\relation Knows(who, what)
        \\relation Revealed(who, what)
        \\
        \\on cue Presents(Hero, Pell, Slip):
        \\  if Knows(Pell, Slip):
        \\    remember Revealed(Hero, Slip)
        \\    say Pell: "That is the slip from plate 41."
        \\  if not Knows(Pell, Slip):
        \\    say Pell: "What is this meant to prove?"
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    const study = world.lookup_entity("Study").?;
    try vm.transition_to_scene(study);
    const hero = world.lookup_entity("Hero").?;
    const pell = world.lookup_entity("Pell").?;
    const slip = world.lookup_entity("Slip").?;
    const log = world.lookup_entity("Log").?;
    const desk = spatial.graph.find_waypoint("Desk").?;
    try spatial.register_entity(hero, desk, 10);
    try spatial.register_entity(pell, desk, 10);
    const carries = try world.intern_relation("Carries", .set);
    try world.remember(hero, carries, slip.to_int(), 0);
    try world.remember(hero, carries, log.to_int(), 0);

    var interp = command_mod.Interpreter{};
    var buf: [160]u8 = undefined;
    var speech: [160]u8 = undefined;

    // The action records the presentation before the handler runs, and a character who does not
    // know the evidence reveals nothing.
    var reply = try run_command(&vm, &compiled, &interp, hero, "present the slip to pell", &buf);
    try testing.expect(reply.fired and reply.text == null);
    const presented = world.lookup_relation("Presented") orelse return error.MissingPresented;
    try testing.expect(world.has_fact(pell, presented, slip.to_int()));
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Pell: \"What is this meant to prove?\"", speech_this_tick(&world, &vm, &speech).?);
    try testing.expect(!world.has_fact(hero, world.lookup_relation("Revealed").?, slip.to_int()));

    // Teaching him the evidence changes what the next presentation reveals. A set fact keeps
    // one row per piece of evidence, so showing the same slip again adds no second row.
    try world.remember(pell, try world.intern_relation("Knows", .set), slip.to_int(), 0);
    reply = try run_command(&vm, &compiled, &interp, hero, "show the slip to pell", &buf);
    try testing.expect(reply.fired);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Pell: \"That is the slip from plate 41.\"", speech_this_tick(&world, &vm, &speech).?);
    try testing.expect(world.has_fact(hero, world.lookup_relation("Revealed").?, slip.to_int()));
    var presentations: usize = 0;
    var it = world.query(pell, presented, null);
    while (it.next()) |_| presentations += 1;
    try testing.expectEqual(@as(usize, 1), presentations);

    // A second piece of evidence records even when no handler answers it.
    reply = try run_command(&vm, &compiled, &interp, hero, "present the log to pell", &buf);
    try testing.expect(!reply.fired);
    try testing.expectEqualStrings("Nothing happens.", reply.text.?);
    try testing.expect(world.has_fact(pell, presented, log.to_int()));
    presentations = 0;
    it = world.query(pell, presented, null);
    while (it.next()) |_| presentations += 1;
    try testing.expectEqual(@as(usize, 2), presentations);
}

test "P44-04: a cast fires the spell's cue only when the caster knows every word" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Study
        \\cast: Hero, Pell
        \\marks: Desk
        \\relation Ready(who)
        \\spellbook Grimoire:
        \\  power Forge
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Forge, Ember, Bolt
        \\on cue Kindle(Hero, Pell):
        \\  remember Ready(Pell)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    const study = world.lookup_entity("Study").?;
    try vm.transition_to_scene(study);
    const hero = world.lookup_entity("Hero").?;
    const pell = world.lookup_entity("Pell").?;
    const ready = try world.intern_relation("Ready", .set);

    // No word known: the power refuses first and the handler never runs.
    var outcome = try cast(&vm, &compiled, hero, "kindle", pell);
    try testing.expectEqual(spell_mod.Refusal.unlearned_power, outcome.refused);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(pell, ready, 0));

    // Two of three words: the form refuses.
    const knows = try world.intern_relation("Knows", .set);
    try world.remember(hero, knows, world.lookup_entity("Forge").?.to_int(), 0);
    try world.remember(hero, knows, world.lookup_entity("Ember").?.to_int(), 0);
    outcome = try cast(&vm, &compiled, hero, "kindle", pell);
    try testing.expectEqual(spell_mod.Refusal.unlearned_form, outcome.refused);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(pell, ready, 0));

    // The whole phrase, typed in any case, fires the cue named after the spell.
    try world.remember(hero, knows, world.lookup_entity("Bolt").?.to_int(), 0);
    outcome = try cast(&vm, &compiled, hero, "KINDLE", pell);
    try testing.expectEqual(world.lookup_entity("Kindle").?, outcome.cast.entity);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(pell, ready, 0));

    // A name the book lacks is refused, and no cue fires.
    outcome = try cast(&vm, &compiled, hero, "temper", pell);
    try testing.expectEqual(spell_mod.Refusal.no_such_spell, outcome.refused);
}

test "P28-03: script scores become a soundtrack the frame's score name selects" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Hall:
        \\  marks: Door
        \\score Calm:
        \\  lead "o5 l8 L c e g e"
        \\  drums "L k4 h4"
        \\  scene Hall
        \\score Chase: "t160 L c16 d16"
        \\transition to scene Hall
        \\routine Alarm(Guard):
        \\  wait 1 ticks
        \\  play score Chase
    );
    defer compiled.deinit();
    var music = try ScriptSoundtrack.init(testing.allocator, &compiled);
    defer music.deinit();
    try testing.expect(music.has_scores());
    try testing.expectEqual(@as(usize, 2), music.soundtrack.tracks.len);
    try testing.expectEqualStrings("Chase", music.soundtrack.tracks[1].name);
    try testing.expectEqual(@as(usize, 2), music.scores[0].part(.percussion).events.len);

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try run_initial_statements(&world, &vm, &compiled);

    var audio = audio_mod.AudioBridge.init();
    audio.set_soundtrack(&music.soundtrack);
    var bridge = display_mod.DisplayBridge.init();
    bridge.attach_audio_bridge(&audio);
    var pcm: [512]i16 = undefined;

    // The scene's score plays first.
    bridge.capture_frame(&world, &spatial, &vm);
    try testing.expectEqualStrings("Calm", bridge.back_buffer.get_current_score());
    audio.render_samples(&pcm);
    try testing.expectEqual(@as(?u8, 0), audio.synth.current_track);
    try testing.expectEqual(@as(?*const audio_mod.MmlScore, &music.scores[0]), audio.synth.mml.score);

    // `play score` overrides it; the bridge crossfades to the named track.
    _ = try vm.spawn_routine(try world.intern_entity("Guard"), compiled.routine_entries.get("Alarm").?);
    for (0..3) |_| _ = try tick(&vm, &compiled);
    bridge.capture_frame(&world, &spatial, &vm);
    try testing.expectEqualStrings("Chase", bridge.back_buffer.get_current_score());
    var fade: [8192]i16 = undefined;
    audio.render_samples(&fade);
    try testing.expectEqual(@as(?u8, 1), audio.synth.current_track);

    // A name the soundtrack lacks falls back to the scene rule, which a script soundtrack has
    // not got, so it is silence rather than a wrong track.
    try testing.expectEqual(@as(?u8, null), audio.track_for("Hall", "Unknown"));
    try testing.expectEqual(@as(?u8, 0), audio.track_for("Anywhere", "Calm"));

    // A program without scores makes an empty soundtrack.
    var plain = try compiler.compile_source(testing.allocator, &world, null, "entity Lamp\n");
    defer plain.deinit();
    var none = try ScriptSoundtrack.init(testing.allocator, &plain);
    defer none.deinit();
    try testing.expect(!none.has_scores());
}

test "P53-04: ScriptSoundtrack resolves custom FM instruments and drives AudioBridge" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Hall:
        \\  marks: Door
        \\instrument WarmBrass fm:
        \\  algorithm additive
        \\  feedback 4
        \\  modulator mult 2, wave half_sine, level 180, attack 50
        \\  carrier mult 2, detune 6, wave abs_sine, level 220, attack 40, sustain 200
        \\score Theme:
        \\  lead "@(WarmBrass) o4 l4 c d e"
        \\  scene Hall
        \\transition to scene Hall
    );
    defer compiled.deinit();
    var music = try ScriptSoundtrack.init(testing.allocator, &compiled);
    defer music.deinit();
    try testing.expectEqual(@as(usize, 1), music.fm_patches.len);

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try run_initial_statements(&world, &vm, &compiled);

    var audio = audio_mod.AudioBridge.init();
    audio.set_soundtrack(&music.soundtrack);
    var bridge = display_mod.DisplayBridge.init();
    bridge.attach_audio_bridge(&audio);
    var pcm: [512]i16 = undefined;
    bridge.capture_frame(&world, &spatial, &vm);
    audio.render_samples(&pcm);

    try testing.expect(audio.synth.fm_voices[0].is_active());
    try testing.expectEqual(@as(u3, 4), audio.synth.fm_voices[0].patch.feedback);
    try testing.expectEqual(audio_mod.FmAlgorithm.additive, audio.synth.fm_voices[0].patch.algorithm);
    var nonzero = false;
    for (pcm) |s| if (s != 0) {
        nonzero = true;
        break;
    };
    try testing.expect(nonzero);
}

test "P54-04: ScriptSoundtrack resolves custom SID instruments and drives AudioBridge" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Hall:
        \\  marks: Door
        \\instrument AcidPulse sid:
        \\  wave saw, pulse
        \\  duty 20480
        \\  pwm rate 120000, depth 8192
        \\  filter mode low_pass, cutoff 3600, sweep 4, resonance 160
        \\  envelope attack 100, sustain 180
        \\  arp offsets 4 7, samples 735
        \\score Theme:
        \\  lead "@(AcidPulse) o4 l4 c d e"
        \\  scene Hall
        \\transition to scene Hall
    );
    defer compiled.deinit();
    var music = try ScriptSoundtrack.init(testing.allocator, &compiled);
    defer music.deinit();
    try testing.expectEqual(@as(usize, 1), music.sid_patches.len);

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try run_initial_statements(&world, &vm, &compiled);

    var audio = audio_mod.AudioBridge.init();
    audio.set_soundtrack(&music.soundtrack);
    var bridge = display_mod.DisplayBridge.init();
    bridge.attach_audio_bridge(&audio);
    var pcm: [512]i16 = undefined;
    bridge.capture_frame(&world, &spatial, &vm);
    audio.render_samples(&pcm);

    try testing.expect(audio.synth.sid_voices[0].is_active());
    try testing.expectEqual(audio_mod.SidFilterMode.low_pass, audio.synth.sid_voices[0].patch.filter_mode);
    try testing.expectEqual(@as(u8, 3), audio.synth.sid_voices[0].patch.arp_len);
    var nonzero = false;
    for (pcm) |s| if (s != 0) {
        nonzero = true;
        break;
    };
    try testing.expect(nonzero);
}

test "D-065: place_cast puts each cast member on its own scene's first mark" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Gatehouse:
        \\  cast: Warden, Porter
        \\  marks: Gate, Stair
        \\
        \\scene Rampart:
        \\  cast: Sentry, Warden
        \\  marks: Tower, Walk
        \\
        \\scene Void:
        \\  cast: Ghost
    );
    defer compiled.deinit();
    // The Warden is listed twice and starts in the first scene; the Ghost's scene has no mark.
    try testing.expectEqual(@as(usize, 3), compiled.cast.items.len);

    const porter = world.lookup_entity("Porter").?;
    const sentry = world.lookup_entity("Sentry").?;
    const warden = world.lookup_entity("Warden").?;
    const stair = spatial.graph.find_waypoint("Stair").?;
    try spatial.register_entity(porter, stair, 7);
    try place_cast(&spatial, &compiled);
    try place_cast(&spatial, &compiled);

    const gate = spatial.graph.find_waypoint("Gate").?;
    const tower = spatial.graph.find_waypoint("Tower").?;
    try testing.expectEqual(gate, spatial.get_current_waypoint(warden).?);
    try testing.expectEqual(tower, spatial.get_current_waypoint(sentry).?);
    // An actor the host placed keeps its mark.
    try testing.expectEqual(stair, spatial.get_current_waypoint(porter).?);
    try testing.expect(!spatial.agents.contains(world.lookup_entity("Ghost").?));
    try testing.expectEqual(@as(usize, 3), spatial.agents.count());
}

test "D-094: a routine on the Scene runs, but the Scene gets no body on a mark" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Green:
        \\  cast: Hero
        \\  marks: Line, Wall
        \\
        \\routine Weather(Scene):
        \\  loop:
        \\    remember Breezy(Scene, true)
        \\    wait 5 ticks
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.load_compiled_rules(&compiled);
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    const scene = world.lookup_entity(STAGE_ACTOR).?;
    try testing.expect(!spatial.agents.contains(scene));
    try testing.expect(world.has_fact(scene, world.lookup_relation("Breezy").?, null));
}

test "P34-01: the fact digest ignores table and interning order and catches any changed fact" {
    var a = try World.init(testing.allocator, 256 * 1024);
    defer a.deinit();
    var b = try World.init(testing.allocator, 256 * 1024);
    defer b.deinit();
    // The same facts, interned and remembered in a different order.
    const a_hero = try a.intern_entity("Hero");
    const a_key = try a.intern_entity("Key");
    const a_has = try a.intern_relation("Has", .set);
    const a_at = try a.intern_relation("At", .property);
    _ = try a.remember(a_hero, a_has, a_key.to_int(), 0);
    _ = try a.remember(a_hero, a_at, 3, 0);
    const b_at = try b.intern_relation("At", .property);
    const b_has = try b.intern_relation("Has", .set);
    const b_hero = try b.intern_entity("Hero");
    const b_key = try b.intern_entity("Key");
    _ = try b.remember(b_hero, b_at, 3, 0);
    _ = try b.remember(b_hero, b_has, b_key.to_int(), 0);
    // Objects are raw ids, so give both worlds the same id for Key before comparing.
    try testing.expectEqual(a_key.to_int(), b_key.to_int());
    try testing.expectEqual(try fact_digest(testing.allocator, &a), try fact_digest(testing.allocator, &b));

    // A changed value, an extra fact, or a different expiry each change the digest.
    const before = try fact_digest(testing.allocator, &a);
    _ = try a.remember(a_hero, a_at, 4, 0);
    try testing.expect(before != try fact_digest(testing.allocator, &a));
    const after_move = try fact_digest(testing.allocator, &a);
    _ = try a.remember(a_key, a_at, 1, 5);
    try testing.expect(after_move != try fact_digest(testing.allocator, &a));
}

test "D-052: start_script leaves path initializers and path routines to the host" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\marks: Start, LeftGate, RightGate
        \\
        \\relation WaypointBlocked(mark)
        \\
        \\path Left:
        \\  remember WaypointBlocked(RightGate)
        \\  routine CrossLeft(Hero):
        \\    remember Crossed(Hero, LeftGate)
        \\
        \\path Right:
        \\  remember WaypointBlocked(LeftGate)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.load_compiled_rules(&compiled);
    _ = try start_script(&world, &spatial, &vm, &compiled);
    for (0..3) |_| _ = try tick(&vm, &compiled);
    const blocked = world.lookup_relation("WaypointBlocked").?;
    try testing.expect(!world.has_fact(null, blocked, null));

    _ = (try vm.select_path(&compiled, "Left")).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(world.lookup_entity("RightGate").?, blocked, null));
    try testing.expect(!world.has_fact(world.lookup_entity("LeftGate").?, blocked, null));
    // The path's routine was not started either: choosing the path does not run it.
    try testing.expect(world.lookup_relation("Crossed") == null or !world.has_fact(null, world.lookup_relation("Crossed").?, null));
}

test "P44-07: the during spelling runs a routine owned by its multi-word name" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Hero
        \\relation Cheered(who)
        \\
        \\during Judge Marrow:
        \\  remember Cheered("Judge Marrow")
    );
    defer compiled.deinit();

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);

    // The name has spaces, which `routine Name(Actor)` cannot, and it names the routine and its
    // owner alike.
    try testing.expectEqualStrings("Judge Marrow", world.get_entity_name(vm.fibers.items[0].owner).?);

    _ = try tick(&vm, &compiled);
    const judge = world.lookup_entity("Judge Marrow").?;
    try testing.expect(world.has_fact(judge, world.lookup_relation("Cheered").?, null));
}

test "P44-07: a routine header owns a multi-word name and actor" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\relation Cheered(who)
        \\
        \\routine Judge Marrow(Judge Marrow):
        \\  remember Cheered("Judge Marrow")
    );
    defer compiled.deinit();

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);

    try testing.expectEqualStrings("Judge Marrow", world.get_entity_name(vm.fibers.items[0].owner).?);

    _ = try tick(&vm, &compiled);
    const judge = world.lookup_entity("Judge Marrow").?;
    try testing.expect(world.has_fact(judge, world.lookup_relation("Cheered").?, null));
}

test "D-100: a doorway mark is added on stage, and a walk ending on it, or asked for on it, changes rooms" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Quay
        \\cast: Hero
        \\marks: Steps, Pier
        \\
        \\scene: Hold
        \\marks: Hatch, Bilge
    );
    defer compiled.deinit();
    const exits = [_]Exit{
        .{ .scene = "Quay", .mark = "Gangway", .to_scene = "Hold", .to_mark = "Hatch", .add_at = .{ .x = 30, .y = 0 } },
        .{ .scene = "Hold", .mark = "Hatch", .to_scene = "Quay", .to_mark = "Gangway" },
    };
    try add_exit_marks(&world, &spatial, &exits);
    // Adding twice adds nothing new.
    const count = spatial.graph.waypoints.items.len;
    try add_exit_marks(&world, &spatial, &exits);
    try testing.expectEqual(count, spatial.graph.waypoints.items.len);
    const quay = world.lookup_entity("Quay").?;
    const hold = world.lookup_entity("Hold").?;
    const gangway = spatial.graph.find_waypoint_in_room(quay, "Gangway").?;

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    try vm.transition_to_scene(quay);

    var bridge = display_mod.DisplayBridge.init();
    var window = try display_mod.DisplayWindow.init_offscreen(std.testing.io, 320, 180);
    defer window.deinit();
    var session = try Session.init(testing.allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.exits = &exits;
    session.player = hero;

    // A walk that ends on the gangway takes the player into the hold, onto the hatch.
    try testing.expect(try session.walk_player(gangway));
    var ticks: usize = 0;
    while (vm.current_scene.? != hold and ticks < 40) : (ticks += 1) _ = try session.advance();
    try testing.expectEqual(hold, vm.current_scene.?);
    const hatch = spatial.graph.find_waypoint_in_room(hold, "Hatch").?;
    try testing.expectEqual(hatch, spatial.agents.get(hero).?.current_wp);
    // Placed on the hatch, the player stays: only a walk leaves.
    _ = try session.advance();
    try testing.expectEqual(hold, vm.current_scene.?);
    // A walk asked for while standing on the hatch leaves at once.
    try testing.expect(try session.walk_player(hatch));
    try testing.expectEqual(quay, vm.current_scene.?);
    try testing.expectEqual(gangway, spatial.agents.get(hero).?.current_wp);
}

test "D-216: scene changes fire leave then enter, and Visited marks scenes left" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Courtyard: "Keep Courtyard"
        \\  cast: Hero
        \\  marks: Gate
        \\scene Reliquary:
        \\  marks: Altar
        \\player Hero
        \\transition to scene Courtyard
        \\relation Heard(who, what)
        \\on enter Courtyard:
        \\  remember Heard(Hero, Courtyard)
        \\on enter room:
        \\  if not Visited(Reliquary):
        \\    remember Heard(Hero, Altar)
        \\on leave Reliquary:
        \\  forget Heard(Hero, Altar)
    );
    defer compiled.deinit();
    try testing.expectEqualStrings("Keep Courtyard", world.display_text(world.lookup_entity("Courtyard").?).?);
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    const heard = world.lookup_relation("Heard").?;
    const visited = world.lookup_relation(VISITED_RELATION).?;
    const courtyard = world.lookup_entity("Courtyard").?;
    const reliquary = world.lookup_entity("Reliquary").?;
    const altar = world.lookup_entity("Altar").?;
    // The opening transition is an entry. The Courtyard's own handler is chosen over the
    // general `on enter room:`, as every cue takes its most specific handler (D-072).
    try testing.expect(world.has_fact(hero, heard, courtyard.to_int()));
    try testing.expect(!world.has_fact(hero, heard, altar.to_int()));
    try testing.expect(!world.has_fact(courtyard, visited, null));

    // The reliquary has no handler of its own, so the general one runs: a first visit.
    try vm.transition_to_scene(reliquary);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(courtyard, visited, null));
    try testing.expect(world.has_fact(hero, heard, altar.to_int()));

    // Leaving runs the leave handler and marks the reliquary visited; coming back is no
    // first visit.
    try vm.transition_to_scene(courtyard);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(reliquary, visited, null));
    try testing.expect(!world.has_fact(hero, heard, altar.to_int()));
    try vm.transition_to_scene(reliquary);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(hero, heard, altar.to_int()));
}

test "D-217: Here holds exactly the scene on stage, moved before enter handlers run" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Courtyard:
        \\  cast: Hero
        \\  marks: Gate
        \\scene Reliquary:
        \\  marks: Altar
        \\relation Saw(who, place)
        \\player Hero
        \\transition to scene Courtyard
        \\on enter room:
        \\  if Here(Reliquary):
        \\    remember Saw(Hero, Reliquary)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const here = world.lookup_relation(HERE_RELATION).?;
    const courtyard = world.lookup_entity("Courtyard").?;
    const reliquary = world.lookup_entity("Reliquary").?;
    try testing.expect(world.has_fact(courtyard, here, null));
    try vm.transition_to_scene(reliquary);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(reliquary, here, null));
    try testing.expect(!world.has_fact(courtyard, here, null));
    _ = try tick(&vm, &compiled);
    // The enter handler read the new scene.
    try testing.expect(world.has_fact(hero, world.lookup_relation("Saw").?, reliquary.to_int()));

    // A host's own change between ticks is settled before the next tick's handlers read Here.
    try vm.transition_to_scene(courtyard);
    _ = try vm.fire_cue(&compiled, "LooksAt", hero, hero, null);
    try testing.expect(world.has_fact(reliquary, here, null));
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(courtyard, here, null));
}

test "D-219: host.tick steps a script's society, seeded once, and ScriptSociety no longer steps it again" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Yard:
        \\  cast: Worker
        \\  marks: Desk, Bench
        \\society Shop:
        \\  need Fatigue high 100 1 0 65 stay Bench 8 20 sleeping false "worn down" "rest"
        \\  member Worker 10 working:
        \\    need Fatigue 0 none none
        \\    routine working 3 Desk
        \\    work Desk 3 1 false
        \\  gathering Desk
        \\  flight Bench Desk 3
        \\  relations Gold Activity Tending Friend Rival Grudge Owns Carries StolenFrom CrimeScene Witnessed KnowsRumor WarrantFor Arrested
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const worker = world.lookup_entity("Worker").?;
    // The first tick seeds the member's starting gold, then steps the society.
    _ = try tick(&vm, &compiled);
    const gold = world.lookup_relation("Gold").?;
    try testing.expect(world.get_property(worker, gold).? >= 10);

    // A host that set gold (or restored a save) keeps it: no tick seeds again.
    try world.remember(worker, gold, 50, 0);
    for (0..12) |_| _ = try tick(&vm, &compiled);
    const earned = world.get_property(worker, gold).?;
    try testing.expect(earned > 50);

    // A 1.2 host's ScriptSociety steps nothing, so the society runs once a tick.
    var legacy = try ScriptSociety.init(&world, &compiled, 0);
    try world.remember(worker, gold, earned, 0);
    for (0..12) |_| {
        _ = try tick(&vm, &compiled);
        try legacy.step(&vm);
    }
    const with_legacy = world.get_property(worker, gold).?;
    try testing.expect(with_legacy > earned);
    try testing.expect(with_legacy - earned <= earned - 50 + 1);
}

test "D-231: the spellbook's prop opens a word menu, and the command bar casts" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Foundry
        \\cast: Maren
        \\props: Crucible, Bellows
        \\marks: Bench
        \\relation Knows(who, what)
        \\relation Glowing(what)
        \\player Maren
        \\spellbook Lexicon:
        \\  power Spark, Forge
        \\  element Ember
        \\  form Bolt, Ward
        \\  spell Kindle: Forge, Ember, Bolt
        \\  at Crucible
        \\remember Knows(Maren, Forge)
        \\remember Knows(Maren, Ember)
        \\remember Knows(Maren, Bolt)
        \\remember Knows(Maren, Ward)
        \\on cue Kindle(Maren, Crucible):
        \\  remember Glowing(Crucible)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const maren = try start_script(&world, &spatial, &vm, &compiled);
    const crucible = world.lookup_entity("Crucible").?;
    try testing.expectEqual(crucible, compiled.spell_prop);
    var buf: [192]u8 = undefined;
    // Only USE or TALK on the prop opens the menu; another prop or verb fires its cue as ever.
    try testing.expect((try offer_spell_menu(&vm, &compiled, maren, "Uses", world.lookup_entity("Bellows").?, &buf)) == null);
    try testing.expect((try offer_spell_menu(&vm, &compiled, maren, "LooksAt", crucible, &buf)) == null);
    try testing.expect((try offer_spell_menu(&vm, &compiled, maren, "Uses", crucible, &buf)).? == .opened);
    // Each step offers the known words of its kind, then a way to step back.
    var view = dialogue_mod.view(&world).?;
    try testing.expectEqualStrings("Choose a power word.", view.prompt);
    try testing.expectEqual(@as(usize, 2), view.count);
    try testing.expectEqualStrings("Forge", view.text(0));
    try testing.expectEqualStrings("Step back.", view.text(1));
    try testing.expect((try answer_spell_menu(&vm, &compiled, maren, (try vm.choose(0)).?, &buf)).? == .opened);
    view = dialogue_mod.view(&world).?;
    try testing.expectEqualStrings("Forge, then an element word.", view.prompt);
    try testing.expect((try answer_spell_menu(&vm, &compiled, maren, (try vm.choose(0)).?, &buf)).? == .opened);
    view = dialogue_mod.view(&world).?;
    try testing.expectEqualStrings("Forge and Ember, then a form word.", view.prompt);
    try testing.expectEqual(@as(usize, 3), view.count);
    // A triple the book does not join fizzles and changes nothing.
    const fizzle = (try answer_spell_menu(&vm, &compiled, maren, (try vm.choose(1)).?, &buf)).?;
    try testing.expectEqualStrings("Forge, Ember, Ward: no spell answers.", fizzle.reply);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(crucible, world.lookup_relation("Glowing").?, null));
    // The command bar reads the words in any order, and casts the spell at the prop.
    var interp = command_mod.Interpreter{};
    const typed = interpret_command(&vm, &compiled, &interp, maren, "combine ember forge bolt", &buf);
    try testing.expectEqualStrings(CAST_COMMAND_CUE, typed.command.cue);
    try testing.expect((try dispatch_command(&vm, &compiled, maren, typed.command)).fired);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(crucible, world.lookup_relation("Glowing").?, null));
    // A word the caster has not learned is named; an unknown spell is an unknown word.
    try testing.expectEqualStrings("Maren does not know the word Spark.", interpret_command(&vm, &compiled, &interp, maren, "combine spark ember bolt", &buf).reply.?);
    try testing.expectEqualStrings("I don't know the word \"blaze\".", interpret_command(&vm, &compiled, &interp, maren, "cast blaze", &buf).reply.?);
    try testing.expectEqualStrings(CAST_COMMAND_CUE, interpret_command(&vm, &compiled, &interp, maren, "cast kindle", &buf).command.cue);
    // Completion offers the verbs and only the learned words.
    var words = command_mod.WordList{};
    command_words(&vm, &compiled, maren, &words);
    var has_forge = false;
    var has_spark = false;
    for (0..words.len) |i| {
        if (std.mem.eql(u8, words.word(i), "forge")) has_forge = true;
        if (std.mem.eql(u8, words.word(i), "spark")) has_spark = true;
    }
    try testing.expect(has_forge and !has_spark);
}

test "D-231: a spellbook's at line names a prop a scene lists" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    try testing.expectError(error.UnexpectedToken, compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Foundry
        \\cast: Maren
        \\props: Crucible
        \\marks: Bench
        \\spellbook Lexicon:
        \\  power Forge
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Forge, Ember, Bolt
        \\  at Cauldron
    ));
}

test "D-226: a script starts a duel, the host answers its rounds, and WinsDuel ends it" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Dock
        \\cast: Hero, Rival
        \\marks: Pier
        \\relation Lost(who, to)
        \\player Hero
        \\duel Spar:
        \\  pair One:
        \\    challenge "Slow as a barge!"
        \\    reply "Steady wins the tide."
        \\  fallback "Is that a gull?"
        \\  win 1
        \\  deal among Rival
        \\  stumped Rival: "Uh."
        \\  fatigue Inquiries calm:
        \\    stage Annoyed 3 10 "annoyed"
        \\on cue TalksTo(Hero, Rival):
        \\  duel Hero with Rival
        \\on cue WinsDuel(Rival, Hero):
        \\  remember Lost(Hero, Rival)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    vm.set_seed(7);
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const rival = world.lookup_entity("Rival").?;
    // The deal went in once: the rival throws the one barb, and a second tick deals nothing.
    const b = try vm.duel_bout(&compiled, 0);
    try testing.expect(world.has_fact(rival, b.duel.heard_rel, b.duel.challenge(0, 0).to_int()));
    try testing.expect(bout_mod.is_dealt(&world, &compiled.duels.items[0]));
    const facts = world.fact_count();
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(facts, world.fact_count());

    _ = (try vm.fire_cue(&compiled, "TalksTo", hero, rival, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(rival, b.opponent().?);
    // The hero knows no comeback, so she is offered the joke; it loses the one round needed.
    const selection = (try vm.choose(0)).?;
    var buf: [320]u8 = undefined;
    const result = (try answer_duel(&vm, &compiled, selection.action, &buf)).?;
    try testing.expectEqual(rival, result.winner.?);
    try testing.expect(b.opponent() == null);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hero, world.lookup_relation("Lost").?, rival.to_int()));
    // With no duel under way, an answer is not the duel's.
    try testing.expect((try answer_duel(&vm, &compiled, 1, &buf)) == null);
}

test "D-226: duel statements and lines are checked as they are read" {
    const compiler = @import("compiler.zig");
    const head = "scene: Dock\ncast: Hero, Rival\nmarks: Pier\n";
    const duel_block = "duel Spar:\n  pair One:\n    challenge \"A\"\n    reply \"B\"\n  fatigue Inquiries calm:\n    stage Annoyed 3 10 \"annoyed\"\n";
    const cases = [_]struct { tail: []const u8, words: []const u8 }{
        .{ .tail = "on cue TalksTo(Hero, Rival):\n  duel Hero with Rival\n", .words = "needs a duel block" },
        .{ .tail = duel_block[0 .. duel_block.len - 0] ++ "  deal among Rival, Rival\n", .words = "twice" },
        .{ .tail = "duel Spar:\n  pair One:\n    challenge \"A\"\n    reply \"B\"\n  stumped Rival: \"x\"\n  stumped Rival: \"y\"\n  fatigue Inquiries calm:\n    stage Annoyed 3 10 \"annoyed\"\n", .words = "stumped lines twice" },
    };
    for (cases) |case| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, case.tail });
        defer testing.allocator.free(source);
        const result = compiler.check_source(testing.allocator, source);
        try testing.expect(!result.is_valid);
        if (std.mem.indexOf(u8, result.message_buf[0..result.message_len], case.words) == null) {
            std.debug.print("{s}\n=> {s}\n", .{ case.tail, result.message_buf[0..result.message_len] });
            return error.TestUnexpectedResult;
        }
    }
}

test "D-225: choose path selects once, and start runs a routine that is not already running" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Hall
        \\cast: Hero
        \\marks: Door
        \\path Quiet:
        \\  routine SlipIn(Hero):
        \\    wait 20 ticks
        \\path Loud:
        \\  routine Barge(Hero):
        \\    wait 20 ticks
        \\on cue Sneaks(Hero):
        \\  choose path Quiet
        \\  start SlipIn
        \\on cue Shouts(Hero):
        \\  choose path Loud
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const entry = compiled.routine_entries.get("SlipIn").?;
    const Count = struct {
        fn running(v: *const VM, e: usize) usize {
            var n: usize = 0;
            for (v.fibers.items) |f| {
                if (f.routine_entry == e and f.state != .halted) n += 1;
            }
            return n;
        }
    };
    _ = (try vm.fire_cue(&compiled, "Sneaks", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(world.lookup_entity("Quiet").?, world.lookup_relation("PathActive").?, null));
    try testing.expectEqual(@as(usize, 1), Count.running(&vm, entry));
    // Again while it runs: still one. A second path is refused quietly, as `select_path` does.
    _ = (try vm.fire_cue(&compiled, "Sneaks", hero, null, null)).?;
    _ = (try vm.fire_cue(&compiled, "Shouts", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(usize, 1), Count.running(&vm, entry));
    try testing.expect(!world.has_fact(world.lookup_entity("Loud").?, world.lookup_relation("PathActive").?, null));
}

test "D-223: fire queues a cue in the tick it runs, and host.tick fires it for the next" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Hall
        \\cast: Hero, Keeper
        \\marks: Door
        \\relation Answered(who, caller)
        \\Lit is a state, which can be lit or dark.
        \\on cue Lights(Hero, fire):
        \\  fire is lit
        \\on cue Rings(Hero):
        \\  fire Answers(Keeper, Hero)
        \\on cue Answers(Keeper, caller):
        \\  remember Answered(Keeper, caller)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const keeper = world.lookup_entity("Keeper").?;
    const answered = world.lookup_relation("Answered").?;
    _ = (try vm.fire_cue(&compiled, "Rings", hero, null, null)).?;
    // The tick that runs Rings queues Answers and fires it; Answers runs on the next.
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(usize, 0), vm.pending_fires.items.len);
    try testing.expect(!world.has_fact(keeper, answered, hero.to_int()));
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(keeper, answered, hero.to_int()));
}

test "D-308: a wide room's camera follows the party member played, room after room" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    try source.appendSlice(testing.allocator,
        \\scene Quay:
        \\  cast: Ossie, Nell
        \\  marks: Steps, Far
        \\  backdrop: Wide
        \\scene Pier:
        \\  marks: Dock, End
        \\  backdrop: Wide
        \\party Ossie, Nell
        \\transition to scene Quay
        \\routine Idle(Ossie):
        \\  wait 600 ticks
        \\
        \\palette:
        \\  "." transparent
        \\  "s" 10 20 30
        \\
        \\room Quay:
        \\  mark Steps at 40 130
        \\  mark Far at 600 130
        \\
        \\room Pier:
        \\  mark Dock at 40 130
        \\  mark End at 600 130
        \\
        \\image Wide:
        \\
    );
    for (0..@import("image.zig").ART_HEIGHT) |_| {
        try source.appendSlice(testing.allocator, "  \"");
        try source.appendNTimes(testing.allocator, 's', 640);
        try source.appendSlice(testing.allocator, "\"\n");
    }
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source.items);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const nell = world.lookup_entity("Nell").?;
    const pier = world.lookup_entity("Pier").?;
    // Nell stands on the far mark of the quay; the camera follows her once she is played.
    try testing.expect(try spatial.transition_actor(nell, world.lookup_entity("Quay").?, spatial.graph.find_waypoint_in_room(world.lookup_entity("Quay").?, "Far")));
    try switch_player(&vm, &compiled, nell);
    for (0..2) |_| _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 320), camera_mod.x_of(&world));
    // She goes on to the far end of the pier, a new room: its camera starts on her, not on
    // the first party member, who stays on the quay's steps.
    try testing.expect(try spatial.transition_actor(nell, pier, spatial.graph.find_waypoint_in_room(pier, "End")));
    try vm.transition_to_scene(pier);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 320), camera_mod.x_of(&world));
}

test "D-222: switching to a party member moves the stage to their scene and fires Switches" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Yard:
        \\  cast: Ossie, Gale
        \\  marks: Gate
        \\scene Parlour:
        \\  cast: Nell
        \\  marks: Desk
        \\relation Took(who)
        \\party Ossie, Nell
        \\transition to scene Yard
        \\on cue Switches(Nell):
        \\  remember Took(Nell)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    // Without a `player` line the party's first member plays.
    const ossie = try start_script(&world, &spatial, &vm, &compiled);
    try testing.expectEqual(world.lookup_entity("Ossie").?, ossie);
    try testing.expectEqual(@as(usize, 2), compiled.party.items.len);
    _ = try tick(&vm, &compiled);
    const nell = world.lookup_entity("Nell").?;
    try switch_player(&vm, &compiled, nell);
    try testing.expectEqual(world.lookup_entity("Parlour").?, vm.current_scene.?);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(nell, world.lookup_relation("Took").?, null));
    try testing.expectError(error.NotInParty, switch_player(&vm, &compiled, world.lookup_entity("Gale").?));
}

test "D-222: party lines are checked as they are read" {
    const compiler = @import("compiler.zig");
    const cases = [_]struct { line: []const u8, words: []const u8 }{
        .{ .line = "party Ossie", .words = "at least two" },
        .{ .line = "party Ossie, Stranger", .words = "in no scene's cast" },
        .{ .line = "party Ossie, Ossie", .words = "in the party twice" },
        .{ .line = "party Ossie, Nell\nplayer Gale", .words = "not in the party" },
        .{ .line = "party Ossie, Nell\nparty Nell, Ossie", .words = "named twice" },
        .{ .line = "party Ossie, Nell, Gale, Fenn, Juno", .words = "at most 4" },
    };
    for (cases) |case| {
        const source = try std.fmt.allocPrint(testing.allocator, "scene: Yard\ncast: Ossie, Nell, Gale, Fenn, Juno\nmarks: Gate\n{s}\n", .{case.line});
        defer testing.allocator.free(source);
        const result = compiler.check_source(testing.allocator, source);
        try testing.expect(!result.is_valid);
        if (std.mem.indexOf(u8, result.message_buf[0..result.message_len], case.words) == null) {
            std.debug.print("{s}: {s}\n", .{ case.line, result.message_buf[0..result.message_len] });
            return error.TestUnexpectedResult;
        }
    }
}

test "D-221: a button closes an open offer and fires its cue for the player" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Green
        \\cast: Tamsin, Judge
        \\marks: Line
        \\relation Spat(who)
        \\player Tamsin
        \\button Spits: "Spit" key P
        \\button Shrugs: "Shrug"
        \\on cue Spits(Tamsin):
        \\  remember Spat(Tamsin)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const tamsin = try start_script(&world, &spatial, &vm, &compiled);
    try dialogue_mod.set_speaker(&world, tamsin, world.lookup_entity("Judge").?);
    try dialogue_mod.begin(&world, tamsin, 1);
    try dialogue_mod.offer(&world, tamsin, try world.intern_entity("Good day, Judge."), 0);
    try testing.expect(dialogue_mod.view(&world) != null);
    try testing.expect(try press_button(&vm, &compiled, tamsin, 0));
    try testing.expect(dialogue_mod.view(&world) == null);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(tamsin, world.lookup_relation("Spat").?, null));
    // A button no handler answers fires nothing; an index past the last is an error.
    try testing.expect(!try press_button(&vm, &compiled, tamsin, 1));
    try testing.expectError(error.UnknownButton, press_button(&vm, &compiled, tamsin, 2));
}

fn unseen_case(unseen: bool) !struct { fired: bool, walking: bool } {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const head =
        \\scene Office:
        \\  cast: Reader
        \\  props: Lamp
        \\  marks: Chair, Shelf
        \\room Office:
        \\  mark Chair at 40 150
        \\  mark Shelf at 280 150
        \\  prop Lamp at 280 120
        \\relation Lit(thing)
        \\on cue Uses(Reader, Lamp):
        \\  remember Lit(Lamp)
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, if (unseen) head ++ "player Reader unseen\n" else head ++ "player Reader\n");
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const reader = try start_script(&world, &spatial, &vm, &compiled);
    try testing.expectEqual(unseen, player_unseen(&compiled, reader));
    var interp = command_mod.Interpreter{};
    var buf: [256]u8 = undefined;
    _ = try run_command(&vm, &compiled, &interp, reader, "walk to shelf", &buf);
    const walked = spatial.is_moving(reader);
    _ = try run_command(&vm, &compiled, &interp, reader, "use lamp", &buf);
    _ = try tick(&vm, &compiled);
    return .{ .fired = world.has_fact(world.lookup_entity("Lamp").?, world.lookup_relation("Lit").?, null), .walking = walked or spatial.is_moving(reader) };
}

test "D-375: an unseen player acts on a typed line in place and never walks; a seen one walks" {
    const unseen = try unseen_case(true);
    try testing.expect(unseen.fired);
    try testing.expect(!unseen.walking);
    const seen = try unseen_case(false);
    try testing.expect(seen.walking);
}

test "D-373: a button that waits leaves an open choice set and its routine alone; an unmarked one still closes it" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Office
        \\cast: Player
        \\marks: Desk
        \\relation Helped(who)
        \\relation Answered(who)
        \\player Player
        \\button Helps: "Help" key E waits
        \\button Quits: "Quit"
        \\on cue Helps(Player):
        \\  remember Helped(Player)
        \\routine Asks(Player):
        \\  choice "Yes":
        \\    remember Answered(Player)
        \\  choice "No":
        \\    stop
    );
    defer compiled.deinit();
    try testing.expect(compiled.buttons.items[0].waits);
    try testing.expect(!compiled.buttons.items[1].waits);
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const player = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expect(dialogue_mod.view(&world) != null);
    // While the set is open the waiting button does nothing: no cue, the set and its routine stay.
    try testing.expect(button_waits(&world, &compiled, 0));
    try testing.expect(!button_waits(&world, &compiled, 1));
    try testing.expect(!try press_button(&vm, &compiled, player, 0));
    _ = try tick(&vm, &compiled);
    try testing.expect(dialogue_mod.view(&world) != null);
    try testing.expect(!world.has_fact(player, world.lookup_relation("Helped").?, null));
    _ = try vm.choose(0);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(player, world.lookup_relation("Answered").?, null));
    // With no set open it presses as any button does.
    try testing.expect(!button_waits(&world, &compiled, 0));
    try testing.expect(try press_button(&vm, &compiled, player, 0));
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(player, world.lookup_relation("Helped").?, null));
}

test "D-221: button lines are checked as they are read" {
    const compiler = @import("compiler.zig");
    const cases = [_]struct { line: []const u8, words: []const u8 }{
        .{ .line = "button Spits: \"Spit\" key S", .words = "belong to the page" },
        .{ .line = "button Spits: \"Spit\" key 3", .words = "one letter" },
        .{ .line = "button Spits", .words = "needs a label" },
        .{ .line = "button Spits: \"A label far too long for a button\"", .words = "a label is 1 to 24" },
        .{ .line = "button Spits: \"Spit\"\nbutton Spits: \"Again\"", .words = "declared twice" },
        .{ .line = "button Spits: \"Spit\" key P\nbutton Waves: \"Wave\" key P", .words = "share the key P" },
        .{ .line = "button Spits: \"Spit\" waits key P", .words = "then 'waits'; nothing else" },
        .{ .line = "button Spits: \"Spit\" stays", .words = "then 'waits'; nothing else" },
    };
    for (cases) |case| {
        const source = try std.fmt.allocPrint(testing.allocator, "scene: Green\ncast: Tamsin\nmarks: Line\n{s}\n", .{case.line});
        defer testing.allocator.free(source);
        const result = compiler.check_source(testing.allocator, source);
        try testing.expect(!result.is_valid);
        if (std.mem.indexOf(u8, result.message_buf[0..result.message_len], case.words) == null) {
            std.debug.print("{s}: {s}\n", .{ case.line, result.message_buf[0..result.message_len] });
            return error.TestUnexpectedResult;
        }
    }
}

test "P68-03 / D-321: InParty adds and removes playable members dynamically and auto-switches when active member leaves" {
    const compiler = @import("compiler.zig");
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
            \\scene Street:
            \\  cast: Joey, Rosa
            \\  marks: Curb
            \\player Rosa
            \\on cue Join(Rosa):
            \\  remember InParty(Joey)
            \\on cue Leave(Rosa):
            \\  forget InParty(Joey)
            \\on cue Switches(Joey):
            \\  remember Switched(Joey)
        );
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        const rosa = try start_script(&world, &spatial, &vm, &compiled);
        const joey = world.lookup_entity("Joey").?;
        var buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
        try testing.expectEqual(@as(usize, 1), active_party(&world, &compiled, &buf).len);
        try testing.expectError(error.NotInParty, switch_player(&vm, &compiled, joey));

        _ = try vm.fire_cue(&compiled, "Join", rosa, null, null);
        _ = try tick(&vm, &compiled);
        const members = active_party(&world, &compiled, &buf);
        try testing.expectEqual(@as(usize, 2), members.len);
        try testing.expectEqual(rosa, members[0]);
        try testing.expectEqual(joey, members[1]);
        try switch_player(&vm, &compiled, joey);
        _ = try tick(&vm, &compiled);
        try testing.expect(world.has_fact(joey, world.lookup_relation("Switched").?, null));

        _ = try vm.fire_cue(&compiled, "Leave", rosa, null, null);
        _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(usize, 1), active_party(&world, &compiled, &buf).len);
        try testing.expectError(error.NotInParty, switch_player(&vm, &compiled, joey));
    }
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
            \\scene Yard:
            \\  cast: Ossie
            \\  marks: Gate
            \\scene Parlour:
            \\  cast: Nell
            \\  marks: Desk
            \\party Ossie, Nell
            \\transition to scene Yard
            \\on cue DropOssie(Ossie):
            \\  forget InParty(Ossie)
            \\on cue DropNell(Nell):
            \\  forget InParty(Nell)
        );
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        var player = try start_script(&world, &spatial, &vm, &compiled);
        const ossie = world.lookup_entity("Ossie").?;
        const nell = world.lookup_entity("Nell").?;
        try testing.expectEqual(ossie, player);
        _ = try vm.fire_cue(&compiled, "DropOssie", player, null, null);
        _ = try tick(&vm, &compiled);
        player = (try reconcile_party_player(&vm, &compiled, player)).?;
        try testing.expectEqual(nell, player);
        try testing.expectEqual(world.lookup_entity("Parlour").?, vm.current_scene.?);

        _ = try vm.fire_cue(&compiled, "DropNell", player, null, null);
        _ = try tick(&vm, &compiled);
        try testing.expect((try reconcile_party_player(&vm, &compiled, player)) == null);
        var buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
        try testing.expectEqual(@as(usize, 0), active_party(&world, &compiled, &buf).len);
    }
}

test "D-216: a game that declared its own Visited keeps it; the engine writes none" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Courtyard:
        \\  cast: Hero
        \\  marks: Gate
        \\scene Reliquary:
        \\  marks: Altar
        \\relation Visited(mark)
        \\player Hero
        \\transition to scene Courtyard
        \\on enter Reliquary:
        \\  say Hero: "Here."
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    try vm.transition_to_scene(world.lookup_entity("Reliquary").?);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(world.lookup_entity("Courtyard").?, world.lookup_relation("Visited").?, null));
}

test "P49-07: a script's transition brings the player along, and typed commands follow it" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Gatehouse:
        \\  cast: Warden
        \\  props: StairDoor
        \\  marks: Gate, Stair
        \\
        \\scene Rampart:
        \\  props: Beacon
        \\  marks: Tower
        \\
        \\transition to scene Rampart
        \\
        \\routine Watch(Warden):
        \\  wait 100 ticks
        \\
        \\on cue Uses(Warden, StairDoor):
        \\  transition to scene Rampart
        \\
        \\on cue Uses(Warden, Beacon):
        \\  transition to scene Gatehouse
    );
    defer compiled.deinit();
    const gatehouse = world.lookup_entity("Gatehouse").?;
    const rampart = world.lookup_entity("Rampart").?;
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    const warden = try start_script(&world, &spatial, &vm, &compiled);
    const room_of = struct {
        fn get(sp: *SpatialSystem, who: EntityId) EntityId {
            return sp.graph.get_waypoint(sp.get_current_waypoint(who).?).?.room;
        }
    }.get;
    // The opening transition picks the window's room; the cast list keeps the Warden home.
    try testing.expectEqual(rampart, vm.current_scene.?);
    try testing.expectEqual(gatehouse, room_of(&spatial, warden));
    try vm.transition_to_scene(gatehouse);
    try testing.expect(vm.script_transition == null);

    _ = (try vm.fire_cue(&compiled, "Uses", warden, world.lookup_entity("StairDoor").?, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(rampart, vm.current_scene.?);
    try testing.expect(try follow_transition(&vm, &spatial, warden));
    try testing.expectEqual(rampart, room_of(&spatial, warden));
    try testing.expectEqual(spatial.graph.find_waypoint_in_room(rampart, "Tower").?, spatial.get_current_waypoint(warden).?);
    try testing.expect(!try follow_transition(&vm, &spatial, warden));

    // Typed nouns now resolve in the Rampart, where the window is.
    var interp = command_mod.Interpreter{};
    var buf: [160]u8 = undefined;
    switch (interpret_command(&vm, &compiled, &interp, warden, "use beacon", &buf)) {
        .command => |c| try testing.expectEqual(world.lookup_entity("Beacon").?, c.a.?),
        .reply => |r| return std.debug.panic("unexpected reply: {?s}", .{r}),
    }
    // And back again; a player already in the room stays on its mark.
    _ = (try vm.fire_cue(&compiled, "Uses", warden, world.lookup_entity("Beacon").?, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(try follow_transition(&vm, &spatial, warden));
    try testing.expectEqual(gatehouse, room_of(&spatial, warden));
    // The stage actor has no place on the map, so it is never moved.
    vm.script_transition = rampart;
    try testing.expect(!try follow_transition(&vm, &spatial, try world.intern_entity(STAGE_ACTOR)));
    try testing.expect(vm.script_transition == null);
}

test "D-199: a desktop session takes the script's own room exits, both ways" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Quay:
        \\  cast: Hero
        \\  marks: Steps, Gangway
        \\
        \\scene Hold:
        \\  marks: Hatch, Bilge
        \\
        \\room Quay:
        \\  mark Steps at 40 130
        \\  mark Gangway at 260 130
        \\  exit Gangway to Hold at Hatch
        \\
        \\room Hold:
        \\  mark Hatch at 60 120
        \\  mark Bilge at 200 140
        \\  exit Hatch to Quay at Gangway
    );
    defer compiled.deinit();
    const quay = world.lookup_entity("Quay").?;
    const hold = world.lookup_entity("Hold").?;
    const gangway = spatial.graph.find_waypoint_in_room(quay, "Gangway").?;
    const hatch = spatial.graph.find_waypoint_in_room(hold, "Hatch").?;

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    try vm.transition_to_scene(quay);

    var bridge = display_mod.DisplayBridge.init();
    var window = try display_mod.DisplayWindow.init_offscreen(std.testing.io, 320, 180);
    defer window.deinit();
    var session = try Session.init(testing.allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = hero;

    // The session lists no exits of its own; the script's carry the player through.
    try testing.expect(try session.walk_player(gangway));
    var ticks: usize = 0;
    while (vm.current_scene.? != hold and ticks < 40) : (ticks += 1) _ = try session.advance();
    try testing.expectEqual(hold, vm.current_scene.?);
    try testing.expectEqual(hatch, spatial.agents.get(hero).?.current_wp);
    // Standing on the hatch, a walk asked for there leaves at once, back to the gangway.
    try testing.expect(try session.walk_player(hatch));
    try testing.expectEqual(quay, vm.current_scene.?);
    try testing.expectEqual(gangway, spatial.agents.get(hero).?.current_wp);
}

test "D-308: script camera orders pan, cut, and follow over a room two screens wide" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var source: std.ArrayListUnmanaged(u8) = .empty;
    defer source.deinit(testing.allocator);
    try source.appendSlice(testing.allocator,
        \\scene: Quay
        \\cast: Hero
        \\marks: Steps, Gangway
        \\backdrop: Wide
        \\
        \\palette:
        \\  "." transparent
        \\  "s" 10 20 30
        \\
        \\room Quay:
        \\  mark Steps at 40 130
        \\  mark Gangway at 600 130
        \\
        \\on enter Quay:
        \\  pan camera to Gangway over 4 ticks
        \\
        \\on cue Back(Hero):
        \\  camera follows Hero
        \\
        \\on cue Peek(Hero):
        \\  camera at Gangway
        \\
        \\image Wide:
        \\
    );
    for (0..@import("image.zig").ART_HEIGHT) |_| {
        try source.appendSlice(testing.allocator, "  \"");
        try source.appendNTimes(testing.allocator, 's', 640);
        try source.appendSlice(testing.allocator, "\"\n");
    }
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source.items);
    defer compiled.deinit();
    const quay = world.lookup_entity("Quay").?;
    try testing.expectEqual(@as(u16, 640), compiled.art.room_width(quay));

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    try vm.transition_to_scene(quay);

    // The enter handler's pan reaches the gangway's centring, 600 - 160 clamped to 320, in
    // four steps, moving every step.
    var seen: [8]u32 = undefined;
    for (&seen) |*v| {
        _ = try tick(&vm, &compiled);
        v.* = camera_mod.x_of(&world);
    }
    try testing.expectEqual(@as(u32, 320), seen[seen.len - 1]);
    var moves: usize = 0;
    for (seen[1..], seen[0 .. seen.len - 1]) |now, then| moves += @intFromBool(now != then);
    try testing.expect(moves >= 3);

    // `camera follows Hero` brings it back to the hero on the steps.
    _ = try vm.fire_cue(&compiled, "Back", hero, null, null);
    for (0..3) |_| _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 0), camera_mod.x_of(&world));
    // `camera at Gangway` cuts in one step and holds there.
    _ = try vm.fire_cue(&compiled, "Peek", hero, null, null);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 320), camera_mod.x_of(&world));
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 320), camera_mod.x_of(&world));
}

test "D-309: remembering Raised forgets Lowered for the same thing, and the reverse" {
    const compiler = @import("compiler.zig");
    const height_mod = @import("height.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero, Crate
        \\marks: Gate
        \\
        \\on cue Climb(Hero):
        \\  remember Raised(Hero, 30)
        \\  remember Raised(Crate, 120)
        \\
        \\on cue Wade(Hero):
        \\  remember Lowered(Hero, 8)
        \\
        \\on cue Land(Hero):
        \\  forget Lowered(Hero)
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;
    const crate = world.lookup_entity("Crate").?;
    const up = world.lookup_relation(height_mod.RAISED_RELATION).?;
    const down = world.lookup_relation(height_mod.LOWERED_RELATION).?;
    try testing.expectEqual(world_mod.ObjectKind.number, world.object_kind(up));
    try testing.expectEqual(world_mod.ObjectKind.number, world.object_kind(down));

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Climb", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?i16, 30), height_mod.fact_height(&world, hero));
    try testing.expectEqual(@as(?i16, 120), height_mod.fact_height(&world, crate));
    _ = try vm.fire_cue(&compiled, "Wade", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.find_first(hero, up, null) == null);
    try testing.expectEqual(@as(?i16, -8), height_mod.fact_height(&world, hero));
    // Raising the crate never touched the hero's height, and a property holds one number.
    try testing.expectEqual(@as(?i16, 120), height_mod.fact_height(&world, crate));
    _ = try vm.fire_cue(&compiled, "Land", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expect(height_mod.fact_height(&world, hero) == null);
}

test "P74-02: forget with `_` as the subject forgets the fact for every subject" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Ann, Bob
        \\props: Key, Coin
        \\marks: Gate
        \\relation Holds(who, thing)
        \\property Score(who, value)
        \\remember Holds(Ann, Key)
        \\remember Holds(Bob, Key)
        \\remember Holds(Bob, Coin)
        \\remember Score(Ann, 3)
        \\remember Score(Bob, 4)
        \\
        \\on cue Drop(Ann):
        \\  forget Holds(_, Key)
        \\
        \\on cue Clear(Ann):
        \\  forget Holds(_)
        \\  forget Score(_, 3)
    );
    defer compiled.deinit();
    const ann = world.lookup_entity("Ann").?;
    const bob = world.lookup_entity("Bob").?;
    const key = world.lookup_entity("Key").?;
    const coin = world.lookup_entity("Coin").?;
    const holds = world.lookup_relation("Holds").?;
    const score = world.lookup_relation("Score").?;
    // `_` no longer names an entity of its own.
    try testing.expect(world.lookup_entity("_") == null);

    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Drop", ann, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(ann, holds, key.to_int()));
    try testing.expect(!world.has_fact(bob, holds, key.to_int()));
    try testing.expect(world.has_fact(bob, holds, coin.to_int()));
    _ = try vm.fire_cue(&compiled, "Clear", ann, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(null, holds, null));
    // A number object narrows the forget to that value.
    try testing.expect(!world.has_fact(ann, score, 3));
    try testing.expect(world.has_fact(bob, score, 4));
}

test "P74-03: a number a guard or trigger binds prints as a number in a say line" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // The say lines come before the facts that fix `Gold` and `Owns` as number and entity
    // relations, so the placeholder's kind is only known once the whole script is compiled.
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\props: Key
        \\marks: Gate
        \\on cue Count(Hero) where Gold(Hero, n):
        \\  say Hero: "I have {n} coins."
        \\on cue Show(Hero) where Owns(Hero, thing):
        \\  say Hero: "I hold the {thing}."
        \\on cue Earn(Hero):
        \\  remember Bank(Hero, 5)
        \\when Bank(who, amount):
        \\  say Hero: "Banked {amount}."
        \\remember Gold(Hero, 3)
        \\remember Owns(Hero, Key)
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;

    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Count", hero, null, null);
    _ = try tick(&vm, &compiled);
    var buf: [128]u8 = undefined;
    var log = SpeechLog.init(&buf);
    log.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"I have 3 coins.\"", log.message().?);
    _ = try vm.fire_cue(&compiled, "Show", hero, null, null);
    _ = try tick(&vm, &compiled);
    var buf2: [128]u8 = undefined;
    var shown = SpeechLog.init(&buf2);
    shown.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"I hold the Key.\"", shown.message().?);
    _ = try vm.fire_cue(&compiled, "Earn", hero, null, null);
    var buf3: [128]u8 = undefined;
    var rule = SpeechLog.init(&buf3);
    // The cue writes the fact in one tick; the rule's body speaks in the next.
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    rule.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"Banked 5.\"", rule.message().?);
}

test "P74-09: RESTART, UNDO, and a rewind keep a kept relation's facts" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\props: Slot1, Slot2
        \\marks: Gate
        \\profile "trs"
        \\kept relation Unlocked(who, what)
        \\property Gold(who, n)
        \\on cue Find(Hero):
        \\  remember Unlocked(Hero, Slot1)
        \\  remember Gold(Hero, 1)
        \\on cue Again(Hero):
        \\  remember Unlocked(Hero, Slot2)
        \\  remember Gold(Hero, 2)
        \\remember Gold(Hero, 0)
    );
    defer compiled.deinit();
    try testing.expectEqualStrings("trs", compiled.profile_key());
    const hero = world.lookup_entity("Hero").?;
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var endings = Endings.init(testing.allocator);
    defer endings.deinit();
    try endings.begin(&vm);
    var timeline = Timeline.init(testing.allocator);
    defer timeline.deinit();
    try timeline.record(&world);

    const Has = struct {
        fn slot(w: *World, name: []const u8) bool {
            return w.has_fact(w.lookup_entity("Hero").?, w.lookup_relation("Unlocked").?, w.lookup_entity(name).?.to_int());
        }
        fn gold(w: *World) ?u32 {
            return w.get_property(w.lookup_entity("Hero").?, w.lookup_relation("Gold").?);
        }
    };
    _ = try vm.fire_cue(&compiled, "Find", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expect(Has.slot(&world, "Slot1"));
    try testing.expectEqual(@as(?u32, 1), Has.gold(&world));

    // A rewind to the opening: Gold rolls back, the unlock stays.
    _ = try timeline.restore(&world, 0);
    try testing.expectEqual(@as(?u32, 0), Has.gold(&world));
    try testing.expect(Has.slot(&world, "Slot1"));

    // UNDO of a turn that unlocked Slot2: Gold rolls back, both unlocks stay.
    try endings.turn.record(&vm);
    _ = try vm.fire_cue(&compiled, "Again", world.lookup_entity("Hero").?, null, null);
    _ = try tick(&vm, &compiled);
    _ = try endings.carry_out(&vm, .undo);
    try testing.expectEqual(@as(?u32, 0), Has.gold(&world));
    try testing.expect(Has.slot(&world, "Slot1") and Has.slot(&world, "Slot2"));

    // RESTART: the run as play began, with every unlock kept.
    _ = try endings.carry_out(&vm, .restart);
    try testing.expectEqual(@as(?u32, 0), Has.gold(&world));
    try testing.expect(Has.slot(&world, "Slot1") and Has.slot(&world, "Slot2"));
}

test "P74-07: raise and lower clamp, saturate, scale with rounding, and start a missing value from its range" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\marks: Gate
        \\property Rep(who, value) from 0 to 100
        \\property Floor(who, value) from 5 to 9
        \\property Boost(who, value)
        \\property Mood(who, value) from -5 to 5
        \\axis Mercy between Vengeance and Pity
        \\on cue A(Hero):
        \\  raise Rep(Hero) by 6
        \\  raise Rep(Hero) by Boost(Hero) scaled by 3 / 2
        \\  raise Floor(Hero) by 1
        \\on cue B(Hero):
        \\  remember Boost(Hero, 5)
        \\  remember Mood(Hero, -3)
        \\on cue C(Hero):
        \\  raise Rep(Hero) by Boost(Hero) scaled by 3 / 2
        \\  lower Rep(Hero) by 5 scaled by Mood(Hero) / 2
        \\  lower Boost(Hero) by 9
        \\  raise Mercy(Hero) by 15
        \\on cue D(Hero):
        \\  raise Boost(Hero) by 4294967295
        \\  raise Boost(Hero) by 4294967295
        \\  lower Mercy(Hero) by 25
        \\  raise Rep(Hero) by 1000
        \\  lower Mood(Hero) by 1
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;
    const Get = struct {
        fn val(w: *World, who: EntityId, name: []const u8) i64 {
            const rel = w.lookup_relation(name).?;
            const raw = w.get_property(who, rel) orelse return -999;
            return if (w.value_bound(rel)) |b| (if (b.signed()) @as(i32, @bitCast(raw)) else raw) else raw;
        }
    };

    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    // A missing Rep starts from 0; a missing Boost adds 0; a missing Floor starts from 5.
    _ = try vm.fire_cue(&compiled, "A", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(i64, 6), Get.val(&world, hero, "Rep"));
    try testing.expectEqual(@as(i64, 6), Get.val(&world, hero, "Floor"));
    try testing.expectEqual(@as(i64, -999), Get.val(&world, hero, "Boost"));
    _ = try vm.fire_cue(&compiled, "B", hero, null, null);
    _ = try tick(&vm, &compiled);
    // 5 * 3 / 2 = 7.5 rounds to 8; 5 * -3 / 2 = -7.5 rounds to -8, and lowering by -8 adds 8.
    // An unranged number saturates at 0; an axis clamps to 10.
    _ = try vm.fire_cue(&compiled, "C", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(i64, 22), Get.val(&world, hero, "Rep"));
    try testing.expectEqual(@as(i64, 0), Get.val(&world, hero, "Boost"));
    try testing.expectEqual(@as(i64, 10), Get.val(&world, hero, "Mercy"));
    // Saturates at maxInt(u32) rather than wrapping; clamps at each end of a range or axis.
    _ = try vm.fire_cue(&compiled, "D", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(i64, std.math.maxInt(u32)), Get.val(&world, hero, "Boost"));
    try testing.expectEqual(@as(i64, -10), Get.val(&world, hero, "Mercy"));
    try testing.expectEqual(@as(i64, 100), Get.val(&world, hero, "Rep"));
    try testing.expectEqual(@as(i64, -4), Get.val(&world, hero, "Mood"));
}

test "P74-07: roll into a property stays within the dice or the span" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\marks: Gate
        \\property Pips(who, value)
        \\property Mood(who, value) from -5 to 5
        \\property Odds(who, value)
        \\property Low(who, value) from 0 to 3
        \\on cue Roll(Hero):
        \\  roll 2d6 into Pips(Hero)
        \\  roll -5 to 5 into Mood(Hero)
        \\  roll 0 to 254 into Odds(Hero)
        \\  roll 3d6 into Low(Hero)
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var seen_low = false;
    var seen_high = false;
    for (0..200) |_| {
        _ = try vm.fire_cue(&compiled, "Roll", hero, null, null);
        _ = try tick(&vm, &compiled);
        const pips = world.get_property(hero, world.lookup_relation("Pips").?).?;
        try testing.expect(pips >= 2 and pips <= 12);
        const mood: i32 = @bitCast(world.get_property(hero, world.lookup_relation("Mood").?).?);
        try testing.expect(mood >= -5 and mood <= 5);
        seen_low = seen_low or mood == -5;
        seen_high = seen_high or mood == 5;
        try testing.expect(world.get_property(hero, world.lookup_relation("Odds").?).? <= 254);
        // 3d6 is at least 3, so the range's top always holds.
        try testing.expectEqual(@as(u32, 3), world.get_property(hero, world.lookup_relation("Low").?).?);
    }
    try testing.expect(seen_low and seen_high);
}

test "P74-06: a ranged property clamps a value copied in at run time, and prints it" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // `Score` is unranged, so 140 is a legal literal there; copying it into `Rep` is a run-time
    // write, which clamps rather than being refused (D-357).
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\marks: Gate
        \\property Score(who, value)
        \\property Rep(who, value) from 0 to 100
        \\property Floor(who, value) from 10 to 20
        \\on cue Copy(Hero) where Score(Hero, n):
        \\  remember Rep(Hero, n)
        \\  remember Floor(Hero, n)
        \\on cue Show(Hero):
        \\  say Hero: "Rep {Rep(Hero)}, floor {Floor(Hero)}."
        \\on cue Drop(Hero):
        \\  remember Score(Hero, 3)
        \\remember Score(Hero, 140)
        \\remember Rep(Hero, 50)
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;
    const rep = world.lookup_relation("Rep").?;
    const floor = world.lookup_relation("Floor").?;

    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    try testing.expectEqual(@as(u32, 50), world.get_property(hero, rep).?);
    _ = try vm.fire_cue(&compiled, "Copy", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 100), world.get_property(hero, rep).?);
    try testing.expectEqual(@as(u32, 20), world.get_property(hero, floor).?);
    _ = try vm.fire_cue(&compiled, "Drop", hero, null, null);
    _ = try tick(&vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Copy", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 3), world.get_property(hero, rep).?);
    try testing.expectEqual(@as(u32, 10), world.get_property(hero, floor).?);
    _ = try vm.fire_cue(&compiled, "Show", hero, null, null);
    _ = try tick(&vm, &compiled);
    var lines: [4]SpeechLine = undefined;
    try testing.expectEqual(@as(usize, 1), speech_lines(&world, &vm, &lines));
    try testing.expectEqualStrings("Rep 3, floor 10.", lines[0].text);
    // A host write clamps too.
    try world.remember(hero, rep, 9999, 0);
    try testing.expectEqual(@as(u32, 100), world.get_property(hero, rep).?);
}

test "P74-05: a fact placeholder says a property's number or thing, and ? when it has none" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // The facts that fix `Gold` as numbers and `Holds` as things come after the lines, so
    // each placeholder's kind is only known once the whole script is compiled.
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\props: BrassKey
        \\marks: Gate
        \\property Gold(who, amount)
        \\property Holds(who, thing)
        \\property Rep(who, value)
        \\on cue Show(Hero):
        \\  say Hero: "Gold {Gold(Hero)}, holding {Holds(Hero)}, rep {Rep(Hero)}."
        \\  narrate "Rep reads {Rep(Hero)}."
        \\on cue Earn(Hero):
        \\  remember Rep(Hero, 7)
        \\remember Gold(Hero, 0)
        \\remember Holds(Hero, BrassKey)
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;

    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Show", hero, null, null);
    _ = try tick(&vm, &compiled);
    var lines: [4]SpeechLine = undefined;
    try testing.expectEqual(@as(usize, 2), speech_lines(&world, &vm, &lines));
    // A value of 0 is a value; a missing one prints `?`; a thing reads by its display name.
    try testing.expectEqualStrings("Gold 0, holding Brass Key, rep ?.", lines[0].text);
    try testing.expectEqualStrings("Rep reads ?.", lines[1].text);
    _ = try vm.fire_cue(&compiled, "Earn", hero, null, null);
    _ = try tick(&vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Show", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(usize, 2), speech_lines(&world, &vm, &lines));
    try testing.expectEqualStrings("Gold 0, holding Brass Key, rep 7.", lines[0].text);
    try testing.expectEqualStrings("Rep reads 7.", lines[1].text);
}

test "P74-04: a program past 64 KiB runs in far mode: a long branch, an else, and a wait" {
    const compiler = @import("compiler.zig");
    const bytecode = @import("bytecode.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var source = std.array_list.Managed(u8).init(testing.allocator);
    defer source.deinit();
    try source.appendSlice(
        \\scene: Yard
        \\cast: Hero
        \\marks: Gate
        \\on cue Go(Hero):
        \\  remember Ready(Hero)
        \\routine Patrol(Hero):
        \\  if Flag(Hero):
        \\
    );
    // 4,000 statements of 18 bytes: a branch past 32 KiB and a program past 64 KiB.
    for (0..4000) |_| try source.appendSlice("    remember Junk(Hero)\n");
    try source.appendSlice(
        \\  else:
        \\    say Hero: "Skipped."
        \\  wait until Ready(Hero)
        \\  say Hero: "Ready."
        \\
    );
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source.items);
    defer compiled.deinit();
    const code = compiled.chunk.code.items;
    try testing.expect(code.len > bytecode.MAX_NEAR_BYTECODE_LEN);
    try testing.expect(std.mem.indexOfScalar(u8, code, @intFromEnum(bytecode.Opcode.jump_if_false_far)) != null);
    try testing.expect(std.mem.indexOfScalar(u8, code, @intFromEnum(bytecode.Opcode.wait_until_far)) != null);
    const hero = world.lookup_entity("Hero").?;

    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    var buf: [128]u8 = undefined;
    var skipped = SpeechLog.init(&buf);
    skipped.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"Skipped.\"", skipped.message().?);
    // The wait's condition block sits past 64 KiB, which a u16 cond_pc could not name.
    _ = try vm.fire_cue(&compiled, "Go", hero, null, null);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    var buf2: [128]u8 = undefined;
    var ready = SpeechLog.init(&buf2);
    ready.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"Ready.\"", ready.message().?);
}

test "D-310: shake screen shakes the stage for its ticks and leaves no facts behind" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Yard
        \\cast: Hero
        \\marks: Gate
        \\
        \\on cue Boom(Hero):
        \\  shake screen for 3 ticks strength 4
        \\
        \\on cue Rumble(Hero):
        \\  shake screen for 2 ticks
    );
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    try testing.expectEqual(shake_mod.State{}, shake_mod.state_of(&world));
    _ = try vm.fire_cue(&compiled, "Boom", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(shake_mod.State{ .left = 3, .strength = 4 }, shake_mod.state_of(&world));
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 1), shake_mod.state_of(&world).left);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(shake_mod.State{}, shake_mod.state_of(&world));
    // A line that names no strength shakes at the default.
    _ = try vm.fire_cue(&compiled, "Rumble", hero, null, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(shake_mod.State{ .left = 2, .strength = shake_mod.DEFAULT_STRENGTH }, shake_mod.state_of(&world));
}

test "D-311: act walks the actor over as a click does, fires, and runs its lines one after another" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Yard:
        \\  cast: Hero, Purser
        \\  props: Lamp
        \\  marks: Gate, Bar, Post
        \\
        \\room Yard:
        \\  mark Gate at 40 150
        \\  mark Bar at 160 150
        \\  mark Post at 280 150
        \\  prop Lamp at 280 140
        \\  start Hero at Gate
        \\  start Purser at Bar
        \\
        \\on cue LooksAt(Hero, Lamp):
        \\  remember Seen(Lamp)
        \\
        \\on cue TalksTo(Hero, Purser):
        \\  remember Talked(Hero)
        \\
        \\on cue Uses(Hero, Lamp):
        \\  remember Lit(Lamp)
        \\
        \\on cue Errand(Hero):
        \\  act LooksAt(Hero, Lamp)
        \\  act TalksTo(Hero, Purser)
        \\  act Uses(Hero, Lamp)
        \\  act TalksTo(Hero, Nobody)
        \\  remember Done(Hero)
        \\
        \\entity Nobody
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const yard = world.lookup_entity("Yard").?;
    const gate = spatial.graph.find_waypoint_in_room(yard, "Gate").?;
    const bar = spatial.graph.find_waypoint_in_room(yard, "Bar").?;
    const post = spatial.graph.find_waypoint_in_room(yard, "Post").?;
    const has = struct {
        fn state(w: *const World, rel: []const u8, who: []const u8) bool {
            const r = w.lookup_relation(rel) orelse return false;
            return w.find_first(w.lookup_entity(who).?, r, null) != null;
        }
    }.state;
    _ = try vm.fire_cue(&compiled, "Errand", hero, null, null);
    var seen_at: ?spatial_mod.WaypointId = null;
    var talked_at: ?spatial_mod.WaypointId = null;
    var lit_at: ?spatial_mod.WaypointId = null;
    var ticks: usize = 0;
    while (!has(&world, "Done", "Hero") and ticks < 200) : (ticks += 1) {
        _ = try tick(&vm, &compiled);
        const wp = spatial.agents.get(hero).?.current_wp;
        if (seen_at == null and has(&world, "Seen", "Lamp")) seen_at = wp;
        if (talked_at == null and has(&world, "Talked", "Hero")) talked_at = wp;
        if (lit_at == null and has(&world, "Lit", "Lamp")) lit_at = wp;
    }
    // LOOK acts from where the hero stands; the rest walk over first, in order, and an act on
    // someone who is not here is dropped while the routine goes on.
    try testing.expectEqual(@as(?spatial_mod.WaypointId, gate), seen_at);
    try testing.expectEqual(@as(?spatial_mod.WaypointId, bar), talked_at);
    try testing.expectEqual(@as(?spatial_mod.WaypointId, post), lit_at);
    try testing.expect(has(&world, "Done", "Hero"));
    try testing.expect(ticks < 200);
}

test "D-311: on a floor, act stops beside the person, and a walk sent elsewhere drops the act" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Yard:
        \\  cast: Hero, Purser
        \\  marks: Gate, Bar
        \\
        \\room Yard:
        \\  mark Gate at 40 150
        \\  mark Bar at 200 150
        \\  start Hero at Gate
        \\  start Purser at Bar
        \\  walk area 20 120, 300 120, 300 170, 20 170
        \\
        \\on cue TalksTo(Hero, Purser):
        \\  remember Talked(Hero)
        \\
        \\on cue Errand(Hero):
        \\  act TalksTo(Hero, Purser)
        \\  remember Done(Hero)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const purser = world.lookup_entity("Purser").?;
    const talked = struct {
        fn of(w: *const World) bool {
            const r = w.lookup_relation("Talked") orelse return false;
            return w.find_first(w.lookup_entity("Hero").?, r, null) != null;
        }
    }.of;
    _ = try vm.fire_cue(&compiled, "Errand", hero, null, null);
    for (0..80) |_| _ = try tick(&vm, &compiled);
    try testing.expect(talked(&world));
    const h = spatial_mod.world_to_art(spatial.agents.get(hero).?.pos);
    const p = spatial_mod.world_to_art(spatial.agents.get(purser).?.pos);
    // Beside, on the side the hero came from, a sprite's width apart on the same row.
    try testing.expect(h.x < p.x and p.x - h.x >= 8 and p.x - h.x <= 14);
    try testing.expectEqual(p.y, h.y);

    // Sent back and then away mid-walk, as a click would, the act is dropped.
    _ = world.forget(hero, world.lookup_relation("Talked").?, null);
    _ = world.forget(hero, world.lookup_relation("Done").?, null);
    const yard = world.lookup_entity("Yard").?;
    _ = try spatial.walk_to_with_world(&world, hero, spatial.graph.find_waypoint_in_room(yard, "Gate").?);
    for (0..60) |_| _ = try tick(&vm, &compiled);
    _ = try vm.fire_cue(&compiled, "Errand", hero, null, null);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    _ = try spatial.walk_to_with_world(&world, hero, spatial.graph.find_waypoint_in_room(yard, "Gate").?);
    for (0..60) |_| _ = try tick(&vm, &compiled);
    try testing.expect(!talked(&world));
    try testing.expect(world.find_first(hero, world.lookup_relation("Done").?, null) != null);
}

test "P44-05: a decision fires its cue with the winning option, once per rising trigger" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // A cue body cannot read lowercase parameters (D-072), so a handler that needs the option
    // names it as an exact argument. The engine also records `Chose(Decision, Option)`.
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Table
        \\cast: Maren
        \\marks: Seat
        \\relation Turn(who)
        \\relation SuitLed(suit)
        \\relation Ready(who)
        \\relation Chose(decision, option)
        \\decision LeadAtTable:
        \\  actor Maren
        \\  fires CardPlayed
        \\  requires Turn(Maren)
        \\  option SaltTwo:
        \\    picks 2 when SuitLed(Salt)
        \\  option ReedOne:
        \\    picks 1 when SuitLed(Salt)
        \\on cue CardPlayed(Maren, SaltTwo):
        \\  remember Ready(Maren)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    const table = world.lookup_entity("Table").?;
    try vm.transition_to_scene(table);
    const maren = world.lookup_entity("Maren").?;
    const decision_entity = world.lookup_entity("LeadAtTable").?;
    const ready = try world.intern_relation("Ready", .set);
    const knows = try world.intern_relation("Knows", .set);
    const turn = try world.intern_relation("Turn", .set);
    const led = try world.intern_relation("SuitLed", .set);
    const salt = world.lookup_entity("Salt").?;
    const salt_two = world.lookup_entity("SaltTwo").?;
    try world.remember(maren, knows, salt_two.to_int(), 0);
    try world.remember(maren, knows, world.lookup_entity("ReedOne").?.to_int(), 0);
    try world.remember(salt, led, 0, 0);
    try world.remember(maren, turn, 0, 0);

    // The choice is recorded when the trigger rises; the handler answers on the next tick.
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(salt_two, decision_mod.chosen(&world, decision_entity).?);
    try testing.expect(!world.has_fact(maren, ready, 0));
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(maren, ready, 0));

    // The trigger still holds, so the same decision point cannot fire again.
    _ = world.forget(maren, ready, null);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(maren, ready, 0));

    // Falling and rising again re-arms it, and a second tick runs the new handler.
    _ = world.forget(maren, turn, null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?world_mod.EntityId, null), decision_mod.chosen(&world, decision_entity));
    try world.remember(maren, turn, 0, 0);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(salt_two, decision_mod.chosen(&world, decision_entity).?);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(maren, ready, 0));
}

test "P45-02: a red line vetoes the highest-scoring option through host.tick" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Guardhouse
        \\cast: Oswin
        \\marks: Bench
        \\relation Accused(who)
        \\relation Stole(who, what)
        \\relation Hungry(who)
        \\relation Spared(who)
        \\relation Hanged(who)
        \\red lines Oswin: Execute
        \\decision Judge:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  option Execute:
        \\    picks 9 when Stole(Thief, Bread)
        \\  option Pardon:
        \\    picks 2 when Hungry(Thief)
        \\on cue Judged(Oswin, Execute):
        \\  remember Hanged(Thief)
        \\on cue Judged(Oswin, Pardon):
        \\  remember Spared(Thief)
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.red_lines.items.len);
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.transition_to_scene(world.lookup_entity("Guardhouse").?);
    const oswin = world.lookup_entity("Oswin").?;
    const thief = world.lookup_entity("Thief").?;
    const execute = world.lookup_entity("Execute").?;
    const pardon = world.lookup_entity("Pardon").?;
    const knows = try world.intern_relation("Knows", .set);
    try world.remember(oswin, knows, execute.to_int(), 0);
    try world.remember(oswin, knows, pardon.to_int(), 0);
    try world.remember(thief, try world.intern_relation("Stole", .set), world.lookup_entity("Bread").?.to_int(), 0);
    try world.remember(thief, try world.intern_relation("Hungry", .set), 0, 0);
    try world.remember(thief, try world.intern_relation("Accused", .set), 0, 0);

    // Execute scores 9 and Pardon 2, but Execute is behind Oswin's red line.
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(pardon, decision_mod.chosen(&world, world.lookup_entity("Judge").?).?);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(thief, world.lookup_relation("Spared").?, 0));
    try testing.expect(!world.has_fact(thief, world.lookup_relation("Hanged").?, 0));
}

test "P45-03: a dilemma speaks its tier's line and fires the action through host.tick" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Guardhouse
        \\cast: Oswin
        \\marks: Bench
        \\relation Accused(who)
        \\relation Criminal(who)
        \\relation Jailed(who)
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and "Condoning Harm"
        \\remember Justice(Oswin, 4)
        \\remember Mercy(Oswin, 3)
        \\dilemma StolenBread:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  leans 3 toward Justice when Criminal(Thief)
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Show me why I should spare him." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  strong Mercy: "Feed him and let him go." -> Pardon
        \\on cue Judged(Oswin, Jail):
        \\  remember Jailed(Thief)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try run_initial_statements(&world, &vm, &compiled);
    try vm.transition_to_scene(world.lookup_entity("Guardhouse").?);
    const oswin = world.lookup_entity("Oswin").?;
    const thief = world.lookup_entity("Thief").?;
    const dilemma_entity = world.lookup_entity("StolenBread").?;
    try world.remember(thief, try world.intern_relation("Accused", .set), 0, 0);

    // Justice 4 minus Mercy 3 is 1: neutral, and Oswin asks to be shown more.
    _ = try tick(&vm, &compiled);
    var buf: [256]u8 = undefined;
    var log = SpeechLog.init(&buf);
    log.collect(&world, &vm);
    try testing.expectEqualStrings("Oswin: \"Show me why I should spare him.\"", log.writer.buffered());
    try testing.expectEqual(dilemma_mod.Stage.awaits_evidence, dilemma_mod.stage_of(&world, dilemma_entity).?);

    // The player shows a record of past thefts: the criminal lean adds 3, giving 4, moderate.
    try world.remember(thief, try world.intern_relation("Criminal", .set), 0, 0);
    const record = try world.intern_entity("Record");
    _ = try present(&vm, &compiled, world.lookup_entity("Player") orelse try world.intern_entity("Player"), record, oswin);
    _ = try tick(&vm, &compiled);
    var buf2: [256]u8 = undefined;
    var log2 = SpeechLog.init(&buf2);
    log2.collect(&world, &vm);
    try testing.expectEqualStrings("Oswin: \"A night in the cells.\"", log2.writer.buffered());
    try testing.expectEqual(world.lookup_entity("Jail").?, dilemma_mod.chosen(&world, dilemma_entity).?);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(thief, world.lookup_relation("Jailed").?, 0));
}

const DRIFT_SCRIPT =
    \\scene: Guardhouse
    \\cast: Oswin
    \\marks: Stool
    \\relation Accused(who)
    \\relation Repaid(who)
    \\relation Robbed(who)
    \\axis Justice between Cruelty and Leniency
    \\axis Mercy between Vengeance and Indulgence
    \\axis Loyalty between Servility and Treachery
    \\remember Justice(Oswin, 4)
    \\remember Mercy(Oswin, 0)
    \\dilemma StolenBread:
    \\  actor Oswin
    \\  fires Judged
    \\  requires Accused(Thief)
    \\  weighs Justice against Mercy
    \\  drifts 3 toward Mercy when Repaid(Thief)
    \\  drifts 4 away from Loyalty when Robbed(Miller)
    \\  strong Justice: "The law is the law." -> Hang
    \\  moderate Justice: "A night in the cells." -> Jail
    \\  neutral: "Show me more." -> Wait
    \\  moderate Mercy: "Pay for the loaf." -> Fine
    \\  strong Mercy: "Let him go." -> Pardon
;

/// One scripted turn of the drift story: which outcome fact holds on this tick.
const DriftBeat = enum { accuse, repay, settle, rob, quiet };
const DRIFT_STORY = [_]DriftBeat{ .accuse, .repay, .settle, .repay, .settle, .rob, .settle, .rob, .settle, .repay, .settle, .quiet };

const DriftRun = struct {
    world: World,
    spatial: SpatialSystem,
    compiled: CompiledProgram,
    vm: VM,

    fn init(self: *DriftRun) !void {
        const compiler = @import("compiler.zig");
        self.world = try World.init(testing.allocator, 1024 * 1024);
        self.spatial = SpatialSystem.init(testing.allocator);
        self.compiled = try compiler.compile_source(testing.allocator, &self.world, &self.spatial, DRIFT_SCRIPT);
        self.vm = VM.init(testing.allocator, &self.world, &self.compiled.chunk);
        self.vm.spatial = &self.spatial;
        try run_initial_statements(&self.world, &self.vm, &self.compiled);
        try self.vm.transition_to_scene(self.world.lookup_entity("Guardhouse").?);
    }

    fn deinit(self: *DriftRun) void {
        self.vm.deinit();
        self.compiled.deinit();
        self.spatial.deinit();
        self.world.deinit();
    }

    fn play(self: *DriftRun, beat: DriftBeat) !void {
        const w = &self.world;
        const thief = try w.intern_entity("Thief");
        const baker = try w.intern_entity("Miller");
        switch (beat) {
            .accuse => try w.remember(thief, w.lookup_relation("Accused").?, 0, 0),
            .repay => try w.remember(thief, w.lookup_relation("Repaid").?, 0, 0),
            .rob => try w.remember(baker, w.lookup_relation("Robbed").?, 0, 0),
            .settle => {
                _ = w.forget(thief, w.lookup_relation("Repaid").?, null);
                _ = w.forget(baker, w.lookup_relation("Robbed").?, null);
            },
            .quiet => {},
        }
        _ = try tick(&self.vm, &self.compiled);
    }

    fn value(self: *DriftRun, axis: []const u8) i32 {
        const w = &self.world;
        return @bitCast(w.get_property(w.lookup_entity("Oswin").?, w.lookup_relation(axis).?) orelse 0);
    }
};

test "P45-04: drift is identical after a save, a rewind, and a replay" {
    var first: DriftRun = undefined;
    try first.init();
    defer first.deinit();
    var saved = std.array_list.Managed(u8).init(testing.allocator);
    defer saved.deinit();
    for (DRIFT_STORY, 0..) |beat, i| {
        // Save mid-story, between the first repayment and the second.
        if (i == 2) {
            var lw = ListWriter.init(&saved);
            try first.world.save_state(&lw.writer);
        }
        try first.play(beat);
    }
    // Two repayments of 3 make one Mercy step; the third leaves 1 point banked. Two robberies of 4
    // away from Loyalty, an axis the dilemma does not weigh, make one step down from no value.
    try testing.expectEqual(@as(i32, 1), first.value("Mercy"));
    try testing.expectEqual(@as(i32, -1), first.value("Loyalty"));
    try testing.expectEqual(@as(i32, 4), first.value("Justice"));
    const end_digest = try fact_digest(testing.allocator, &first.world);

    // Rewind: restore the mid-story snapshot and replay the rest of the story.
    var stream: std.Io.Reader = .fixed(saved.items);
    try first.world.restore_state(&stream);
    for (DRIFT_STORY[2..]) |beat| try first.play(beat);
    try testing.expectEqual(end_digest, try fact_digest(testing.allocator, &first.world));

    // Replay: a fresh run of the same story ends with the same facts, drift included.
    var second: DriftRun = undefined;
    try second.init();
    defer second.deinit();
    for (DRIFT_STORY) |beat| try second.play(beat);
    try testing.expectEqual(end_digest, try fact_digest(testing.allocator, &second.world));
}

const PERSUASION_SCRIPT =
    \\scene: Guardhouse
    \\cast: Oswin, Petra
    \\marks: Stool
    \\relation Accused(who)
    \\axis Justice between Cruelty and Leniency
    \\axis Mercy between Vengeance and Indulgence
    \\remember Justice(Oswin, 2)
    \\remember Mercy(Oswin, 1)
    \\remember Knows(Petra, Oswin)
    \\dilemma StolenBread:
    \\  actor Oswin
    \\  fires Judged
    \\  requires Accused(Thief)
    \\  weighs Justice against Mercy
    \\  appeals 4 to Mercy
    \\  appeals 4 to Justice
    \\  strong Justice: "The law is the law." -> Hang
    \\  moderate Justice: "A night in the cells." -> Jail
    \\  neutral: "Give me a reason either way." -> Wait
    \\  moderate Mercy: "Pay for the loaf and go." -> Fine
    \\  strong Mercy: "Feed him and let him go." -> Pardon
    \\goal SpareTheThief:
    \\  need Persuade:
    \\    met Appealed(Oswin, Mercy)
    \\    room Guardhouse
    \\on cue TalksTo(Petra, Oswin, Mercy):
    \\  say Oswin: "I was a hungry boy once."
    \\  remember Knows(Petra, "Mercy of Oswin")
    \\on cue TalksTo(Petra, Oswin, Justice):
    \\  say Oswin: "Without the law there is only the mob."
    \\  remember Knows(Petra, "Justice of Oswin")
;

/// Plays the persuasion story for one appeal and returns its transcript: each typed line with
/// the reply or the speech of the tick after it.
fn persuade(value: []const u8, out: []u8) ![]const u8 {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, PERSUASION_SCRIPT);
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try initialize_subsystems(&world, &compiled);
    try run_initial_statements(&world, &vm, &compiled);
    try place_cast(&spatial, &compiled);
    try vm.transition_to_scene(world.lookup_entity("Guardhouse").?);
    const petra = world.lookup_entity("Petra").?;

    var transcript: std.Io.Writer = .fixed(out);
    var interp: command_mod.Interpreter = .{};
    try world.remember(world.lookup_entity("Thief") orelse try world.intern_entity("Thief"), world.lookup_relation("Accused").?, 0, 0);
    try say_tick(&vm, &compiled, &transcript);

    var hint_buf: [160]u8 = undefined;
    const before = (try hint_mod.query(compiled.goals.items, &world, petra, .relation, &hint_buf)).?;
    try transcript.print("[hint: {s}]\n", .{@tagName(before.path)});

    var ask_buf: [32]u8 = undefined;
    var appeal_buf: [32]u8 = undefined;
    const ask = try std.fmt.bufPrint(&ask_buf, "ask oswin about {s}", .{value});
    const plea = try std.fmt.bufPrint(&appeal_buf, "appeal to {s}", .{value});
    for ([_][]const u8{ plea, ask, plea }) |line| {
        var reply_buf: [128]u8 = undefined;
        const reply = try run_command(&vm, &compiled, &interp, petra, line, &reply_buf);
        try transcript.print("> {s}\n", .{line});
        if (reply.text) |text| try transcript.print("{s}\n", .{text});
        try say_tick(&vm, &compiled, &transcript);
        if (line.ptr == ask.ptr) {
            const after = (try hint_mod.query(compiled.goals.items, &world, petra, .relation, &hint_buf)).?;
            try transcript.print("[hint: {s}]\n", .{@tagName(after.path)});
        }
    }
    // The appeal's cue and the weighing land on the tick after the appeal; one more tick runs
    // the action's handler and leaves `Chose` in place.
    _ = try tick(&vm, &compiled);
    const chose = dilemma_mod.chosen(&world, world.lookup_entity("StolenBread").?).?;
    try transcript.print("= {s}\n", .{world.get_entity_name(chose).?});
    return transcript.buffered();
}

fn say_tick(vm: *VM, compiled: *const CompiledProgram, transcript: *std.Io.Writer) !void {
    _ = try tick(vm, compiled);
    var buf: [256]u8 = undefined;
    var log = SpeechLog.init(&buf);
    log.collect(vm.world, vm);
    if (log.writer.buffered().len > 0) try transcript.print("{s}\n", .{log.writer.buffered()});
}

test "P45-05: one dilemma resolves differently under two appeals the player learns" {
    var mercy_buf: [1024]u8 = undefined;
    try testing.expectEqualStrings(
        \\Oswin: "Give me a reason either way."
        \\[hint: doylian]
        \\> appeal to mercy
        \\You don't know what moves them.
        \\> ask oswin about mercy
        \\Oswin: "I was a hungry boy once."
        \\[hint: holmesian]
        \\> appeal to mercy
        \\Oswin: "Pay for the loaf and go."
        \\= Fine
        \\
    , try persuade("mercy", &mercy_buf));

    var justice_buf: [1024]u8 = undefined;
    try testing.expectEqualStrings(
        \\Oswin: "Give me a reason either way."
        \\[hint: doylian]
        \\> appeal to justice
        \\You don't know what moves them.
        \\> ask oswin about justice
        \\Oswin: "Without the law there is only the mob."
        \\[hint: doylian]
        \\> appeal to justice
        \\Oswin: "A night in the cells."
        \\= Jail
        \\
    , try persuade("justice", &justice_buf));
}

test "P45-05: watching a weighing teaches the value it leaned toward to those in the room" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Guardhouse:
        \\  cast: Oswin, Petra
        \\  marks: Stool
        \\scene Yard:
        \\  cast: Corwin
        \\  marks: Well
        \\relation Accused(who)
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Indulgence
        \\remember Justice(Oswin, 9)
        \\dilemma StolenBread:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  appeals 4 to Mercy
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Give me a reason." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  strong Mercy: "Let him go." -> Pardon
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try initialize_subsystems(&world, &compiled);
    try run_initial_statements(&world, &vm, &compiled);
    try place_cast(&spatial, &compiled);
    try vm.transition_to_scene(world.lookup_entity("Guardhouse").?);
    const petra = world.lookup_entity("Petra").?;
    const corwin = world.lookup_entity("Corwin").?;
    const justice_known = world.lookup_entity("Justice of Oswin").?;
    const knows = try world.intern_relation("Knows", .set);

    // An appeal to a value no open dilemma lists is refused before anything is recorded.
    var interp: command_mod.Interpreter = .{};
    var buf: [128]u8 = undefined;
    const refused = try run_command(&vm, &compiled, &interp, petra, "appeal to justice", &buf);
    try testing.expectEqualStrings("Nobody here would be moved by that.", refused.text.?);

    try world.remember(try world.intern_entity("Thief"), world.lookup_relation("Accused").?, 0, 0);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(world.lookup_entity("Hang").?, dilemma_mod.chosen(&world, world.lookup_entity("StolenBread").?).?);
    // Petra watched in the guardhouse; Corwin was in the yard.
    try testing.expect(world.has_fact(petra, knows, justice_known.to_int()));
    try testing.expect(!world.has_fact(corwin, knows, justice_known.to_int()));
    try testing.expect(!world.has_fact(petra, knows, world.lookup_entity("Mercy of Oswin").?.to_int()));

    // The dilemma has weighed to a final tier, so an appeal can no longer move it.
    try world.remember(petra, knows, world.lookup_entity("Mercy of Oswin").?.to_int(), 0);
    try testing.expectEqual(AppealOutcome.no_dilemma, try appeal(&vm, &compiled, petra, world.lookup_entity("Oswin").?, world.lookup_entity("Mercy").?));
}

const DICE_SCRIPT =
    \\scene: Den
    \\cast: Gambler
    \\marks: Table
    \\relation Lucky(who)
    \\routine Throws(Gambler):
    \\  loop:
    \\    forget Lucky(Gambler)
    \\    if roll 1d100 >= 51:
    \\      remember Lucky(Gambler)
    \\    wait 1 ticks
    \\
;

/// A game that throws a die every tick, for the P48-14 tests.
const DiceRig = struct {
    world: World,
    spatial: SpatialSystem,
    compiled: CompiledProgram,
    vm: VM,

    fn init(rig: *DiceRig, source: []const u8, seed: ?u64) !void {
        const compiler = @import("compiler.zig");
        rig.world = try World.init(testing.allocator, 1024 * 1024);
        rig.spatial = SpatialSystem.init(testing.allocator);
        rig.compiled = try compiler.compile_source(testing.allocator, &rig.world, &rig.spatial, source);
        rig.vm = VM.init(testing.allocator, &rig.world, &rig.compiled.chunk);
        rig.vm.spatial = &rig.spatial;
        if (seed) |s| rig.vm.set_seed(s);
        try rig.vm.load_compiled_rules(&rig.compiled);
        _ = try start_script(&rig.world, &rig.spatial, &rig.vm, &rig.compiled);
    }

    fn deinit(rig: *DiceRig) void {
        rig.vm.deinit();
        rig.compiled.deinit();
        rig.spatial.deinit();
        rig.world.deinit();
    }

    fn ticks(rig: *DiceRig, n: usize) !void {
        for (0..n) |_| _ = try tick(&rig.vm, &rig.compiled);
    }

    /// Which of the next `n` ticks were lucky, one bit a tick.
    fn throws(rig: *DiceRig, n: u6) !u64 {
        const lucky = rig.world.lookup_relation("Lucky").?;
        const gambler = rig.world.lookup_entity("Gambler").?;
        var bits: u64 = 0;
        for (0..n) |i| {
            _ = try tick(&rig.vm, &rig.compiled);
            if (rig.world.has_fact(gambler, lucky, null)) bits |= @as(u64, 1) << @intCast(i);
        }
        return bits;
    }
};

test "P48-14: a rewind and a load roll the same again, and 'rewinds reroll' rolls afresh" {
    var rig: DiceRig = undefined;
    try rig.init(DICE_SCRIPT, null);
    defer rig.deinit();
    _ = try rig.throws(3);
    var timeline = Timeline.init(testing.allocator);
    defer timeline.deinit();
    try timeline.record_run(&rig.world, &rig.spatial, &rig.vm, null);
    var saved = std.array_list.Managed(u8).init(testing.allocator);
    defer saved.deinit();
    var lw = ListWriter.init(&saved);
    _ = try save_mod.write_save_state(testing.allocator, &lw.writer, &rig.world, &rig.spatial, &rig.vm, .{});
    const first = try rig.throws(40);

    // A rewind restores the fiber mid-loop and the dice: the same forty throws.
    _ = try timeline.restore_run(&rig.world, &rig.spatial, &rig.vm, null, 0, false);
    try testing.expectEqual(@as(u64, 3), rig.world.current_tick);
    try testing.expectEqual(first, try rig.throws(40));

    // A load does the same.
    var stream: std.Io.Reader = .fixed(saved.items);
    _ = try save_mod.read_save_state(testing.allocator, &stream, &rig.world, &rig.spatial, &rig.vm);
    try testing.expectEqual(first, try rig.throws(40));

    // Keeping the dice, as `rewinds reroll` asks, throws differently from the same moment.
    _ = try timeline.restore_run(&rig.world, &rig.spatial, &rig.vm, null, 0, true);
    try testing.expectEqual(@as(u64, 3), rig.world.current_tick);
    try testing.expect(first != try rig.throws(40));

    // The script line reaches the program.
    var reroll: DiceRig = undefined;
    try reroll.init("rewinds reroll\n" ++ DICE_SCRIPT, null);
    defer reroll.deinit();
    try testing.expect(reroll.compiled.rewinds_reroll);
    try testing.expect(!rig.compiled.rewinds_reroll);
}

test "P48-14: a seed changes a run, and the same seed repeats it" {
    var a: DiceRig = undefined;
    try a.init(DICE_SCRIPT, null);
    defer a.deinit();
    var b: DiceRig = undefined;
    try b.init(DICE_SCRIPT, 7);
    defer b.deinit();
    var c: DiceRig = undefined;
    try c.init(DICE_SCRIPT, 7);
    defer c.deinit();
    const default_run = try a.throws(40);
    const seven = try b.throws(40);
    try testing.expect(default_run != seven);
    try testing.expectEqual(seven, try c.throws(40));
    try testing.expectEqual(@as(u64, 7), b.vm.dice.seed);
}

test "P48-14: a branch rolls from its own dice and leaves the present's untouched" {
    var rig: DiceRig = undefined;
    try rig.init(DICE_SCRIPT, null);
    defer rig.deinit();
    _ = try rig.throws(2);
    var hypervisor = TemporalHypervisor.init(testing.allocator, &rig.world);
    defer hypervisor.deinit();
    const before = rig.vm.dice;
    const gambler = rig.world.lookup_entity("Gambler").?;
    _ = try hypervisor.fork_branch(20, gambler, gambler);
    // The branch's seed is the run's and the tick's, drawn from nothing.
    try testing.expectEqual(dice_mod.branch_seed(dice_mod.DEFAULT_SEED, 2), hypervisor.branch_dice.?.seed);
    rig.vm.bind_world(hypervisor.active_world());
    rig.vm.branch_dice = hypervisor.active_dice();
    for (0..10) |_| _ = try tick(&rig.vm, &rig.compiled);
    // Ten throws in the branch moved its dice and not the present's.
    try testing.expectEqual(before.prng.s, rig.vm.dice.prng.s);
    try testing.expect(!std.mem.eql(u64, &dice_mod.Dice.init(hypervisor.branch_dice.?.seed).prng.s, &hypervisor.branch_dice.?.prng.s));

    // The branch's dice travel with the temporal state, so a save keeps them.
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    try temporal_mod.TemporalSnapshot.write(&hypervisor, &lw.writer);
    var stream: std.Io.Reader = .fixed(bytes.items);
    var decoded = try temporal_mod.TemporalSnapshot.read(testing.allocator, &rig.world, &stream);
    defer decoded.deinit();
    try testing.expectEqual(hypervisor.branch_dice.?.prng.s, decoded.branch_dice.?.prng.s);

    try hypervisor.collapse_branch(false);
    try testing.expect(hypervisor.active_dice() == null);
}

test "P48-14: checked-in 1.0 save fixture continues its run's dice" {
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-save-dice.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 1), save_mod.version_from_bytes(fixture).?);
    // The fixture is a seed-7 run of `DICE_SCRIPT` saved after three ticks; a fresh seed-7 run
    // three ticks in throws exactly as the loaded one does.
    var fresh: DiceRig = undefined;
    try fresh.init(DICE_SCRIPT, 7);
    defer fresh.deinit();
    _ = try fresh.throws(3);
    var loaded: DiceRig = undefined;
    try loaded.init(DICE_SCRIPT, null);
    defer loaded.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    // Loaded without the build check: the fixture keeps the fingerprint of the build that wrote
    // it, and a later compiler may fingerprint the same script differently.
    const meta = try save_mod.read_save_state(testing.allocator, &stream, &loaded.world, &loaded.spatial, &loaded.vm);
    try testing.expectEqualStrings("P48-14 compatibility fixture", meta.get_description());
    try testing.expectEqual(@as(u64, 7), loaded.vm.dice.seed);
    try testing.expectEqual(try fresh.throws(40), try loaded.throws(40));
}

const EACH_SCRIPT =
    \\scene: Hall
    \\cast: Ada, Bram, Cid
    \\marks: Hearthstone
    \\entity Sword
    \\relation Holds(who, thing)
    \\relation Cheered(who)
    \\property Last(thing, who)
    \\routine Waits(Ada):
    \\  loop:
    \\    wait 1 ticks
    \\when each Holds(who, Sword):
    \\  remember Cheered(who)
    \\  remember Last(Sword, who)
    \\
;

test "P48-16: 'when each' fires per row, in name order, again after a row stops, and not again after a load" {
    var rig: DiceRig = undefined;
    try rig.init(EACH_SCRIPT, null);
    defer rig.deinit();
    const w = &rig.world;
    const holds = w.lookup_relation("Holds").?;
    const cheered = w.lookup_relation("Cheered").?;
    const last = w.lookup_relation("Last").?;
    const sword = w.lookup_entity("Sword").?;
    const ada = w.lookup_entity("Ada").?;
    const bram = w.lookup_entity("Bram").?;
    const cid = w.lookup_entity("Cid").?;
    // Bram is remembered first, so fact order would run him first; names put Ada first.
    try w.remember(bram, holds, sword.to_int(), 0);
    try w.remember(ada, holds, sword.to_int(), 0);
    try rig.ticks(2);
    try testing.expect(w.has_fact(ada, cheered, null) and w.has_fact(bram, cheered, null));
    try testing.expectEqual(bram.to_int(), w.get_property(sword, last).?);
    // Ada's routine was interrupted to run her row's body, and it carries on afterwards.
    try testing.expectEqual(@as(usize, 1), for (rig.vm.fibers.items) |f| {
        if (f.owner == ada and f.state != .halted) break @as(usize, 1);
    } else 0);

    // Rows that still hold do not fire again.
    _ = w.forget(ada, cheered, null);
    _ = w.forget(bram, cheered, null);
    try rig.ticks(2);
    try testing.expect(!w.has_fact(ada, cheered, null) and !w.has_fact(bram, cheered, null));

    // A save now holds both rows; a load does not fire them, and a new row still fires.
    var saved = std.array_list.Managed(u8).init(testing.allocator);
    defer saved.deinit();
    var lw = ListWriter.init(&saved);
    _ = try save_mod.write_save_state(testing.allocator, &lw.writer, w, &rig.spatial, &rig.vm, .{});
    var loaded: DiceRig = undefined;
    try loaded.init(EACH_SCRIPT, null);
    defer loaded.deinit();
    var stream: std.Io.Reader = .fixed(saved.items);
    _ = try save_mod.read_save_state(testing.allocator, &stream, &loaded.world, &loaded.spatial, &loaded.vm);
    try loaded.ticks(2);
    try testing.expect(!loaded.world.has_fact(ada, cheered, null));
    try loaded.world.remember(cid, holds, sword.to_int(), 0);
    try loaded.ticks(2);
    try testing.expect(loaded.world.has_fact(cid, cheered, null));
    try testing.expect(!loaded.world.has_fact(bram, cheered, null));

    // A row that stops and starts again fires again, alone.
    _ = w.forget(ada, holds, sword.to_int());
    try rig.ticks(1);
    try w.remember(ada, holds, sword.to_int(), 0);
    try rig.ticks(2);
    try testing.expect(w.has_fact(ada, cheered, null));
    try testing.expect(!w.has_fact(bram, cheered, null));
    try testing.expectEqual(ada.to_int(), w.get_property(sword, last).?);
}

test "P48-16: checked-in 1.0 save fixture holds a 'when each' row, which does not fire again" {
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-save-each.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 1), save_mod.version_from_bytes(fixture).?);
    // The fixture is `EACH_SCRIPT` after Ada took the sword and her row fired.
    var rig: DiceRig = undefined;
    try rig.init(EACH_SCRIPT, null);
    defer rig.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    _ = try save_mod.read_save_state(testing.allocator, &stream, &rig.world, &rig.spatial, &rig.vm);
    const w = &rig.world;
    const cheered = w.lookup_relation("Cheered").?;
    const ada = w.lookup_entity("Ada").?;
    try testing.expectEqual(@as(usize, 1), rig.vm.reactive_rules.items[0].rows.items.len);
    _ = w.forget(ada, cheered, null);
    try rig.ticks(2);
    try testing.expect(!w.has_fact(ada, cheered, null));
}

test "P48-25: failed loads keep Session timeline and routine count intact, and turn walks unpause after jump_to" {
    const compiler = @import("compiler.zig");
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const save_dir = try tmp_dir.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(save_dir);

    const script =
        \\clock: turns
        \\save version 1
        \\scene: Quay
        \\cast: Hero
        \\marks: Steps, Pier
        \\routine Idle(Hero):
        \\  wait 50 ticks
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;

    var sm = try save_mod.SaveManager.init(testing.allocator, testing.io, save_dir);
    defer sm.deinit();
    var bridge = display_mod.DisplayBridge.init();
    var window = try display_mod.DisplayWindow.init_offscreen(testing.io, 320, 180);
    defer window.deinit();
    window.attach_save_manager(&sm);

    var session = try Session.init(testing.allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = hero;
    _ = try session.advance();
    _ = try session.advance();
    const saved_len = session.timeline.len();
    const saved_fibers = vm.fibers.items.len;
    try testing.expectEqual(@as(usize, 3), saved_len);

    // Failed quick_load (empty slot) must not clear timeline or duplicate routines, even if an
    // earlier load had set `last_load_restarted_routines`.
    sm.last_load_restarted_routines = true;
    try testing.expect(try session.handle_common(.quick_load));
    try testing.expect(!sm.last_load_succeeded);
    try testing.expect(!sm.last_load_restarted_routines);
    try testing.expectEqual(saved_len, session.timeline.len());
    try testing.expectEqual(saved_fibers, vm.fibers.items.len);

    // Loading a cross-build save also fails safely and leaves the timeline intact.
    {
        var other = try World.init(testing.allocator, 256 * 1024);
        defer other.deinit();
        sm.program = .{ .fingerprint = compiled.identity().fingerprint ^ 1, .save_version = 99 };
        _ = try sm.save_slot(2, &other, null, null, "OtherVersion");
        sm.program = compiled.identity();
        try testing.expect(try session.handle_common(.{ .load_slot = 2 }));
        try testing.expect(!sm.last_load_succeeded);
        try testing.expectEqual(saved_len, session.timeline.len());
        try testing.expectEqual(saved_fibers, vm.fibers.items.len);
    }

    // Rewind pauses, then starting a walk in a turn_clock game clears `is_paused`.
    try testing.expect((try session.jump_to(0)) != null);
    try testing.expect(session.is_paused);
    const pier = spatial.graph.find_waypoint("Pier").?;
    try testing.expect(try session.walk_player(pier));
    try testing.expect(!session.is_paused);
}

test "D-283: in a real-time game a walk the player asks for resumes the clock a scrub paused" {
    const compiler = @import("compiler.zig");
    const script =
        \\scene: Quay
        \\cast: Hero
        \\marks: Steps, Pier
        \\routine Idle(Hero):
        \\  wait 50 ticks
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    try testing.expect(!compiled.turn_clock);
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var bridge = display_mod.DisplayBridge.init();
    var window = try display_mod.DisplayWindow.init_offscreen(testing.io, 320, 180);
    defer window.deinit();
    var session = try Session.init(testing.allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = world.lookup_entity("Hero").?;
    _ = try session.advance();
    _ = try session.advance();

    try testing.expect((try session.jump_to(0)) != null);
    try testing.expect(session.is_paused);
    try testing.expect(try session.walk_player(spatial.graph.find_waypoint("Pier").?));
    try testing.expect(!session.is_paused);

    // The P menu holds the clock while it is open, and closing it is enough to go on (D-381).
    session.last_tick_ms = 0;
    window.menu.show(.main);
    try testing.expect(!session.tick_due());
    window.menu.close();
    try testing.expect(session.tick_due());
}

test "P48-25: Timeline.restore_run rebinds VM and only keeps branch_dice across identical branch seeds" {
    var primary = try World.init(testing.allocator, 256 * 1024);
    defer primary.deinit();
    const actor = try primary.intern_entity("Actor");
    const keystone = try primary.intern_entity("Keystone");

    var hv = TemporalHypervisor.init(testing.allocator, &primary);
    defer hv.deinit();
    hv.run_seed = 42;
    var chunk = @import("bytecode.zig").BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &primary, &chunk);
    defer vm.deinit();

    var timeline = Timeline.init(testing.allocator);
    defer timeline.deinit();

    // Snapshot 0: primary world (no branch).
    try timeline.record_run(&primary, null, &vm, &hv);

    // Snapshot 1: branch A (opened at tick 0).
    _ = try hv.fork_branch(10, actor, keystone);
    vm.bind_world(hv.active_world());
    vm.branch_dice = hv.active_dice();
    const seed_a = hv.branch_dice.?.seed;
    const roll_a_first = hv.branch_dice.?.roll(1000);
    _ = roll_a_first;
    try timeline.record_run(&primary, null, &vm, &hv);

    // Advance primary tick and open branch B (different seed).
    try hv.collapse_branch(true);
    _ = primary.step_tick();
    _ = try hv.fork_branch(10, actor, keystone);
    const seed_b = hv.branch_dice.?.seed;
    try testing.expect(seed_a != seed_b);
    _ = hv.branch_dice.?.roll(1000);
    try timeline.record_run(&primary, null, &vm, &hv);

    // With keep_dice=true, restoring Branch A from Branch B must NOT overwrite Branch A's dice
    // with Branch B's dice, and must rebind vm.world/branch_dice.
    _ = try timeline.restore_run(&primary, null, &vm, &hv, 1, true);
    try testing.expectEqual(seed_a, hv.branch_dice.?.seed);
    try testing.expectEqual(hv.active_world(), vm.world);
    try testing.expect(vm.branch_dice != null);

    // Restoring Snapshot 0 (no branch) must rebind vm.world to primary and clear vm.branch_dice.
    _ = try timeline.restore_run(&primary, null, &vm, &hv, 0, true);
    try testing.expectEqual(&primary, vm.world);
    try testing.expect(vm.branch_dice == null);
}

test "P48-19: one host call answers hint, decision, dilemma, and known value without tables" {
    const script =
        \\scene: Store
        \\cast: Valerius, Hesper
        \\marks: Door
        \\
        \\relation Knows(who, what)
        \\relation Caught(who)
        \\relation Hearing(who)
        \\relation ProofHeld(who)
        \\
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Softness
        \\
        \\remember Justice(Valerius, 4)
        \\remember Mercy(Valerius, 3)
        \\remember Caught(Hesper)
        \\remember Knows(Valerius, Hear)
        \\remember Knows(Valerius, Hang)
        \\
        \\red lines Valerius: Hang
        \\
        \\decision Counsel:
        \\  actor Valerius
        \\  fires Counselled
        \\  requires Caught(Hesper)
        \\  option Hang:
        \\    picks 9 when Caught(Hesper)
        \\  option Hear:
        \\    picks 1 when Caught(Hesper)
        \\
        \\dilemma Bread:
        \\  actor Valerius
        \\  fires Judged
        \\  requires Hearing(Hesper)
        \\  weighs Justice against Mercy
        \\  appeals 4 to Mercy
        \\  strong Justice: "Lashes." -> Flog
        \\  moderate Justice: "Cells." -> Cells
        \\  neutral: "Why?" -> Weigh
        \\  moderate Mercy: "Work." -> Pardon
        \\  strong Mercy: "Go." -> Free
        \\
        \\goal ClearName:
        \\  need ObtainProof:
        \\    room Store
        \\    met ProofHeld(Hesper)
        \\    hint 2 "Ask Valerius about his mercy."
        \\
        \\on cue Counselled(Valerius, Hear):
        \\  remember Hearing(Hesper)
    ;
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try @import("compiler.zig").compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();

    const hesper = world.lookup_entity("Hesper").?;
    const valerius = world.lookup_entity("Valerius").?;
    const counsel = world.lookup_entity("Counsel").?;
    const hear = world.lookup_entity("Hear").?;
    const bread = world.lookup_entity("Bread").?;
    const weigh = world.lookup_entity("Weigh").?;
    const pardon = world.lookup_entity("Pardon").?;
    const mercy = world.lookup_entity("Mercy").?;
    const store = world.lookup_entity("Store").?;

    // Before initial statements and subsystem seed, decision/dilemma report null stages and held value is null.
    try testing.expect(decision(&world, counsel).stage == null);
    try testing.expect(dilemma(&world, bread).stage == null);
    try testing.expectEqual(@as(?i32, null), known_value(&world, hesper, valerius, mercy).value);

    // Run initial statements: Mercy(Valerius, 3) holds, while .known stays false until Hesper learns it.
    try run_initial_statements(&world, &vm, &compiled);
    const before_val = known_value(&world, hesper, valerius, mercy);
    try testing.expect(!before_val.known);
    try testing.expectEqual(@as(?i32, 3), before_val.value);
    try testing.expectEqual(value_mod.KnownValue{}, known_value(&world, hesper, valerius, store));

    // Hint answers at tier 1..3 cleanly via host.hint.
    var buf: [160]u8 = undefined;
    const h2 = (try hint(&world, &compiled, hesper, .thing, &buf)).?;
    try testing.expectEqualStrings("Ask Valerius about his mercy.", h2.text);

    // Tick into Counsel -> Hear, then Bread -> Weigh (awaits_evidence).
    try initialize_subsystems(&world, &compiled);
    _ = try tick(&vm, &compiled);
    const dec_done = decision(&world, counsel);
    try testing.expectEqual(@as(?decision_mod.Stage, .done), dec_done.stage);
    try testing.expectEqual(@as(?EntityId, hear), dec_done.chosen);

    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    const dil_wait = dilemma(&world, bread);
    try testing.expectEqual(@as(?dilemma_mod.Stage, .awaits_evidence), dil_wait.stage);
    try testing.expectEqual(@as(?EntityId, weigh), dil_wait.outcome);

    // Teach Hesper Mercy of Valerius and appeal -> Pardon (done), known_value now .known = true.
    try world.remember(hesper, world.lookup_relation("Knows").?, (try world.intern_entity("Mercy of Valerius")).to_int(), 0);
    const after_val = known_value(&world, hesper, valerius, mercy);
    try testing.expect(after_val.known);
    try testing.expectEqual(@as(?i32, 3), after_val.value);
    try testing.expectEqual(AppealOutcome.made, try appeal(&vm, &compiled, hesper, valerius, mercy));
    _ = try tick(&vm, &compiled);
    const dil_done = dilemma(&world, bread);
    try testing.expectEqual(@as(?dilemma_mod.Stage, .done), dil_done.stage);
    try testing.expectEqual(@as(?EntityId, pardon), dil_done.outcome);
}

test "format_speech_line prints Scene narration plain and keeps actor attribution on separate lines" {
    const script =
        \\scene Welcome: "Welcome"
        \\  cast: HarbourClerk
        \\
        \\on enter Welcome:
        \\  say Scene: "First line."
        \\  say Scene: "Second line."
        \\  say HarbourClerk: "Step inside."
        \\
        \\transition to scene Welcome
        \\
    ;
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    try initialize_subsystems(&world, &compiled);
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);

    var lines: [8]SpeechLine = undefined;
    const count = speech_lines(&world, &vm, &lines);
    try testing.expectEqual(@as(usize, 3), count);

    var buf: [256]u8 = undefined;
    try testing.expectEqualStrings("First line.", format_speech_line(&world, lines[0], &buf));
    try testing.expectEqualStrings("Second line.", format_speech_line(&world, lines[1], &buf));
    try testing.expectEqualStrings("Harbour Clerk: \"Step inside.\"", format_speech_line(&world, lines[2], &buf));
}

test "run_command handles empty Enter through Continues cue when declared" {
    const compiler = @import("compiler.zig");
    var buf: [128]u8 = undefined;
    var interp = command_mod.Interpreter{};

    // Without a Continues handler, empty Enter takes no turn and emits no reply.
    {
        var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
            \\scene Welcome:
            \\  cast: Hero
            \\
        );
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        const hero = try start_script(&world, &spatial, &vm, &compiled);
        const reply = try run_command(&vm, &compiled, &interp, hero, "", &buf);
        try testing.expect(!reply.turn);
        try testing.expect(reply.text == null);
    }

    // With an `on cue Continues(Hero):` handler, empty Enter fires it and takes a turn.
    {
        var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
            \\player Hero
            \\scene Welcome:
            \\  cast: Hero
            \\scene Hall:
            \\  marks: Door
            \\transition to scene Welcome
            \\on cue Continues(Hero):
            \\  transition to scene Hall
            \\
        );
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        const hero = try start_script(&world, &spatial, &vm, &compiled);
        const reply = try run_command(&vm, &compiled, &interp, hero, "   ", &buf);
        try testing.expect(reply.turn);
        _ = try tick(&vm, &compiled);
        try testing.expectEqualStrings("Hall", world.get_entity_name(vm.current_scene.?).?);
    }
}

test "D-260 built-in containment, locked refusal, Surveys fallback, typed auto-walk, and script overrides" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Operator
        \\scene ObsDeck:
        \\  cast: Operator, Toby
        \\  marks: ObsPortal, ObsMiddle
        \\  props: SteelLocker
        \\look SteelLocker: "A painted steel locker."
        \\entity SpareFuse
        \\entity BrassKey
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Locked(box)
        \\relation Contains(box, item)
        \\relation Carries(holder, item)
        \\remember Openable(SteelLocker)
        \\remember Closed(SteelLocker)
        \\remember Locked(SteelLocker)
        \\remember Contains(SteelLocker, SpareFuse)
        \\remember Carries(Operator, BrassKey)
        \\transition to scene ObsDeck
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const room = world.lookup_entity("ObsDeck").?;
    const toby = world.lookup_entity("Toby").?;
    const portal = spatial.graph.find_waypoint_in_room(room, "ObsPortal").?;
    const middle = spatial.graph.find_waypoint_in_room(room, "ObsMiddle").?;
    try spatial.graph.move_waypoint(middle, .{ .x = 160, .y = 110 });
    spatial.hotspots.items[0].pos = .{ .x = 160, .y = 100 };
    _ = try spatial.transition_actor(hero, room, portal);
    _ = try spatial.transition_actor(toby, room, middle);

    var interp = command_mod.Interpreter{};
    var buf: [256]u8 = undefined;

    // 1. Surveys fallback lists room, cast, and closed/locked locker (not hidden SpareFuse).
    var reply = try run_command(&vm, &compiled, &interp, hero, "look", &buf);
    try testing.expectEqualStrings("Obs Deck. With you: Toby. Hotspots here: Steel Locker (locked).", reply.text.?);

    // 2. Closed locker hides SpareFuse from scope and refuses locked open, while auto-walking.
    reply = try run_command(&vm, &compiled, &interp, hero, "take fuse", &buf);
    try testing.expect(std.mem.indexOf(u8, reply.text.?, "fuse") != null);

    reply = try run_command(&vm, &compiled, &interp, hero, "open locker", &buf);
    try testing.expectEqualStrings("The Steel Locker is locked.", reply.text.?);
    try testing.expect(spatial.is_moving(hero));

    // Unlock and advance until hero reaches ObsMiddle; then open locker reveals SpareFuse.
    _ = world.forget(world.lookup_entity("SteelLocker").?, world.lookup_relation("Locked").?, 0);
    while (spatial.is_moving(hero)) _ = try tick(&vm, &compiled);
    try testing.expectEqual(middle, spatial.get_current_waypoint(hero).?);

    reply = try run_command(&vm, &compiled, &interp, hero, "open locker", &buf);
    try testing.expectEqualStrings("You open the Steel Locker. Inside: Spare Fuse.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "look at locker", &buf);
    try testing.expectEqualStrings("A painted steel locker. Inside: Spare Fuse.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "look", &buf);
    try testing.expectEqualStrings("Obs Deck. With you: Toby. Hotspots here: Steel Locker. Inside Steel Locker: Spare Fuse.", reply.text.?);

    // 3. Take, close, put-in refusal while closed, reopen, put BrassKey inside, take from.
    reply = try run_command(&vm, &compiled, &interp, hero, "take fuse", &buf);
    try testing.expectEqualStrings("You take the Spare Fuse from the Steel Locker.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "close locker", &buf);
    try testing.expectEqualStrings("You close the Steel Locker.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "put key in locker", &buf);
    try testing.expectEqualStrings("The Steel Locker is closed.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "open locker", &buf);
    try testing.expectEqualStrings("You open the Steel Locker. It is empty.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "put fuse in locker", &buf);
    try testing.expectEqualStrings("You put the Spare Fuse in the Steel Locker.", reply.text.?);

    reply = try run_command(&vm, &compiled, &interp, hero, "take fuse from locker", &buf);
    try testing.expectEqualStrings("You take the Spare Fuse from the Steel Locker.", reply.text.?);
}

test "D-260 script on cue Opens and Surveys override built-in fallbacks" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Dock:
        \\  cast: Hero
        \\  marks: Pier
        \\  props: Chest
        \\relation Openable(box)
        \\relation Closed(box)
        \\remember Openable(Chest)
        \\remember Closed(Chest)
        \\transition to scene Dock
        \\on cue Surveys(Hero):
        \\  say Hero: "Fog hangs over the pier."
        \\on cue Opens(Hero, Chest):
        \\  say Hero: "The hinges shriek."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);

    var interp = command_mod.Interpreter{};
    var buf: [256]u8 = undefined;
    var speech: [256]u8 = undefined;

    const r_look = try run_command(&vm, &compiled, &interp, hero, "look", &buf);
    try testing.expect(r_look.fired and r_look.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"Fog hangs over the pier.\"", speech_this_tick(&world, &vm, &speech).?);

    const r_open = try run_command(&vm, &compiled, &interp, hero, "open chest", &buf);
    try testing.expect(r_open.fired and r_open.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"The hinges shriek.\"", speech_this_tick(&world, &vm, &speech).?);
    try testing.expect(world.has_fact(world.lookup_entity("Chest").?, world.lookup_relation("Closed").?, 0));
}

test "P56-01: inventory, drop, pronoun it, again/g replay, and PutsIn implicit take" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Workshop:
        \\  cast: Hero
        \\  marks: Bench
        \\  props: Crate, ToolBox, HeavyAnvil
        \\entity BrassKey
        \\entity SpareFuse
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Contains(box, item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\remember Openable(Crate)
        \\remember Openable(ToolBox)
        \\remember Closed(Crate)
        \\remember Contains(ToolBox, SpareFuse)
        \\remember At(BrassKey, Workshop)
        \\transition to scene Workshop
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);

    var interp = command_mod.Interpreter{};
    var buf: [384]u8 = undefined;

    // 1. Empty inventory & empty again.
    try testing.expectEqualStrings("Nothing to repeat.", (try run_command(&vm, &compiled, &interp, hero, "again", &buf)).text.?);
    try testing.expectEqualStrings("You are carrying nothing.", (try run_command(&vm, &compiled, &interp, hero, "i", &buf)).text.?);

    // 2. Pronoun `it` + `again`: open crate -> close it -> g.
    try testing.expectEqualStrings("You open the Crate. It is empty.", (try run_command(&vm, &compiled, &interp, hero, "open crate", &buf)).text.?);
    try testing.expectEqualStrings("You close the Crate.", (try run_command(&vm, &compiled, &interp, hero, "close it", &buf)).text.?);
    try testing.expectEqualStrings("The Crate is already closed.", (try run_command(&vm, &compiled, &interp, hero, "g", &buf)).text.?);

    // 3. Implicit take in `PutsIn`: open crate, put BrassKey from floor and SpareFuse from open ToolBox inside, refuse fixed HeavyAnvil.
    try testing.expectEqualStrings("You open the Crate. It is empty.", (try run_command(&vm, &compiled, &interp, hero, "open it", &buf)).text.?);
    try testing.expectEqualStrings(
        "(first taking the Brass Key) You put the Brass Key in the Crate.",
        (try run_command(&vm, &compiled, &interp, hero, "put key in crate", &buf)).text.?,
    );
    try testing.expectEqualStrings(
        "(first taking the Spare Fuse) You put the Spare Fuse in the Crate.",
        (try run_command(&vm, &compiled, &interp, hero, "put fuse inside crate", &buf)).text.?,
    );
    try testing.expectEqualStrings(
        "You aren't carrying the Heavy Anvil.",
        (try run_command(&vm, &compiled, &interp, hero, "put anvil in crate", &buf)).text.?,
    );

    // 4. Take, Inventory (with carried open box contents), and Drop back to floor.
    try testing.expectEqualStrings("You take the Brass Key from the Crate.", (try run_command(&vm, &compiled, &interp, hero, "take key", &buf)).text.?);
    try testing.expectEqualStrings("You are carrying: Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "inv", &buf)).text.?);
    try testing.expectEqualStrings("You drop the Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "drop it", &buf)).text.?);
    try testing.expectEqualStrings("You are carrying nothing.", (try run_command(&vm, &compiled, &interp, hero, "i", &buf)).text.?);
    try testing.expectEqualStrings("You take the Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "take key", &buf)).text.?);
}

test "P56-02: Supports, Transparent, Wearables, Switchables, LightSource, and Darkness" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Cellar:
        \\  cast: Hero
        \\  marks: Stair
        \\  props: OakDesk, GlassCase, RainCoat, BrassLamp
        \\look GlassCase: "A glass display case."
        \\entity RedRuby
        \\entity PewterMug
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Transparent(box)
        \\relation Contains(box, item)
        \\relation Supporter(surface)
        \\relation Supports(surface, item)
        \\relation Wearable(item)
        \\relation Worn(actor, item)
        \\relation Switchable(thing)
        \\relation On(thing)
        \\relation Dark(room)
        \\relation Lit(thing)
        \\relation LightSource(thing)
        \\relation Portable(item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\remember Supporter(OakDesk)
        \\remember Supports(OakDesk, PewterMug)
        \\remember Openable(GlassCase)
        \\remember Closed(GlassCase)
        \\remember Transparent(GlassCase)
        \\remember Contains(GlassCase, RedRuby)
        \\remember Wearable(RainCoat)
        \\remember Portable(RainCoat)
        \\remember Switchable(BrassLamp)
        \\remember LightSource(BrassLamp)
        \\remember Portable(BrassLamp)
        \\remember Dark(Cellar)
        \\transition to scene Cellar
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);

    // Give Hero the unlit lamp at start so we can test dark -> lit toggle immediately.
    const lamp = world.lookup_entity("BrassLamp").?;
    try take_into_inventory(&world, hero, lamp);

    var interp = command_mod.Interpreter{};
    var buf: [384]u8 = undefined;

    // 1. Pitch dark room hides props and refuses look.
    try testing.expectEqualStrings("It is pitch dark. You can't see a thing.", (try run_command(&vm, &compiled, &interp, hero, "look", &buf)).text.?);
    try testing.expectEqualStrings("I don't know the word \"mug\".", (try run_command(&vm, &compiled, &interp, hero, "take mug", &buf)).text.?);

    // 2. Switching on LightSource illuminates room (`On` + `Lit`).
    try testing.expectEqualStrings("You turn the Brass Lamp on.", (try run_command(&vm, &compiled, &interp, hero, "turn on lamp", &buf)).text.?);
    try testing.expectEqualStrings("The Brass Lamp is already on.", (try run_command(&vm, &compiled, &interp, hero, "switch on lamp", &buf)).text.?);
    try testing.expectEqualStrings(
        "Cellar. Hotspots here: Oak Desk, Glass Case (closed), Rain Coat. On Oak Desk: Pewter Mug. Inside Glass Case: Red Ruby.",
        (try run_command(&vm, &compiled, &interp, hero, "look", &buf)).text.?,
    );

    // 3. Closed Transparent container allows examine but refuses take/put-on-from-closed.
    try testing.expectEqualStrings("A glass display case. It is closed. Inside: Red Ruby.", (try run_command(&vm, &compiled, &interp, hero, "look at case", &buf)).text.?);
    try testing.expectEqualStrings("The Glass Case is closed.", (try run_command(&vm, &compiled, &interp, hero, "take ruby", &buf)).text.?);
    try testing.expectEqualStrings("The Glass Case is closed.", (try run_command(&vm, &compiled, &interp, hero, "take ruby from case", &buf)).text.?);

    // 4. Surfaces (`PutsOn`, `TakesFrom`, `LooksAt` supporter).
    try testing.expectEqualStrings("You take the Pewter Mug from the Oak Desk.", (try run_command(&vm, &compiled, &interp, hero, "take mug", &buf)).text.?);
    try testing.expectEqualStrings("You put the Pewter Mug on the Oak Desk.", (try run_command(&vm, &compiled, &interp, hero, "put mug on desk", &buf)).text.?);
    try testing.expectEqualStrings("You open the Glass Case. Inside: Red Ruby.", (try run_command(&vm, &compiled, &interp, hero, "open case", &buf)).text.?);
    try testing.expectEqualStrings("(first taking the Red Ruby) You put the Red Ruby on the Oak Desk.", (try run_command(&vm, &compiled, &interp, hero, "put ruby onto desk", &buf)).text.?);
    try testing.expectEqualStrings("Oak Desk: On it: Pewter Mug, Red Ruby.", (try run_command(&vm, &compiled, &interp, hero, "look desk", &buf)).text.?);

    // 5. Wearables (`Wears` requires holding first; auto-doff on drop; `Inventory` shows `(worn)`).
    try testing.expectEqualStrings("You aren't carrying the Rain Coat.", (try run_command(&vm, &compiled, &interp, hero, "wear coat", &buf)).text.?);
    try testing.expectEqualStrings("You take the Rain Coat.", (try run_command(&vm, &compiled, &interp, hero, "take coat", &buf)).text.?);
    try testing.expectEqualStrings("You put on the Rain Coat.", (try run_command(&vm, &compiled, &interp, hero, "put on coat", &buf)).text.?);
    try testing.expectEqualStrings("You are already wearing the Rain Coat.", (try run_command(&vm, &compiled, &interp, hero, "wear coat", &buf)).text.?);
    try testing.expectEqualStrings("You are carrying: Brass Lamp, Rain Coat (worn).", (try run_command(&vm, &compiled, &interp, hero, "i", &buf)).text.?);
    try testing.expectEqualStrings("(first taking off the Rain Coat) You drop the Rain Coat.", (try run_command(&vm, &compiled, &interp, hero, "drop coat", &buf)).text.?);
    try testing.expectEqualStrings("You aren't wearing the Rain Coat.", (try run_command(&vm, &compiled, &interp, hero, "take off coat", &buf)).text.?);
    try testing.expectEqualStrings("You take the Pewter Mug from the Oak Desk.", (try run_command(&vm, &compiled, &interp, hero, "take mug", &buf)).text.?);
    try testing.expectEqualStrings("You can't wear the Pewter Mug.", (try run_command(&vm, &compiled, &interp, hero, "wear mug", &buf)).text.?);

    // 6. Turning off light source plunges Cellar back into darkness.
    try testing.expectEqualStrings("You turn the Brass Lamp off.", (try run_command(&vm, &compiled, &interp, hero, "turn off lamp", &buf)).text.?);
    try testing.expectEqualStrings("The Brass Lamp is already off.", (try run_command(&vm, &compiled, &interp, hero, "switch off lamp", &buf)).text.?);
    try testing.expectEqualStrings("It is pitch dark. You can't see a thing.", (try run_command(&vm, &compiled, &interp, hero, "look", &buf)).text.?);
}

test "P56-03: multi-object dispatch for take all, drop all, exclusions, and chained puts" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Vault:
        \\  cast: Hero
        \\  marks: Entry
        \\  props: Crate, Anvil, BrassKey, WoolCoat
        \\entity SpareFuse
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Contains(box, item)
        \\relation Wearable(item)
        \\relation Worn(actor, item)
        \\relation Portable(item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\remember Openable(Crate)
        \\remember Portable(BrassKey)
        \\remember Portable(WoolCoat)
        \\remember Wearable(WoolCoat)
        \\remember Contains(Crate, SpareFuse)
        \\transition to scene Vault
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;

    // 1. Put on WoolCoat first so we verify `drop all` and `put all in crate` skip worn clothes.
    _ = try run_command(&vm, &compiled, &interp, hero, "take coat", &buf);
    _ = try run_command(&vm, &compiled, &interp, hero, "wear coat", &buf);

    // 2. `take all` picks up BrassKey and SpareFuse, ignoring bolted Anvil and Crate and already-worn WoolCoat.
    try testing.expectEqualStrings(
        "Brass Key: You take the Brass Key. Spare Fuse: You take the Spare Fuse from the Crate.",
        (try run_command(&vm, &compiled, &interp, hero, "take all", &buf)).text.?,
    );

    // 3. `put all in crate` moves BrassKey and SpareFuse into Crate while leaving WoolCoat worn!
    try testing.expectEqualStrings(
        "Brass Key: You put the Brass Key in the Crate. Spare Fuse: You put the Spare Fuse in the Crate.",
        (try run_command(&vm, &compiled, &interp, hero, "put all in crate", &buf)).text.?,
    );
    try testing.expectEqualStrings("You are carrying: Wool Coat (worn).", (try run_command(&vm, &compiled, &interp, hero, "i", &buf)).text.?);

    // 4. `take key, fuse from crate` lifts both back out.
    try testing.expectEqualStrings(
        "Brass Key: You take the Brass Key from the Crate. Spare Fuse: You take the Spare Fuse from the Crate.",
        (try run_command(&vm, &compiled, &interp, hero, "take key, fuse from crate", &buf)).text.?,
    );

    // 5. `drop all but key` drops only SpareFuse, keeping BrassKey carried and WoolCoat worn.
    try testing.expectEqualStrings("You drop the Spare Fuse.", (try run_command(&vm, &compiled, &interp, hero, "drop all but key", &buf)).text.?);
    try testing.expectEqualStrings("You are carrying: Brass Key, Wool Coat (worn).", (try run_command(&vm, &compiled, &interp, hero, "i", &buf)).text.?);

    // 6. `open all` refused cleanly.
    try testing.expectEqualStrings("You can't use multiple objects with that verb.", (try run_command(&vm, &compiled, &interp, hero, "open all", &buf)).text.?);
}

test "P56-04: BeforeAct room interception (ZIL M-BEG) and canonical verb synonyms" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Airlock:
        \\  cast: Hero
        \\  marks: Doorway, Bulkhead
        \\  props: Hatch, OakDesk, BrassKey, WoolCoat
        \\look BrassKey: "A heavy brass passkey."
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Supporter(surface)
        \\relation Supports(surface, item)
        \\relation Portable(item)
        \\relation Wearable(item)
        \\relation Worn(actor, item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\relation Vacuum(room)
        \\relation Sealed(thing)
        \\remember Openable(Hatch)
        \\remember Closed(Hatch)
        \\remember Supporter(OakDesk)
        \\remember Portable(BrassKey)
        \\remember Portable(WoolCoat)
        \\remember Wearable(WoolCoat)
        \\remember Vacuum(Airlock)
        \\remember Sealed(Hatch)
        \\transition to scene Airlock
        \\on cue BeforeAct(Hero, Airlock) where Vacuum(Airlock):
        \\  say Hero: "Zero pressure cuts off every move."
        \\on cue BeforeAct(Hero, Airlock, Hatch) where Sealed(Hatch):
        \\  say Hero: "The airlock hatch is magnetically sealed."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const airlock = world.lookup_entity("Airlock").?;
    const bulkhead = spatial.graph.find_waypoint_in_room(airlock, "Bulkhead").?;
    try spatial.graph.move_waypoint(bulkhead, .{ .x = 80, .y = 80 });

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var speech: [256]u8 = undefined;

    // 1. Room-wide BeforeAct blocks look, grab key, and go bulkhead without walking;
    //    target-specific BeforeAct(Hero, Airlock, Hatch) takes precedence on Hatch.
    for ([_][]const u8{ "look", "grab key", "go bulkhead" }) |line| {
        const reply = try run_command(&vm, &compiled, &interp, hero, line, &buf);
        try testing.expect(reply.fired and !reply.walking and reply.text == null);
        _ = try tick(&vm, &compiled);
        try testing.expectEqualStrings("Hero: \"Zero pressure cuts off every move.\"", speech_this_tick(&world, &vm, &speech).?);
    }
    const r_sealed = try run_command(&vm, &compiled, &interp, hero, "open hatch", &buf);
    try testing.expect(r_sealed.fired and !r_sealed.walking and r_sealed.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"The airlock hatch is magnetically sealed.\"", speech_this_tick(&world, &vm, &speech).?);
    // Inventory bypasses BeforeAct (matches ZIL).
    try testing.expectEqualStrings("You are carrying nothing.", (try run_command(&vm, &compiled, &interp, hero, "i", &buf)).text.?);

    // 2. Clearing Vacuum lets non-Hatch verbs run, while target-specific BeforeAct still guards Hatch.
    _ = world.forget(airlock, world.lookup_relation("Vacuum").?, 0);
    const r_hatch = try run_command(&vm, &compiled, &interp, hero, "open hatch", &buf);
    try testing.expect(r_hatch.fired and r_hatch.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"The airlock hatch is magnetically sealed.\"", speech_this_tick(&world, &vm, &speech).?);

    // Clear Sealed -> Hatch opens and shuts via synonym, and verb synonyms drive all defaults cleanly.
    _ = world.forget(world.lookup_entity("Hatch").?, world.lookup_relation("Sealed").?, 0);
    try testing.expectEqualStrings("You open the Hatch. It is empty.", (try run_command(&vm, &compiled, &interp, hero, "open hatch", &buf)).text.?);
    try testing.expectEqualStrings("You close the Hatch.", (try run_command(&vm, &compiled, &interp, hero, "shut hatch", &buf)).text.?);
    try testing.expectEqualStrings("You take the Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "grab key", &buf)).text.?);
    try testing.expectEqualStrings("You put the Brass Key on the Oak Desk.", (try run_command(&vm, &compiled, &interp, hero, "place key on desk", &buf)).text.?);
    try testing.expectEqualStrings("A heavy brass passkey.", (try run_command(&vm, &compiled, &interp, hero, "inspect key", &buf)).text.?);
    try testing.expectEqualStrings("You take the Brass Key from the Oak Desk.", (try run_command(&vm, &compiled, &interp, hero, "grab key", &buf)).text.?);
    try testing.expectEqualStrings("You drop the Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "discard key", &buf)).text.?);
    try testing.expectEqualStrings("You take the Wool Coat.", (try run_command(&vm, &compiled, &interp, hero, "grab coat", &buf)).text.?);
    try testing.expectEqualStrings("You put on the Wool Coat.", (try run_command(&vm, &compiled, &interp, hero, "don coat", &buf)).text.?);
    try testing.expectEqualStrings("You take off the Wool Coat.", (try run_command(&vm, &compiled, &interp, hero, "doff coat", &buf)).text.?);
}

test "P56-05: GWIM inferred targets and orphan prompt merging end to end" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Storage:
        \\  cast: Hero
        \\  marks: Door
        \\  props: SteelLocker, OakCrate, BrassKey, WoolCoat, BrassLamp
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Wearable(item)
        \\relation Worn(actor, item)
        \\relation Switchable(thing)
        \\relation On(thing)
        \\relation Portable(item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\remember Openable(SteelLocker)
        \\remember Closed(SteelLocker)
        \\remember Openable(OakCrate)
        \\remember Portable(BrassKey)
        \\remember Portable(WoolCoat)
        \\remember Wearable(WoolCoat)
        \\remember Switchable(BrassLamp)
        \\remember Carries(Hero, WoolCoat)
        \\remember Carries(Hero, BrassLamp)
        \\transition to scene Storage
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;

    // 1. GWIM unique matches prefix `(the <Name>) `.
    try testing.expectEqualStrings("(the Steel Locker) You open the Steel Locker. It is empty.", (try run_command(&vm, &compiled, &interp, hero, "open", &buf)).text.?);
    try testing.expectEqualStrings("(the Brass Key) You take the Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "take", &buf)).text.?);
    try testing.expectEqualStrings("(the Wool Coat) You put on the Wool Coat.", (try run_command(&vm, &compiled, &interp, hero, "wear", &buf)).text.?);
    try testing.expectEqualStrings("(the Wool Coat) You take off the Wool Coat.", (try run_command(&vm, &compiled, &interp, hero, "remove", &buf)).text.?);
    try testing.expectEqualStrings("(the Brass Lamp) You turn the Brass Lamp on.", (try run_command(&vm, &compiled, &interp, hero, "turn on", &buf)).text.?);

    // Drop key explicitly, then close locker -> 2 openable boxes now open? Both locker and crate are closed after closing both.
    _ = try run_command(&vm, &compiled, &interp, hero, "drop lamp", &buf);
    _ = try run_command(&vm, &compiled, &interp, hero, "drop coat", &buf);
    try testing.expectEqualStrings("(the Brass Key) You drop the Brass Key.", (try run_command(&vm, &compiled, &interp, hero, "drop", &buf)).text.?);

    // 2. Ambiguous closed boxes fall through to 1-slot orphan prompt + merge.
    _ = try run_command(&vm, &compiled, &interp, hero, "close locker", &buf);
    _ = try run_command(&vm, &compiled, &interp, hero, "close crate", &buf);
    try testing.expectEqualStrings("What do you want to open?", (try run_command(&vm, &compiled, &interp, hero, "open", &buf)).text.?);
    try testing.expectEqualStrings("You open the Steel Locker. It is empty.", (try run_command(&vm, &compiled, &interp, hero, "locker", &buf)).text.?);

    // 3. Two-slot orphan prompt + merge (`put key in` -> `locker`).
    try testing.expectEqualStrings("What do you want to put the brass key in?", (try run_command(&vm, &compiled, &interp, hero, "put key in", &buf)).text.?);
    try testing.expectEqualStrings("(first taking the Brass Key) You put the Brass Key in the Steel Locker.", (try run_command(&vm, &compiled, &interp, hero, "locker", &buf)).text.?);
}

test "P57-01: AfterAct post-command room hook" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Cell:
        \\  cast: Hero
        \\  marks: Door
        \\  props: Hatch, OakDesk, BrassKey
        \\look BrassKey: "A heavy brass passkey."
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Portable(item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\relation Sealed(thing)
        \\relation Alarm(room)
        \\remember Openable(Hatch)
        \\remember Closed(Hatch)
        \\remember Portable(BrassKey)
        \\remember Sealed(Hatch)
        \\transition to scene Cell
        \\on cue LooksAt(Hero, OakDesk):
        \\  say Hero: "Solid oak."
        \\on cue BeforeAct(Hero, Cell, Hatch) where Sealed(Hatch):
        \\  say Hero: "The hatch is sealed."
        \\on cue AfterAct(Hero, Cell, BrassKey) where Carries(Hero, BrassKey):
        \\  say Hero: "Alarm hums around the brass key."
        \\on cue AfterAct(Hero, Cell) where Alarm(Cell):
        \\  say Hero: "Red strobes pulse in the cell."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const cell = world.lookup_entity("Cell").?;
    const alarm_rel = world.lookup_relation("Alarm").?;

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var speech: [256]u8 = undefined;

    // 1. Built-in take mutates Carries before AfterAct guards evaluate, preserves reply.text, and ticks AfterAct.
    const r_take = try run_command(&vm, &compiled, &interp, hero, "take key", &buf);
    try testing.expect(r_take.fired);
    try testing.expectEqualStrings("You take the Brass Key.", r_take.text.?);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"Alarm hums around the brass key.\"", speech_this_tick(&world, &vm, &speech).?);

    // 2. 3-arg AfterAct(Hero, Cell, BrassKey) takes precedence over 2-arg AfterAct(Hero, Cell).
    try world.remember(cell, alarm_rel, 0, 0);
    const r_look_key = try run_command(&vm, &compiled, &interp, hero, "look key", &buf);
    try testing.expect(r_look_key.fired);
    try testing.expectEqualStrings("A heavy brass passkey.", r_look_key.text.?);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"Alarm hums around the brass key.\"", speech_this_tick(&world, &vm, &speech).?);

    // 3. Primary script cue runs before AfterAct in FIFO order on the same tick.
    const r_desk = try run_command(&vm, &compiled, &interp, hero, "examine desk", &buf);
    try testing.expect(r_desk.fired and r_desk.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"Solid oak.\"  \"Red strobes pulse in the cell.\"", speech_this_tick(&world, &vm, &speech).?);

    // 4. BeforeAct interception suppresses AfterAct.
    const r_hatch = try run_command(&vm, &compiled, &interp, hero, "open hatch", &buf);
    try testing.expect(r_hatch.fired and r_hatch.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"The hatch is sealed.\"", speech_this_tick(&world, &vm, &speech).?);

    // 5. Inventory bypasses AfterAct even when Alarm holds.
    const r_inv = try run_command(&vm, &compiled, &interp, hero, "i", &buf);
    try testing.expect(!r_inv.fired);
    try testing.expectEqualStrings("You are carrying: Brass Key.", r_inv.text.?);
    _ = try tick(&vm, &compiled);
    try testing.expect(speech_this_tick(&world, &vm, &speech) == null);

    // 6. Unhandled verb ("Nothing happens.") still runs AfterAct (matching ZIL M-END).
    const r_use = try run_command(&vm, &compiled, &interp, hero, "use desk", &buf);
    try testing.expect(r_use.fired);
    try testing.expectEqualStrings("Nothing happens.", r_use.text.?);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"Red strobes pulse in the cell.\"", speech_this_tick(&world, &vm, &speech).?);
}

test "P57-02: VisibleFrom shared doors, landmarks, and distant reach" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\entity IronDoor, BeaconTower
        \\look SilverCoin: "A silver coin glinting across the yard."
        \\scene Hallway:
        \\  cast: Hero
        \\  marks: Gate
        \\scene Courtyard:
        \\  marks: YardSpot
        \\  props: SilverCoin
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Portable(item)
        \\relation Carries(holder, item)
        \\relation At(item, room)
        \\relation VisibleFrom(thing, room)
        \\relation Dark(room)
        \\relation Lit(thing)
        \\remember Openable(IronDoor)
        \\remember Closed(IronDoor)
        \\remember VisibleFrom(IronDoor, Hallway)
        \\remember VisibleFrom(IronDoor, Courtyard)
        \\remember VisibleFrom(BeaconTower, Hallway)
        \\remember Portable(SilverCoin)
        \\remember At(SilverCoin, Courtyard)
        \\remember VisibleFrom(SilverCoin, Hallway)
        \\transition to scene Hallway
        \\on cue LooksAt(Hero, BeaconTower):
        \\  say Hero: "A tall stone beacon tower."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const hallway = world.lookup_entity("Hallway").?;
    const courtyard = world.lookup_entity("Courtyard").?;
    const yard_spot = spatial.graph.find_waypoint_in_room(courtyard, "YardSpot").?;
    const tower = world.lookup_entity("BeaconTower").?;
    const dark_rel = world.lookup_relation("Dark").?;
    const lit_rel = world.lookup_relation("Lit").?;

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var speech: [256]u8 = undefined;

    // 1. In Hallway, look omits VisibleFrom entities from Hotspots here, yet IronDoor can be examined & opened.
    try testing.expectEqualStrings("Hallway.", (try run_command(&vm, &compiled, &interp, hero, "look", &buf)).text.?);
    try testing.expectEqualStrings("Iron Door: It is closed.", (try run_command(&vm, &compiled, &interp, hero, "examine door", &buf)).text.?);
    try testing.expectEqualStrings("You open the Iron Door. It is empty.", (try run_command(&vm, &compiled, &interp, hero, "open door", &buf)).text.?);

    // 2. Distant SilverCoin in Courtyard is examinable from Hallway, refuses take, and is skipped by take all.
    try testing.expectEqualStrings("A silver coin glinting across the yard.", (try run_command(&vm, &compiled, &interp, hero, "look coin", &buf)).text.?);
    try testing.expectEqualStrings("You can't reach the Silver Coin from here.", (try run_command(&vm, &compiled, &interp, hero, "take coin", &buf)).text.?);
    try testing.expectEqualStrings("There is nothing to do that with.", (try run_command(&vm, &compiled, &interp, hero, "take all", &buf)).text.?);

    // 3. BeaconTower is hidden when Hallway becomes Dark until Lit(BeaconTower) illuminates it.
    try world.remember(hallway, dark_rel, 0, 0);
    try testing.expectEqualStrings("It is pitch dark. You can't see a thing.", (try run_command(&vm, &compiled, &interp, hero, "look", &buf)).text.?);
    try testing.expectEqualStrings("I don't know the word \"tower\".", (try run_command(&vm, &compiled, &interp, hero, "examine tower", &buf)).text.?);
    try world.remember(tower, lit_rel, 0, 0);
    const r_tower = try run_command(&vm, &compiled, &interp, hero, "examine tower", &buf);
    try testing.expect(r_tower.fired and r_tower.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"A tall stone beacon tower.\"", speech_this_tick(&world, &vm, &speech).?);

    // 4. Moving to Courtyard keeps shared IronDoor open and lets Hero take SilverCoin normally.
    _ = try spatial.transition_actor(hero, courtyard, yard_spot);
    try testing.expectEqualStrings("The Iron Door is already open.", (try run_command(&vm, &compiled, &interp, hero, "open door", &buf)).text.?);
    try testing.expectEqualStrings("You close the Iron Door.", (try run_command(&vm, &compiled, &interp, hero, "close door", &buf)).text.?);
    try testing.expectEqualStrings("You take the Silver Coin.", (try run_command(&vm, &compiled, &interp, hero, "take coin", &buf)).text.?);
}

test "P57-03: Waits, Listens, Smells, and posture defaults and script overrides" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\scene Cabin:
        \\  cast: Hero
        \\  marks: Hearth
        \\  props: OldRadio, ArmChair, BunkBed
        \\relation Openable(box)
        \\relation Closed(box)
        \\relation Supporter(surface)
        \\relation Humid(room)
        \\relation Playing(thing)
        \\remember Openable(ArmChair)
        \\remember Supporter(BunkBed)
        \\remember Playing(OldRadio)
        \\transition to scene Cabin
        \\on cue Listens(Hero, OldRadio) where Playing(OldRadio):
        \\  say Hero: "Static crackles over the weather band."
        \\on cue Waits(Hero) where Humid(Cabin):
        \\  say Hero: "The cabin air grows thick while you wait."
        \\on cue AfterAct(Hero, Cabin) where Playing(OldRadio):
        \\  say Hero: "A faint chime marks the minute."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const cabin = world.lookup_entity("Cabin").?;
    const radio = world.lookup_entity("OldRadio").?;
    const humid_rel = world.lookup_relation("Humid").?;
    const playing_rel = world.lookup_relation("Playing").?;

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var speech: [256]u8 = undefined;

    // 1. Default Wait (`wait` / `z`) replies "Time passes." and fires AfterAct.
    const r_wait = try run_command(&vm, &compiled, &interp, hero, "z", &buf);
    try testing.expect(r_wait.fired and !r_wait.walking);
    try testing.expectEqualStrings("Time passes.", r_wait.text.?);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"A faint chime marks the minute.\"", speech_this_tick(&world, &vm, &speech).?);

    // 2. Script `on cue Listens(Hero, OldRadio)` overrides default; clearing Playing falls back to default.
    const r_radio = try run_command(&vm, &compiled, &interp, hero, "listen to radio", &buf);
    try testing.expect(r_radio.fired and r_radio.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"Static crackles over the weather band.\"  \"A faint chime marks the minute.\"", speech_this_tick(&world, &vm, &speech).?);

    _ = world.forget(cabin, playing_rel, 0);
    _ = world.forget(radio, playing_rel, 0);
    try testing.expectEqualStrings("You hear nothing unusual from the Old Radio.", (try run_command(&vm, &compiled, &interp, hero, "listen radio", &buf)).text.?);
    try testing.expectEqualStrings("You hear nothing out of the ordinary.", (try run_command(&vm, &compiled, &interp, hero, "listen", &buf)).text.?);
    try testing.expectEqualStrings("You smell nothing unusual.", (try run_command(&vm, &compiled, &interp, hero, "smell", &buf)).text.?);
    try testing.expectEqualStrings("The Bunk Bed smells like nothing in particular.", (try run_command(&vm, &compiled, &interp, hero, "smell bed", &buf)).text.?);

    // 3. Posture defaults respect container-without-supporter ("sit in Arm Chair") vs supporter/bare.
    try testing.expectEqualStrings("You sit in the Arm Chair.", (try run_command(&vm, &compiled, &interp, hero, "sit in chair", &buf)).text.?);
    try testing.expectEqualStrings("You sit on the Bunk Bed.", (try run_command(&vm, &compiled, &interp, hero, "sit on bed", &buf)).text.?);
    try testing.expectEqualStrings("You sit down.", (try run_command(&vm, &compiled, &interp, hero, "sit", &buf)).text.?);
    try testing.expectEqualStrings("You stand up.", (try run_command(&vm, &compiled, &interp, hero, "get up", &buf)).text.?);
    try testing.expectEqualStrings("You lie down.", (try run_command(&vm, &compiled, &interp, hero, "lie down", &buf)).text.?);
    try testing.expectEqualStrings("You lie down on the Bunk Bed.", (try run_command(&vm, &compiled, &interp, hero, "lie on bed", &buf)).text.?);

    // 4. Script `on cue Waits(Hero)` overrides built-in "Time passes." when Humid holds.
    try world.remember(cabin, humid_rel, 0, 0);
    const r_wait2 = try run_command(&vm, &compiled, &interp, hero, "wait", &buf);
    try testing.expect(r_wait2.fired and r_wait2.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"The cabin air grows thick while you wait.\"", speech_this_tick(&world, &vm, &speech).?);
}

test "P57-04: NotHere absent-object cue and scripted transfer pronoun sync" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\look PassCard: "A stamped brass passcard."
        \\scene Hallway:
        \\  cast: Hero, Guard
        \\  marks: Desk
        \\scene Courtyard:
        \\  marks: Gate
        \\  props: BrassKey, SilverCoin, PassCard
        \\relation At(item, room)
        \\relation Carries(holder, item)
        \\relation Portable(item)
        \\relation Alerted(room)
        \\relation Blocked(room)
        \\remember Portable(BrassKey)
        \\remember Portable(PassCard)
        \\remember At(BrassKey, Courtyard)
        \\remember At(SilverCoin, Courtyard)
        \\remember Alerted(Hallway)
        \\remember Blocked(Hallway)
        \\transition to scene Hallway
        \\on cue BeforeAct(Hero, Hallway) where Blocked(Hallway):
        \\  say Hero: "BeforeAct ran."
        \\on cue AfterAct(Hero, Hallway) where Alerted(Hallway):
        \\  say Hero: "AfterAct ran."
        \\on cue NotHere(Hero, Hallway, BrassKey):
        \\  say Hero: "You left the brass key out in the courtyard."
        \\on cue NotHere(Hero, Hallway):
        \\  say Hero: "That belongs across the courtyard."
        \\on cue TalksTo(Hero, Guard):
        \\  remember Carries(Hero, PassCard)
        \\  say Hero: "The guard hands you a passcard."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const hallway = world.lookup_entity("Hallway").?;
    const courtyard = world.lookup_entity("Courtyard").?;
    const gate = spatial.graph.find_waypoint_in_room(courtyard, "Gate").?;
    const alerted_rel = world.lookup_relation("Alerted").?;
    const blocked_rel = world.lookup_relation("Blocked").?;

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var speech: [256]u8 = undefined;

    // 1. NotHere(Hero, Hallway, BrassKey) takes precedence over 2-arg NotHere and bypasses BeforeAct/AfterAct.
    const r_key = try run_command(&vm, &compiled, &interp, hero, "take brass key", &buf);
    try testing.expect(r_key.fired and r_key.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"You left the brass key out in the courtyard.\"", speech_this_tick(&world, &vm, &speech).?);

    // 2. 2-arg NotHere(Hero, Hallway) answers other absent world entities; nonsense stays .unknown_word.
    const r_coin = try run_command(&vm, &compiled, &interp, hero, "examine coin", &buf);
    try testing.expect(r_coin.fired and r_coin.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"That belongs across the courtyard.\"", speech_this_tick(&world, &vm, &speech).?);
    try testing.expectEqualStrings("I don't know the word \"blargle\".", (try run_command(&vm, &compiled, &interp, hero, "examine blargle", &buf)).text.?);

    // 3. Clearing Blocked lets TalksTo(Hero, Guard) grant PassCard, automatically syncing `it`.
    _ = world.forget(hallway, alerted_rel, 0);
    _ = world.forget(hallway, blocked_rel, 0);
    const r_talk = try run_command(&vm, &compiled, &interp, hero, "talk to guard", &buf);
    try testing.expect(r_talk.fired);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"The guard hands you a passcard.\"", speech_this_tick(&world, &vm, &speech).?);
    try testing.expectEqualStrings("A stamped brass passcard.", (try run_command(&vm, &compiled, &interp, hero, "examine it", &buf)).text.?);
    try testing.expectEqualStrings("You drop the Pass Card.", (try run_command(&vm, &compiled, &interp, hero, "drop it", &buf)).text.?);

    // 4. In Courtyard (no NotHere handler), absent entity lookup keeps standard message.
    _ = try spatial.transition_actor(hero, courtyard, gate);
    try testing.expectEqualStrings("I don't know the word \"guard\".", (try run_command(&vm, &compiled, &interp, hero, "talk to guard", &buf)).text.?);
}


test "D-270: a turn settles its fired cues in one advance, bounded, and a tick clock does not" {
    const compiler = @import("compiler.zig");
    const script =
        \\clock: turns
        \\scene: Hall
        \\cast: Hero, Keeper
        \\marks: Door
        \\relation Answered(who, caller)
        \\relation Echoed(who)
        \\on cue Rings(Hero):
        \\  fire Answers(Keeper, Hero)
        \\on cue Answers(Keeper, caller):
        \\  remember Answered(Keeper, caller)
        \\  fire Echoes(Hero)
        \\on cue Echoes(Hero):
        \\  remember Echoed(Hero)
        \\on cue Loops(Hero):
        \\  fire Loops(Hero)
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    var bridge = display_mod.DisplayBridge.init();
    var window = try display_mod.DisplayWindow.init_offscreen(testing.io, 320, 180);
    defer window.deinit();
    var session = try Session.init(testing.allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = hero;
    _ = try session.advance();

    // One advance runs Rings, then Answers, then Echoes: the whole chain lands in the turn.
    const keeper = world.lookup_entity("Keeper").?;
    _ = (try vm.fire_cue(&compiled, "Rings", hero, null, null)).?;
    _ = try session.advance();
    try testing.expect(world.has_fact(keeper, world.lookup_relation("Answered").?, hero.to_int()));
    try testing.expect(world.has_fact(hero, world.lookup_relation("Echoed").?, null));
    try testing.expect(!turn_unsettled(&vm, &compiled));

    // A cue that fires itself forever is cut off after MAX_SETTLE_TICKS extra ticks.
    const before = world.current_tick;
    _ = (try vm.fire_cue(&compiled, "Loops", hero, null, null)).?;
    _ = try session.advance();
    try testing.expectEqual(before + 1 + MAX_SETTLE_TICKS, world.current_tick);
    try testing.expect(turn_unsettled(&vm, &compiled));

    // A tick-clock game never settles: the 1 Hz clock already brings the next tick.
    compiled.turn_clock = false;
    try testing.expect(!turn_unsettled(&vm, &compiled));
}

test "D-271: a negated guard holds when no fact matches, commas join clauses, and else runs on false" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Hall
        \\cast: Hero, Lamp, Coin
        \\marks: Door
        \\relation Lit(x)
        \\relation Answered(x)
        \\relation Carries(holder, item)
        \\relation Greeted(x)
        \\relation Refused(x)
        \\relation Dim(x)
        \\relation Bright(x)
        \\relation Kept(x)
        \\on cue Rings(Hero) where !Answered(Hero), not Lit(Hall):
        \\  remember Answered(Hero)
        \\  remember Greeted(Hero)
        \\on cue Rings(Hero):
        \\  forget Greeted(Hero)
        \\  remember Refused(Hero)
        \\on cue Grabs(Hero, item) where !Carries(Hero, item):
        \\  remember Carries(Hero, item)
        \\on cue Grabs(Hero, item):
        \\  remember Kept(item)
        \\on cue Looks(Hero):
        \\  if !Lit(Hall):
        \\    remember Dim(Hall)
        \\  else:
        \\    remember Bright(Hall)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const hall = world.lookup_entity("Hall").?;
    const coin = world.lookup_entity("Coin").?;
    const rel = struct {
        fn of(w: *World, name: []const u8) world_mod.RelationKind {
            return w.lookup_relation(name).?;
        }
    };

    // Negated clauses hold while no fact matches: the first ring is answered, the second is not.
    _ = (try vm.fire_cue(&compiled, "Rings", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hero, rel.of(&world, "Greeted"), null));
    _ = (try vm.fire_cue(&compiled, "Rings", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hero, rel.of(&world, "Refused"), null));
    try testing.expect(!world.has_fact(hero, rel.of(&world, "Greeted"), null));

    // A negated clause reads the cue's own argument.
    _ = (try vm.fire_cue(&compiled, "Grabs", hero, coin, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hero, rel.of(&world, "Carries"), coin.to_int()));
    try testing.expect(!world.has_fact(coin, rel.of(&world, "Kept"), null));
    _ = (try vm.fire_cue(&compiled, "Grabs", hero, coin, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(coin, rel.of(&world, "Kept"), null));

    // `if !X:` with `else:` takes exactly one branch.
    _ = (try vm.fire_cue(&compiled, "Looks", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hall, rel.of(&world, "Dim"), null));
    try testing.expect(!world.has_fact(hall, rel.of(&world, "Bright"), null));
    try world.remember(hall, rel.of(&world, "Lit"), 0, 0);
    _ = world.forget(hall, rel.of(&world, "Dim"), null);
    _ = (try vm.fire_cue(&compiled, "Looks", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hall, rel.of(&world, "Bright"), null));
    try testing.expect(!world.has_fact(hall, rel.of(&world, "Dim"), null));
}

test "D-335: and, or, parentheses, and not (...) in if; parts read left to right and stop early" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Hall
        \\cast: Hero, Lamp, Door
        \\marks: Gate
        \\relation Lit(x)
        \\relation Both(x)
        \\relation Either(x)
        \\relation Grouped(x)
        \\relation Neither(x)
        \\relation Rolled(x)
        \\on cue Checks(Hero):
        \\  if Lit(Lamp) and Lit(Door):
        \\    remember Both(Hall)
        \\  if Lit(Lamp) or Lit(Door):
        \\    remember Either(Hall)
        \\  if (Lit(Lamp) and Lit(Door)) or Lit(Hero):
        \\    remember Grouped(Hall)
        \\  if not (Lit(Lamp) or Lit(Door)):
        \\    remember Neither(Hall)
        \\on cue Gambles(Hero):
        \\  if Lit(Hero) and roll 1d6 >= 1:
        \\    remember Rolled(Hall)
        \\  if Lit(Lamp) or roll 1d6 >= 1:
        \\    remember Rolled(Lamp)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const hall = world.lookup_entity("Hall").?;
    const lamp = world.lookup_entity("Lamp").?;
    const door = world.lookup_entity("Door").?;
    const lit = world.lookup_relation("Lit").?;
    const names = [_][]const u8{ "Both", "Either", "Grouped", "Neither" };

    // Every combination of the two lamps, with the Hero unlit: each rule against its expectation.
    for ([_][2]bool{ .{ false, false }, .{ true, false }, .{ false, true }, .{ true, true } }) |case| {
        _ = world.forget(lamp, lit, null);
        _ = world.forget(door, lit, null);
        for (names) |name| _ = world.forget(hall, world.lookup_relation(name).?, null);
        if (case[0]) try world.remember(lamp, lit, 0, 0);
        if (case[1]) try world.remember(door, lit, 0, 0);
        _ = (try vm.fire_cue(&compiled, "Checks", hero, null, null)).?;
        _ = try tick(&vm, &compiled);
        const want = [_]bool{ case[0] and case[1], case[0] or case[1], case[0] and case[1], !(case[0] or case[1]) };
        for (names, want) |name, expected| {
            try testing.expectEqual(expected, world.has_fact(hall, world.lookup_relation(name).?, null));
        }
    }

    // A part that decides the result skips the rest: neither `roll` here draws a die.
    try world.remember(lamp, lit, 0, 0);
    const before = vm.active_dice().prng;
    _ = (try vm.fire_cue(&compiled, "Gambles", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(std.mem.eql(u8, std.mem.asBytes(&before), std.mem.asBytes(&vm.active_dice().prng)));
    try testing.expect(!world.has_fact(hall, world.lookup_relation("Rolled").?, null));
    try testing.expect(world.has_fact(lamp, world.lookup_relation("Rolled").?, null));
    // With the Hero lit the first `roll` is reached, and the dice move.
    try world.remember(hero, lit, 0, 0);
    _ = (try vm.fire_cue(&compiled, "Gambles", hero, null, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expect(!std.mem.eql(u8, std.mem.asBytes(&before), std.mem.asBytes(&vm.active_dice().prng)));
    try testing.expect(world.has_fact(hall, world.lookup_relation("Rolled").?, null));
}

test "D-271: a routine needs no actor, wait takes a bare count, stop ends it, and when rules negate" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene: Hold
        \\cast: Hero
        \\props: Pedestal, Lantern, VaultDoor
        \\marks: Door
        \\relation Drained(room)
        \\relation Flooded(room)
        \\relation Rose(room)
        \\relation Supports(surface, item)
        \\relation Lit(x)
        \\relation Unlocked(door)
        \\relation Opened(door)
        \\routine Pump:
        \\  remember Rose(Hold)
        \\  wait 2
        \\  if Drained(Hold):
        \\    stop
        \\  remember Flooded(Hold)
        \\on cue Floods(Hero):
        \\  start Pump
        \\when Supports(Pedestal, Lantern), Lit(Lantern), !Unlocked(VaultDoor):
        \\  remember Unlocked(VaultDoor)
        \\  remember Opened(VaultDoor)
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const hold = world.lookup_entity("Hold").?;
    const rel = struct {
        fn of(w: *World, name: []const u8) world_mod.RelationKind {
            return w.lookup_relation(name).?;
        }
    };

    // `routine Pump:` belongs to the Scene; `stop` ends it before it floods the hold.
    _ = (try vm.fire_cue(&compiled, "Floods", hero, null, null)).?;
    var guard: usize = 0;
    while (!world.has_fact(hold, rel.of(&world, "Rose"), null) and guard < 4) : (guard += 1) _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hold, rel.of(&world, "Rose"), null));
    try world.remember(hold, rel.of(&world, "Drained"), 0, 0);
    for (0..4) |_| _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(hold, rel.of(&world, "Flooded"), null));

    // Without the counter-fact the same routine runs to its end.
    _ = world.forget(hold, rel.of(&world, "Drained"), null);
    _ = world.forget(hold, rel.of(&world, "Rose"), null);
    _ = (try vm.fire_cue(&compiled, "Floods", hero, null, null)).?;
    for (0..6) |_| _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(hold, rel.of(&world, "Flooded"), null));

    // The rule waits for the lantern on the pedestal, lit, with the door still locked, and
    // fires once: its own `Unlocked` ends the match.
    const door = world.lookup_entity("VaultDoor").?;
    const lantern = world.lookup_entity("Lantern").?;
    const pedestal = world.lookup_entity("Pedestal").?;
    try world.remember(pedestal, rel.of(&world, "Supports"), lantern.to_int(), 0);
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(door, rel.of(&world, "Opened"), null));
    try world.remember(lantern, rel.of(&world, "Lit"), 0, 0);
    for (0..2) |_| _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(door, rel.of(&world, "Opened"), null));
}

test "P59-02: a prop's respond table answers verbs no handler takes" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\player Hero
        \\command Pushes: "push <thing>"
        \\look Door: "A door of black oak."
        \\respond Door:
        \\  Takes: "It is bolted to the wall."
        \\  Pushes, Uses: "It does not move."
        \\  otherwise: "The door ignores you."
        \\scene Hall:
        \\  cast: Hero
        \\  props: Door, Coin
        \\relation At(item, room)
        \\relation Carries(holder, item)
        \\relation Portable(item)
        \\remember Portable(Door)
        \\remember Portable(Coin)
        \\remember At(Door, Hall)
        \\remember At(Coin, Hall)
        \\transition to scene Hall
        \\on cue Closes(Hero, Door):
        \\  say Hero: "You lean on the door."
        \\on cue Pushes(Hero, thing):
        \\  say Hero: "You push it."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    const door = world.lookup_entity("Door").?;
    const carries = world.lookup_relation("Carries").?;

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var speech: [256]u8 = undefined;

    // 1. A cue line beats the engine's take, which never happens.
    try testing.expectEqualStrings("It is bolted to the wall.", (try run_command(&vm, &compiled, &interp, hero, "take door", &buf)).text.?);
    try testing.expect(!world.has_fact(hero, carries, door.to_int()));
    // 2. One line answers several cues, a script command's among them.
    try testing.expectEqualStrings("It does not move.", (try run_command(&vm, &compiled, &interp, hero, "push door", &buf)).text.?);
    try testing.expectEqualStrings("It does not move.", (try run_command(&vm, &compiled, &interp, hero, "use door", &buf)).text.?);
    // 3. `otherwise:` answers the rest, but never LOOK, which the look line owns.
    try testing.expectEqualStrings("The door ignores you.", (try run_command(&vm, &compiled, &interp, hero, "open door", &buf)).text.?);
    try testing.expectEqualStrings("A door of black oak.", (try run_command(&vm, &compiled, &interp, hero, "examine door", &buf)).text.?);
    // 4. A handler still wins over the table.
    const closed = try run_command(&vm, &compiled, &interp, hero, "close door", &buf);
    try testing.expect(closed.fired and closed.text == null);
    _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Hero: \"You lean on the door.\"", speech_this_tick(&world, &vm, &speech).?);
    // 5. A handler that reaches the prop through a variable does not; it answers the rest.
    try testing.expectEqualStrings("It does not move.", (try run_command(&vm, &compiled, &interp, hero, "push door", &buf)).text.?);
    const pushed = try run_command(&vm, &compiled, &interp, hero, "push coin", &buf);
    try testing.expect(pushed.fired);
    _ = try tick(&vm, &compiled);
    // 6. A prop without a table keeps the engine's verbs.
    _ = try run_command(&vm, &compiled, &interp, hero, "take coin", &buf);
    try testing.expect(world.has_fact(hero, carries, world.lookup_entity("Coin").?.to_int()));
}

test "P59-02: respond tables are checked as they compile" {
    const compiler = @import("compiler.zig");
    const cases = [_]struct { src: []const u8, message: []const u8 }{
        .{ .src = "respond Door:\n  Takes: \"No.\"\nscene Hall:\n  props: Coin\n", .message = "respond names 'Door', which is no scene's prop" },
        .{ .src = "respond Door:\n  Pokes: \"No.\"\nscene Hall:\n  props: Door\n", .message = "respond 'Door' names cue 'Pokes', which no verb produces" },
        .{ .src = "respond Door:\n  LooksAt: \"No.\"\nscene Hall:\n  props: Door\n", .message = "'Door' answers LooksAt with a look line" },
        .{ .src = "respond Door:\n  Takes: \"No.\"\n  Opens, Takes: \"No.\"\nscene Hall:\n  props: Door\n", .message = "respond 'Door' answers Takes twice" },
        .{ .src = "respond Door:\n  Takes: \"No.\"\nrespond Door:\n  Opens: \"No.\"\nscene Hall:\n  props: Door\n", .message = "respond 'Door' is declared twice" },
    };
    for (cases) |case| {
        const res = compiler.check_source(testing.allocator, case.src);
        if (std.mem.indexOf(u8, res.message(), case.message) == null) {
            std.debug.print("got: {s}\n", .{res.message()});
            return error.TestUnexpectedDiagnostic;
        }
    }
}

test "P59-03: a region shares Here, edge-only enter and leave, and room hooks" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\clock: turns
        \\player Hero
        \\command Down: "down"
        \\command Deeper: "deeper"
        \\command Up: "up"
        \\region Deep: Cellar, Vault
        \\scene Hall:
        \\  cast: Hero
        \\  props: Lamp
        \\  marks: HallMark
        \\scene Cellar:
        \\  props: Barrel
        \\  marks: CellarMark
        \\scene Vault:
        \\  props: Chest
        \\  marks: VaultMark
        \\relation Entries(x)
        \\relation Cold(x)
        \\transition to scene Hall
        \\on cue Down(Hero):
        \\  transition to scene Cellar
        \\on cue Deeper(Hero):
        \\  transition to scene Vault
        \\on cue Up(Hero):
        \\  transition to scene Hall
        \\on enter Deep:
        \\  say Hero: "The air turns cold."
        \\on leave Deep:
        \\  say Hero: "Warm air again."
        \\on cue BeforeAct(Hero, Deep, Chest):
        \\  say Hero: "The chest is too cold to touch."
        \\on cue BeforeAct(Hero, Vault, Chest) where Cold(Vault):
        \\  say Hero: "The vault itself forbids it."
        \\on cue AfterAct(Hero, Deep):
        \\  say Hero: "Water drips."
        \\on cue NotHere(Hero, Deep):
        \\  say Hero: "Nothing like that down here."
        \\on cue Listens(Hero) where Here(Deep):
        \\  say Hero: "Dripping, somewhere below."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    const deep = world.lookup_entity("Deep").?;
    const vault = world.lookup_entity("Vault").?;
    const here = world.lookup_relation(HERE_RELATION).?;
    const cold = world.lookup_relation("Cold").?;

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var lines: [16]SpeechLine = undefined;
    var said: [1024]u8 = undefined;

    const Turn = struct {
        fn run(v: *VM, c: *const CompiledProgram, i: *command_mod.Interpreter, who: EntityId, line: []const u8, b: []u8, out: []SpeechLine, text: []u8) ![]const u8 {
            _ = try run_command(v, c, i, who, line, b);
            var w: std.Io.Writer = .fixed(text);
            var n: usize = 0;
            while (n < 1 + MAX_SETTLE_TICKS) : (n += 1) {
                _ = try tick(v, c);
                _ = try follow_transition(v, v.spatial.?, who);
                const count = speech_lines(v.world, v, out);
                for (out[0..count]) |sl| {
                    var one: [256]u8 = undefined;
                    try w.print("{s}|", .{format_speech_line(v.world, sl, &one)});
                }
                if (!turn_unsettled(v, c)) break;
            }
            return w.buffered();
        }
    };
    _ = try tick(&vm, &compiled);
    try testing.expect(!world.has_fact(deep, here, null));

    // 1. Crossing into the region enters it once; Here holds for the room and the region.
    try testing.expectEqualStrings("Hero: \"The air turns cold.\"|", try Turn.run(&vm, &compiled, &interp, hero, "down", &buf, &lines, &said));
    try testing.expect(world.has_fact(deep, here, null));
    // 2. Moving inside the region neither leaves nor enters it; the region's AfterAct runs.
    try testing.expectEqualStrings("Hero: \"Water drips.\"|", try Turn.run(&vm, &compiled, &interp, hero, "deeper", &buf, &lines, &said));
    try testing.expect(world.has_fact(deep, here, null) and world.has_fact(vault, here, null));
    try testing.expectEqualStrings("Hero: \"Dripping, somewhere below.\"|Hero: \"Water drips.\"|", try Turn.run(&vm, &compiled, &interp, hero, "listen", &buf, &lines, &said));
    // 3. The region's BeforeAct guards a target in any member room; the room's own wins.
    try testing.expectEqualStrings("Hero: \"The chest is too cold to touch.\"|", try Turn.run(&vm, &compiled, &interp, hero, "open chest", &buf, &lines, &said));
    try world.remember(vault, cold, 0, 0);
    try testing.expectEqualStrings("Hero: \"The vault itself forbids it.\"|", try Turn.run(&vm, &compiled, &interp, hero, "open chest", &buf, &lines, &said));
    // 4. The region's NotHere answers a thing from another room.
    try testing.expectEqualStrings("Hero: \"Nothing like that down here.\"|", try Turn.run(&vm, &compiled, &interp, hero, "take lamp", &buf, &lines, &said));
    // 5. Leaving the region's edge leaves it.
    const left = try Turn.run(&vm, &compiled, &interp, hero, "up", &buf, &lines, &said);
    try testing.expect(std.mem.indexOf(u8, left, "Warm air again.") != null);
    try testing.expect(!world.has_fact(deep, here, null));
}

test "P59-03: regions are checked as they compile" {
    const compiler = @import("compiler.zig");
    const cases = [_]struct { src: []const u8, message: []const u8 }{
        .{ .src = "region Deep: Cellar, Attic\nscene Cellar:\n  marks: A\n", .message = "region 'Deep' lists 'Attic', which is no scene" },
        .{ .src = "region Cellar: Cellar\nscene Cellar:\n  marks: A\n", .message = "region 'Cellar' has a scene's name" },
        .{ .src = "region Deep: Cellar, Cellar\nscene Cellar:\n  marks: A\n", .message = "region 'Deep' lists 'Cellar' twice" },
        .{ .src = "region Deep: Cellar\nregion Deep: Cellar\nscene Cellar:\n  marks: A\n", .message = "region 'Deep' is declared twice" },
    };
    for (cases) |case| {
        const res = compiler.check_source(testing.allocator, case.src);
        if (std.mem.indexOf(u8, res.message(), case.message) == null) {
            std.debug.print("got: {s}\n", .{res.message()});
            return error.TestUnexpectedDiagnostic;
        }
    }
}

test "P59-04, P59-05: hands off holds a turn through a beat; game over takes only an ending" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\clock: turns
        \\entity Scene
        \\player Hero
        \\command Pulls: "pull <thing>"
        \\command Jumps: "jump"
        \\button Rings: "Ring"
        \\scene Hall:
        \\  cast: Hero
        \\  props: Lever, Bell
        \\  marks: M
        \\relation At(item, room)
        \\relation Carries(holder, item)
        \\relation Portable(item)
        \\remember Portable(Bell)
        \\remember At(Bell, Hall)
        \\transition to scene Hall
        \\on cue Pulls(Hero, Lever):
        \\  hands off
        \\  say Scene: "The floor tilts."
        \\  wait 3
        \\  say Scene: "It settles."
        \\  hands on
        \\on cue Rings(Hero):
        \\  say Scene: "Ding."
        \\on cue Jumps(Hero):
        \\  game over "You fall into the dark."
        \\  say Scene: "This line is never said."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    var endings = Endings.init(testing.allocator);
    defer endings.deinit();
    try endings.begin(&vm);

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var lines: [16]SpeechLine = undefined;
    var said: [1024]u8 = undefined;
    const bell = world.lookup_entity("Bell").?;
    const carries = world.lookup_relation("Carries").?;

    const Turn = struct {
        fn settle(v: *VM, c: *const CompiledProgram, out: []SpeechLine, text: []u8) ![]const u8 {
            var w: std.Io.Writer = .fixed(text);
            var settled: usize = 0;
            while (true) : (settled += 1) {
                _ = try tick(v, c);
                const count = speech_lines(v.world, v, out);
                for (out[0..count]) |sl| {
                    var one: [256]u8 = undefined;
                    try w.print("{s}|", .{format_speech_line(v.world, sl, &one)});
                }
                if (!settle_more(v, c, settled)) break;
            }
            return w.buffered();
        }
    };

    // 1. A beat under hands off refuses the player's input, ticks on within its turn, and
    //    gives the input back with `hands on`.
    const pulled = try run_turn(&vm, &compiled, &interp, &endings, hero, "pull lever", &buf);
    try testing.expect(pulled.turn and pulled.fired);
    _ = try tick(&vm, &compiled);
    try testing.expect(hands_off(&world));
    const refused = try run_turn(&vm, &compiled, &interp, &endings, hero, "take bell", &buf);
    try testing.expectEqualStrings("Not now; watch.", refused.text.?);
    try testing.expect(!refused.turn and !world.has_fact(hero, carries, bell.to_int()));
    try testing.expect(!try press_button(&vm, &compiled, hero, 0));
    const rest = try Turn.settle(&vm, &compiled, &lines, &said);
    try testing.expect(std.mem.indexOf(u8, rest, "It settles.") != null);
    try testing.expect(!hands_off(&world));

    // 2. `game over` says its words, ends the handler, and takes only an ending.
    _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "take bell", &buf);
    _ = try Turn.settle(&vm, &compiled, &lines, &said);
    try testing.expect(world.has_fact(hero, carries, bell.to_int()));
    _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "jump", &buf);
    const ended = try Turn.settle(&vm, &compiled, &lines, &said);
    try testing.expectEqualStrings("You fall into the dark.|", ended);
    try testing.expect(game_over(&world));
    try testing.expectEqualStrings("Would you like to RESTART, or UNDO your last move?", (try run_turn(&vm, &compiled, &interp, &endings, hero, "take bell", &buf)).text.?);
    vm.offers_restore = true;
    try testing.expectEqualStrings("Would you like to RESTART, RESTORE a saved game, or UNDO your last move?", (try run_turn(&vm, &compiled, &interp, &endings, hero, "look", &buf)).text.?);
    try testing.expectEqual(Ending.restore, (try run_turn(&vm, &compiled, &interp, &endings, hero, "RESTORE", &buf)).ending.?);

    // 3. UNDO returns to the move before the fatal one, once.
    const undone = try run_turn(&vm, &compiled, &interp, &endings, hero, "undo", &buf);
    try testing.expectEqualStrings("[Previous turn undone.]", undone.text.?);
    try testing.expect(!game_over(&world) and world.has_fact(hero, carries, bell.to_int()));

    // 4. RESTART returns to the start of play.
    _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "jump", &buf);
    _ = try Turn.settle(&vm, &compiled, &lines, &said);
    try testing.expect(game_over(&world));
    const restarted = try run_turn(&vm, &compiled, &interp, &endings, hero, "restart", &buf);
    try testing.expectEqual(Ending.restart, restarted.ending.?);
    try testing.expect(!game_over(&world) and !world.has_fact(hero, carries, bell.to_int()));
    try testing.expectEqualStrings("There is no move to undo.", (try endings.carry_out(&vm, .undo)).?);
}

test "P74-10: an ask takes the next line ahead of every command, as typed, one ask at a time" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const script =
        \\clock: turns
        \\entity Scene
        \\player Hero
        \\entity Guide
        \\property Name(who, text)
        \\property Motto(who, text)
        \\property Quest(who, text)
        \\scene Hall:
        \\  cast: Hero
        \\  marks: M
        \\transition to scene Hall
        \\routine Greet(Hero):
        \\  ask Hero "What is your name?" into Name
        \\  say Scene: "Hello, {Name(Hero)}."
        \\  say Scene: "{Name(Hero)}"
        \\  hands off
        \\  ask Hero "And your motto?" into Motto(Guide)
        \\  hands on
        \\  say Scene: "{Motto(Guide)}, says {Name(Hero)}."
        \\routine Second(Guide):
        \\  ask Hero "Your quest?" into Quest(Hero)
        \\  game over "The end."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    var endings = Endings.init(testing.allocator);
    defer endings.deinit();
    try endings.begin(&vm);

    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    var lines: [16]SpeechLine = undefined;
    var said: [1024]u8 = undefined;
    const Turn = struct {
        fn settle(v: *VM, c: *const CompiledProgram, out: []SpeechLine, text: []u8) ![]const u8 {
            var w: std.Io.Writer = .fixed(text);
            var settled: usize = 0;
            while (true) : (settled += 1) {
                _ = try tick(v, c);
                const count = speech_lines(v.world, v, out);
                for (out[0..count]) |sl| {
                    var one: [256]u8 = undefined;
                    try w.print("{s}|", .{format_speech_line(v.world, sl, &one)});
                }
                if (!settle_more(v, c, settled)) break;
            }
            return w.buffered();
        }
    };

    // 1. The first routine's ask opens and narrates its prompt; the second's waits unsaid.
    try testing.expectEqualStrings("What is your name?|", try Turn.settle(&vm, &compiled, &lines, &said));
    try testing.expect(asking(&world));
    try testing.expectEqualStrings("What is your name?", ask_mod.view(&world).?.prompt);

    // 2. An empty, a long, or a non-ASCII line asks again and takes no turn.
    const empty = try run_turn(&vm, &compiled, &interp, &endings, hero, "   ", &buf);
    try testing.expectEqualStrings("What is your name?", empty.text.?);
    try testing.expect(!empty.turn and asking(&world));
    try testing.expectEqualStrings("Use at most 24 characters.", (try run_turn(&vm, &compiled, &interp, &endings, hero, "abcdefghijklmnopqrstuvwxy", &buf)).text.?);
    try testing.expectEqualStrings("Use letters, numbers, spaces, and plain punctuation.", (try run_turn(&vm, &compiled, &interp, &endings, hero, "Zo\xc3\xab", &buf)).text.?);
    try testing.expect(asking(&world));

    // 3. A trimmed answer is stored as typed, the routine resumes, and its next ask opens
    //    before the waiting one. Under `hands off` the ask still takes the line, even a
    //    word that would be a command.
    const named = try run_turn(&vm, &compiled, &interp, &endings, hero, "  McDonald ", &buf);
    try testing.expect(named.turn and named.fired and named.text == null);
    try testing.expectEqualStrings("Hello, McDonald.|McDonald|And your motto?|", try Turn.settle(&vm, &compiled, &lines, &said));
    const name_rel = world.lookup_relation("Name").?;
    try testing.expectEqualStrings("#text:McDonald", world.get_entity_name(EntityId.from_int(world.get_property(hero, name_rel).?)).?);
    try testing.expect(hands_off(&world));
    try testing.expect((try run_turn(&vm, &compiled, &interp, &endings, hero, "look", &buf)).turn);
    // That answer was a turn too, though the input was locked: UNDO returns to its prompt.
    try testing.expectEqualStrings("[Previous turn undone.]", (try endings.carry_out(&vm, .undo)).?);
    try testing.expectEqualStrings("And your motto?", ask_mod.view(&world).?.prompt);
    try testing.expect((try run_turn(&vm, &compiled, &interp, &endings, hero, "look", &buf)).turn);
    try testing.expectEqualStrings("look, says McDonald.|Your quest?|", try Turn.settle(&vm, &compiled, &lines, &said));

    // 4. The answer is a turn: after `game over`, UNDO returns to the open prompt.
    _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "To seek", &buf);
    try testing.expectEqualStrings("The end.|", try Turn.settle(&vm, &compiled, &lines, &said));
    try testing.expect(game_over(&world) and !asking(&world));
    try testing.expectEqualStrings("[Previous turn undone.]", (try run_turn(&vm, &compiled, &interp, &endings, hero, "undo", &buf)).text.?);
    try testing.expect(asking(&world));
    try testing.expectEqualStrings("Your quest?", ask_mod.view(&world).?.prompt);
    const quest_rel = world.lookup_relation("Quest").?;
    try testing.expect(world.get_property(hero, quest_rel) == null);
    _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "To find", &buf);
    try testing.expectEqualStrings("The end.|", try Turn.settle(&vm, &compiled, &lines, &said));
    try testing.expectEqualStrings("#text:To find", world.get_entity_name(EntityId.from_int(world.get_property(hero, quest_rel).?)).?);
}

test "P59-04, P59-05: hands and game over parse as words, and stay usable names" {
    const compiler = @import("compiler.zig");
    try testing.expect(compiler.check_source(testing.allocator,
        \\entity Scene
        \\relation Hands(x)
        \\scene Hall:
        \\  marks: M
        \\routine Beat:
        \\  hands off
        \\  remember Hands(Hall)
        \\  hands on
        \\  game over "The end."
        \\
    ).is_valid);
    const res = compiler.check_source(testing.allocator,
        \\entity Scene
        \\routine Beat:
        \\  game over
        \\
    );
    try testing.expect(std.mem.indexOf(u8, res.message(), "'game over' needs the words") != null);
}

test "D-298: a tick's say lines reach the frame as talkers, by speaker and length, and leave the world as it was" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const script =
        \\scene Dock:
        \\  cast: Hero, Pilot
        \\  marks: Pier
        \\room Dock:
        \\  mark Pier at 60 120
        \\  start Hero at Pier
        \\  start Pilot at Pier
        \\routine Talk(Hero):
        \\  say Hero: "Fog hangs over the pier."
        \\  say Pilot: "Aye."
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const facts_before = world.fact_count();
    _ = try tick(&vm, &compiled);
    var bridge = display_mod.DisplayBridge.init();
    bridge.capture_frame(&world, &spatial, &vm);
    const frame = &bridge.back_buffer;
    try testing.expectEqual(@as(u8, 2), frame.talker_count);
    try testing.expectEqual(world.lookup_entity("Hero").?, frame.talkers[0].entity);
    try testing.expectEqual(@as(u16, "Fog hangs over the pier.".len), frame.talkers[0].len);
    try testing.expectEqual(world.lookup_entity("Pilot").?, frame.talkers[1].entity);
    // Talking is the window's, not the world's: saying a line adds no fact.
    try testing.expectEqual(facts_before, world.fact_count());
}

test "D-299: Shaded and Palette facts reach the frame, so the window draws what the world says" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const script =
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  start Hero at Gate
        \\palette:
        \\  "." transparent
        \\  "y" 240 220 60
        \\  "s" 100 160 240
        \\shade Lamps: "y" to 30
        \\shade Hearth: "y" to 60
        \\palette Dusk:
        \\  "s" 60 40 120
        \\routine Night(Hero):
        \\  remember Shaded(Lamps)
        \\  remember Palette(Dusk)
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var bridge = display_mod.DisplayBridge.init();
    bridge.capture_frame(&world, &spatial, &vm);
    try testing.expectEqual(@as(u8, 0), bridge.back_buffer.shaded_count);
    for (0..3) |_| _ = try tick(&vm, &compiled);
    bridge.capture_frame(&world, &spatial, &vm);
    const frame = &bridge.back_buffer;
    try testing.expectEqual(@as(u8, 1), frame.shaded_count);
    try testing.expectEqual(world.lookup_entity("Lamps").?, frame.shaded[0]);
    try testing.expectEqual(@as(u8, 1), frame.palettes_on_count);
    try testing.expectEqual(world.lookup_entity("Dusk").?, frame.palettes_on[0]);
    // The window's mask names the shade's index in the art.
    try testing.expectEqual(@as(u64, 1), display_mod.effects.shaded_mask(&compiled.art, frame.shaded[0..frame.shaded_count]));
}

/// A score whose lead and bass share a `Bridge` mark, and a handler that hears it (D-300).
const MUSIC_CLOCK_SCRIPT =
    \\scene Yard:
    \\  cast: Hero
    \\score Theme:
    \\  scene Yard
    \\  lead "t120 c1 !Bridge c1 L c1"
    \\  bass "c1 !Bridge c1"
    \\transition to scene Yard
    \\on cue MusicAt(Theme, Bridge):
    \\  remember Heard(Bridge)
    \\
;

test "D-300: the playing score's marks fire MusicAt a tick after the world's clock passes them, and a save keeps the position" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // t120 is 96 ticks a second; Bridge lies at 192, two seconds in.
    const script = MUSIC_CLOCK_SCRIPT;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const theme = world.lookup_entity("Theme").?;
    const heard = struct {
        fn check(w: *const World) bool {
            const rel = w.lookup_relation("Heard") orelse return false;
            return w.has_fact(null, rel, null);
        }
    }.check;
    // The start's tick began the score.
    try testing.expectEqual(@as(u32, 0), music_clock.position(&world, theme).?.tick);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 96), music_clock.position(&world, theme).?.tick);
    _ = try tick(&vm, &compiled);
    // The clock reached Bridge this tick; its handler runs on the next.
    try testing.expectEqual(@as(u32, 192), music_clock.position(&world, theme).?.tick);
    try testing.expect(!heard(&world));
    var snap = RunSnapshot.init(testing.allocator);
    defer snap.deinit();
    try snap.record(&vm);
    _ = try tick(&vm, &compiled);
    try testing.expect(heard(&world));
    // On into the loop pass and round it: the lead's first pass is 576 ticks, its loop 192.
    var after: [6]u32 = undefined;
    try testing.expectEqual(@as(u32, 288), music_clock.position(&world, theme).?.tick);
    for (&after) |*a| {
        _ = try tick(&vm, &compiled);
        const p = music_clock.position(&world, theme).?;
        a.* = p.tick | (if (p.looping) music_clock.LOOP_BIT else 0);
    }
    try testing.expectEqualSlices(u32, &.{ 384, 480, music_clock.LOOP_BIT, 96 | music_clock.LOOP_BIT, music_clock.LOOP_BIT, 96 | music_clock.LOOP_BIT }, &after);
    // A restored save steps the same music from where it was.
    try testing.expect(try snap.restore(&vm));
    try testing.expectEqual(@as(u32, 192), music_clock.position(&world, theme).?.tick);
    _ = try tick(&vm, &compiled);
    for (after) |want| {
        _ = try tick(&vm, &compiled);
        const p = music_clock.position(&world, theme).?;
        try testing.expectEqual(want, p.tick | (if (p.looping) music_clock.LOOP_BIT else 0));
    }
}

test "D-300: a turn game's music steps no clock, and a score without marks keeps none" {
    const compiler = @import("compiler.zig");
    for ([_][]const u8{
        \\clock: turns
        \\scene Yard:
        \\  cast: Hero
        \\score Theme:
        \\  scene Yard
        \\  lead "c1 !Bridge c1"
        \\transition to scene Yard
        \\
        ,
        \\scene Yard:
        \\  cast: Hero
        \\score Theme:
        \\  scene Yard
        \\  lead "c1 c1"
        \\transition to scene Yard
        \\
    }) |script| {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        for (0..3) |_| _ = try tick(&vm, &compiled);
        try testing.expect(music_clock.position(&world, world.lookup_entity("Theme").?) == null);
    }
}

test "D-300: the checked-in version 5 save keeps the music clock's position, and the score plays on from it" {
    const compiler = @import("compiler.zig");
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-5-music.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 5), save_mod.version_from_bytes(fixture).?);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, MUSIC_CLOCK_SCRIPT);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    const meta = try save_mod.read_save_state(testing.allocator, &stream, &world, &spatial, &vm);
    try testing.expectEqualStrings("D-300 compatibility fixture", meta.get_description());
    // Saved two ticks in, as the clock reached Bridge at 192: tempo 120, nothing carried.
    const theme = world.lookup_entity("Theme").?;
    const pos = music_clock.position(&world, theme).?;
    try testing.expectEqual(music_clock.Position{ .looping = false, .tick = 192, .carry = 0, .tempo = 120 }, pos);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(u32, 288), music_clock.position(&world, theme).?.tick);
    // The handler the save queued at Bridge has run.
    try testing.expect(world.has_fact(null, world.lookup_relation("Heard").?, null));
}

test "D-302: the world takes a jump at its mark while the guard holds, and plays through once it does not" {
    const compiler = @import("compiler.zig");
    for ([_]bool{ false, true }) |turns| {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        // t120 is 96 ticks a second: Top at 192, Turn at 384.
        const body =
            \\scene Yard:
            \\  cast: Hero, Harbour
            \\score Theme:
            \\  scene Yard
            \\  lead "t120 c1 !Top c1 !Turn c1 c1"
            \\  jump Turn to Top while Danger(Harbour)
            \\  jump Turn to Top while !Calm(Harbour)
            \\transition to scene Yard
            \\
        ;
        const script = if (turns) "clock: turns\n" ++ body else body;
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        const theme = world.lookup_entity("Theme").?;
        // No Danger, no Calm: the second jump is armed.
        try testing.expectEqual(@as(u32, 0b10), music_clock.armed_jumps(&world, theme));
        if (turns) {
            // A turn game keeps no position, only what is armed.
            _ = try tick(&vm, &compiled);
            try testing.expect(music_clock.position(&world, theme) == null);
            continue;
        }
        for (0..4) |_| _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(u32, 192), music_clock.position(&world, theme).?.tick);
        // Calm now holds: the jump is disarmed, and Turn passes on the next time round.
        try world.remember(world.lookup_entity("Harbour").?, world.lookup_relation("Calm").?, 0, 0);
        for (0..2) |_| _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(u32, 0), music_clock.armed_jumps(&world, theme));
        try testing.expectEqual(@as(u32, 384), music_clock.position(&world, theme).?.tick);
        _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(u32, 480), music_clock.position(&world, theme).?.tick);
    }
}

test "D-303: a layer's fact changes the parts wanted at once and the parts heard at the next mark" {
    const compiler = @import("compiler.zig");
    for ([_]bool{ false, true }) |turns| {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        // t120 is 96 ticks a second: Top at 192.
        const body =
            \\scene Yard:
            \\  cast: Hero, Harbour
            \\score Theme:
            \\  scene Yard
            \\  lead "t120 c1 !Top c1 c1 c1"
            \\  bass "c1 c1 c1 c1" while !Calm(Harbour)
            \\  drums "k1 k1 k1 k1" while Danger(Harbour) fade 2
            \\transition to scene Yard
            \\
        ;
        const script = if (turns) "clock: turns\n" ++ body else body;
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        const theme = world.lookup_entity("Theme").?;
        // No Calm, no Danger: the bass is wanted and heard from the top.
        try testing.expectEqual(@as(?u8, 0x22), music_clock.layer_bits(&world, theme));
        try world.remember(world.lookup_entity("Harbour").?, world.lookup_relation("Danger").?, 0, 0);
        _ = try tick(&vm, &compiled);
        if (turns) {
            // A turn game hears what is wanted; the synthesizer brings it in at its own mark.
            try testing.expectEqual(@as(?u8, 0xAA), music_clock.layer_bits(&world, theme));
            continue;
        }
        // Wanted at once, heard from Top.
        try testing.expectEqual(@as(?u8, 0xA2), music_clock.layer_bits(&world, theme));
        _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(u32, 192), music_clock.position(&world, theme).?.tick);
        try testing.expectEqual(@as(?u8, 0xAA), music_clock.layer_bits(&world, theme));
        // No mark lies ahead in this pass: Calm takes the bass out of what is wanted only.
        try world.remember(world.lookup_entity("Harbour").?, world.lookup_relation("Calm").?, 0, 0);
        _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(?u8, 0x8A), music_clock.layer_bits(&world, theme));
    }
}

test "D-304: a score that leaves at a mark sounds on until its next mark after the change, and the next score plays the rest of that second" {
    const compiler = @import("compiler.zig");
    for ([_]bool{ true, false }) |leave| {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        // t120 is 96 ticks a second: Top at 192, Turn at 624.
        const head = "scene Yard:\n  cast: Hero\nscore Theme:\n  scene Yard\n";
        const tail =
            \\  lead "t120 c1 !Top c1 c1 c4 !Turn c1"
            \\score Chase:
            \\  lead "t120 c1 !Run c1"
            \\transition to scene Yard
            \\on cue MusicAt(Theme, Turn):
            \\  remember Heard(Turn)
            \\
        ;
        const script = if (leave) head ++ "  leave at mark\n" ++ tail else head ++ tail;
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        const theme = world.lookup_entity("Theme").?;
        const chase = world.lookup_entity("Chase").?;
        _ = try tick(&vm, &compiled);
        try world.remember(world.lookup_entity(mml_mod.MUSIC_ENTITY).?, world.lookup_relation(mml_mod.PLAYING_RELATION).?, chase.to_int(), 0);
        _ = try tick(&vm, &compiled);
        if (!leave) {
            // Without the line the change is at once, from the top.
            try testing.expectEqual(@as(?EntityId, chase), music_clock.sounding(&world));
            try testing.expectEqual(@as(u32, 0), music_clock.position(&world, chase).?.tick);
            continue;
        }
        // Top passed in the second the change was seen: the wait counts from the tick after.
        try testing.expectEqual(@as(?EntityId, theme), music_clock.sounding(&world));
        try testing.expectEqual(@as(u32, 192), music_clock.position(&world, theme).?.tick);
        try testing.expect(music_clock.position(&world, chase) == null);
        for (0..4) |_| _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(u32, 576), music_clock.position(&world, theme).?.tick);
        // Turn at 624 is 48 ticks into the next second; Chase plays the other 48.
        _ = try tick(&vm, &compiled);
        try testing.expectEqual(@as(?EntityId, chase), music_clock.sounding(&world));
        try testing.expectEqual(@as(u32, 48), music_clock.position(&world, chase).?.tick);
        // Turn fired for Theme, the score it belongs to.
        _ = try tick(&vm, &compiled);
        try testing.expect(world.has_fact(null, world.lookup_relation("Heard").?, null));
    }
}

test "D-304: a jump into another score lands on its mark, makes it the score playing, and plays the rest of the second" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // Top at 144 in Theme; Run at 192 in Chase.
    const script =
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\score Theme:
        \\  scene Yard
        \\  lead "t120 c2 c4 !Top c1"
        \\  jump Top to Chase Run while Danger(Harbour)
        \\score Chase:
        \\  lead "t120 c1 !Run c1 c1"
        \\transition to scene Yard
        \\remember Danger(Harbour)
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    try testing.expectEqual(mml_mod.ClockJump{ .from = 0, .to = 0, .score = 1, .subject = world.lookup_entity("Harbour").?.to_int(), .relation = world.lookup_relation("Danger").?.to_int() }, compiled.scores.items[0].clock.jumps[0]);
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const chase = world.lookup_entity("Chase").?;
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    // 96 to 144 in Theme, then 48 more from Run in Chase.
    try testing.expectEqual(@as(?EntityId, chase), music_clock.sounding(&world));
    try testing.expectEqual(@as(u32, 240), music_clock.position(&world, chase).?.tick);
    try testing.expectEqual(@as(?EntityId, chase), display_mod.current_score_entity(&world, vm.current_scene));
}

test "D-305: fade music moves a value over its beats, a tempo fade speeds the world's clock, and a new score starts unfaded" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const script =
        \\scene Yard:
        \\  cast: Hero
        \\score Theme:
        \\  scene Yard
        \\  leave at mark
        \\  lead "t120 c1 !Top c1 !M2 c1 !M3 c1 !M4 c1 !M5 c1 !M6 c1 !M7 c1 !M8 c1 c1"
        \\score Chase:
        \\  lead "t120 c1 !Run c1"
        \\transition to scene Yard
        \\fade music drums to 40 over 4
        \\fade music transpose to -3 over 0
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const theme = world.lookup_entity("Theme").?;
    const drums = @intFromEnum(mml_mod.FadeParam.drums);
    const key = @intFromEnum(mml_mod.FadeParam.transpose);
    var f = music_clock.fades_of(&world, theme).?;
    try testing.expectEqual(@as(i32, 100_000), f[drums].at);
    try testing.expectEqual(@as(i32, 40_000), f[drums].to);
    try testing.expectEqual(@as(i32, -3000), f[key].at);
    // t120 holds two beats a second: 15 points a beat, 30 a second.
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(i32, 70_000), music_clock.fades_of(&world, theme).?[drums].at);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(i32, 40_000), music_clock.fades_of(&world, theme).?[drums].at);
    // Doubling the tempo at once doubles the music a second holds.
    const music = world.lookup_entity(mml_mod.MUSIC_ENTITY).?;
    try world.remember(music, try music_clock.fade_relation(&world, .tempo, .order), music_clock.pack_order(200, 0), 0);
    _ = try tick(&vm, &compiled);
    const at = music_clock.position(&world, theme).?.tick;
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(at + 192, music_clock.position(&world, theme).?.tick);
    // The score that takes over at a mark starts at its written volume, tempo, and key. At
    // double tempo a mark passes every second; the wait starts the tick after the change.
    const chase = world.lookup_entity("Chase").?;
    try world.remember(music, world.lookup_relation(mml_mod.PLAYING_RELATION).?, chase.to_int(), 0);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?EntityId, theme), music_clock.sounding(&world));
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?EntityId, chase), music_clock.sounding(&world));
    f = music_clock.fades_of(&world, chase).?;
    try testing.expect(std.meta.eql(music_clock.default_fades(), f));
}

test "D-305: a fade line steers its value from the next mark while its fact holds, and lets go at a mark after" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    // t120 is 96 ticks a second: A at 192, B at 384.
    const script =
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\score Theme:
        \\  scene Yard
        \\  lead "t120 c1 !A c1 !B c1 c1 c1"
        \\  fade drums to 20 over 2 while Storm(Harbour)
        \\transition to scene Yard
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const theme = world.lookup_entity("Theme").?;
    const harbour = world.lookup_entity("Harbour").?;
    const drums = @intFromEnum(mml_mod.FadeParam.drums);
    try world.remember(harbour, world.lookup_relation("Storm").?, 0, 0);
    _ = try tick(&vm, &compiled);
    // The fact holds, but no mark has passed yet.
    try testing.expectEqual(@as(i32, 100_000), music_clock.fades_of(&world, theme).?[drums].to);
    try testing.expectEqual(@as(u16, 1), music_clock.fade_lines(&world, theme));
    _ = try tick(&vm, &compiled);
    // At A the line steers: 40 points a beat toward 20.
    var f = music_clock.fades_of(&world, theme).?[drums];
    try testing.expectEqual(@as(i32, 20_000), f.to);
    try testing.expectEqual(@as(u8, 1), f.line);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(i32, 20_000), music_clock.fades_of(&world, theme).?[drums].at);
    // Storm passes; at B (passed with this tick) the line lets go back to the written volume.
    _ = world.forget(harbour, world.lookup_relation("Storm").?, null);
    _ = try tick(&vm, &compiled);
    _ = try tick(&vm, &compiled);
    f = music_clock.fades_of(&world, theme).?[drums];
    try testing.expectEqual(@as(i32, 100_000), f.to);
    try testing.expectEqual(@as(u8, 0), f.line);
}

test "P69-02 / D-328: host.flush_echoes resolves draft and literal motifs into AudioBridge" {
    const compiler = @import("compiler.zig");
    const script =
        \\scene Choir:
        \\  cast: Cantor
        \\  props: TuningFork
        \\draft Ascend(C, E, G, C5) reverse Descend
        \\on cue Uses(Cantor, TuningFork):
        \\  echo Descend
        \\  echo(D, F, A, C5)
    ;
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);

    var audio = audio_mod.AudioBridge.init();
    const cantor = world.lookup_entity("Cantor").?;
    const fork = world.lookup_entity("TuningFork").?;
    _ = (try vm.fire_cue(&compiled, "Uses", cantor, fork, null)).?;
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(usize, 2), vm.pending_echoes.items.len);

    flush_echoes(&vm, &compiled, &audio);
    try testing.expectEqual(@as(usize, 0), vm.pending_echoes.items.len);

    var pcm: [64]i16 = undefined;
    audio.render_samples(&pcm);
    // The second echo replaced the first inside audio processing, leaving [1, 3, 5, 7].
    try testing.expectEqual([4]u8{ 1, 3, 5, 7 }, audio.synth.motif_notes);
    try testing.expectEqual(@as(u8, 1), audio.synth.motif_pos);
}

test "P69-03 / D-329: random drafts resolve deterministically, echo, weave, and survive save/rewind" {
    const compiler = @import("compiler.zig");
    const script =
        \\rewinds reroll
        \\scene Spire:
        \\  cast: Maren
        \\  props: Gate, Prism
        \\  marks: Porch
        \\relation Opened(target)
        \\relation Cloaked(who)
        \\draft Anchor(C, E, G, E)
        \\draft Open random palindrome up to E
        \\draft Invis random up to G needs G reverse Reveal
        \\draft Transcendence random palindrome needs C5
        \\on cue Weave(Maren, Open, Gate):
        \\  remember Opened(Gate)
        \\  echo Open
        \\on cue Weave(Maren, Invis, Maren):
        \\  remember Cloaked(Maren)
        \\on cue Weave(Maren, Reveal, Maren):
        \\  forget Cloaked(Maren)
    ;
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    vm.set_seed(777);
    _ = try start_script(&world, &spatial, &vm, &compiled);

    const open = world.lookup_entity("Open").?;
    const invis = world.lookup_entity("Invis").?;
    const reveal = world.lookup_entity("Reveal").?;
    const trans = world.lookup_entity("Transcendence").?;
    const maren = world.lookup_entity("Maren").?;
    const gate = world.lookup_entity("Gate").?;

    const open_n = compiled.draft_notes_for(&world, open).?;
    const invis_n = compiled.draft_notes_for(&world, invis).?;
    const reveal_n = compiled.draft_notes_for(&world, reveal).?;
    const trans_n = compiled.draft_notes_for(&world, trans).?;

    try testing.expect(draft_mod.is_palindrome(open_n));
    try testing.expect(!draft_mod.is_palindrome(invis_n));
    try testing.expectEqual(draft_mod.reversed(invis_n), reveal_n);
    try testing.expect(draft_mod.is_palindrome(trans_n));

    // Record timeline before weaving; weave by resolved notes + echo resolved melody.
    var timeline = Timeline.init(testing.allocator);
    defer timeline.deinit();
    try timeline.record_run(&world, &spatial, &vm, null);

    try testing.expect((try vm.weave_notes(&compiled, maren, open_n, gate)) != null);
    _ = try tick(&vm, &compiled);
    try testing.expect(world.has_fact(gate, world.lookup_relation("Opened").?, null));

    var audio = audio_mod.AudioBridge.init();
    flush_echoes(&vm, &compiled, &audio);
    var pcm: [32]i16 = undefined;
    audio.render_samples(&pcm);
    var expected_echo: [4]u8 = undefined;
    for (open_n, 0..) |n, i| expected_echo[i] = @intFromEnum(n);
    try testing.expectEqual(expected_echo, audio.synth.motif_notes);

    // Rewinding even with `rewinds reroll` keeps the exact same resolved draft notes.
    _ = try timeline.restore_run(&world, &spatial, &vm, null, 0, compiled.rewinds_reroll);
    try testing.expectEqual(open_n, compiled.draft_notes_for(&world, open).?);
    try testing.expectEqual(invis_n, compiled.draft_notes_for(&world, invis).?);

    // Save + restore preserves resolved notes cleanly.
    var sav_buf = std.array_list.Managed(u8).init(testing.allocator);
    defer sav_buf.deinit();
    var lw = ListWriter.init(&sav_buf);
    _ = try save_mod.write_save_state(testing.allocator, &lw.writer, &world, &spatial, &vm, .{ .program = compiled.identity() });

    var world2 = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world2.deinit();
    var spatial2 = SpatialSystem.init(testing.allocator);
    defer spatial2.deinit();
    var vm2 = try init_vm(testing.allocator, &world2, &spatial2, &compiled);
    defer vm2.deinit();
    var sav_stream: std.Io.Reader = .fixed(sav_buf.items);
    _ = try save_mod.read_save_state_for(testing.allocator, &sav_stream, &world2, &spatial2, &vm2, compiled.identity());
    try testing.expectEqual(open_n, compiled.draft_notes_for(&world2, open).?);
    try testing.expectEqual(invis_n, compiled.draft_notes_for(&world2, invis).?);
}

test "D-364: a dialogue's choice raises, lowers, and rolls into properties through its parameter" {
    const compiler = @import("compiler.zig");
    const source =
        \\scene Shiftroom:
        \\  cast: Hero, Charge
        \\property Rep(who, value) from 0 to 100
        \\property Calm(who, value) from 0 to 10
        \\property Dice(who, value)
        \\remember Rep(Hero, 50)
        \\remember Calm(Hero, 6)
        \\dialogue Shift(who):
        \\  speaker Charge
        \\  say "Your call."
        \\  choice "Help.":
        \\    raise Rep(who) by 3
        \\    lower Calm(who) by 2
        \\    roll 4 to 4 into Dice(who)
        \\  choice "Leave.":
        \\    lower Rep(who) by 5
        \\routine Start(Hero):
        \\  wait 1 ticks
        \\  talk Shift(Hero)
    ;
    for ([_]usize{ 0, 1 }) |pick| {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        var ticks: usize = 0;
        while (dialogue_mod.view(&world) == null and ticks < 6) : (ticks += 1) _ = try tick(&vm, &compiled);
        try testing.expect(dialogue_mod.view(&world) != null);
        try testing.expect((try vm.choose(pick)).?.is_scripted());
        _ = try tick(&vm, &compiled);
        const hero = world.lookup_entity("Hero").?;
        const rep = world.get_property(hero, world.lookup_relation("Rep").?).?;
        const calm = world.get_property(hero, world.lookup_relation("Calm").?).?;
        if (pick == 0) {
            try testing.expectEqual(@as(u32, 53), rep);
            try testing.expectEqual(@as(u32, 4), calm);
            try testing.expectEqual(@as(u32, 4), world.get_property(hero, world.lookup_relation("Dice").?).?);
        } else {
            try testing.expectEqual(@as(u32, 45), rep);
            try testing.expectEqual(@as(u32, 6), calm);
            try testing.expect(world.get_property(hero, world.lookup_relation("Dice").?) == null);
        }
    }
}

test "P74-20 / D-369: a listed choice's body reads its match, in a routine and in a handler with locals" {
    const compiler = @import("compiler.zig");
    const source =
        \\scene Shiftroom:
        \\  cast: Hero, Charge
        \\entity S1, S2, S10
        \\relation CaseFile(who, entry)
        \\property Picked(who, entry)
        \\property After(who, value)
        \\remember CaseFile(Hero, S10)
        \\remember CaseFile(Hero, S2)
        \\remember CaseFile(Charge, S1)
        \\remember CaseFile(Charge, S10)
        \\routine Start(Hero):
        \\  wait 1 ticks
        \\  choice "Read {f}" where CaseFile(Hero, f) take 2:
        \\    remember Picked(Hero, f)
        \\  remember After(Hero, 1)
        \\  choice "Plain":
        \\    remember After(Hero, 3)
        \\  wait 1 ticks
        \\  choice "Again {g}" where CaseFile(Hero, g) from 1 take 1:
        \\    remember Picked(Hero, g)
        \\  fire Answers(Charge, Hero)
        \\on cue Answers(Charge, caller):
        \\  choice "Show {f} to {caller}" where CaseFile(Charge, f):
        \\    remember Picked(caller, f)
        \\    remember After(Charge, 2)
        \\
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var ticks: usize = 0;
    while (dialogue_mod.view(&world) == null and ticks < 6) : (ticks += 1) _ = try tick(&vm, &compiled);
    const first = dialogue_mod.view(&world).?;
    try testing.expectEqual(@as(usize, 2), first.count);
    try testing.expectEqualStrings("Read S 2", first.text(0));
    try testing.expectEqualStrings("Read S 10", first.text(1));
    // S2: neither a value left on the stack nor one left on a reused option could then pass
    // for the later set's S10.
    try testing.expect((try vm.choose(0)).?.is_scripted());
    _ = try tick(&vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const charge = world.lookup_entity("Charge").?;
    const picked = world.lookup_relation("Picked").?;
    const after = world.lookup_relation("After").?;
    try testing.expectEqual(world.lookup_entity("S2").?.to_int(), world.get_property(hero, picked).?);
    // The match was dropped as the body ended, so the routine's next lines ran as before.
    try testing.expectEqual(@as(?u32, 1), world.get_property(hero, after));
    // A plain choice in the option slot a match used carries none, and a later listed set
    // reads its own match from the same slot (D-369).
    ticks = 0;
    while (dialogue_mod.view(&world) == null and ticks < 6) : (ticks += 1) _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Plain", dialogue_mod.view(&world).?.text(0));
    try testing.expect((try vm.choose(0)).?.is_scripted());
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?u32, 3), world.get_property(hero, after));
    ticks = 0;
    while (dialogue_mod.view(&world) == null and ticks < 6) : (ticks += 1) _ = try tick(&vm, &compiled);
    try testing.expectEqualStrings("Again S 10", dialogue_mod.view(&world).?.text(0));
    try testing.expect((try vm.choose(0)).?.is_scripted());
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(world.lookup_entity("S10").?.to_int(), world.get_property(hero, picked).?);

    // The handler reads its parameter and the match, one slot above its eleven bound places.
    ticks = 0;
    while (dialogue_mod.view(&world) == null and ticks < 6) : (ticks += 1) _ = try tick(&vm, &compiled);
    const second = dialogue_mod.view(&world).?;
    try testing.expectEqual(@as(usize, 2), second.count);
    try testing.expectEqualStrings("Show S 1 to Hero", second.text(0));
    try testing.expect((try vm.choose(0)).?.is_scripted());
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(world.lookup_entity("S1").?.to_int(), world.get_property(hero, picked).?);
    try testing.expectEqual(@as(?u32, 2), world.get_property(charge, after));
}

test "P74-21 / D-370: pick draws by weight, skips weight 0, reads a property argument, and forgets on an empty set" {
    const compiler = @import("compiler.zig");
    const source =
        \\scene Shiftroom:
        \\  cast: Hero, Charge
        \\entity Work, Home, Body, E1, E2, E10
        \\relation Zone(z)
        \\relation Unseen(zone, event)
        \\property Weight(z, value) from -5 to 9
        \\property Current(who, zone)
        \\property Next(who, event)
        \\remember Zone(Work)
        \\remember Zone(Home)
        \\remember Zone(Body)
        \\remember Weight(Work, 5)
        \\remember Weight(Home, 2)
        \\remember Weight(Body, -3)
        \\remember Unseen(Work, E10)
        \\remember Unseen(Work, E2)
        \\remember Unseen(Home, E1)
        \\routine Draw(Hero):
        \\  wait 1 ticks
        \\  loop:
        \\    pick z where Zone(z) weighted by Weight(z) into Current(Hero)
        \\    pick e where Unseen(Current(Hero), e) into Next(Hero)
        \\    wait 1 ticks
        \\
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const current = world.lookup_relation("Current").?;
    const next = world.lookup_relation("Next").?;
    const work = world.lookup_entity("Work").?.to_int();
    const home = world.lookup_entity("Home").?.to_int();
    var works: usize = 0;
    var homes: usize = 0;
    var e2_first: usize = 0;
    for (0..700) |_| {
        _ = try tick(&vm, &compiled);
        const zone = world.get_property(hero, current).?;
        const event = world.get_property(hero, next).?;
        // Body has a negative weight, which counts as 0, so it is never drawn.
        try testing.expect(zone == work or zone == home);
        if (zone == work) {
            works += 1;
            if (event == world.lookup_entity("E2").?.to_int()) e2_first += 1 else try testing.expectEqual(world.lookup_entity("E10").?.to_int(), event);
        } else {
            homes += 1;
            try testing.expectEqual(world.lookup_entity("E1").?.to_int(), event);
        }
    }
    // 5 to 2 over 700 draws expects 500 Work; a fair draw lands within 70 of it.
    try testing.expect(works > 430 and works < 570);
    try testing.expectEqual(@as(usize, 700), works + homes);
    // The event pick is uniform between Work's two events.
    try testing.expect(e2_first > works / 2 - 60 and e2_first < works / 2 + 60);

    // Once every zone weighs 0, the zone pick forgets Current, so the event pick reads no zone
    // and forgets Next too; neither rolls.
    try world.remember(world.lookup_entity("Work").?, world.lookup_relation("Weight").?, 0, 0);
    try world.remember(world.lookup_entity("Home").?, world.lookup_relation("Weight").?, 0, 0);
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?u32, null), world.get_property(hero, current));
    try testing.expectEqual(@as(?u32, null), world.get_property(hero, next));
}

test "P74-21 / D-370: pick draws among 256 matches and is refused past them" {
    const compiler = @import("compiler.zig");
    const source =
        \\scene Shiftroom:
        \\  cast: Hero, Charge
        \\relation Many(who, n)
        \\property Got(who, n)
        \\routine Draw(Hero):
        \\  wait 1 ticks
        \\  pick n where Many(Hero, n) into Got(Hero)
        \\
    ;
    for ([_]u32{ 256, 257 }) |count| {
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source);
        defer compiled.deinit();
        var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
        defer vm.deinit();
        _ = try start_script(&world, &spatial, &vm, &compiled);
        const hero = world.lookup_entity("Hero").?;
        for (0..count) |i| try world.remember(hero, world.lookup_relation("Many").?, @intCast(i + 1), 0);
        var failed = false;
        for (0..3) |_| _ = tick(&vm, &compiled) catch |err| {
            try testing.expectEqual(error.TooManyMatches, err);
            failed = true;
            break;
        };
        try testing.expectEqual(count > 256, failed);
        if (!failed) {
            const got = world.get_property(hero, world.lookup_relation("Got").?).?;
            try testing.expect(got >= 1 and got <= 256);
        }
    }
}

test "P74-22 / D-371: RESTART fires Restarted once over the start of play, and forget everything about clears a thing's own facts" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const script =
        \\clock: turns
        \\entity Scene
        \\player Hero
        \\command Jumps: "jump"
        \\command Wipes: "wipe"
        \\profile "night"
        \\scene Hall:
        \\  cast: Hero
        \\  marks: M
        \\kept property Runs(who, n)
        \\kept relation Filed(who, n)
        \\property Gold(who, n)
        \\remember Gold(Hero, 3)
        \\transition to scene Hall
        \\on cue Jumps(Hero):
        \\  remember Filed(Hero, 7)
        \\  lower Gold(Hero) by 1
        \\  game over "You fall."
        \\on cue Restarted(who):
        \\  raise Runs(who) by 1
        \\on cue Wipes(Hero):
        \\  forget everything about Hero
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    const hero = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    var endings = Endings.init(testing.allocator);
    defer endings.deinit();
    try endings.begin(&vm);
    var interp = command_mod.Interpreter{};
    var buf: [512]u8 = undefined;
    const runs = world.lookup_relation("Runs").?;
    const gold = world.lookup_relation("Gold").?;
    const filed = world.lookup_relation("Filed").?;

    // The first run starts without the cue.
    try testing.expectEqual(@as(?u32, null), world.get_property(hero, runs));
    for (0..2) |run| {
        _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "jump", &buf);
        for (0..3) |_| _ = try tick(&vm, &compiled);
        try testing.expect(game_over(&world));
        try testing.expectEqual(@as(?u32, 2), world.get_property(hero, gold));
        _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "restart", &buf);
        for (0..3) |_| _ = try tick(&vm, &compiled);
        // Gold is back at the start of play; the kept count rose once per restart, and the
        // kept fact written in the lost run stays.
        try testing.expect(!game_over(&world));
        try testing.expectEqual(@as(?u32, 3), world.get_property(hero, gold));
        try testing.expectEqual(@as(?u32, @intCast(run + 1)), world.get_property(hero, runs));
        try testing.expect(world.has_fact(hero, filed, 7));
    }

    // Reset Data: every relation the script declares, kept or not, and nothing the engine
    // keeps for the player on stage.
    const on_stage = world.fact_count();
    _ = try run_turn(&vm, &compiled, &interp, &endings, hero, "wipe", &buf);
    for (0..3) |_| _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?u32, null), world.get_property(hero, runs));
    try testing.expectEqual(@as(?u32, null), world.get_property(hero, gold));
    try testing.expect(!world.has_fact(hero, filed, 7));
    // Exactly the three script facts went; the engine's own facts stay.
    try testing.expectEqual(on_stage - 3, world.fact_count());
}

test "P74-22 / D-371: forget everything about skips a relation the engine shares and takes one the script owns" {
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial,
        \\scene Hall:
        \\  cast: Hero, Pilot
        \\entity Plan, North
        \\relation Knows(who, what)
        \\relation Faces(who, way)
        \\property Gold(who, n)
        \\remember Knows(Pilot, Plan)
        \\remember Faces(Pilot, North)
        \\remember Gold(Pilot, 4)
        \\remember Gold(Hero, 2)
        \\routine Go(Hero):
        \\  wait 1 ticks
        \\  forget everything about Pilot
        \\
    );
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    for (0..3) |_| _ = try tick(&vm, &compiled);
    const pilot = world.lookup_entity("Pilot").?;
    // Knows is a 1.0 engine relation the script shares, so it stays; Faces came in 1.6, so a
    // script that declares it owns it (D-180), and it goes with Gold. Hero's facts stay.
    try testing.expect(world.has_fact(pilot, world.lookup_relation("Knows").?, world.lookup_entity("Plan").?.to_int()));
    try testing.expect(!world.has_fact(pilot, world.lookup_relation("Faces").?, world.lookup_entity("North").?.to_int()));
    try testing.expectEqual(@as(?u32, null), world.get_property(pilot, world.lookup_relation("Gold").?));
    try testing.expectEqual(@as(?u32, 2), world.get_property(world.lookup_entity("Hero").?, world.lookup_relation("Gold").?));
}

test "P74-23 / D-372: signed values print with a minus sign in say, choices, and bound variables; listed numbers print as numbers" {
    const compiler = @import("compiler.zig");
    const source =
        \\scene Shiftroom:
        \\  cast: Hero, Charge
        \\property Temp(who, degrees) from -20 to 20
        \\axis Mercy between Cruelty and Weakness
        \\relation Many(who, n)
        \\property Took(who, n)
        \\remember Temp(Hero, -7)
        \\remember Mercy(Hero, -2)
        \\remember Many(Hero, 3)
        \\remember Many(Hero, 15)
        \\routine Start(Hero):
        \\  wait 1 ticks
        \\  say Hero: "Temp {Temp(Hero)}."
        \\  fire Asks(Hero)
        \\  wait 1 ticks
        \\  choice "Cool to {Temp(Hero)}" if Temp(Hero, -7):
        \\    remember Temp(Hero, 4)
        \\  choice "Take {n}" where Many(Hero, n) take 2:
        \\    remember Took(Hero, n)
        \\on cue Asks(Hero) where Mercy(Hero, m):
        \\  say Hero: "Mercy is {m}."
        \\
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, source);
    defer compiled.deinit();
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var said = std.array_list.Managed(u8).init(testing.allocator);
    defer said.deinit();
    var lines: [16]SpeechLine = undefined;
    var ticks: usize = 0;
    while (dialogue_mod.view(&world) == null and ticks < 8) : (ticks += 1) {
        _ = try tick(&vm, &compiled);
        const count = speech_lines(&world, &vm, &lines);
        for (lines[0..count]) |sl| {
            var one: [256]u8 = undefined;
            try said.appendSlice(format_speech_line(&world, sl, &one));
            try said.append('|');
        }
    }
    try testing.expect(std.mem.indexOf(u8, said.items, "Temp -7.") != null);
    try testing.expect(std.mem.indexOf(u8, said.items, "Mercy is -2.") != null);
    const set = dialogue_mod.view(&world).?;
    try testing.expectEqual(@as(usize, 3), set.count);
    try testing.expectEqualStrings("Cool to -7", set.text(0));
    // A routine's listed number reads as a number, not as the thing with that id (D-369).
    try testing.expectEqualStrings("Take 3", set.text(1));
    try testing.expectEqualStrings("Take 15", set.text(2));
    try testing.expect((try vm.choose(2)).?.is_scripted());
    _ = try tick(&vm, &compiled);
    try testing.expectEqual(@as(?u32, 15), world.get_property(world.lookup_entity("Hero").?, world.lookup_relation("Took").?));
}

/// Loads a compatibility fixture package as a 1.14.0 host would (D-172).
fn load_fixture(path: []const u8, world: *World, spatial: *SpatialSystem) !CompiledProgram {
    const package = @import("package.zig");
    const bytes = try std.Io.Dir.cwd().readFileAlloc(testing.io, path, testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(bytes);
    var stream: std.Io.Reader = .fixed(bytes);
    return package.load_package(testing.allocator, &stream, world, spatial);
}

test "1.14.0: compatibility fixture format-1-port.bspk loads and runs every near form Phase 74 added" {
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try load_fixture("tests/fixtures/compat/format-1-port.bspk", &world, &spatial);
    defer compiled.deinit();
    // STAT and KEPT, read back.
    try testing.expectEqualStrings("port", compiled.profile_key());
    try testing.expectEqual(@as(usize, 1), compiled.status_lines.items.len);
    try testing.expect(world.is_kept(world.lookup_relation("Unlocked").?));

    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    var said = std.array_list.Managed(u8).init(testing.allocator);
    defer said.deinit();
    var lines: [16]SpeechLine = undefined;
    var ticks: usize = 0;
    while (dialogue_mod.view(&world) == null and ticks < 8) : (ticks += 1) {
        _ = try tick(&vm, &compiled);
        const count = speech_lines(&world, &vm, &lines);
        for (lines[0..count]) |sl| {
            var one: [256]u8 = undefined;
            try said.appendSlice(format_speech_line(&world, sl, &one));
        }
    }
    const hero = world.lookup_entity("Hero").?;
    const rel = struct {
        fn of(w: *World, name: []const u8) world_mod.RelationKind {
            return w.lookup_relation(name).?;
        }
    };
    // RNGE clamps `raise` (adjust) at 10; forget_any took every Holds(_, S1).
    try testing.expectEqual(@as(?u32, 10), world.get_property(hero, rel.of(&world, "Rep")));
    try testing.expectEqual(@as(?u32, 2), world.get_property(hero, rel.of(&world, "Mask")));
    try testing.expect(!world.has_fact(hero, rel.of(&world, "Holds"), world.lookup_entity("S1").?.to_int()));
    try testing.expect(!world.has_fact(world.lookup_entity("Pilot").?, rel.of(&world, "Holds"), world.lookup_entity("S1").?.to_int()));
    // pick_into drew the one weighted zone; the comparison held; format_signed printed -3.
    try testing.expectEqual(world.lookup_entity("Work").?.to_int(), world.get_property(hero, rel.of(&world, "Current")).?);
    try testing.expect(std.mem.indexOf(u8, said.items, "Mood -3, zone Work.") != null);
    // choice_prompt, query_nth from 1, and offer_choice_text in declaration order.
    const set = dialogue_mod.view(&world).?;
    try testing.expectEqualStrings("Case File", set.heading);
    try testing.expectEqualStrings("Which entry?", set.prompt);
    try testing.expectEqual(@as(usize, 2), set.count);
    try testing.expectEqualStrings("Read S 2", set.text(0));
    try testing.expectEqualStrings("Read S 10", set.text(1));
    try testing.expect((try vm.choose(1)).?.is_scripted());
    for (0..3) |_| _ = try tick(&vm, &compiled);
    try testing.expectEqual(world.lookup_entity("S10").?.to_int(), world.get_property(hero, rel.of(&world, "Picked")).?);
    // ask opened and takes the next typed line.
    try testing.expect(asking(&world));
    _ = try answer_ask(&vm, "Ada");
    for (0..2) |_| _ = try tick(&vm, &compiled);
    try testing.expect(!asking(&world));
    try testing.expect(world.get_property(hero, rel.of(&world, "Name")) != null);
}

test "1.14.0: compatibility fixture format-1-far.bspk loads past 64 KiB and runs its far forms" {
    const bytecode = @import("bytecode.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try load_fixture("tests/fixtures/compat/format-1-far.bspk", &world, &spatial);
    defer compiled.deinit();
    try testing.expect(compiled.chunk.code.items.len > bytecode.MAX_NEAR_BYTECODE_LEN);
    const hero = world.lookup_entity("Hero").?;
    var vm = try init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try start_script(&world, &spatial, &vm, &compiled);
    _ = try tick(&vm, &compiled);
    var buf: [128]u8 = undefined;
    var skipped = SpeechLog.init(&buf);
    skipped.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"Skipped.\"", skipped.message().?);
    _ = try vm.fire_cue(&compiled, "Go", hero, null, null);
    var ticks: usize = 0;
    while (dialogue_mod.view(&world) == null and ticks < 6) : (ticks += 1) _ = try tick(&vm, &compiled);
    const set = dialogue_mod.view(&world).?;
    try testing.expectEqual(@as(usize, 2), set.count);
    try testing.expectEqualStrings("Rest", set.text(0));
    try testing.expectEqualStrings("Walk 4 steps", set.text(1));
    try testing.expect((try vm.choose(1)).?.is_scripted());
    _ = try tick(&vm, &compiled);
    var buf2: [128]u8 = undefined;
    var walked = SpeechLog.init(&buf2);
    walked.collect(&world, &vm);
    try testing.expectEqualStrings("Hero: \"Walking.\"", walked.message().?);
}

test "P74-25 / D-378: me and self name the player in any slot, and engine verbs never act on them" {
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try @import("compiler.zig").compile_source(testing.allocator, &world, &spatial,
        \\scene Den:
        \\  cast: Hero, Oswin
        \\  props: Lamp
        \\  marks: Rug
        \\player Hero
        \\look Hero: "Tired eyes."
        \\relation Portable(thing)
        \\relation Hugged(who, whom)
        \\relation Asked(who, whom, topic)
        \\remember Portable(Hero)
        \\remember Portable(Lamp)
        \\command Hugs: "hug <thing>"
        \\on cue Hugs(who, whom):
        \\  remember Hugged(who, whom)
    );
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const lamp = world.lookup_entity("Lamp").?;
    var interp = command_mod.Interpreter{};
    var buf: [256]u8 = undefined;
    for ([_][]const u8{ "hug me", "hug self", "hug myself", "hug yourself" }) |line| {
        const got = interpret_command(&vm, &compiled, &interp, hero, line, &buf);
        try testing.expectEqual(hero, got.command.a.?);
    }
    // "it" stays the last thing named.
    _ = interpret_command(&vm, &compiled, &interp, hero, "hug lamp", &buf);
    _ = interpret_command(&vm, &compiled, &interp, hero, "hug me", &buf);
    try testing.expectEqual(lamp, interpret_command(&vm, &compiled, &interp, hero, "hug it", &buf).command.a.?);
    // The player's look line answers; the engine's own verbs do nothing to them.
    const look = try run_command(&vm, &compiled, &interp, hero, "look at me", &buf);
    try testing.expect(look.fired);
    _ = try tick(&vm, &compiled);
    var lines: [4]SpeechLine = undefined;
    try testing.expectEqual(@as(usize, 1), speech_lines(&world, &vm, &lines));
    try testing.expectEqualStrings("Tired eyes.", lines[0].text);
    for ([_][]const u8{ "take me", "drop me", "go to me", "put lamp on me", "sit on me", "smell me" }) |line| {
        const reply = try run_command(&vm, &compiled, &interp, hero, line, &buf);
        try testing.expect(!reply.fired and !reply.walking);
        try testing.expectEqualStrings("Nothing happens.", reply.text.?);
    }
    try testing.expect(!actor_holds(&world, hero, hero));
}
