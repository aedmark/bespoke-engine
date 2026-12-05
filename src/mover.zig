//! Movers (P60-01, D-278): an actor that keeps moving across its room's marks until stopped,
//! with no routine waiting on it. `wander`, `follow`, and `chase` write one bookkeeping fact
//! on the actor (D-164), so a save, a rewind, and an undo carry the motion as they carry any
//! fact; `step` reads those facts once per tick and plans walks for actors standing still.
//!
//! Each actor holds at most one mover: the statements forget the other two relations before
//! they remember theirs, and `walk` and `stop` forget all three, so an explicit walk always
//! wins over a mover.
const std = @import("std");
const world_mod = @import("world.zig");
const spatial_mod = @import("spatial.zig");
const dice_mod = @import("dice.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;
const SpatialSystem = spatial_mod.SpatialSystem;
const WaypointId = spatial_mod.WaypointId;

/// `#Wanders(Actor)`: the actor walks to a random mark in its room, rests, and goes again.
pub const WANDERS_RELATION = "#Wanders";
/// `#Follows(Actor, Target)`: the actor stays near the target (D-229), walking when it is not.
pub const FOLLOWS_RELATION = "#Follows";
/// `#Chases(Actor, Target)`: the actor walks to the target until both stand on one mark, then
/// the mover ends and the host fires `Catches(Actor, Target)`.
pub const CHASES_RELATION = "#Chases";
/// The cue a chase fires when it catches its target.
pub const CATCHES_CUE = "Catches";
/// The relation an agenda's pursuer carries (D-056); a pursuing actor's mover waits.
const PURSUING_RELATION = "Pursuing";

/// One in this many idle ticks a wanderer sets off, so it rests about this long on each mark.
/// It rolls the game's own dice (D-184), so a seeded run wanders the same way every time.
pub const WANDER_REST_ODDS: u32 = 3;
/// The most movers one tick steps, and the most catches it reports.
pub const MAX_MOVERS: usize = 64;

pub const Catch = struct { actor: EntityId, target: EntityId };

/// Forgets any mover on `actor`, as `stop` and `walk` do. A relation the script never used is
/// not interned, so a program with no movers writes nothing here.
pub fn clear(world: *World, actor: EntityId) !void {
    inline for (.{ WANDERS_RELATION, FOLLOWS_RELATION, CHASES_RELATION }) |name| {
        if (world.lookup_relation(name)) |rel| {
            _ = world.forget(actor, rel, null);
        }
    }
}

const Kind = enum { wanders, follows, chases };

const Mover = struct { actor: EntityId, kind: Kind, target: EntityId = .none };

/// Moves every actor that holds a mover and stands still, and returns the chases that caught
/// their target this tick (the mover already ended; the host fires `Catches`). Runs after the
/// agendas move their pursuers, so an actor an agenda is moving is left to it.
pub fn step(world: *World, spatial: *SpatialSystem, dice: *dice_mod.Dice, out: []Catch) !usize {
    var movers: [MAX_MOVERS]Mover = undefined;
    var n: usize = 0;
    // Collected first: planning a walk does not touch facts, but a catch forgets one, and the
    // fact table must not change under a query.
    inline for (.{ .{ WANDERS_RELATION, Kind.wanders }, .{ FOLLOWS_RELATION, Kind.follows }, .{ CHASES_RELATION, Kind.chases } }) |pair| {
        if (world.lookup_relation(pair[0])) |rel| {
            var q = world.query(null, rel, null);
            while (q.next()) |fact| {
                if (n == movers.len) break;
                movers[n] = .{ .actor = fact.subject, .kind = pair[1], .target = if (pair[1] == .wanders) .none else EntityId.from_int(fact.object_or_value) };
                n += 1;
            }
        }
    }
    const pursuing = world.lookup_relation(PURSUING_RELATION);
    var caught: usize = 0;
    for (movers[0..n]) |m| {
        if (pursuing) |rel| if (world.find_first(m.actor, rel, null) != null) continue;
        const agent = spatial.agents.get(m.actor) orelse continue;
        switch (m.kind) {
            .wanders => {
                if (agent.is_moving) continue;
                // `roll` counts from 1: a one sets off.
                if (dice.roll(WANDER_REST_ODDS) != 1) continue;
                _ = try wander_once(world, spatial, dice, m.actor, agent.current_wp);
            },
            .follows => {
                const target = spatial.agents.get(m.target) orelse continue;
                if (agent.is_moving) continue;
                if (near(spatial, agent.current_wp, target.current_wp)) continue;
                const dest = try step_toward(world, spatial, agent.current_wp, target.current_wp) orelse continue;
                _ = try spatial.walk_to_with_world(world, m.actor, dest);
            },
            .chases => {
                const target = spatial.agents.get(m.target) orelse continue;
                if (agent.current_wp == target.current_wp and !agent.is_moving and !target.is_moving) {
                    if (caught == out.len) continue;
                    try clear(world, m.actor);
                    out[caught] = .{ .actor = m.actor, .target = m.target };
                    caught += 1;
                    continue;
                }
                // As an agenda's pursuer does (D-056): head for the mark the target last
                // reached, and re-plan when it reaches another.
                const dest = target.current_wp;
                if (agent.is_moving and agent.target_wp == dest) continue;
                if (!agent.is_moving and agent.current_wp == dest) continue;
                if (!same_room(spatial, agent.current_wp, dest)) continue;
                _ = try spatial.walk_to_with_world(world, m.actor, dest);
            },
        }
    }
    return caught;
}

/// Walks a wanderer to one of its room's other marks, chosen by the dice among those a walk
/// reaches; false when none does.
fn wander_once(world: *World, spatial: *SpatialSystem, dice: *dice_mod.Dice, actor: EntityId, from: WaypointId) !bool {
    const here = spatial.graph.get_waypoint(from) orelse return false;
    var options: [64]WaypointId = undefined;
    var count: usize = 0;
    for (spatial.graph.waypoints.items) |wp| {
        if (wp.room != here.room or wp.id == from) continue;
        if (spatial.waypoint_blocked(world, wp.id)) continue;
        if (count == options.len) break;
        options[count] = wp.id;
        count += 1;
    }
    if (count == 0) return false;
    // Start from a rolled mark and take the first a walk reaches, so a mark cut off by a
    // blocked walkway does not stall the wanderer.
    const start = dice.roll(@intCast(count)) - 1;
    for (0..count) |i| {
        if (try spatial.walk_to_with_world(world, actor, options[(start + i) % count])) return true;
    }
    return false;
}

/// The mark one short of `goal` on the route from `from`: where a follower stops, near the
/// target without standing on it. Null when no route reaches the goal, or the goal is in
/// another room (a follower does not leave its room on its own).
fn step_toward(world: *World, spatial: *SpatialSystem, from: WaypointId, goal: WaypointId) !?WaypointId {
    if (!same_room(spatial, from, goal)) return null;
    var blocked = std.array_list.Managed(WaypointId).init(spatial.allocator);
    defer blocked.deinit();
    for (spatial.graph.waypoints.items) |wp| {
        if (spatial.waypoint_blocked(world, wp.id)) try blocked.append(wp.id);
    }
    const path = (try spatial.graph.find_path_avoiding(from, goal, spatial.allocator, blocked.items)) orelse return null;
    defer spatial.allocator.free(path);
    if (path.len < 2) return null;
    return path[path.len - 2];
}

fn same_room(spatial: *const SpatialSystem, a: WaypointId, b: WaypointId) bool {
    const wa = spatial.graph.get_waypoint(a) orelse return false;
    const wb = spatial.graph.get_waypoint(b) orelse return false;
    return wa.room == wb.room;
}

/// One mark, or marks a walkway joins: the engine's `near` (D-229).
fn near(spatial: *const SpatialSystem, a: WaypointId, b: WaypointId) bool {
    if (a == b) return true;
    for (spatial.graph.edges.items) |edge| {
        if ((edge.from == a and edge.to == b) or (edge.from == b and edge.to == a)) return true;
    }
    return false;
}
