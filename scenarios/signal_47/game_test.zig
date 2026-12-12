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

    var dir = try std.Io.Dir.cwd().openDir(testing.io, ROOT, .{});
    defer dir.close(testing.io);
    if (options.update_goldens) {
        try dir.writeFile(testing.io, .{ .sub_path = GOLDEN_NAME, .data = game.said.items });
        return;
    }
    const want = dir.readFileAlloc(testing.io, GOLDEN_NAME, testing.allocator, .limited(1 << 20)) catch |err| {
        std.debug.print("{s}/{s} unreadable ({s}); run `zig build test-signal-47 -Dupdate-goldens`\n", .{ ROOT, GOLDEN_NAME, @errorName(err) });
        return err;
    };
    defer testing.allocator.free(want);
    if (!std.mem.eql(u8, want, game.said.items)) {
        try dir.writeFile(testing.io, .{ .sub_path = "golden.actual.txt", .data = game.said.items });
        std.debug.print("Signal 47's walkthrough transcript differs from {s}/{s}; this run is in {s}/golden.actual.txt. Rewrite with -Dupdate-goldens only for an intended change.\n", .{ ROOT, GOLDEN_NAME, ROOT });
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
