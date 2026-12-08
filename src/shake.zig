//! Screen shake (P64-04, D-310). `shake screen for <N> ticks [strength <S>]` shakes the stage,
//! as presentation only. Whether it shakes is world state: `#Shake...` facts of the `Camera`
//! entity, stepped once a tick by the host after the camera, so saves, rewinds, branch worlds,
//! and replays agree on it. The display draws the wobble from a fixed pattern on its own frame
//! clock; nothing in the simulation reads it.
//!
//! A script's line `remember`s an order; the next step takes it, replacing any shake under
//! way, and forgets it. A shake that runs out forgets its facts, so a game that never shakes,
//! and one whose shake has ended, keeps none.
const std = @import("std");
const world_mod = @import("world.zig");
const camera_mod = @import("camera.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;

/// A script's order: ticks in the low byte, strength above it (`pack_order`).
pub const ORDER_RELATION = "#ShakeOrder";
/// The ticks the stage still shakes, counting the one being drawn.
pub const LEFT_RELATION = "#ShakeLeft";
/// How far the stage moves, in art pixels.
pub const STRENGTH_RELATION = "#ShakeStrength";

/// The most ticks a shake may take, as a camera pan (D-308).
pub const MAX_TICKS: u32 = camera_mod.MAX_PAN_TICKS;
/// The most art pixels a shake moves the stage.
pub const MAX_STRENGTH: u32 = 8;
/// The strength a line that names none shakes at.
pub const DEFAULT_STRENGTH: u32 = 2;
/// The last ticks over which a shake eases off.
pub const EASE_TICKS: u32 = 3;

/// An order as `remember` writes it.
pub fn pack_order(ticks: u32, strength: u32) u32 {
    return (ticks & 0xFF) | (strength << 8);
}

/// The relations and the entity a program that shakes needs, interned at compile time so the
/// engine adds nothing during a tick.
pub fn intern(world: *World) !EntityId {
    const camera = try world.intern_entity(camera_mod.CAMERA_ENTITY);
    inline for (.{ ORDER_RELATION, LEFT_RELATION, STRENGTH_RELATION }) |name| _ = try world.intern_relation_kind(name, .property, .number);
    return camera;
}

fn get(world: *const World, camera: EntityId, name: []const u8) ?u32 {
    const rel = world.lookup_relation(name) orelse return null;
    return world.get_property(camera, rel);
}

fn put(world: *World, camera: EntityId, name: []const u8, v: u32) !void {
    if (get(world, camera, name) == v) return;
    try world.remember(camera, world.lookup_relation(name).?, v, 0);
}

fn clear(world: *World, camera: EntityId, name: []const u8) void {
    const rel = world.lookup_relation(name) orelse return;
    if (world.get_property(camera, rel) == null) return;
    _ = world.forget(camera, rel, null);
}

/// The shake a frame draws: ticks left (0 for none) and strength in art pixels.
pub const State = struct { left: u32 = 0, strength: u32 = 0 };

/// The shake under way in `world`.
pub fn state_of(world: *const World) State {
    const camera = world.lookup_entity(camera_mod.CAMERA_ENTITY) orelse return .{};
    const left = get(world, camera, LEFT_RELATION) orelse return .{};
    return .{ .left = left, .strength = @min(get(world, camera, STRENGTH_RELATION) orelse DEFAULT_STRENGTH, MAX_STRENGTH) };
}

/// Steps the shake one tick (D-310): an order starts a shake of its ticks, replacing one under
/// way; otherwise a shake under way counts down, and one that runs out forgets its facts.
pub fn step(world: *World) !void {
    if (world.lookup_relation(LEFT_RELATION) == null) return;
    const camera = world.lookup_entity(camera_mod.CAMERA_ENTITY) orelse return;
    if (get(world, camera, ORDER_RELATION)) |order| {
        clear(world, camera, ORDER_RELATION);
        const ticks = @min(order & 0xFF, MAX_TICKS);
        const strength = std.math.clamp(order >> 8, 1, MAX_STRENGTH);
        if (ticks == 0) {
            clear(world, camera, LEFT_RELATION);
            clear(world, camera, STRENGTH_RELATION);
            return;
        }
        try put(world, camera, LEFT_RELATION, ticks);
        try put(world, camera, STRENGTH_RELATION, strength);
        return;
    }
    const left = get(world, camera, LEFT_RELATION) orelse return;
    if (left <= 1) {
        clear(world, camera, LEFT_RELATION);
        clear(world, camera, STRENGTH_RELATION);
    } else try put(world, camera, LEFT_RELATION, left - 1);
}

/// The fixed wobble, in steps of the strength: a small loop that crosses both axes and never
/// rests at the centre two steps running.
const PATTERN = [_][2]i8{ .{ 1, 0 }, .{ -1, 1 }, .{ 1, -1 }, .{ 0, 1 }, .{ -1, 0 }, .{ 1, 1 }, .{ 0, -1 }, .{ -1, -1 } };
/// Display frames each pattern step holds, at 60 Hz: a step every 33 ms.
pub const FRAMES_PER_STEP: u64 = 2;

/// The stage's offset in art pixels for `s` at display frame `clock` (D-310): the pattern at
/// the shake's strength, eased off over its last `EASE_TICKS` ticks. Zero when nothing shakes.
pub fn offset(s: State, clock: u64) [2]i32 {
    if (s.left == 0 or s.strength == 0) return .{ 0, 0 };
    // Rounded up, so a shake still moves on its last tick.
    const amp: i32 = @intCast(if (s.left >= EASE_TICKS) s.strength else (s.strength * s.left + EASE_TICKS - 1) / EASE_TICKS);
    const p = PATTERN[@intCast((clock / FRAMES_PER_STEP) % PATTERN.len)];
    return .{ p[0] * amp, p[1] * amp };
}

const testing = std.testing;

test "D-310: an order shakes for its ticks, a new one replaces it, and a finished shake keeps no facts" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    // A world that never shakes steps nothing.
    try step(&world);
    try testing.expectEqual(State{}, state_of(&world));
    const camera = try intern(&world);
    const order = world.lookup_relation(ORDER_RELATION).?;
    try world.remember(camera, order, pack_order(3, 5), 0);
    try step(&world);
    try testing.expectEqual(State{ .left = 3, .strength = 5 }, state_of(&world));
    try testing.expect(world.get_property(camera, order) == null);
    try step(&world);
    try testing.expectEqual(@as(u32, 2), state_of(&world).left);
    // A new order replaces the shake under way; strength is clamped.
    try world.remember(camera, order, pack_order(2, 30), 0);
    try step(&world);
    try testing.expectEqual(State{ .left = 2, .strength = MAX_STRENGTH }, state_of(&world));
    try step(&world);
    try step(&world);
    try testing.expectEqual(State{}, state_of(&world));
    try testing.expect(world.get_property(camera, world.lookup_relation(LEFT_RELATION).?) == null);
    try testing.expect(world.get_property(camera, world.lookup_relation(STRENGTH_RELATION).?) == null);
}

test "D-310: the wobble moves both ways at its strength and eases off at the end" {
    try testing.expectEqual([2]i32{ 0, 0 }, offset(.{}, 5));
    var xs = false;
    var ys = false;
    for (0..PATTERN.len * FRAMES_PER_STEP) |c| {
        const o = offset(.{ .left = 10, .strength = 4 }, c);
        try testing.expect(@abs(o[0]) <= 4 and @abs(o[1]) <= 4);
        try testing.expect(o[0] != 0 or o[1] != 0);
        xs = xs or o[0] == -4;
        ys = ys or o[1] == 4;
    }
    try testing.expect(xs and ys);
    // The same frame draws the same offset; the last tick moves less, but still moves.
    try testing.expectEqual(offset(.{ .left = 10, .strength = 4 }, 7), offset(.{ .left = 10, .strength = 4 }, 7));
    try testing.expectEqual([2]i32{ 2, 0 }, offset(.{ .left = 1, .strength = 4 }, 0));
}
