//! Shared reference-game host. All engine access uses docs/API.md.
const std = @import("std");
const bespoke = @import("bespoke");

/// The stops in quay order, with the task the route performs at each. The script owns the
/// doorways between them and what each says on arrival (P50-04); this list drives the route.
pub const Stop = struct { id: []const u8, task: []const u8 };
pub const stops = [_]Stop{
    .{ .id = "Quay", .task = "read tide board" },
    .{ .id = "WatchOffice", .task = "read duty book" },
    .{ .id = "Market", .task = "read market slate" },
    .{ .id = "Chandlery", .task = "take wick" },
    .{ .id = "NetLoft", .task = "take flag" },
    .{ .id = "Customs", .task = "read manifest" },
    .{ .id = "PumpHouse", .task = "turn lever" },
    .{ .id = "SignalSteps", .task = "read bell code" },
    .{ .id = "Breakwater", .task = "secure mooring" },
    .{ .id = "BeaconHouse", .task = "signal packet" },
};

/// The art the script names (P61-03), embedded so the text game compiles the same script the
/// Studio plays in pictures: the layer images give the quay and the watch office their floors,
/// which every walk in the world routes over (D-287). The text host draws none of it.
const art = [_]struct { path: []const u8, bytes: []const u8 }{
    .{ .path = "art/quay.png", .bytes = @embedFile("art/quay.png") },
    .{ .path = "art/quay-layers.png", .bytes = @embedFile("art/quay-layers.png") },
    .{ .path = "art/watch-office.png", .bytes = @embedFile("art/watch-office.png") },
    .{ .path = "art/watch-office-layers.png", .bytes = @embedFile("art/watch-office-layers.png") },
    .{ .path = "art/watcher.png", .bytes = @embedFile("art/watcher.png") },
    .{ .path = "art/harbour-master.png", .bytes = @embedFile("art/harbour-master.png") },
    .{ .path = "art/dispatcher.png", .bytes = @embedFile("art/dispatcher.png") },
    .{ .path = "art/porter.png", .bytes = @embedFile("art/porter.png") },
    .{ .path = "art/runner.png", .bytes = @embedFile("art/runner.png") },
    .{ .path = "art/lamplighter.png", .bytes = @embedFile("art/lamplighter.png") },
    .{ .path = "art/clerk.png", .bytes = @embedFile("art/clerk.png") },
    .{ .path = "art/deckhand.png", .bytes = @embedFile("art/deckhand.png") },
};

fn read_art(_: *anyopaque, alloc: std.mem.Allocator, path: []const u8) anyerror![]const u8 {
    for (art) |file| {
        if (std.mem.eql(u8, file.path, path)) return alloc.dupe(u8, file.bytes);
    }
    return error.FileNotFound;
}

var art_context: u8 = 0;
const art_files = bespoke.compiler.FileSource{ .context = &art_context, .read = read_art };

pub const sample_ticks = 8192;
pub const samples = 3;

pub const Game = struct {
    world: bespoke.World,
    spatial: bespoke.SpatialSystem,
    program: bespoke.CompiledProgram,
    vm: bespoke.VM,
    player: bespoke.EntityId,
    interpreter: bespoke.command.Interpreter = .{},
    text: [4096]u8 = undefined,
    text_len: usize = 0,

    pub fn init(self: *Game, alloc: std.mem.Allocator) !void {
        self.interpreter = .{};
        self.text_len = 0;
        self.world = try bespoke.World.init(alloc, bespoke.world.DEFAULT_ARENA_SIZE);
        errdefer self.world.deinit();
        self.spatial = bespoke.SpatialSystem.init(alloc);
        errdefer self.spatial.deinit();
        // `-Dforce-far` (P74-04, D-355): the route's golden holds for far bytecode too.
        bespoke.compiler.force_far = @import("harbour_options").force_far;
        self.program = try bespoke.compiler.compile_source_with(alloc, &self.world, &self.spatial, @embedFile("main.bespoke"), art_files);
        errdefer self.program.deinit();
        self.vm = try bespoke.host.init_vm(alloc, &self.world, &self.spatial, &self.program);
        errdefer self.vm.deinit();
        self.player = try bespoke.host.start_script(&self.world, &self.spatial, &self.vm, &self.program);
    }

    pub fn deinit(self: *Game) void {
        self.vm.deinit();
        self.program.deinit();
        self.spatial.deinit();
        self.world.deinit();
    }

    pub fn append(self: *Game, comptime fmt: []const u8, args: anytype) void {
        const line = std.fmt.bufPrint(self.text[self.text_len..], fmt ++ "\n", args) catch return;
        self.text_len += line.len;
    }

    pub fn property(self: *const Game, entity: []const u8, relation: []const u8) ?u32 {
        const subject = self.world.lookup_entity(entity) orelse return null;
        const kind = self.world.lookup_relation(relation) orelse return null;
        return self.world.get_property(subject, kind);
    }

    pub fn has(self: *const Game, entity: []const u8, relation: []const u8) bool {
        const subject = self.world.lookup_entity(entity) orelse return false;
        const kind = self.world.lookup_relation(relation) orelse return false;
        return self.world.has_fact(subject, kind, null);
    }

    /// The stop the engine keeps as `Here` (D-217). It moves in the tick after a doorway, the
    /// tick whose `on enter` names the stop, so a route that waits for it has read the arrival.
    /// Before the first tick no stop holds it, and the route is at the quay.
    pub fn room(self: *const Game) usize {
        const here = self.world.lookup_relation("Here") orelse return 0;
        for (stops, 0..) |stop, i| {
            const scene = self.world.lookup_entity(stop.id) orelse continue;
            if (self.world.has_fact(scene, here, null)) return i;
        }
        return 0;
    }

    pub fn command(self: *Game, line: []const u8) !void {
        var buf: [256]u8 = undefined;
        const reply = try bespoke.host.run_command(&self.vm, &self.program, &self.interpreter, self.player, line, &buf);
        if (reply.text) |message| self.append("{s}", .{message});
        if (reply.fired) try self.tick();
    }

    pub fn tick(self: *Game) !void {
        const walking = self.spatial.is_moving(self.player);
        _ = try bespoke.host.tick(&self.vm, &self.program);
        var speech: [16]bespoke.host.SpeechLine = undefined;
        const count = bespoke.host.speech_lines(&self.world, &self.vm, &speech);
        for (speech[0..count]) |line| {
            if (std.mem.eql(u8, line.speaker, "Scene")) self.append("{s}", .{line.text}) else self.append("{s}: {s}", .{ line.speaker, line.text });
        }
        // A walk that ended on a doorway takes it; the script's room blocks list them.
        if (walking and !self.spatial.is_moving(self.player)) {
            _ = try bespoke.host.take_any_exit_here(&self.world, &self.spatial, &self.vm, &.{}, &self.program, self.player);
        }
    }

    pub fn ballast(self: *Game, count: usize) !void {
        const relation = try self.world.intern_relation("ArchiveRow", .set);
        for (0..count) |i| try self.world.remember(self.player, relation, @intCast(i), 0);
    }

    pub fn advance(self: *Game, ticks: usize) !void {
        for (0..ticks) |_| try self.tick();
    }

    pub fn move(self: *Game, line: []const u8, destination: usize) !void {
        try self.command(line);
        for (0..32) |_| {
            if (self.room() == destination) return;
            try self.tick();
        }
        return error.UnreachableStop;
    }

    pub fn prepareSample(self: *Game, extra: usize) !void {
        for (stops, 0..) |stop, i| {
            if (i != 0) try self.move("go forward", i);
            try self.command(stop.task);
        }
        if (!self.has("Packet", "PacketClear")) return error.UnclearedPacket;
        try self.ballast(extra);
        try self.advance(16);
        self.text_len = 0;
    }
};
