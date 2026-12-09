//! The camera over a wide room (P64-02, D-308). A room is as wide as its backdrop, 320 to 1280
//! art pixels, and the stage shows 320 of it. Where the camera stands is world state: `#` facts
//! of the `Camera` entity, stepped once a tick by the host after the walkers, so saves,
//! rewinds, branch worlds, and headless transcripts agree on it. The display eases between
//! ticks. A room one screen wide keeps no camera facts at all, so a game without a wide room
//! has the facts it always had.
//!
//! Scripts give orders with `pan camera to <Mark> [over <N> ticks]`, `camera at <Mark>`, and
//! `camera follows <Actor>`, which `remember` an order and its target; the next step takes the
//! order and forgets it.
const std = @import("std");
const world_mod = @import("world.zig");
const image_mod = @import("image.zig");
const spatial_mod = @import("spatial.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;

pub const CAMERA_ENTITY = "Camera";

/// The camera's left edge, in the room's art pixels.
pub const X_RELATION = "#CameraX";
/// What the camera does: follow, hold, or pan (`Mode`).
pub const MODE_RELATION = "#CameraMode";
/// The actor followed; none follows the player.
pub const FOLLOWS_RELATION = "#CameraFollows";
/// A pan's left edge to reach, and the ticks left to reach it.
pub const GOAL_RELATION = "#CameraGoal";
pub const LEFT_RELATION = "#CameraLeft";
/// The scene the facts belong to; a change of scene starts the camera afresh.
pub const SCENE_RELATION = "#CameraScene";
/// A script's order (`Order`, with a pan's ticks above it) and the mark or actor it names.
pub const ORDER_RELATION = "#CameraOrder";
pub const ON_RELATION = "#CameraOn";
/// The party member the player plays (D-222), written by a party switch in a program with a
/// wide room: the one a new room's camera follows. Kept through rooms one screen wide, since it
/// says who is played, not where the camera stands.
pub const PLAYER_RELATION = "#CameraPlayer";

pub const Mode = enum(u32) { follow = 0, hold = 1, pan = 2 };
pub const Order = enum(u32) { follows = 0, at = 1, pan = 2 };

/// The most ticks a pan may take: a minute at the default clock.
pub const MAX_PAN_TICKS: u32 = 60;

/// The screen's middle third (D-308): a followed actor inside it does not move the camera.
pub const THIRD_LO: i32 = 107;
pub const THIRD_HI: i32 = 213;

/// An order as `remember` writes it: what, and a pan's ticks.
pub fn pack_order(order: Order, ticks: u32) u32 {
    return @intFromEnum(order) | (ticks << 4);
}

fn relation(world: *World, name: []const u8, value: world_mod.ObjectKind) !world_mod.RelationKind {
    return world.intern_relation_kind(name, .property, value);
}

fn get(world: *const World, camera: EntityId, name: []const u8) ?u32 {
    const rel = world.lookup_relation(name) orelse return null;
    return world.get_property(camera, rel);
}

fn set(world: *World, camera: EntityId, name: []const u8, value: world_mod.ObjectKind, v: u32) !void {
    if (get(world, camera, name) == v) return;
    try world.remember(camera, try relation(world, name, value), v, 0);
}

fn clear(world: *World, camera: EntityId, name: []const u8) void {
    const rel = world.lookup_relation(name) orelse return;
    if (world.get_property(camera, rel) == null) return;
    _ = world.forget(camera, rel, null);
}

/// The left edge the camera may take in a room `room_w` wide, clamped to its edges.
pub fn clamp_x(x: i32, room_w: u16) u32 {
    const most: i32 = @as(i32, room_w) - image_mod.ART_WIDTH;
    return @intCast(std.math.clamp(x, 0, @max(0, most)));
}

/// Where `who` stands, in art pixels across the room; null when it has no place.
fn art_x(spatial: *const spatial_mod.SpatialSystem, who: EntityId) ?i32 {
    const agent = spatial.agents.get(who) orelse return null;
    return @intCast(spatial_mod.world_to_art(agent.pos).x);
}

/// Where mark `mark` stands, in art pixels across its room.
fn mark_x(world: *const World, spatial: *const spatial_mod.SpatialSystem, mark: EntityId, room: EntityId) ?i32 {
    const name = world.get_entity_name(mark) orelse return null;
    const wp = spatial.graph.find_waypoint_in_room(room, name) orelse return null;
    const w = spatial.graph.get_waypoint(wp) orelse return null;
    return @intCast(spatial_mod.world_to_art(w.pos).x);
}

/// The camera's left edge in `world`, or 0 when it keeps none (a room one screen wide).
pub fn x_of(world: *const World) u32 {
    const camera = world.lookup_entity(CAMERA_ENTITY) orelse return 0;
    return get(world, camera, X_RELATION) orelse 0;
}

/// The camera's left edge over `scene`: its edge when the camera stands over that scene, and 0
/// for any other, such as a room the player watches (D-138), since the camera's facts are the
/// player's room's. Null `scene` (every room on stage) reads the edge as it is.
pub fn x_in(world: *const World, scene: ?EntityId) u32 {
    const here = scene orelse return x_of(world);
    const camera = world.lookup_entity(CAMERA_ENTITY) orelse return 0;
    if (get(world, camera, SCENE_RELATION) != here.to_int()) return 0;
    return get(world, camera, X_RELATION) orelse 0;
}

/// The party member a party switch made the one played, or null when none has (D-222).
pub fn player_of(world: *const World) ?EntityId {
    const camera = world.lookup_entity(CAMERA_ENTITY) orelse return null;
    return EntityId.from_int(get(world, camera, PLAYER_RELATION) orelse return null);
}

/// Records `member` as the one played, for a program with a wide room (D-222, D-308).
pub fn set_player(world: *World, member: EntityId) !void {
    const camera = try world.intern_entity(CAMERA_ENTITY);
    try set(world, camera, PLAYER_RELATION, .entity, member.to_int());
}

/// Steps the camera one tick (D-308) for the stage on `scene`, `room_w` art pixels wide, with
/// `player` followed when no `camera follows` names someone. A room one screen wide drops any
/// camera facts and takes no orders but forgets them.
pub fn step(world: *World, spatial: *const spatial_mod.SpatialSystem, scene: ?EntityId, room_w: u16, player: ?EntityId) !void {
    const existing = world.lookup_entity(CAMERA_ENTITY);
    const here = scene orelse return;
    if (room_w <= image_mod.ART_WIDTH) {
        const camera = existing orelse return;
        inline for (.{ X_RELATION, MODE_RELATION, FOLLOWS_RELATION, GOAL_RELATION, LEFT_RELATION, SCENE_RELATION, ORDER_RELATION, ON_RELATION }) |name| clear(world, camera, name);
        return;
    }
    const camera = existing orelse try world.intern_entity(CAMERA_ENTITY);
    var x: i32 = @intCast(get(world, camera, X_RELATION) orelse 0);
    var mode: Mode = std.enums.fromInt(Mode, get(world, camera, MODE_RELATION) orelse 0) orelse .follow;
    var fresh = false;
    if (get(world, camera, SCENE_RELATION) != here.to_int()) {
        // A new room starts following the player, centred on them at once.
        try set(world, camera, SCENE_RELATION, .entity, here.to_int());
        clear(world, camera, FOLLOWS_RELATION);
        clear(world, camera, GOAL_RELATION);
        clear(world, camera, LEFT_RELATION);
        mode = .follow;
        fresh = true;
    }
    if (get(world, camera, ORDER_RELATION)) |packed_order| {
        const on: EntityId = if (get(world, camera, ON_RELATION)) |v| EntityId.from_int(v) else .none;
        clear(world, camera, ORDER_RELATION);
        clear(world, camera, ON_RELATION);
        switch (std.enums.fromInt(Order, packed_order & 0xF) orelse .follows) {
            .follows => {
                mode = .follow;
                if (on != .none) try set(world, camera, FOLLOWS_RELATION, .entity, on.to_int()) else clear(world, camera, FOLLOWS_RELATION);
                clear(world, camera, GOAL_RELATION);
                clear(world, camera, LEFT_RELATION);
            },
            .at, .pan => |o| if (mark_x(world, spatial, on, here)) |mx| {
                const goal = clamp_x(mx - @divTrunc(@as(i32, image_mod.ART_WIDTH), 2), room_w);
                const ticks = @min(packed_order >> 4, MAX_PAN_TICKS);
                if (o == .at or ticks == 0) {
                    x = @intCast(goal);
                    mode = .hold;
                    clear(world, camera, GOAL_RELATION);
                    clear(world, camera, LEFT_RELATION);
                } else {
                    mode = .pan;
                    try set(world, camera, GOAL_RELATION, .number, goal);
                    try set(world, camera, LEFT_RELATION, .number, ticks);
                }
            },
        }
    }
    switch (mode) {
        .follow => {
            const who: ?EntityId = if (get(world, camera, FOLLOWS_RELATION)) |v| EntityId.from_int(v) else player;
            if (who) |w| if (art_x(spatial, w)) |ax| {
                if (fresh) {
                    x = ax - @divTrunc(@as(i32, image_mod.ART_WIDTH), 2);
                } else if (ax < x + THIRD_LO) {
                    x = ax - THIRD_LO;
                } else if (ax > x + THIRD_HI) {
                    x = ax - THIRD_HI;
                }
            };
        },
        .pan => {
            const goal: i32 = @intCast(get(world, camera, GOAL_RELATION) orelse @as(u32, @intCast(@max(0, x))));
            const left: i32 = @intCast(get(world, camera, LEFT_RELATION) orelse 1);
            // An even share of the way left each tick, so the pan lands on its last tick.
            x += @divTrunc(goal - x, @max(1, left));
            if (left <= 1) {
                x = goal;
                mode = .hold;
                clear(world, camera, GOAL_RELATION);
                clear(world, camera, LEFT_RELATION);
            } else try set(world, camera, LEFT_RELATION, .number, @intCast(left - 1));
        },
        .hold => {},
    }
    try set(world, camera, X_RELATION, .number, clamp_x(x, room_w));
    try set(world, camera, MODE_RELATION, .number, @intFromEnum(mode));
}

test "D-308: the camera follows within the middle third, cuts and pans to marks, and starts afresh in a new room" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const quay = try world.intern_entity("Quay");
    const hero = try world.intern_entity("Hero");
    const at = struct {
        fn wp(sp: *spatial_mod.SpatialSystem, room: EntityId, x: u32, name: []const u8) !spatial_mod.WaypointId {
            const p = spatial_mod.art_to_world(x, 100);
            return sp.graph.add_waypoint(room, p.x, p.y, name);
        }
    };
    const left = try at.wp(&spatial, quay, 40, "Left");
    const mid = try at.wp(&spatial, quay, 300, "Mid");
    const far = try at.wp(&spatial, quay, 600, "Far");
    _ = try world.intern_entity("Mid");
    const far_e = try world.intern_entity("Far");
    try spatial.register_entity(hero, left, 2);

    // A room one screen wide keeps no camera facts.
    try step(&world, &spatial, quay, 320, hero);
    try testing.expect(world.lookup_entity(CAMERA_ENTITY) == null);

    // A wide room centres on the player at once, within its edges: the hero at 40 puts it at 0.
    try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(@as(u32, 0), x_of(&world));
    // Inside the middle third nothing moves; past it the camera moves just enough.
    spatial.agents.getPtr(hero).?.pos = spatial.graph.get_waypoint(mid).?.pos;
    try step(&world, &spatial, quay, 640, hero);
    const hx: i32 = @intCast(spatial_mod.world_to_art(spatial.agents.get(hero).?.pos).x);
    try testing.expectEqual(clamp_x(hx - THIRD_HI, 640), x_of(&world));
    const before = x_of(&world);
    spatial.agents.getPtr(hero).?.pos = spatial_mod.art_to_world(@intCast(@as(i32, @intCast(before)) + 160), 100);
    try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(before, x_of(&world));
    // It never passes the room's far edge.
    spatial.agents.getPtr(hero).?.pos = spatial.graph.get_waypoint(far).?.pos;
    for (0..3) |_| try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(@as(u32, 320), x_of(&world));

    // `camera at Mid` cuts at once and holds while the hero walks away.
    const camera = world.lookup_entity(CAMERA_ENTITY).?;
    const order = struct {
        fn give(w: *World, cam: EntityId, o: Order, ticks: u32, on: EntityId) !void {
            try w.remember(cam, try relation(w, ON_RELATION, .entity), on.to_int(), 0);
            try w.remember(cam, try relation(w, ORDER_RELATION, .number), pack_order(o, ticks), 0);
        }
    };
    const mid_x: i32 = @intCast(spatial_mod.world_to_art(spatial.graph.get_waypoint(mid).?.pos).x);
    try order.give(&world, camera, .at, 0, world.lookup_entity("Mid").?);
    try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(clamp_x(mid_x - 160, 640), x_of(&world));
    try testing.expect(get(&world, camera, ORDER_RELATION) == null);
    const held = x_of(&world);
    try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(held, x_of(&world));

    // A pan over 4 ticks reaches the far mark's centring on its fourth tick, an even share each.
    try order.give(&world, camera, .pan, 4, far_e);
    var seen: [4]u32 = undefined;
    for (&seen) |*v| {
        try step(&world, &spatial, quay, 640, hero);
        v.* = x_of(&world);
    }
    try testing.expect(seen[0] > held and seen[1] > seen[0] and seen[2] > seen[1]);
    try testing.expectEqual(@as(u32, 320), seen[3]);
    try testing.expectEqual(@intFromEnum(Mode.hold), get(&world, camera, MODE_RELATION).?);

    // `camera follows Hero` lets go of the hold; a new room starts afresh on the player.
    try order.give(&world, camera, .follows, 0, hero);
    spatial.agents.getPtr(hero).?.pos = spatial.graph.get_waypoint(left).?.pos;
    try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(@as(u32, 0), x_of(&world));
    const office = try world.intern_entity("Office");
    try step(&world, &spatial, office, 640, hero);
    try testing.expectEqual(office.to_int(), get(&world, camera, SCENE_RELATION).?);
    // Back to one screen: the facts go.
    try step(&world, &spatial, office, 320, hero);
    try testing.expect(get(&world, camera, X_RELATION) == null);
}

test "D-308: a watched room reads no other room's camera, and the member played outlasts a narrow room" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const quay = try world.intern_entity("Quay");
    const office = try world.intern_entity("Office");
    const hero = try world.intern_entity("Hero");
    const far = try spatial.graph.add_waypoint(quay, spatial_mod.art_to_world(600, 100).x, spatial_mod.art_to_world(600, 100).y, "Far");
    try spatial.register_entity(hero, far, 2);
    try step(&world, &spatial, quay, 640, hero);
    try testing.expectEqual(@as(u32, 320), x_in(&world, quay));
    try testing.expectEqual(@as(u32, 320), x_in(&world, null));
    try testing.expectEqual(@as(u32, 0), x_in(&world, office));

    try set_player(&world, hero);
    try step(&world, &spatial, office, 320, hero);
    try testing.expectEqual(hero, player_of(&world).?);
}
