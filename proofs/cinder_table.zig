//! The Cinder Table, the Phase 44 decision proof (P44-05, D-137).
//!
//! Three seats play four rounds of a trick game at a foundry table. Each seat knows only its own
//! four cards, and the engine offers a seat only the options it knows, so a hand is private
//! without a hidden-information rule. Every play is a scored decision: follow the led suit when
//! it is in hand, and lead a suit an opponent has shown to be void in once that is public. The
//! script owns the hands, the scoring lines, and the effects; this proof owns staging, the tick
//! loop, the checks, and the transcript.
const std = @import("std");
const bespoke = @import("bespoke");
const golden = @import("golden_digest.zig");
const art = @import("art.zig");
const host = bespoke.host;
const r = bespoke.display.renderer;
const decision = bespoke.decision;
const spell = bespoke.spell;
const ListWriter = bespoke.ListWriter;

/// Twelve cards: four rounds of three seats.
pub const TOTAL_PLAYS: usize = 12;

pub const CINDER_TABLE_SCRIPT = @embedFile("scripts/cinder_table.bespoke");
/// The script compiled with its art by the build (D-232): the one form the proof, the browser
/// deck, and the render goldens load, since a script that names PNG files compiles only where
/// it can read them.
pub const PACKAGE = @embedFile("cinder_table_bspk");

/// Loads the packaged script into a fresh world and spatial system.
pub fn load(allocator: std.mem.Allocator, world: *bespoke.World, spatial: *bespoke.SpatialSystem) !bespoke.CompiledProgram {
    var stream: std.Io.Reader = .fixed(PACKAGE);
    return bespoke.load_package(allocator, &stream, world, spatial);
}

pub const Ids = struct {
    scene: bespoke.EntityId,
    maren: bespoke.EntityId,
    ossic: bespoke.EntityId,
    ines: bespoke.EntityId,
    bench_wp: u16,
    /// One decision per seat, in turn order, so index 0 is Maren's.
    decisions: [3]bespoke.EntityId,
};

pub fn configure(world: *bespoke.World, spatial: *bespoke.SpatialSystem) !Ids {
    const scene = world.lookup_entity("TheCinderTable").?;
    const ids = Ids{
        .scene = scene,
        .maren = world.lookup_entity("Maren").?,
        .ossic = world.lookup_entity("Ossic").?,
        .ines = world.lookup_entity("Ines").?,
        .bench_wp = spatial.graph.find_waypoint_in_room(scene, "Bench").?,
        .decisions = .{
            world.lookup_entity("LeadMaren").?,
            world.lookup_entity("FollowOssic").?,
            world.lookup_entity("FollowInes").?,
        },
    };
    try spatial.register_entity(ids.maren, ids.bench_wp, 10);
    try spatial.register_entity(ids.ossic, ids.bench_wp, 10);
    try spatial.register_entity(ids.ines, ids.bench_wp, 10);
    return ids;
}

fn expect_true(value: bool, err: anyerror) !void {
    if (!value) return err;
}

fn name_of(world: *const bespoke.World, entity: bespoke.EntityId) []const u8 {
    return world.get_entity_name(entity) orelse "?";
}

fn option_of(decl: decision.Decision, entity: bespoke.EntityId) ?decision.Option {
    for (decl.options) |option| if (option.entity == entity) return option;
    return null;
}

const Play = struct {
    actor: bespoke.EntityId,
    option: bespoke.EntityId,
    score: i32,
};

const Run = struct {
    plays: [TOTAL_PLAYS]Play = undefined,
    len: usize = 0,
    rounds: usize = 0,
    /// The last option each seat chose, so a choice is reported once.
    last: [3]?bespoke.EntityId = .{ null, null, null },
};

/// Ticks the table until twelve cards are played, reporting each choice through `writer`. The
/// caller ticks once for the deal, so the first call reports whatever that tick decided.
fn play_game(
    world: *bespoke.World,
    vm: *bespoke.VM,
    compiled: *const bespoke.CompiledProgram,
    ids: Ids,
    writer: anytype,
    run: *Run,
) !void {
    var ticks: usize = 0;
    // A press is answered on the next tick, so it is made once until the round opens.
    var pressed = false;
    while (run.len < TOTAL_PLAYS and ticks < TOTAL_PLAYS * 6) : (ticks += 1) {
        // Each round waits for Next round (P50-21), the script's first button: press it
        // whenever Maren is to lead and no round is open.
        const turn = world.lookup_relation("Turn");
        const open = world.lookup_relation("RoundOpen");
        const waiting = if (turn) |t| world.has_fact(ids.maren, t, null) else false;
        const opened = if (open) |o| world.has_fact(world.lookup_entity("TheCinderTable").?, o, null) else false;
        if (opened) pressed = false;
        if (waiting and !opened and !pressed) {
            _ = try host.press_button(vm, compiled, ids.maren, 0);
            pressed = true;
        }
        if (ticks > 0) _ = try host.tick(vm, compiled);

        var speech_buf: [512]u8 = undefined;
        if (host.speech_this_tick(world, vm, &speech_buf)) |line|
            try writer.print("  [ {d}] {s}\n", .{ world.current_tick, line });

        for (ids.decisions, 0..) |entity, index| {
            const option = decision.chosen(world, entity) orelse continue;
            if (run.last[index]) |prior| if (prior == option) continue;
            const decl = &compiled.decisions.items[index].decision;
            const found = option_of(decl.*, option) orelse return error.UnknownOption;
            const score = decision.score_of(world, found);
            // The engine offers only what the seat knows, so a play from another hand would fail
            // here before the transcript could record it.
            try expect_true(spell.knows(world, decl.actor, option), error.PlayedACardItDidNotKnow);
            if (decl.actor == ids.maren) {
                run.rounds += 1;
                try writer.print("\n[Round {d}] Maren leads.\n", .{run.rounds});
            }
            try writer.print("  {s} plays {s} ({d}).\n", .{ name_of(world, decl.actor), name_of(world, option), score });
            run.last[index] = option;
            run.plays[run.len] = .{
                .actor = decl.actor,
                .option = option,
                .score = score,
            };
            run.len += 1;
        }
    }
}

fn run_headless_inner(allocator: std.mem.Allocator, writer: anytype) !void {
    var world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(allocator);
    defer spatial.deinit();
    var compiled = try load(allocator, &world, &spatial);
    defer compiled.deinit();
    const ids = try configure(&world, &spatial);
    var vm = bespoke.VM.init(allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.transition_to_scene(ids.scene);
    try vm.load_compiled_rules(&compiled);

    // The deal is the initializer's. Saving before it runs keeps the world a player would branch
    // from, and the restore below runs the same initializer again.
    var opening = std.array_list.Managed(u8).init(allocator);
    defer opening.deinit();
    var opening_writer = ListWriter.init(&opening);
    _ = try bespoke.write_save_state(allocator, &opening_writer.writer, &world, &spatial, &vm, .{ .description = "The Cinder Table deal" });

    // First pass: silent, and from the saved deal, so the replay is the whole table.
    var first = Run{};
    var sink = std.array_list.Managed(u8).init(allocator);
    defer sink.deinit();
    var sink_writer = ListWriter.init(&sink);
    try host.run_initial_statements(&world, &vm, &compiled);
    try play_game(&world, &vm, &compiled, ids, &sink_writer.writer, &first);
    try expect_true(first.len == TOTAL_PLAYS, error.TableNotFinished);

    // Second pass: restore the deal and report it.
    var restore_stream: std.Io.Reader = .fixed(opening.items);
    _ = try bespoke.read_save_state(allocator, &restore_stream, &world, &spatial, &vm);
    try expect_true(decision.chosen(&world, ids.decisions[0]) == null, error.RewindKeptChoice);
    try host.run_initial_statements(&world, &vm, &compiled);
    var second = Run{};

    try writer.writeAll("[Deal] Three seats, four cards each, and each seat knows only its own.\n");
    for (compiled.decisions.items) |decl| {
        try writer.print("  {s}:", .{name_of(&world, decl.decision.actor)});
        for (decl.decision.options) |option| {
            if (!spell.knows(&world, decl.decision.actor, option.entity)) continue;
            try writer.print(" {s}", .{name_of(&world, option.entity)});
        }
        try writer.writeAll("\n");
    }

    try play_game(&world, &vm, &compiled, ids, writer, &second);
    try expect_true(second.len == TOTAL_PLAYS, error.TableNotFinished);

    // The replayed table makes the same twelve choices, card for card and score for score.
    try expect_true(first.len == second.len, error.ReplayShortened);
    for (first.plays[0..first.len], second.plays[0..second.len]) |a, b| {
        try expect_true(a.actor == b.actor and a.option == b.option and a.score == b.score, error.ReplayDiverged);
    }

    // Every seat played four cards, and the discard is public knowledge.
    var played = [3]usize{ 0, 0, 0 };
    for (second.plays[0..second.len]) |play| {
        if (play.actor == ids.maren) played[0] += 1;
        if (play.actor == ids.ossic) played[1] += 1;
        if (play.actor == ids.ines) played[2] += 1;
    }
    try expect_true(played[0] == 4 and played[1] == 4 and played[2] == 4, error.SeatSkipped);
    const void_rel = world.lookup_relation("Void") orelse return error.NoVoidFact;
    try expect_true(world.has_fact(ids.ossic, void_rel, world.lookup_entity("Cinder").?.to_int()), error.DiscardUnrecorded);

    // The inference is the point: Ossic's discard raises the lead Maren already held from five
    // points to ten, and that is why the second cinder comes out in round three.
    var before_void: ?i32 = null;
    var after_void: ?i32 = null;
    for (second.plays[0..second.len]) |play| {
        if (play.actor != ids.maren) continue;
        if (play.option == world.lookup_entity("CinderOne").?) before_void = play.score;
        if (play.option == world.lookup_entity("CinderTwo").?) after_void = play.score;
    }
    try expect_true(before_void != null and after_void != null, error.CinderNotLed);
    try expect_true(after_void.? > before_void.?, error.InferenceDidNotRaiseTheScore);

    try writer.writeAll("\n[Rewind] The same deal replayed makes the same twelve plays.\n");
    try writer.print("     Ossic is void in cinder after round two; Maren's cinder lead rises from {d} to {d}.\n", .{ before_void.?, after_void.? });
    try writer.writeAll("\n===================================================================\n");
    try writer.writeAll("  VERIFICATION COMPLETE: private hands, scored plays, one inference.\n");
    try writer.writeAll("===================================================================\n\n");
    try golden.final_facts(allocator, writer, &world);
}

pub fn run_headless(allocator: std.mem.Allocator, writer: anytype) !void {
    try writer.writeAll("===================================================================\n");
    try writer.writeAll("       BeSpoke Engine: The Cinder Table (Private Hands)\n");
    try writer.writeAll("       (Four Rounds * Scored Plays * One Inference)\n");
    try writer.writeAll("===================================================================\n\n");
    try run_headless_inner(allocator, writer);
}

pub const INTRO = "Cinder Table: three seats play four rounds from private hands. Press Next round [G] to deal each round, or [Space]/[N] to pause and step.";

const Interactive = struct {
    world: *bespoke.World,
    vm: *bespoke.VM,
    compiled: *const bespoke.CompiledProgram,
    session: *host.Session,
    window: *bespoke.display.DisplayWindow,
    maren: bespoke.EntityId,

    fn advance(self: Interactive) !void {
        _ = try self.session.advance();
        var buf: [512]u8 = undefined;
        if (host.speech_this_tick(self.world, self.vm, &buf)) |line| self.window.set_cue_banner(line, 300);
    }

    fn handle(self: Interactive, action: r.UserAction) !void {
        const frame = self.session.frame();
        switch (action) {
            .walk_player => |wp| _ = try self.session.walk_player(wp),
            .press_button => |index| {
                if (index < self.compiled.buttons.items.len) {
                    if (try host.press_button(self.vm, self.compiled, self.maren, index)) try self.advance();
                }
            },
            .examine_hotspot => |i| if (i < frame.hotspot_count) {
                _ = try self.vm.fire_cue(self.compiled, "LooksAt", self.maren, frame.hotspots[i].entity, null);
                try self.advance();
            },
            .interact_hotspot => |h| if (h.hotspot_index < frame.hotspot_count) {
                const cue = switch (h.verb) {
                    .look_at => "LooksAt",
                    .use_with, .pick_up => "Uses",
                    .talk_to => "TalksTo",
                    .walk => return,
                };
                _ = try self.vm.fire_cue(self.compiled, cue, self.maren, frame.hotspots[h.hotspot_index].entity, null);
                try self.advance();
            },
            else => {},
        }
    }
};

fn bind_buttons(compiled: *const bespoke.CompiledProgram, window: *bespoke.display.DisplayWindow) void {
    var button_keys: [bespoke.command.MAX_BUTTONS]u8 = undefined;
    for (compiled.buttons.items, 0..) |b, i| button_keys[i] = b.key;
    window.set_button_keys(button_keys[0..compiled.buttons.items.len]);
}

/// Native window proof. Press Next round [G] to deal each round and watch the seats play.
pub fn run_interactive(allocator: std.mem.Allocator, io: std.Io, stdout: anytype) !void {
    var world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(allocator);
    defer spatial.deinit();
    var compiled = try load(allocator, &world, &spatial);
    defer compiled.deinit();
    var vm = try host.init_vm(allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    try host.initialize_subsystems(&world, &compiled);
    const maren = try host.start_script(&world, &spatial, &vm, &compiled);
    if (vm.current_scene == null) {
        if (world.lookup_entity("TheCinderTable")) |sc| try vm.transition_to_scene(sc);
    }

    var window = try bespoke.display.DisplayWindow.init(io, "BeSpoke Engine - The Cinder Table", 1280, 720);
    defer window.deinit();
    window.set_theme(&art.theme);
    if (window.is_headless) return run_headless(allocator, stdout);
    try stdout.writeAll("\nThe Cinder Table: press [G] (Next round) to deal each round; LOOK at TallyBoard to inspect plays.\n");
    try stdout.writeAll("Pause/save/load, single-step, scrub, rewind, debug, and console use the standard engine controls.\n\n");

    bind_buttons(&compiled, &window);
    window.set_art(&compiled.art);

    var bridge = bespoke.DisplayBridge.init();
    bridge.set_status_hook(art.capture_status);
    bridge.attach_audio_bridge(window.audio_bridge);
    bridge.set_active_character(maren);
    var session = try host.Session.init(allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = maren;
    window.set_cue_banner(INTRO, 300);
    const p = Interactive{ .world = &world, .vm = &vm, .compiled = &compiled, .session = &session, .window = &window, .maren = maren };

    while (true) {
        const action = window.poll_events(session.frame());
        if (action == .quit) break;
        if (!(try session.handle_common(action))) try p.handle(action);
        if (action != .none and action != .step_tick and action != .toggle_pause) session.refresh();
        if (session.tick_due()) try p.advance();
        session.render();
        r.c.SDL_Delay(16);
    }
}

test "P67-04: Cinder Table interactive session deals rounds via Next round button and renders" {
    const allocator = std.testing.allocator;
    var world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(allocator);
    defer spatial.deinit();
    var compiled = try load(allocator, &world, &spatial);
    defer compiled.deinit();
    var vm = try host.init_vm(allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    try host.initialize_subsystems(&world, &compiled);
    const maren = try host.start_script(&world, &spatial, &vm, &compiled);
    if (vm.current_scene == null) {
        if (world.lookup_entity("TheCinderTable")) |sc| try vm.transition_to_scene(sc);
    }

    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&art.theme);
    bind_buttons(&compiled, &window);
    window.set_art(&compiled.art);

    var bridge = bespoke.DisplayBridge.init();
    bridge.set_status_hook(art.capture_status);
    bridge.set_active_character(maren);
    var session = try host.Session.init(allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = maren;
    const p = Interactive{ .world = &world, .vm = &vm, .compiled = &compiled, .session = &session, .window = &window, .maren = maren };

    // Initial tick runs deal statements, then button 0 (`Next round`, key G) opens round 1.
    try p.advance();
    try p.handle(.{ .press_button = 0 });
    var step: usize = 0;
    const played_rel = world.lookup_relation("Played").?;
    while (world.find_first(null, played_rel, null) == null and step < 6) : (step += 1) {
        try p.advance();
    }
    try std.testing.expect(world.find_first(null, played_rel, null) != null);
    session.refresh();
    window.render_frame(session.frame(), true);
    try std.testing.expect(window.frame_hash() != null);
}
