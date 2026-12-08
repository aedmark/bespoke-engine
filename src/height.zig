//! Heights above and below the floor (P64-03, D-309): how far a person or prop is drawn above
//! the floor (a ledge, a ladder, a box someone stands on) or below it (wading, a pit).
//!
//! Two sources say it. A walk area line's `height <N>` lifts anyone whose feet stand in it;
//! a `Raised(<Thing>, <N>)` or `Lowered(<Thing>, <N>)` fact lifts or sinks one person or prop,
//! and wins over the area. Facts hold no negative number outside an axis, so sinking is its
//! own relation; each is a property of one number, and remembering one forgets the other.
//!
//! A height moves only the drawing. The feet stay where they stand: depth order, layers, the
//! floor, footprints, routes, triggers and scale all read the feet's own row.
const std = @import("std");
const world_mod = @import("world.zig");
const reserved_mod = @import("reserved.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;

/// The relation that draws a thing above the floor, in art pixels.
pub const RAISED_RELATION = "Raised";
/// The relation that draws a thing below the floor, in art pixels.
pub const LOWERED_RELATION = "Lowered";
/// The lowest a thing is drawn, in art pixels below the floor.
pub const MIN_HEIGHT: i16 = -64;
/// The highest a thing is drawn, in art pixels above the floor.
pub const MAX_HEIGHT: i16 = 120;

/// Whether `name` is one of the two height relations.
pub fn is_height_relation(name: []const u8) bool {
    return std.mem.eql(u8, name, RAISED_RELATION) or std.mem.eql(u8, name, LOWERED_RELATION);
}

/// The other height relation: remembering one forgets this one for the same thing.
pub fn opposite(name: []const u8) []const u8 {
    return if (std.mem.eql(u8, name, RAISED_RELATION)) LOWERED_RELATION else RAISED_RELATION;
}

/// The largest number a fact of `name` may hold: a height past the range is a compile error.
pub fn limit(name: []const u8) u32 {
    return if (std.mem.eql(u8, name, RAISED_RELATION)) @intCast(MAX_HEIGHT) else @intCast(-MIN_HEIGHT);
}

/// The height a fact gives `thing`, in art pixels (negative below the floor), or null when no
/// fact says. A script that declared its own `Raised` or `Lowered` keeps it, and the engine
/// reads nothing from it (D-180). A value past the range, written by a variable, is clamped.
pub fn fact_height(world: *const World, thing: EntityId) ?i16 {
    if (read(world, thing, RAISED_RELATION)) |up| return @intCast(@min(up, @as(u32, @intCast(MAX_HEIGHT))));
    if (read(world, thing, LOWERED_RELATION)) |down| return -@as(i16, @intCast(@min(down, @as(u32, @intCast(-MIN_HEIGHT)))));
    return null;
}

fn read(world: *const World, thing: EntityId, name: []const u8) ?u32 {
    const rel = world.lookup_relation(name) orelse return null;
    if (!reserved_mod.engine_may_use(world, name)) return null;
    const fact = world.find_first(thing, rel, null) orelse return null;
    return fact.object_or_value;
}

const testing = std.testing;

test "P64-03: a Raised or Lowered fact gives a height, clamped to the range" {
    var world = try World.init(testing.allocator, 1 << 20);
    defer world.deinit();
    const crate = try world.intern_entity("Crate");
    const up = try world.intern_relation_kind(RAISED_RELATION, .property, .number);
    const down = try world.intern_relation_kind(LOWERED_RELATION, .property, .number);
    try testing.expect(fact_height(&world, crate) == null);
    try world.remember(crate, up, 30, 0);
    try testing.expectEqual(@as(?i16, 30), fact_height(&world, crate));
    _ = world.forget(crate, up, null);
    try world.remember(crate, down, 500, 0);
    try testing.expectEqual(@as(?i16, MIN_HEIGHT), fact_height(&world, crate));
    try testing.expectEqualStrings(LOWERED_RELATION, opposite(RAISED_RELATION));
    try testing.expectEqual(@as(u32, 64), limit(LOWERED_RELATION));
}
