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
