//! The Word Foundry, the Phase 44 spellbook proof (P44-04, D-136).
//!
//! Maren finds an abandoned foundry and three clues. Each clue teaches two words and none names
//! a combination, so she works the grammar out from the words alone. Two triples resolve and one
//! refuses, which shows that a wrong guess leaves the crucible as it was. The script owns the
//! words, the clues, and the effects; this proof owns staging, the attempts, and the transcript.
const std = @import("std");
const bespoke = @import("bespoke");
const golden = @import("golden_digest.zig");
const art = @import("art.zig");
const host = bespoke.host;
const r = bespoke.display.renderer;
const spell = bespoke.spell;

pub const WORD_FOUNDRY_SCRIPT = @embedFile("scripts/word_foundry.bespoke");
/// The script compiled with its art by the build (D-232): the one form the proof, the browser
/// deck, and the render goldens load, since a script that names PNG files compiles only where
/// it can read them.
pub const PACKAGE = @embedFile("word_foundry_bspk");

/// Loads the packaged script into a fresh world and spatial system.
pub fn load(allocator: std.mem.Allocator, world: *bespoke.World, spatial: *bespoke.SpatialSystem) !bespoke.CompiledProgram {
    var stream: std.Io.Reader = .fixed(PACKAGE);
    return bespoke.load_package(allocator, &stream, world, spatial);
}

pub const Ids = struct {
    scene: bespoke.EntityId,
    maren: bespoke.EntityId,
    crucible: bespoke.EntityId,
    bellows: bespoke.EntityId,
    hearth: bespoke.EntityId,
    pattern_book: bespoke.EntityId,
    spark: bespoke.EntityId,
    forge: bespoke.EntityId,
    ember: bespoke.EntityId,
    water: bespoke.EntityId,
    bolt: bespoke.EntityId,
    ward: bespoke.EntityId,
    bench_wp: u16,
};

pub fn configure(world: *bespoke.World, spatial: *bespoke.SpatialSystem) !Ids {
    const scene = world.lookup_entity("TheWordFoundry").?;
    const ids = Ids{
        .scene = scene,
        .maren = world.lookup_entity("Maren").?,
        .crucible = world.lookup_entity("Crucible").?,
        .bellows = world.lookup_entity("Bellows").?,
        .hearth = world.lookup_entity("ColdHearth").?,
        .pattern_book = world.lookup_entity("PatternBook").?,
        .spark = world.lookup_entity("Spark").?,
        .forge = world.lookup_entity("Forge").?,
        .ember = world.lookup_entity("Ember").?,
        .water = world.lookup_entity("Water").?,
        .bolt = world.lookup_entity("Bolt").?,
        .ward = world.lookup_entity("Ward").?,
        .bench_wp = spatial.graph.find_waypoint_in_room(scene, "Bench").?,
    };
    try spatial.register_entity(ids.maren, ids.bench_wp, 10);
    return ids;
}

fn expect_true(value: bool, err: anyerror) !void {
    if (!value) return err;
}

fn name_of(world: *const bespoke.World, entity: bespoke.EntityId) []const u8 {
    return world.get_entity_name(entity) orelse "?";
}

fn refusal(outcome: spell.Outcome) ?spell.Refusal {
    return switch (outcome) {
        .refused => |why| why,
        .cast => null,
    };
}

/// One attempted triple: the words as the player chose them, then what the book made of them.
fn attempt(writer: anytype, world: *const bespoke.World, words: []const bespoke.EntityId, outcome: spell.Outcome) !void {
    try writer.writeAll("  -> ");
    for (words, 0..) |word, i| {
        if (i > 0) try writer.writeAll(" ");
        try writer.print("{s}", .{name_of(world, word)});
    }
    switch (outcome) {
        .cast => |resolved| try writer.print(": {s}.\n", .{name_of(world, resolved.entity)}),
        .refused => |why| try writer.print(": refused, {s}.\n", .{why.label()}),
    }
}

/// Deterministic proof: a refused cast before any word is learned, three clues that teach only
/// words, a triple the book does not hold, then the two spells the words allow.
pub fn run_headless(allocator: std.mem.Allocator, writer: anytype) !void {
    try writer.writeAll("===================================================================\n");
    try writer.writeAll("       BeSpoke Engine: The Word Foundry (Spell Vocabulary)         \n");
    try writer.writeAll("       (Discovery * Two Spells * One Refusal)                      \n");
    try writer.writeAll("===================================================================\n\n");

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
    try host.run_initial_statements(&world, &vm, &compiled);

    try writer.writeAll("[Empty hands] Maren tries the phrase she has not earned.\n");
    const before = world.fact_count();
    var outcome = try host.combine(&vm, &compiled, ids.maren, ids.forge, ids.ember, ids.bolt, ids.crucible);
    try attempt(writer, &world, &.{ ids.forge, ids.ember, ids.bolt }, outcome);
    try writer.print("     {d} facts before, {d} after.\n", .{ before, world.fact_count() });
    try expect_true(refusal(outcome) == .unlearned_power, error.CastWithoutWords);
    try expect_true(world.fact_count() == before, error.RefusalChangedState);

    try writer.writeAll("\n[Words] Three clues. None names a combination.\n");
    const clues = [_]struct { prop: bespoke.EntityId, label: []const u8, words: [2]bespoke.EntityId }{
        .{ .prop = ids.bellows, .label = "Bellows", .words = .{ ids.spark, ids.forge } },
        .{ .prop = ids.hearth, .label = "Cold Hearth", .words = .{ ids.ember, ids.water } },
        .{ .prop = ids.pattern_book, .label = "Pattern Book", .words = .{ ids.bolt, ids.ward } },
    };
    for (clues) |clue| {
        _ = try vm.fire_cue(&compiled, "LooksAt", ids.maren, clue.prop, null);
        _ = try host.tick(&vm, &compiled);
        var speech_buf: [256]u8 = undefined;
        if (host.speech_this_tick(&world, &vm, &speech_buf)) |line| try writer.print("  [ {d}] {s}\n", .{ world.current_tick, line });
        try writer.print("     {s}: knows {s} and {s}.\n", .{ clue.label, name_of(&world, clue.words[0]), name_of(&world, clue.words[1]) });
        for (clue.words) |word| try expect_true(spell.knows(&world, ids.maren, word), error.WordNotLearned);
    }

    try writer.writeAll("\n[Fizzle] Three known words that the book does not join.\n");
    const before_fizzle = world.fact_count();
    outcome = try host.combine(&vm, &compiled, ids.maren, ids.forge, ids.water, ids.bolt, ids.crucible);
    try attempt(writer, &world, &.{ ids.forge, ids.water, ids.bolt }, outcome);
    try writer.print("     {d} facts before, {d} after.\n", .{ before_fizzle, world.fact_count() });
    try expect_true(refusal(outcome) == .no_such_spell, error.FizzleResolved);
    try expect_true(world.fact_count() == before_fizzle, error.FizzleChangedState);
    _ = try host.tick(&vm, &compiled);
    try expect_true(!host.has_state(&world, ids.crucible, "Glowing"), error.FizzleLitTheCrucible);

    try writer.writeAll("\n[Kindle] Forge, ember, bolt.\n");
    outcome = try host.combine(&vm, &compiled, ids.maren, ids.forge, ids.ember, ids.bolt, ids.crucible);
    try attempt(writer, &world, &.{ ids.forge, ids.ember, ids.bolt }, outcome);
    _ = try host.tick(&vm, &compiled);
    var speech_buf: [256]u8 = undefined;
    if (host.speech_this_tick(&world, &vm, &speech_buf)) |line| try writer.print("  [ {d}] {s}\n", .{ world.current_tick, line });
    try expect_true(host.has_state(&world, ids.crucible, "Glowing"), error.KindleFailed);

    try writer.writeAll("\n[Quench] Spark, water, ward.\n");
    outcome = try host.combine(&vm, &compiled, ids.maren, ids.spark, ids.water, ids.ward, ids.crucible);
    try attempt(writer, &world, &.{ ids.spark, ids.water, ids.ward }, outcome);
    _ = try host.tick(&vm, &compiled);
    if (host.speech_this_tick(&world, &vm, &speech_buf)) |line| try writer.print("  [ {d}] {s}\n", .{ world.current_tick, line });
    try expect_true(host.has_state(&world, ids.crucible, "Tempered"), error.QuenchFailed);

    try writer.writeAll("\n===================================================================\n");
    try writer.writeAll("  VERIFICATION COMPLETE: two spells found by their words alone.  \n");
    try writer.writeAll("===================================================================\n\n");
    try golden.final_facts(allocator, writer, &world);
}

pub const INTRO = "Word Foundry: LOOK at Bellows, ColdHearth, and PatternBook to learn words, USE the Crucible, press [W] for Known words, or [Enter] and type 'combine <power> <element> <form>'.";

fn cue_for(verb: r.AdventureVerb) ?[]const u8 {
    return switch (verb) {
        .look_at => "LooksAt",
        .use_with, .pick_up => "Uses",
        .talk_to => "TalksTo",
        .walk => null,
    };
}

const Play = struct {
    world: *bespoke.World,
    vm: *bespoke.VM,
    compiled: *const bespoke.CompiledProgram,
    session: *host.Session,
    interp: *bespoke.command.Interpreter,
    window: *bespoke.display.DisplayWindow,
    maren: bespoke.EntityId,

    fn refresh_words(self: Play) void {
        host.command_words(self.vm, self.compiled, self.maren, &self.window.command_words);
    }

    fn advance(self: Play) !void {
        _ = try self.session.advance();
        var buf: [512]u8 = undefined;
        if (host.speech_this_tick(self.world, self.vm, &buf)) |line| self.window.set_cue_banner(line, 300);
        self.refresh_words();
    }

    fn act(self: Play, cue: []const u8, target: bespoke.EntityId) !void {
        var spell_buf: [192]u8 = undefined;
        if (try host.offer_spell_menu(self.vm, self.compiled, self.maren, cue, target, &spell_buf)) |menu| {
            switch (menu) {
                .reply => |t| self.window.set_cue_banner(t, 120),
                .cast => try self.advance(),
                .opened, .closed => {},
            }
            return;
        }
        _ = try self.vm.fire_cue(self.compiled, cue, self.maren, target, null);
        try self.advance();
    }

    fn handle(self: Play, action: r.UserAction) !void {
        const frame = self.session.frame();
        switch (action) {
            .walk_player => |wp| _ = try self.session.walk_player(wp),
            .interact_actor => |a| if (cue_for(a.verb)) |cue| {
                if (a.actor_index < frame.entity_count) try self.act(cue, frame.entities[a.actor_index].entity);
            },
            .interact_hotspot => |h| if (cue_for(h.verb)) |cue| {
                if (h.hotspot_index < frame.hotspot_count) try self.act(cue, frame.hotspots[h.hotspot_index].entity);
            },
            .examine_hotspot => |i| if (i < frame.hotspot_count) try self.act("LooksAt", frame.hotspots[i].entity),
            .dialogue_choice => |idx| {
                if (try self.session.choose_dialogue(idx)) |selection| {
                    if (!selection.is_scripted()) {
                        var spell_buf: [192]u8 = undefined;
                        if (try host.answer_spell_menu(self.vm, self.compiled, self.maren, selection, &spell_buf)) |menu| {
                            switch (menu) {
                                .cast => try self.advance(),
                                .reply => |t| self.window.set_cue_banner(t, 120),
                                .opened, .closed => {},
                            }
                        }
                    }
                }
            },
            .press_button => |index| {
                if (index < self.compiled.buttons.items.len) {
                    if (try host.press_button(self.vm, self.compiled, self.maren, index)) try self.advance();
                }
            },
            .typed_command => |t| {
                var buf: [160]u8 = undefined;
                const reply = try host.run_command(self.vm, self.compiled, self.interp, self.maren, t.buf[0..t.len], &buf);
                if (reply.text) |text| self.window.set_cue_banner(text, 240);
                if (reply.fired) try self.advance();
                self.refresh_words();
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

/// Native window proof. The Session supplies pause, save/load, scrub, rewind, and dialogue.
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
        if (world.lookup_entity("TheWordFoundry")) |sc| try vm.transition_to_scene(sc);
    }

    var window = try bespoke.display.DisplayWindow.init(io, "BeSpoke Engine - The Word Foundry", 1280, 720);
    defer window.deinit();
    window.set_theme(&art.theme);
    if (window.is_headless) return run_headless(allocator, stdout);
    try stdout.writeAll("\nThe Word Foundry: LOOK at Bellows, ColdHearth, and PatternBook to learn words; USE Crucible for the word menu; press [W] for Known words; press [Enter] and type 'combine forge ember bolt'.\n");
    try stdout.writeAll("Pause/save/load, single-step, scrub, rewind, debug, and console use the standard engine controls.\n\n");

    window.enable_command_bar(true);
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
    var interp = bespoke.command.Interpreter{};
    const p = Play{ .world = &world, .vm = &vm, .compiled = &compiled, .session = &session, .interp = &interp, .window = &window, .maren = maren };
    p.refresh_words();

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

test "P67-04: Word Foundry interactive session learns words, presses Known words, and combines spells" {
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
        if (world.lookup_entity("TheWordFoundry")) |sc| try vm.transition_to_scene(sc);
    }

    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&art.theme);
    window.enable_command_bar(true);
    bind_buttons(&compiled, &window);
    window.set_art(&compiled.art);

    var bridge = bespoke.DisplayBridge.init();
    bridge.set_status_hook(art.capture_status);
    bridge.set_active_character(maren);
    var session = try host.Session.init(allocator, &world, &spatial, &vm, &compiled, &bridge, &window);
    defer session.deinit();
    session.player = maren;
    var interp = bespoke.command.Interpreter{};
    const p = Play{ .world = &world, .vm = &vm, .compiled = &compiled, .session = &session, .interp = &interp, .window = &window, .maren = maren };
    p.refresh_words();

    // Learn all six words by examining the three clues, then press Known words (`Words`, button 0).
    for ([_][]const u8{ "Bellows", "ColdHearth", "PatternBook" }) |clue_name| {
        const idx = for (session.frame().hotspots[0..session.frame().hotspot_count], 0..) |hs, i| {
            if (std.mem.eql(u8, hs.get_name(), clue_name)) break i;
        } else return error.ClueNotFound;
        try p.handle(.{ .examine_hotspot = idx });
        session.refresh();
    }
    try p.handle(.{ .press_button = 0 });
    session.refresh();
    try std.testing.expect(std.mem.indexOf(u8, window.cue_banner_text[0..window.cue_banner_len], "knows 6 of 6 words") != null);

    var typed = r.UserAction{ .typed_command = .{ .buf = @splat(0), .len = 0 } };
    const cmd = "combine forge ember bolt";
    @memcpy(typed.typed_command.buf[0..cmd.len], cmd);
    typed.typed_command.len = cmd.len;
    try p.handle(typed);
    session.refresh();

    const crucible = world.lookup_entity("Crucible").?;
    try std.testing.expect(host.has_state(&world, crucible, "Glowing"));
    window.render_frame(session.frame(), true);
    try std.testing.expect(window.frame_hash() != null);
}
