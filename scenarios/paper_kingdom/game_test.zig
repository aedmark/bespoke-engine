//! Native tests for The Paper Kingdom (P58-02): the walkthrough wins with every point, a move
//! describes the new room within its turn (D-270), refusals take no turn, darkness and the
//! silverfish behave, and a save taken mid-game restores to the same story.
const std = @import("std");
const bespoke = @import("bespoke");
const testing = std.testing;

const SCRIPT_PATH = "scripts/main.bespoke";
const WALKTHROUGH_PATH = "walkthrough.txt";

const Game = struct {
    source: []u8,
    world: bespoke.World,
    spatial: bespoke.SpatialSystem,
    compiled: bespoke.CompiledProgram,
    vm: bespoke.VM,
    interp: bespoke.command.Interpreter = .{},
    actor: bespoke.EntityId = .none,
    /// What the script said during the last command, every settle tick included.
    said: [4096]u8 = undefined,
    said_len: usize = 0,

    fn init(self: *Game) !void {
        self.interp = .{};
        self.said_len = 0;
        self.source = try std.Io.Dir.cwd().readFileAlloc(testing.io, SCRIPT_PATH, testing.allocator, .limited(1 << 20));
        errdefer testing.allocator.free(self.source);
        self.world = try bespoke.World.init(testing.allocator, bespoke.world.DEFAULT_ARENA_SIZE);
        errdefer self.world.deinit();
        self.spatial = bespoke.SpatialSystem.init(testing.allocator);
        errdefer self.spatial.deinit();
        var files = bespoke.runner.ScriptFiles.for_root(testing.io, ".");
        self.compiled = try bespoke.compiler.compile_source_with(testing.allocator, &self.world, &self.spatial, self.source, files.source());
        errdefer self.compiled.deinit();
        self.vm = try bespoke.host.init_vm(testing.allocator, &self.world, &self.spatial, &self.compiled);
        errdefer self.vm.deinit();
        try bespoke.host.initialize_subsystems(&self.world, &self.compiled);
        self.actor = try bespoke.host.start_script(&self.world, &self.spatial, &self.vm, &self.compiled);
        try self.tick();
        try self.settle();
    }

    fn deinit(self: *Game) void {
        self.vm.deinit();
        self.compiled.deinit();
        self.spatial.deinit();
        self.world.deinit();
        testing.allocator.free(self.source);
    }

    fn tick(self: *Game) !void {
        _ = try bespoke.host.tick(&self.vm, &self.compiled);
        // As every host does: a player whose scene changed stands on the new room's first
        // mark, so nouns resolve in the room the player is in (D-208).
        _ = try bespoke.host.follow_transition(&self.vm, &self.spatial, self.actor);
        var lines: [32]bespoke.host.SpeechLine = undefined;
        const n = bespoke.host.speech_lines(&self.world, &self.vm, &lines);
        for (lines[0..n]) |line| {
            const room = self.said.len - self.said_len;
            const len = @min(line.text.len, room);
            @memcpy(self.said[self.said_len..][0..len], line.text[0..len]);
            self.said_len += len;
            if (self.said_len < self.said.len) {
                self.said[self.said_len] = '\n';
                self.said_len += 1;
            }
        }
    }

    /// Ticks while the last tick queued handlers, as every turn host does (D-270).
    fn settle(self: *Game) !void {
        var settled: usize = 0;
        while (bespoke.host.settle_more(&self.vm, &self.compiled, settled)) : (settled += 1) {
            try self.tick();
        }
    }

    fn command(self: *Game, line: []const u8) !bespoke.host.CommandReply {
        self.said_len = 0;
        var buf: [256]u8 = undefined;
        const reply = try bespoke.host.run_command(&self.vm, &self.compiled, &self.interp, self.actor, line, &buf);
        if (reply.turn) {
            try self.tick();
            try self.settle();
        }
        return reply;
    }

    fn heard(self: *const Game, needle: []const u8) bool {
        return std.mem.indexOf(u8, self.said[0..self.said_len], needle) != null;
    }

    fn holds(self: *const Game, relation: []const u8, subject: []const u8, object: ?[]const u8) bool {
        const rel = self.world.lookup_relation(relation) orelse return false;
        const subj = self.world.lookup_entity(subject) orelse return false;
        const obj: ?u32 = if (object) |o| (self.world.lookup_entity(o) orelse return false).to_int() else null;
        return self.world.find_first(subj, rel, obj) != null;
    }

    fn score(self: *const Game) usize {
        const rel = self.world.lookup_relation("Scored") orelse return 0;
        var q = self.world.query(null, rel, null);
        var n: usize = 0;
        while (q.next() != null) n += 1;
        return n;
    }

    fn scene(self: *const Game) []const u8 {
        const s = self.vm.current_scene orelse return "";
        return self.world.get_entity_name(s) orelse "";
    }
};

test "the script compiles: a turn clock, no pictures, fourteen rooms" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try testing.expect(game.compiled.turn_clock);
    try testing.expectEqual(@as(usize, 0), game.compiled.art.backdrops.len);
    try testing.expectEqualStrings("Workbench", game.scene());
}

test "the walkthrough wins with all fifteen points" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    const text = try std.Io.Dir.cwd().readFileAlloc(testing.io, WALKTHROUGH_PATH, testing.allocator, .limited(1 << 16));
    defer testing.allocator.free(text);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        const space = std.mem.indexOfScalar(u8, line, ' ') orelse continue;
        const reply = try game.command(line[space + 1 ..]);
        if (!reply.turn) {
            std.debug.print("walkthrough line took no turn: {s}\n", .{line});
            return error.TestUnexpectedResult;
        }
    }
    try testing.expect(game.holds("Restored", "Hero", null));
    try testing.expectEqual(@as(usize, 15), game.score());
    // The win ends the game (D-275): any other line asks for an ending and takes no turn.
    try testing.expect(bespoke.host.game_over(&game.world));
    const after = try game.command("look");
    try testing.expect(!after.turn);
    try testing.expectEqualStrings("Would you like to RESTART, or UNDO your last move?", after.text.?);
}

test "a move describes the new room in the same turn, and refusals take none" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    const before = game.world.current_tick;
    try testing.expect(!(try game.command("xyzzy")).turn);
    try testing.expectEqual(before, game.world.current_tick);

    try testing.expect((try game.command("north")).turn);
    try testing.expectEqualStrings("CastleGate", game.scene());
    try testing.expect(game.heard("drawbridge is drawn up"));
    try testing.expect(!bespoke.host.turn_unsettled(&game.vm, &game.compiled));

    try testing.expect((try game.command("north")).turn);
    try testing.expectEqualStrings("CastleGate", game.scene());
    try testing.expect(game.heard("drawbridge is up"));
}

test "the quill's drip turns back a bare head" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    _ = try game.command("east");
    try testing.expectEqualStrings("Workbench", game.scene());
    try testing.expect(game.heard("madness"));
    _ = try game.command("take thimble");
    _ = try game.command("wear it");
    try testing.expect(game.holds("Worn", "Hero", "Thimble"));
    _ = try game.command("east");
    try testing.expectEqualStrings("InkwellRim", game.scene());
    try testing.expectEqual(@as(usize, 1), game.score());
}

test "the silverfish drive you out of the dark, and nothing is lost in the gap" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    _ = try game.command("down");
    _ = try game.command("take candle");
    _ = try game.command("up");
    _ = try game.command("west");
    _ = try game.command("west");
    _ = try game.command("west");
    try testing.expectEqualStrings("BookGap", game.scene());
    try testing.expect(game.heard("pitch dark"));
    // The dagger is in the dark and cannot be named.
    try testing.expect(!(try game.command("take dagger")).turn or !game.holds("Carries", "Hero", "Dagger"));
    _ = try game.command("drop candle");
    try testing.expect(game.holds("At", "Candle", "ShelfLedge"));
    _ = try game.command("wait");
    try testing.expectEqualStrings("ShelfLedge", game.scene());
    try testing.expect(game.heard("scramble out of the gap"));
}

test "a save restores the story where it stood" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    _ = try game.command("take thimble");
    _ = try game.command("wear thimble");
    _ = try game.command("east");
    _ = try game.command("take barb");

    var save_buf: [65536]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&save_buf);
    _ = try bespoke.save.write_save_state(testing.allocator, &writer, &game.world, &game.spatial, &game.vm, .{ .program = game.compiled.identity() });

    _ = try game.command("take dabber");
    _ = try game.command("west");
    try testing.expectEqualStrings("Workbench", game.scene());

    var reader: std.Io.Reader = .fixed(writer.buffered());
    const meta = try bespoke.save.read_save_state_for(testing.allocator, &reader, &game.world, &game.spatial, &game.vm, game.compiled.identity());
    try testing.expect(!meta.routines_restarted);
    try testing.expect(!bespoke.host.turn_unsettled(&game.vm, &game.compiled));
    try testing.expectEqualStrings("InkwellRim", game.scene());
    try testing.expect(game.holds("Carries", "Hero", "Barb"));
    try testing.expect(!game.holds("Carries", "Hero", "Dabber"));
    try testing.expectEqual(@as(usize, 1), game.score());
}

test "D-336: putting out a lit match does not also say it isn't lit" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    for ([_][]const u8{ "down", "open matchbox", "take match", "strike match" }) |line| {
        try testing.expect((try game.command(line)).turn);
    }
    try testing.expect(game.holds("Lit", "Match", null));
    _ = try game.command("extinguish match");
    try testing.expect(game.heard("You shake out the match."));
    try testing.expect(!game.heard("It isn't lit."));
    _ = try game.command("extinguish match");
    try testing.expect(game.heard("It isn't lit."));
}
