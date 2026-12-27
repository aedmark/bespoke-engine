//! Native tests for Signal 47: the walkthrough reaches the harmonic split ending and says what
//! golden.txt holds, and each `if` / `else` that once ran both branches (D-336) says one line.
//! `zig build test` runs these from the repository root; `-Dupdate-goldens` rewrites golden.txt.
const std = @import("std");
const bespoke = @import("bespoke");
const options = @import("signal_47_options");
const testing = std.testing;

const ROOT = "scenarios/signal_47";
const SCRIPT_PATH = ROOT ++ "/main.bespoke";
const WALKTHROUGH_PATH = ROOT ++ "/walkthrough.txt";
const GOLDEN_NAME = "golden.txt";
/// Each single-channel ending, from the walkthrough's state at `loop tape`.
const ENDING_TICKS = 40;
/// The walkthrough's ending says its last line by then; the clock runs on to show nothing follows.
const LAST_TICK = 340;

const Game = struct {
    source: []u8,
    world: bespoke.World,
    spatial: bespoke.SpatialSystem,
    compiled: bespoke.CompiledProgram,
    vm: bespoke.VM,
    interp: bespoke.command.Interpreter = .{},
    actor: bespoke.EntityId = .none,
    /// Host ticks run, as the stock runner counts them: the real world's clock stands still while
    /// a branch world (the tape loop) runs, so walkthrough times count these instead (D-235).
    ticks: u64 = 0,
    /// Everything said since the last `clear`, one `Speaker: text` line each.
    said: std.ArrayListUnmanaged(u8) = .empty,

    fn init(self: *Game) !void {
        self.* = .{ .source = undefined, .world = undefined, .spatial = undefined, .compiled = undefined, .vm = undefined };
        self.source = try std.Io.Dir.cwd().readFileAlloc(testing.io, SCRIPT_PATH, testing.allocator, .limited(1 << 20));
        errdefer testing.allocator.free(self.source);
        self.world = try bespoke.World.init(testing.allocator, bespoke.world.DEFAULT_ARENA_SIZE);
        errdefer self.world.deinit();
        self.spatial = bespoke.SpatialSystem.init(testing.allocator);
        errdefer self.spatial.deinit();
        // Includes and art resolve from the game's folder, as `bespoke init --root .` makes them.
        var files = bespoke.runner.ScriptFiles.for_root(testing.io, ROOT);
        // `-Dforce-far` (P74-04, D-355): the walkthrough goldens hold for far bytecode too.
        bespoke.compiler.force_far = options.force_far;
        defer bespoke.compiler.force_far = false;
        self.compiled = try bespoke.compiler.compile_source_with(testing.allocator, &self.world, &self.spatial, self.source, files.source());
        errdefer self.compiled.deinit();
        self.vm = try bespoke.host.init_vm(testing.allocator, &self.world, &self.spatial, &self.compiled);
        errdefer self.vm.deinit();
        try bespoke.host.initialize_subsystems(&self.world, &self.compiled);
        self.actor = try bespoke.host.start_script(&self.world, &self.spatial, &self.vm, &self.compiled);
    }

    fn deinit(self: *Game) void {
        self.said.deinit(testing.allocator);
        self.vm.deinit();
        self.compiled.deinit();
        self.spatial.deinit();
        self.world.deinit();
        testing.allocator.free(self.source);
    }

    fn tick(self: *Game) !void {
        // Both hosts stop the clock at `game over` (D-351, D-390), so nothing may count on a later
        // tick; the walkthrough's own count still runs on.
        if (bespoke.host.game_over(&self.world)) {
            self.ticks += 1;
            return;
        }
        _ = try bespoke.host.tick(&self.vm, &self.compiled);
        self.ticks += 1;
        _ = try bespoke.host.follow_transition(&self.vm, &self.spatial, self.actor);
        var lines: [32]bespoke.host.SpeechLine = undefined;
        const n = bespoke.host.speech_lines(&self.world, &self.vm, &lines);
        for (lines[0..n]) |line| try self.note("{s}: {s}\n", .{ line.speaker, line.text });
    }

    fn run(self: *Game, ticks: usize) !void {
        for (0..ticks) |_| try self.tick();
    }

    fn note(self: *Game, comptime fmt: []const u8, args: anytype) !void {
        try self.said.print(testing.allocator, fmt, args);
    }

    fn clear(self: *Game) void {
        self.said.clearRetainingCapacity();
    }

    /// Types a line as the player does; the cue it fires runs on the next ticks.
    fn command(self: *Game, line: []const u8) !void {
        try self.note("> {s}\n", .{line});
        var buf: [256]u8 = undefined;
        const reply = try bespoke.host.run_command(&self.vm, &self.compiled, &self.interp, self.actor, line, &buf);
        if (reply.text) |text| try self.note("< {s}\n", .{text});
    }

    /// Fires a cue for the Operator, as a click or a crew portrait does, and lets it play out.
    fn act(self: *Game, cue: []const u8, a: []const u8, b: ?[]const u8) !void {
        const target_b = if (b) |name| self.entity(name) else null;
        _ = try self.vm.fire_cue(&self.compiled, cue, self.actor, self.entity(a), target_b);
        try self.run(4);
    }

    fn entity(self: *const Game, name: []const u8) bespoke.EntityId {
        return self.world.lookup_entity(name).?;
    }

    fn heard(self: *const Game, needle: []const u8) bool {
        return std.mem.indexOf(u8, self.said.items, needle) != null;
    }

    fn holds(self: *const Game, relation: []const u8, subject: []const u8, object: ?[]const u8) bool {
        const rel = self.world.lookup_relation(relation) orelse return false;
        const subj = self.world.lookup_entity(subject) orelse return false;
        const obj: ?u32 = if (object) |o| (self.world.lookup_entity(o) orelse return false).to_int() else null;
        return self.world.find_first(subj, rel, obj) != null;
    }

    /// Plays the walkthrough's lines in order, each when the clock reaches its tick.
    fn play(self: *Game, last_tick: u64) !void {
        const text = try std.Io.Dir.cwd().readFileAlloc(testing.io, WALKTHROUGH_PATH, testing.allocator, .limited(1 << 16));
        defer testing.allocator.free(text);
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            const space = std.mem.indexOfScalar(u8, line, ' ') orelse return error.BadWalkthroughLine;
            const due = try std.fmt.parseInt(u64, line[0..space], 10);
            while (self.ticks < due) try self.tick();
            try self.command(line[space + 1 ..]);
        }
        while (self.ticks < last_tick) try self.tick();
    }
};

test "Signal 47: the walkthrough reaches the harmonic split and says what golden.txt holds" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try game.play(LAST_TICK);
    try testing.expect(game.holds("ActOneComplete", "Operator", null));
    try testing.expect(game.holds("ActTwoComplete", "Operator", null));
    try testing.expect(game.holds("ActThreeComplete", "Operator", null));
    try testing.expect(game.holds("LoopCollapsed", "Operator", null));
    try testing.expect(game.holds("EndingSplit", "Operator", null));
    try testing.expect(!game.heard("< I don't know"));
    try expect_over_on_the_finale(&game);

    try expect_golden(&game, GOLDEN_NAME);
}

/// The world's clock stops at `game over` (D-351), so the finale, its key change, and its colours
/// must have arrived by then (D-391); a score still waiting for a mark would never leave.
fn expect_over_on_the_finale(game: *const Game) !void {
    try testing.expect(bespoke.host.game_over(&game.world));
    const sounding = bespoke.music_clock.sounding(&game.world).?;
    try testing.expectEqualStrings("FinalBroadcast", game.world.get_entity_name(sounding).?);
    try testing.expect(game.holds("Palette", "AuroraPeak", null));
    if (game.holds("EndingSplit", "Operator", null)) {
        const music = game.world.lookup_entity("Music").?;
        const fades = bespoke.music_clock.read_fades(&game.world, music);
        try testing.expectEqual(@as(i32, 2000), fades[@intFromEnum(bespoke.mml.FadeParam.transpose)].at);
    }
}

/// Compares everything said with a golden in the game's folder. A mismatch writes the run beside
/// it as `<name>.actual.txt`; `-Dupdate-goldens` rewrites the golden instead.
fn expect_golden(game: *const Game, comptime name: []const u8) !void {
    var dir = try std.Io.Dir.cwd().openDir(testing.io, ROOT, .{});
    defer dir.close(testing.io);
    if (options.update_goldens) {
        try dir.writeFile(testing.io, .{ .sub_path = name, .data = game.said.items });
        return;
    }
    const actual = comptime name[0 .. name.len - ".txt".len] ++ ".actual.txt";
    const want = dir.readFileAlloc(testing.io, name, testing.allocator, .limited(1 << 20)) catch |err| {
        std.debug.print("{s}/{s} unreadable ({s}); run `zig build test-signal-47 -Dupdate-goldens`\n", .{ ROOT, name, @errorName(err) });
        return err;
    };
    defer testing.allocator.free(want);
    if (!std.mem.eql(u8, want, game.said.items)) {
        try dir.writeFile(testing.io, .{ .sub_path = actual, .data = game.said.items });
        std.debug.print("Signal 47's transcript differs from {s}/{s}; this run is in {s}/{s}. Rewrite with -Dupdate-goldens only for an intended change.\n", .{ ROOT, name, ROOT, actual });
        return error.TestUnexpectedResult;
    }
}

test "D-336: taking the fuse from the open locker does not also call it empty" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try game.run(4);
    try game.act("Uses", "SteelLocker", null);
    try game.run(10);
    try testing.expect(game.heard("You open the Emergency Locker"));
    game.clear();
    try game.act("Uses", "SteelLocker", null);
    try game.run(10);
    try testing.expect(game.heard("You take the 30-amp Spare Fuse"));
    try testing.expect(!game.heard("open and empty"));
    game.clear();
    try game.act("Uses", "SteelLocker", null);
    try game.run(10);
    try testing.expect(game.heard("open and empty"));
}

/// Plays the walkthrough up to, not including, the line `stop_before`, so a test starts where
/// the story has put the Operator.
fn play_until(game: *Game, stop_before: []const u8) !void {
    const text = try std.Io.Dir.cwd().readFileAlloc(testing.io, WALKTHROUGH_PATH, testing.allocator, .limited(1 << 16));
    defer testing.allocator.free(text);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        const space = std.mem.indexOfScalar(u8, line, ' ') orelse return error.BadWalkthroughLine;
        if (std.mem.eql(u8, line[space + 1 ..], stop_before)) return;
        const due = try std.fmt.parseInt(u64, line[0..space], 10);
        while (game.ticks < due) try game.tick();
        try game.command(line[space + 1 ..]);
    }
    return error.WalkthroughLineMissing;
}

test "D-336: slotting the fuse, by hand or by Maren, does not also ask for it" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try play_until(&game, "use fuse on breaker");
    try game.run(10);
    game.clear();
    try game.act("UsesOn", "SpareFuse", "BreakerPanel");
    try testing.expect(game.heard("You slot the Spare Fuse"));
    try testing.expect(!game.heard("pick up the Spare Fuse"));

    var by_maren: Game = undefined;
    try by_maren.init();
    defer by_maren.deinit();
    try play_until(&by_maren, "use fuse on breaker");
    try by_maren.run(10);
    by_maren.clear();
    try by_maren.act("Uses", "Maren", "BreakerPanel");
    try testing.expect(by_maren.heard("seats the ceramic fuse"));
    try testing.expect(!by_maren.heard("teleporting fuses"));
    try testing.expect(by_maren.holds("PowerStable", "RelayHall", null));
}

test "D-336: the terminal gives the code, then verifies it on the next use" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try play_until(&game, "read logbook");
    try game.run(10);
    game.clear();
    try game.act("Uses", "SpineTerminal", null);
    try testing.expect(game.heard("HANDSHAKE MISSING"));
    try testing.expect(!game.heard("CODE 4719 VERIFIED"));
    game.clear();
    try game.act("Uses", "SpineTerminal", null);
    try testing.expect(game.heard("CODE 4719 VERIFIED"));
    try testing.expect(game.holds("CalibrationCleared", "Spine47", null));
}

test "D-336: the first calibration locks the band without also calling it held" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try play_until(&game, "tune transceiver");
    try game.run(10);
    game.clear();
    try game.act("Calibrates", "Transceiver", null);
    try testing.expect(game.heard("ACT I LOCK CONFIRMED"));
    try testing.expect(!game.heard("CALIBRATION HELD"));
    game.clear();
    try game.act("Calibrates", "Transceiver", null);
    try testing.expect(game.heard("CALIBRATION HELD"));
}

/// Plays to the end of Act III, broadcasts one channel, and checks what follows against its golden.
fn single_ending(comptime channel: []const u8, comptime ending: []const u8, comptime golden: []const u8) !void {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try play_until(&game, "loop tape");
    try game.run(10);
    try testing.expect(game.holds("ActThreeComplete", "Operator", null));
    game.clear();
    try game.command("broadcast " ++ channel);
    try game.run(ENDING_TICKS);
    try testing.expect(game.holds(ending, "Operator", null));
    try testing.expect(game.holds("BroadcastSent", "Operator", null));
    inline for (.{ "EndingMedevac", "EndingOakhaven", "EndingStation46", "EndingSplit" }) |other| {
        if (!std.mem.eql(u8, other, ending)) try testing.expect(!game.holds(other, "Operator", null));
    }
    try expect_over_on_the_finale(&game);
    // The game is over: a second broadcast and the tape loop both get the ending's prompt.
    try game.command("broadcast split");
    try game.run(4);
    try game.command("loop tape");
    try game.run(4);
    try expect_golden(&game, golden);
}

test "Signal 47: broadcasting Medevac ends the game on ending 1 and says what golden_medevac.txt holds" {
    try single_ending("medevac", "EndingMedevac", "golden_medevac.txt");
}

test "Signal 47: broadcasting Oakhaven ends the game on ending 2 and says what golden_oakhaven.txt holds" {
    try single_ending("oakhaven", "EndingOakhaven", "golden_oakhaven.txt");
}

test "Signal 47: broadcasting Station 46 ends the game on ending 3 and says what golden_station46.txt holds" {
    try single_ending("station 46", "EndingStation46", "golden_station46.txt");
}

test "Signal 47: the harmonic split refuses without the collapsed loop and every channel's telemetry" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try play_until(&game, "loop tape");
    try game.run(10);
    game.clear();
    try game.command("broadcast split");
    try game.run(4);
    try testing.expect(game.heard("HARMONIC SPLIT REFUSED"));
    try testing.expect(!game.holds("BroadcastSent", "Operator", null));

    // Test one channel only, collapse the loop, and the split names the first one missing.
    try game.command("loop tape");
    try game.run(10);
    try game.command("test medevac");
    try game.run(10);
    try game.command("close loop");
    try game.run(20);
    try testing.expect(game.holds("LoopCollapsed", "Operator", null));
    game.clear();
    try game.command("broadcast split");
    try game.run(4);
    try testing.expect(game.heard("MISSING Oakhaven PHASE TELEMETRY"));
    try testing.expect(!game.holds("BroadcastSent", "Operator", null));
    // A single channel still goes out after the failed split.
    try game.command("broadcast oakhaven");
    try game.run(10);
    try testing.expect(game.holds("EndingOakhaven", "Operator", null));
}

test "Signal 47: a tape loop left open tears at 120 ticks and can be threaded again" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try play_until(&game, "loop tape");
    try game.run(10);
    try game.command("loop tape");
    try game.run(10);
    try testing.expect(game.holds("TapeLoopActive", "Operator", null));
    game.clear();
    try game.run(130);
    try testing.expect(game.heard("TORE AT 120 TICKS"));
    try testing.expect(!game.holds("TapeLoopActive", "Operator", null));
    try testing.expect(!game.holds("LoopCollapsed", "Operator", null));
    game.clear();
    try game.command("loop tape");
    try game.run(10);
    try testing.expect(game.heard("BRANCH WORLD TapeLoop OPENED"));
}

test "D-338: the Observation Deck's look reads the locker and Act I, word for word" {
    const Want = struct {
        fn look(game: *Game, view: []const u8, locker: []const u8) !void {
            game.clear();
            try game.command("look");
            try game.run(4);
            var line1: [256]u8 = undefined;
            var line2: [160]u8 = undefined;
            const a = try std.fmt.bufPrint(&line1, "Operator: Observation Deck. {s} East leads to Relay Hall.\n", .{view});
            const b = try std.fmt.bufPrint(&line2, "Operator: Hotspots here: Aurora Window, Barometer Scope, Emergency Locker ({s}), Relay Hall Door.\n", .{locker});
            if (!game.heard(a) or !game.heard(b)) std.debug.print("said:\n{s}\n", .{game.said.items});
            try testing.expect(game.heard(a));
            try testing.expect(game.heard(b));
        }
    };
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try game.run(4);
    try Want.look(&game, "Snow scratches the frost glass beside a glowing barometer scope and a latched steel Emergency Locker.", "closed");
    try game.act("Uses", "SteelLocker", null);
    try game.run(10);
    try Want.look(&game, "Aurora curtains sweep past the barometer scope, and the open locker reveals a Spare Fuse.", "open: Spare Fuse");
    try game.act("Uses", "SteelLocker", null);
    try game.run(10);
    try Want.look(&game, "Aurora curtains sweep past the barometer scope; the steel Emergency Locker stands open and empty.", "open, empty");

    // After Act I, back on the deck.
    var later: Game = undefined;
    try later.init();
    defer later.deinit();
    try play_until(&later, "fill valve");
    try later.run(10);
    try testing.expect(later.holds("ActOneComplete", "Operator", null));
    for ([_][]const u8{ "west", "north", "west" }) |way| {
        try later.command(way);
        try later.run(12);
    }
    try Want.look(&later, "Through the frost glass, Signal 47 holds a narrow aurora lock.", "open, empty");
}

// Stage clicks (P73-02): the browser runtime the page runs, driven through its own pointer
// handler. The page embeds a package built from these scripts with `--root .`; this test builds
// the same package at run time and loads it as the Studio's play window does.

const wasm = bespoke.wasm;

/// The package the stage deck loads. Built once per stage test before the runtime starts.
var stage_package: []const u8 = &.{};

fn load_stage(rt: *wasm.WasmRuntime) anyerror!void {
    try rt.load_package_bytes(stage_package);
}

/// The deck the page builds: `bespoke init`'s web root, a script deck with the command bar.
const stage_decks = [_]wasm.Deck{.{ .title = "signal_47", .load = load_stage, .command_bar = true }};

const Stage = struct {
    rt: *wasm.WasmRuntime,
    package: std.ArrayListUnmanaged(u8) = .empty,
    /// Everything said, and every banner the stage showed, since the last `clear`.
    said: std.ArrayListUnmanaged(u8) = .empty,

    fn init(self: *Stage) !void {
        self.* = .{ .rt = undefined };
        const source = try std.Io.Dir.cwd().readFileAlloc(testing.io, SCRIPT_PATH, testing.allocator, .limited(1 << 20));
        defer testing.allocator.free(source);
        var world = try bespoke.World.init(testing.allocator, bespoke.world.DEFAULT_ARENA_SIZE);
        defer world.deinit();
        var spatial = bespoke.SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var files = bespoke.runner.ScriptFiles.for_root(testing.io, ROOT);
        var compiled = try bespoke.compiler.compile_source_with(testing.allocator, &world, &spatial, source, files.source());
        defer compiled.deinit();
        var bytes = std.array_list.Managed(u8).init(testing.allocator);
        defer bytes.deinit();
        var lw = bespoke.ListWriter.init(&bytes);
        try bespoke.save_package(testing.allocator, &lw.writer, &compiled, &world, &spatial);
        try self.package.appendSlice(testing.allocator, bytes.items);
        stage_package = self.package.items;

        self.rt = try testing.allocator.create(wasm.WasmRuntime);
        errdefer testing.allocator.destroy(self.rt);
        self.rt.* = try wasm.WasmRuntime.init(testing.allocator, &stage_decks, 0);
    }

    fn deinit(self: *Stage) void {
        self.rt.deinit();
        testing.allocator.destroy(self.rt);
        self.package.deinit(testing.allocator);
        self.said.deinit(testing.allocator);
        stage_package = &.{};
    }

    /// Notes this tick's speech and the banner. The stage's own log keeps only three lines, so
    /// the test reads speech from the world after each step, as the native harness does.
    fn listen(self: *Stage) !void {
        var lines: [32]bespoke.host.SpeechLine = undefined;
        const n = bespoke.host.speech_lines(&self.rt.world, &self.rt.vm, &lines);
        for (lines[0..n]) |line| try self.said.print(testing.allocator, "{s}: {s}\n", .{ line.speaker, line.text });
        try self.said.print(testing.allocator, "| {s}\n", .{self.rt.get_banner()});
    }

    fn run(self: *Stage, ticks: usize) !void {
        for (0..ticks) |_| {
            try self.rt.step_tick();
            // The page draws 60 frames a second with the animation clock at the frames shown
            // (D-152); fades and the camera's glide run on those draws, so a test draws too,
            // three times a tick to keep a debug build quick.
            for (0..3) |_| {
                self.rt.window.animation_clock += 20;
                self.rt.render_frame();
            }
            try self.listen();
        }
    }

    /// A click where a player can: on the canvas, so a prop off the camera's view must be
    /// scrolled to first.
    fn click(self: *Stage, x: i32, y: i32) !wasm.BrowserActionTag {
        if (x < 0 or x >= wasm.CANVAS_WIDTH or y < 0 or y >= wasm.CANVAS_HEIGHT) return error.OffCanvas;
        const tag = try self.rt.dispatch_event(.{ .kind = .pointer_down, .x = x, .y = y });
        try self.listen();
        return tag;
    }

    /// Clicks a verb on the verb bar, stock or custom, where the window draws it.
    fn verb(self: *Stage, slot: i32) !void {
        const y = bespoke.display.renderer.bar_band_top(wasm.CANVAS_HEIGHT) + 10;
        const tag = try self.click(20 + slot * (68 + 6) + 34, y);
        try testing.expectEqual(wasm.BrowserActionTag.verb_changed, tag);
    }

    /// Clicks a person or prop where the stage draws it, then lets the walk to it and its
    /// answer play out.
    fn at(self: *Stage, name: []const u8, ticks: usize) !wasm.BrowserActionTag {
        const id = self.rt.world.lookup_entity(name).?;
        const proj = self.rt.projection();
        const pt = blk: {
            for (self.rt.spatial.hotspots.items) |hs| {
                if (hs.entity != id) continue;
                try testing.expect(proj.shows(hs.room));
                break :blk proj.point(hs.pos.x, hs.pos.y);
            }
            var slots: [wasm.WasmRuntime.MAX_ACTOR_SLOTS]wasm.WasmRuntime.ActorSlot = undefined;
            for (slots[0..self.rt.actor_slots(proj, &slots)]) |slot| {
                if (slot.entity == id) break :blk wasm.CanvasPoint{ .x = slot.x, .y = slot.y - 20 };
            }
            return error.NotOnStage;
        };
        const tag = try self.click(pt.x, pt.y);
        try self.run(ticks);
        return tag;
    }

    /// Clicks a floor mark where the stage draws it, then lets the walk play out.
    fn mark(self: *Stage, name: []const u8, ticks: usize) !wasm.BrowserActionTag {
        const proj = self.rt.projection();
        for (self.rt.spatial.graph.waypoints.items) |wp| {
            if (!std.mem.eql(u8, wp.name, name) or !proj.shows(wp.room)) continue;
            const pt = proj.point(wp.pos.x, wp.pos.y);
            const tag = try self.click(pt.x, pt.y);
            try self.run(ticks);
            return tag;
        }
        return error.NotOnStage;
    }

    /// WALKs along the floor toward a mark the camera does not show yet, as a player does, until
    /// it is on the canvas.
    fn scroll_to(self: *Stage, name: []const u8) !void {
        for (0..8) |_| {
            const proj = self.rt.projection();
            const wp = for (self.rt.spatial.graph.waypoints.items) |wp| {
                if (std.mem.eql(u8, wp.name, name) and proj.shows(wp.room)) break wp;
            } else return error.NotOnStage;
            const pt = proj.point(wp.pos.x, wp.pos.y);
            if (pt.x >= 0 and pt.x < wasm.CANVAS_WIDTH) return;
            _ = try self.click(if (pt.x < 0) 60 else wasm.CANVAS_WIDTH - 60, pt.y);
            try self.run(15);
        }
        return error.CameraDidNotFollow;
    }

    /// Clicks the open dialogue's choice `index` (0 for the first one offered).
    fn choose(self: *Stage, index: usize, ticks: usize) !void {
        const panel = self.rt.dialogue_panel_now() orelse return error.NoDialogueOpen;
        const y = panel.rect.y + panel.layout.choice_top[index] + 2;
        // Right of any portrait inset, where the choice's text is drawn.
        const x = panel.rect.x + panel.layout.text_x + 20;
        try testing.expectEqual(wasm.BrowserActionTag.dialogue_answered, try self.click(x, y));
        try self.run(ticks);
    }

    fn typed(self: *Stage, line: []const u8, ticks: usize) !void {
        try self.rt.submit_command(line);
        try self.listen();
        try self.run(ticks);
    }

    fn clear(self: *Stage) void {
        self.said.clearRetainingCapacity();
    }

    fn heard(self: *const Stage, needle: []const u8) bool {
        return std.mem.indexOf(u8, self.said.items, needle) != null;
    }

    fn holds(self: *const Stage, relation: []const u8, subject: []const u8, object: ?[]const u8) bool {
        const world = &self.rt.world;
        const rel = world.lookup_relation(relation) orelse return false;
        const subj = world.lookup_entity(subject) orelse return false;
        const obj: ?u32 = if (object) |o| (world.lookup_entity(o) orelse return false).to_int() else null;
        return world.find_first(subj, rel, obj) != null;
    }

    fn in_scene(self: *const Stage, name: []const u8) bool {
        return self.rt.vm.current_scene == self.rt.world.lookup_entity(name);
    }

    /// On a failed expectation, shows what the stage said, so the failure names the line.
    fn expect(self: *const Stage, ok: bool) !void {
        if (!ok) std.debug.print("Signal 47 stage said:\n{s}\n", .{self.said.items});
        try testing.expect(ok);
    }
};

const WALK = 0;
const LOOK = 1;
const TALK = 2;
const USE = 4;

test "Signal 47 stage: clicks open the locker, take the fuse, look at the vent, and walk through the door and back" {
    var stage: Stage = undefined;
    try stage.init();
    defer stage.deinit();
    try stage.run(3);
    try stage.expect(stage.in_scene("ObsDeck"));
    // tools/showcase_parity.js clicks the page's canvas at these points; keep them in step.
    try testing.expectEqual(@as(i32, 652), bespoke.display.renderer.bar_band_top(wasm.CANVAS_HEIGHT) + 10);
    try testing.expectEqual(@as(i32, 350), 20 + USE * (68 + 6) + 34);
    const locker = stage.rt.spatial.hotspots.items[for (stage.rt.spatial.hotspots.items, 0..) |hs, i| {
        if (hs.entity == stage.rt.world.lookup_entity("SteelLocker").?) break i;
    } else unreachable];
    try testing.expectEqual(wasm.CanvasPoint{ .x = 676, .y = 356 }, stage.rt.projection().point(locker.pos.x, locker.pos.y));

    try stage.verb(USE);
    stage.clear();
    _ = try stage.at("SteelLocker", 20);
    try stage.expect(stage.heard("You open the Emergency Locker"));
    try stage.expect(!stage.holds("Closed", "SteelLocker", null));
    stage.clear();
    _ = try stage.at("SteelLocker", 10);
    try stage.expect(stage.heard("You take the 30-amp Spare Fuse"));
    try stage.expect(!stage.heard("open and empty"));
    try stage.expect(stage.holds("Carries", "Operator", "SpareFuse"));

    try stage.verb(LOOK);
    stage.clear();
    _ = try stage.at("FrostVent", 20);
    try stage.expect(stage.heard("caked in fine alpine rime"));

    // A WALK on the door's picture goes through it (D-337); back again by its floor mark (D-094).
    try stage.verb(WALK);
    _ = try stage.at("ObsEastDoor", 40);
    try stage.expect(stage.in_scene("RelayHall"));
    try testing.expectEqual(wasm.BrowserActionTag.walk_issued, try stage.mark("RelayWestDoor", 40));
    try stage.expect(stage.in_scene("ObsDeck"));
}

test "Signal 47 stage: a dialogue choice clicked on SPINE-47 swaps in the relay bench verbs, and STD VERBS puts them back" {
    var stage: Stage = undefined;
    try stage.init();
    defer stage.deinit();
    try stage.run(3);
    try stage.typed("east", 40);
    try stage.expect(stage.in_scene("RelayHall"));

    try stage.verb(TALK);
    _ = try stage.at("SpineTerminal", 40);
    // Before the breaker is fixed SPINE-47 offers: override code, telemetry screen, bench verbs, audit log.
    stage.clear();
    try stage.choose(2, 6);
    try stage.expect(stage.heard("BENCH VERBS ENGAGED"));
    try stage.expect(stage.holds("Verbs", "RelayVerbs", null));

    // PROBE (slot 0) on SPINE-47.
    try stage.verb(0);
    stage.clear();
    _ = try stage.at("SpineTerminal", 10);
    try stage.expect(stage.heard("PROBE READOUT: 11.2V SAG"));

    // STD VERBS (slot 4) on anything leaves the bench.
    try stage.verb(4);
    stage.clear();
    _ = try stage.at("SpineTerminal", 10);
    try stage.expect(stage.heard("STANDARD STAGE VERBS RESTORED"));
    try stage.expect(!stage.holds("Verbs", "RelayVerbs", null));

    // The Logbook sits past the camera's view: WALK along the floor until it shows, then DECODE
    // (slot 3) it from the bench verbs.
    try stage.verb(WALK);
    try stage.scroll_to("RelayTableSpot");
    try stage.typed("relay verbs", 4);
    try stage.verb(3);
    stage.clear();
    _ = try stage.at("Logbook", 20);
    try stage.expect(stage.heard("Logbook entry 02:14"));
    try stage.expect(stage.holds("KnowsOverride", "Operator", null));
}

test "Signal 47 stage: on the telemetry screen a click uses a gauge with no verb bar, and the exit returns to the hall" {
    var stage: Stage = undefined;
    try stage.init();
    defer stage.deinit();
    try stage.run(3);
    try stage.typed("east", 40);
    try stage.typed("console", 10);
    try stage.expect(stage.in_scene("SpineScreen"));
    stage.clear();
    _ = try stage.at("BusGauge", 6);
    try stage.expect(stage.heard("BROWNOUT AT 11.2V"));
    stage.clear();
    _ = try stage.at("ScreenExit", 10);
    try stage.expect(stage.in_scene("RelayHall"));
}
