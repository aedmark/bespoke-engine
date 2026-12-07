//! Facing (P60-04, D-281): the way each person faces, kept as one `Faces(Actor, Direction)`
//! fact so a save, a rewind, and a replay show the same stand loop, and a script can read it.
//!
//! A walking person faces the mark it is heading to, in eight directions; one that stops keeps
//! the last. `face <Actor> toward <Target>` turns a person toward a person, a mark, or a prop.
//! Both are read here once per tick from world positions, never from the display's interpolated
//! ones. Only a program that interned `Faces` (a stand loop, a `face` line, or a script that
//! reads it) keeps the fact, so every other game's facts are unchanged.
const std = @import("std");
const world_mod = @import("world.zig");
const spatial_mod = @import("spatial.zig");
const image_mod = @import("image.zig");
const reserved_mod = @import("reserved.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;
const SpatialSystem = spatial_mod.SpatialSystem;
const Point2D = spatial_mod.Point2D;
const Direction = image_mod.Direction;

/// The relation the engine keeps for the way each person faces.
pub const FACES_RELATION = "Faces";
/// The peripheral cue a `face` line emits, with the actor and the target as its two arguments.
pub const FACE_CUE_ID: u16 = 1;
/// The most people one tick turns.
pub const MAX_WALKERS: usize = 64;

pub const Turn = struct { actor: EntityId, target: EntityId };

/// The relation and direction entities a program that keeps `Faces` needs, interned at compile
/// time so the engine never adds an entity during a tick. A script that declared its own
/// `Faces` keeps it, and the engine leaves it alone (D-180).
pub fn intern(world: *World) !void {
    if (world.lookup_relation(FACES_RELATION) == null) _ = try world.intern_relation_kind(FACES_RELATION, .property, .entity);
    inline for (@typeInfo(Direction).@"enum".field_names) |field| _ = try world.intern_entity(@field(Direction, field).entity_name());
}

/// The way `actor` faces, or null when no fact says.
pub fn facing(world: *const World, actor: EntityId) ?Direction {
    const rel = world.lookup_relation(FACES_RELATION) orelse return null;
    const fact = world.find_first(actor, rel, null) orelse return null;
    const name = world.get_entity_name(EntityId.from_int(fact.object_or_value)) orelse return null;
    return Direction.from_entity_name(name);
}

/// The way a walking agent heads: toward the next mark on its path, or the spot past it
/// (D-282), in eight directions.
pub fn heading(spatial: *const SpatialSystem, agent: *const spatial_mod.MotorAgent) ?Direction {
    const next = agent.next_point(&spatial.graph) orelse return null;
    return Direction.eight_way(next.x - agent.pos.x, next.y - agent.pos.y);
}

/// Updates `Faces` for every walking person, in entity order, then for each `face` line this
/// tick ran, in the order they ran, so a `face` after a `walk` in one tick wins until the walk
/// moves the person on.
pub fn step(world: *World, spatial: *const SpatialSystem, turns: []const Turn) !void {
    if (world.lookup_relation(FACES_RELATION) == null) return;
    if (!reserved_mod.engine_may_use(world, FACES_RELATION)) return;
    var walkers: [MAX_WALKERS]EntityId = undefined;
    var n: usize = 0;
    var it = spatial.agents.keyIterator();
    while (it.next()) |key| {
        if (n == walkers.len) break;
        walkers[n] = key.*;
        n += 1;
    }
    std.mem.sort(EntityId, walkers[0..n], {}, struct {
        fn lt(_: void, a: EntityId, b: EntityId) bool {
            return a.to_int() < b.to_int();
        }
    }.lt);
    for (walkers[0..n]) |walker| {
        const agent = spatial.agents.getPtr(walker) orelse continue;
        if (heading(spatial, agent)) |dir| try set(world, walker, dir);
    }
    // Someone whose walk ended this tick where a prop's walk-to line stands them faces as the
    // line says, or toward the prop (P62-02, D-295): read from where they stopped, so a typed
    // command, a click, and a script's walk turn alike, and nothing new is saved.
    for (spatial.stopped.items) |walker| {
        const agent = spatial.agents.getPtr(walker) orelse continue;
        if (at_walk_to(spatial, agent)) |dir| try set(world, walker, dir);
    }
    for (turns) |t| {
        const agent = spatial.agents.getPtr(t.actor) orelse continue;
        const to = target_point(world, spatial, agent, t.target) orelse continue;
        if (Direction.eight_way(to.x - agent.pos.x, to.y - agent.pos.y)) |dir| try set(world, t.actor, dir);
    }
    // Someone whose feet are in a walk area with a facing (stairs, a ladder) faces its way,
    // walking or standing, whatever else turned them this tick (P62-03, D-297).
    for (walkers[0..n]) |walker| {
        const agent = spatial.agents.getPtr(walker) orelse continue;
        if (spatial.area_facing(agent)) |dir| try set(world, walker, dir);
    }
}

/// Turns `actor` toward `other`, and `other` toward `actor` while it stands still (P61-04,
/// D-284): what a player's verb on a person does once the walk beside them ends, so the two
/// face each other. A walking `other` keeps the way its walk heads. Nothing changes in a
/// program that does not keep `Faces`.
pub fn face_each_other(world: *World, spatial: *const SpatialSystem, actor: EntityId, other: EntityId) !void {
    if (world.lookup_relation(FACES_RELATION) == null) return;
    if (!reserved_mod.engine_may_use(world, FACES_RELATION)) return;
    const a = spatial.agents.getPtr(actor) orelse return;
    const b = spatial.agents.getPtr(other) orelse return;
    if (Direction.eight_way(b.pos.x - a.pos.x, b.pos.y - a.pos.y)) |dir| try set(world, actor, dir);
    if (!b.is_moving) if (Direction.eight_way(a.pos.x - b.pos.x, a.pos.y - b.pos.y)) |dir| try set(world, other, dir);
}

/// The way `agent`, standing still, faces at a prop's walk-to point in its room, or null when
/// it stands at none. Within one world unit counts, since a spot someone else stands on moves to
/// their edge (D-290).
fn at_walk_to(spatial: *const SpatialSystem, agent: *const spatial_mod.MotorAgent) ?Direction {
    const here = spatial.graph.get_waypoint(agent.current_wp) orelse return null;
    for (spatial.walk_tos.items) |w| {
        const reach = spatial.prop_reach(here.room, w.entity) orelse continue;
        if (@abs(reach.stand.x - agent.pos.x) > 1 or @abs(reach.stand.y - agent.pos.y) > 1) continue;
        if (reach.facing) |dir| return dir;
        const prop = spatial.prop_point(here.room, w.entity) orelse continue;
        return Direction.eight_way(prop.x - agent.pos.x, prop.y - agent.pos.y);
    }
    return null;
}

/// Where a `face` target stands: a person, a mark in the actor's room, or a prop's spot there.
fn target_point(world: *const World, spatial: *const SpatialSystem, agent: *const spatial_mod.MotorAgent, target: EntityId) ?Point2D {
    if (spatial.agents.getPtr(target)) |other| return other.pos;
    const here = spatial.graph.get_waypoint(agent.current_wp) orelse return null;
    if (world.get_entity_name(target)) |name| {
        if (spatial.graph.find_waypoint_in_room(here.room, name)) |wp| return spatial.graph.get_waypoint(wp).?.pos;
    }
    for (spatial.hotspots.items) |hs| {
        if (hs.entity == target and hs.room == here.room) return hs.pos;
    }
    return null;
}

fn set(world: *World, actor: EntityId, dir: Direction) !void {
    const rel = world.lookup_relation(FACES_RELATION).?;
    const want = world.lookup_entity(dir.entity_name()) orelse return error.UninternedDirection;
    if (world.find_first(actor, rel, null)) |fact| {
        if (fact.object_or_value == want.to_int()) return;
        _ = world.forget(actor, rel, null);
    }
    try world.remember(actor, rel, want.to_int(), 0);
}
