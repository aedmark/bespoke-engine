//! Native test for Harbour in depth (P61-03, D-294): the quay and the watch office have layer
//! images and floors, everyone on the quay walks in eight directions, the dispatcher works
//! behind the desk that hides him, nobody walks through the desk or the cargo, and the deckhand
//! wanders the quay. It runs the same `Game` the text page and the native route run.
const std = @import("std");
const bespoke = @import("bespoke");
const harbour = @import("game.zig");
const testing = std.testing;

test "P61-03: the quay in depth, the dispatcher behind his desk and the deckhand wandering" {
    var game: harbour.Game = undefined;
    try game.init(testing.allocator);
    defer game.deinit();
    const quay = game.world.lookup_entity("Quay").?;
    const office = game.world.lookup_entity("WatchOffice").?;

    // Both rooms have a layer image and a floor: seven areas round the desk and the cargo,
    // four round the chart table.
    for ([_]struct { room: bespoke.EntityId, areas: usize }{ .{ .room = quay, .areas = 7 }, .{ .room = office, .areas = 4 } }) |r| {
        try testing.expect(game.program.art.layer_for(r.room) != null);
        try testing.expectEqual(r.areas, game.spatial.floor_in_room(r.room).?.areas.len);
    }

    // Everyone on the quay walks and stands in eight directions.
    const people = [_][]const u8{ "Watcher", "HarbourMaster", "Dispatcher", "Porter", "Runner", "Lamplighter", "Clerk", "Deckhand" };
    for (people) |name| {
        const sprite = game.program.art.sprite_for(game.world.lookup_entity(name).?).?;
        for ([_]bespoke.image.Anim{ .walk_left, .walk_right, .walk_up, .walk_down }) |anim| {
            try testing.expect(sprite.animations[@backingInt(anim)].len > 0);
        }
    }

    // Over the opening ticks the dispatcher is seen behind the desk (feet above its back
    // edge, row 100), nobody's feet enter the desk's or the cargo's footprint, and the deckhand
    // leaves the bollards for other marks.
    const dispatcher = game.world.lookup_entity("Dispatcher").?;
    const deckhand = game.world.lookup_entity("Deckhand").?;
    const start = game.spatial.agents.get(deckhand).?.pos;
    var behind_desk = false;
    var deckhand_moved = false;
    for (0..200) |_| {
        try game.tick();
        for (people) |name| {
            const agent = game.spatial.agents.get(game.world.lookup_entity(name).?) orelse continue;
            const at = bespoke.spatial.world_to_art(agent.pos);
            // A turn that hugs a corner may land a pixel inside it, as world points round to
            // the art (D-199), so the test leaves the footprints' edge pixels out.
            try testing.expect(!(at.x > 51 and at.x < 87 and at.y > 101 and at.y < 107));
            try testing.expect(!(at.x > 141 and at.x < 185 and at.y > 105 and at.y < 111));
        }
        const d = bespoke.spatial.world_to_art(game.spatial.agents.get(dispatcher).?.pos);
        if (d.x > 50 and d.x < 88 and d.y < 100) behind_desk = true;
        const pos = game.spatial.agents.get(deckhand).?.pos;
        if (pos.x != start.x or pos.y != start.y) deckhand_moved = true;
    }
    try testing.expect(behind_desk);
    try testing.expect(deckhand_moved);
}

test "P61-03: a walk to the duty book stays in the watch office" {
    var game: harbour.Game = undefined;
    try game.init(testing.allocator);
    defer game.deinit();
    try game.move("go forward", 1);
    for (0..4) |_| try game.tick();
    try game.command("go to duty book");
    for (0..30) |_| try game.tick();
    try testing.expectEqual(@as(usize, 1), game.room());
    try testing.expect(!game.spatial.is_moving(game.player));
    // It ends on the duty book's walk-to point in front of the chart table, facing the book
    // (P62-02, D-295), not at a door or where it began at the writing desk.
    const at = bespoke.spatial.world_to_art(game.spatial.agents.get(game.player).?.pos);
    try testing.expect(@abs(@as(i32, @intCast(at.x)) - 204) <= 4 and @abs(@as(i32, @intCast(at.y)) - 110) <= 3);
    try testing.expectEqual(bespoke.image.Direction.up, bespoke.facing.facing(&game.world, game.player).?);
}

/// One line per change the harbour's music makes while the route plays (P63-07): the score
/// sounding and the mark it last passed, its layers heard, each `MusicAt` cue the script
/// answers, and what the script says. A jump shows as a mark passed out of order.
const MusicLog = struct {
    game: *harbour.Game,
    out: std.ArrayList(u8) = .empty,
    score: ?bespoke.EntityId = null,
    mark: ?usize = null,
    layers: ?u8 = null,
    ticks: usize = 0,

    fn line(self: *MusicLog, comptime fmt: []const u8, args: anytype) !void {
        try self.out.print(testing.allocator, "{d:>4} " ++ fmt ++ "\n", .{self.ticks} ++ args);
    }

    fn tick(self: *MusicLog) !void {
        try self.game.tick();
        self.ticks += 1;
        const world = &self.game.world;
        const music_at = world.lookup_entity(bespoke.music_clock.MUSIC_AT_CUE);
        for (self.game.vm.emitted_cues.items) |cue| {
            const id = music_at orelse break;
            if (cue.cue_id != @as(u16, @truncate(id.to_int()))) continue;
            try self.line("cue MusicAt({s}, {s})", .{
                world.get_entity_name(bespoke.EntityId.from_int(cue.args[0])).?,
                world.get_entity_name(bespoke.EntityId.from_int(cue.args[1])).?,
            });
        }
        const sounding = bespoke.music_clock.sounding(world) orelse return;
        const name = world.get_entity_name(sounding).?;
        const clock = for (self.game.program.scores.items) |*s| {
            if (std.mem.eql(u8, s.name, name)) break &s.clock;
        } else return error.UnknownScore;
        const at = bespoke.music_clock.position(world, sounding).?.tick;
        var mark: ?usize = null;
        for (clock.mark_ticks, 0..) |t, i| if (t <= at and (mark == null or t >= clock.mark_ticks[mark.?])) {
            mark = i;
        };
        if (self.score == null or self.score.?.to_int() != sounding.to_int() or self.mark != mark) {
            try self.line("{s} at {s}", .{ name, if (mark) |m| clock.marks[m] else "the top" });
            self.score = sounding;
            self.mark = mark;
        }
        const heard = (bespoke.music_clock.layer_bits(world, sounding) orelse 0) & 0xF;
        if (self.layers == null or self.layers.? != heard) {
            const names = [_][]const u8{ "lead", "bass", "chords", "drums" };
            var buf: [40]u8 = undefined;
            var len: usize = 0;
            for (names, 0..) |n, i| if (heard & (@as(u8, 1) << @intCast(i)) != 0) {
                const part = std.fmt.bufPrint(buf[len..], " {s}", .{n}) catch unreachable;
                len += part.len;
            };
            try self.line("layers heard:{s}", .{if (len == 0) " none" else buf[0..len]});
            self.layers = heard;
        }
        if (self.game.text_len > 0) {
            var lines = std.mem.splitScalar(u8, self.game.text[0 .. self.game.text_len - 1], '\n');
            while (lines.next()) |said| try self.line("says {s}", .{said});
            self.game.text_len = 0;
        }
    }

    fn command(self: *MusicLog, text: []const u8) !void {
        try self.line("> {s}", .{text});
        var buf: [256]u8 = undefined;
        const reply = try bespoke.host.run_command(&self.game.vm, &self.game.program, &self.game.interpreter, self.game.player, text, &buf);
        if (reply.text) |message| try self.line("says {s}", .{message});
        if (reply.fired) try self.tick();
    }

    fn wait(self: *MusicLog, ticks: usize) !void {
        for (0..ticks) |_| try self.tick();
    }

    fn move(self: *MusicLog, destination: usize) !void {
        try self.command("go forward");
        for (0..32) |_| {
            if (self.game.room() == destination) return;
            try self.tick();
        }
        return error.UnreachableStop;
    }
};

test "P63-07: the harbour's music answers the watch, by its marks, jumps, and layers" {
    var game: harbour.Game = undefined;
    try game.init(testing.allocator);
    defer game.deinit();
    var log = MusicLog{ .game = &game };
    defer log.out.deinit(testing.allocator);
    game.text_len = 0;

    // The route of the native transcript, waiting where the music has something to show: on
    // the quay for the drums the handover brings, at the signal steps for low water once the
    // pump has run, and at the beacon house for the packet's horn.
    try log.wait(24);
    for (harbour.stops, 0..) |stop, i| {
        if (i != 0) try log.move(i);
        try log.command(stop.task);
        try log.wait(switch (i) {
            0 => 24,
            7 => 48,
            9 => 24,
            else => 2,
        });
    }
    try testing.expect(game.has("SignalSteps", "Dry"));
    try testing.expect(game.has("Packet", "Berthing"));
    try testing.expectEqualStrings(@embedFile("music.txt"), log.out.items);
}

test "P64-02: the quay is two screens wide, the patrols cross both, and the camera follows the watch" {
    var game: harbour.Game = undefined;
    try game.init(testing.allocator);
    defer game.deinit();
    const quay = game.world.lookup_entity("Quay").?;
    try testing.expectEqual(@as(u16, 640), game.program.art.room_width(quay));
    try testing.expectEqual(@as(u16, 640), game.program.art.images[game.program.art.layer_for(quay).?.image].width);

    // The patrols between the desk and the rest bench take someone onto the second screen, and
    // the camera, following the watch on the first, stays at the quay's left edge.
    var crossed = false;
    for (0..60) |_| {
        try game.tick();
        for ([_][]const u8{ "Porter", "Runner", "Lamplighter", "Clerk", "HarbourMaster" }) |name| {
            const agent = game.spatial.agents.get(game.world.lookup_entity(name).?) orelse continue;
            if (bespoke.spatial.world_to_art(agent.pos).x > 320) crossed = true;
        }
        try testing.expectEqual(@as(u32, 0), bespoke.camera.x_of(&game.world));
    }
    try testing.expect(crossed);

    // Walking to the watch office's door at the far right, the camera moves along with the
    // watch and reaches the quay's far edge; the office, one screen wide, keeps no camera.
    try game.command("go forward");
    var last: u32 = 0;
    var furthest: u32 = 0;
    var steps: usize = 0;
    while (game.room() == 0 and steps < 60) : (steps += 1) {
        try game.tick();
        const x = bespoke.camera.x_of(&game.world);
        if (game.room() != 0) break;
        try testing.expect(x >= last);
        last = x;
        furthest = @max(furthest, x);
    }
    try testing.expectEqual(@as(u32, 320), furthest);
    try testing.expectEqual(@as(usize, 1), game.room());
    try testing.expectEqual(@as(u32, 0), bespoke.camera.x_of(&game.world));
}
