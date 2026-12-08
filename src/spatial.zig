const std = @import("std");
const world_mod = @import("world.zig");
const EntityId = world_mod.EntityId;
const RelationKind = world_mod.RelationKind;
const World = world_mod.World;
const grid_mod = @import("grid.zig");
const image_mod = @import("image.zig");
const walk_area_mod = @import("walk_area.zig");
pub const Grid = grid_mod.Grid;
pub const GridCell = grid_mod.Cell;

pub const WaypointId = u16;

pub const Point2D = struct {
    x: i32,
    y: i32,

    pub fn distance_to(self: Point2D, other: Point2D) u32 {
        const dx: i64 = @as(i64, self.x) - @as(i64, other.x);
        const dy: i64 = @as(i64, self.y) - @as(i64, other.y);
        const adx: u128 = @abs(dx);
        const ady: u128 = @abs(dy);
        const sq = adx * adx + ady * ady;
        const root = std.math.sqrt(sq);
        return @intCast(@min(root, @as(u128, std.math.maxInt(u32))));
    }
};

/// Where an art pixel stands in the world (P47-11, D-199): the centre of art pixel (`x`, `y`)
/// on the 320x180 art, rounded to the nearest world unit. The art is drawn 4x into the
/// 1280x720 frame, and `renderer.world_to_screen` puts world (wx, wy) at frame
/// (280 + 18 wx, 380 + 12 wy) at that size, so one world unit is 4.5 art pixels across and 3
/// down; the rounding moves a point by at most 2.25 art pixels across and 1.5 down. The
/// renderer's test "D-199: art_to_world inverts world_to_screen within half a unit" keeps the
/// two in step.
pub const ART_FRAME_SCALE: i32 = 4;
pub const WORLD_ORIGIN_X: i32 = 280;
pub const WORLD_ORIGIN_Y: i32 = 380;
pub const WORLD_UNIT_X: i32 = 18;
pub const WORLD_UNIT_Y: i32 = 12;

pub fn art_to_world(x: u32, y: u32) Point2D {
    const fx: i32 = @as(i32, @intCast(x)) * ART_FRAME_SCALE + @divTrunc(ART_FRAME_SCALE, 2);
    const fy: i32 = @as(i32, @intCast(y)) * ART_FRAME_SCALE + @divTrunc(ART_FRAME_SCALE, 2);
    return .{ .x = round_div(fx - WORLD_ORIGIN_X, WORLD_UNIT_X), .y = round_div(fy - WORLD_ORIGIN_Y, WORLD_UNIT_Y) };
}

/// Where world `p` is drawn in the 1280x720 frame, the space clicks measure distance in.
pub fn frame_point(p: Point2D) Point2D {
    return .{ .x = WORLD_ORIGIN_X + p.x * WORLD_UNIT_X, .y = WORLD_ORIGIN_Y + p.y * WORLD_UNIT_Y };
}

/// The art pixel whose centre is nearest, from the left and above, to where world `p` is drawn,
/// clamped to the art: the inverse a tool uses to show a world point on the art (D-200).
/// `art_to_world(world_to_art(p))` gives `p` back for any point drawn inside the art.
pub fn world_to_art(p: Point2D) struct { x: u32, y: u32 } {
    const fx = WORLD_ORIGIN_X + p.x * WORLD_UNIT_X - @divTrunc(ART_FRAME_SCALE, 2);
    const fy = WORLD_ORIGIN_Y + p.y * WORLD_UNIT_Y - @divTrunc(ART_FRAME_SCALE, 2);
    const ax = std.math.clamp(@divFloor(fx, ART_FRAME_SCALE), 0, image_mod.MAX_ROOM_WIDTH - 1);
    const ay = std.math.clamp(@divFloor(fy, ART_FRAME_SCALE), 0, 179);
    return .{ .x = @intCast(ax), .y = @intCast(ay) };
}

/// `a / b` rounded to the nearest whole number, halves away from zero; `b` is positive.
fn round_div(a: i32, b: i32) i32 {
    return if (a >= 0) @divTrunc(a + @divTrunc(b, 2), b) else -@divTrunc(-a + @divTrunc(b, 2), b);
}

/// A doorway between scenes (D-094, D-100, D-199): when the player's walk ends on `mark`
/// while `scene` is on stage, the stage changes to `to_scene` and the player stands on
/// `to_mark`. A player placed on an exit mark stays put; only a walk that ends there, or a walk
/// asked for while already standing there, leaves. Hosts list their own (`host.Exit`), and a
/// script declares its own in a room block (`CompiledProgram.exits`).
pub const Exit = struct {
    scene: []const u8,
    mark: []const u8,
    to_scene: []const u8,
    to_mark: []const u8,
    /// Where to add `mark` when the script declares no such mark: world coordinates in `scene`,
    /// joined to the nearest mark there. Script marks are spaced 20 units apart from 0, so a
    /// doorway past the last one would fall off the stage; this places it on screen. Script
    /// exits leave it null: their marks are declared.
    add_at: ?struct { x: i32, y: i32 } = null,
};

test "D-200: world_to_art inverts art_to_world for every point drawn inside the art" {
    var wy: i32 = -31;
    while (wy <= 28) : (wy += 1) {
        var wx: i32 = -15;
        while (wx <= 55) : (wx += 1) {
            const p = Point2D{ .x = wx, .y = wy };
            const a = world_to_art(p);
            try std.testing.expectEqual(p, art_to_world(a.x, a.y));
        }
    }
}

test "D-199: art pixels snap to the nearest world unit" {
    // Frame (280, 380) is world (0, 0): art pixel (70, 95) has its centre at frame (282, 382).
    try std.testing.expectEqual(Point2D{ .x = 0, .y = 0 }, art_to_world(70, 95));
    // Art (0, 0) centres at frame (2, 2): (2 - 280) / 18 = -15.4, (2 - 380) / 12 = -31.5.
    try std.testing.expectEqual(Point2D{ .x = -15, .y = -32 }, art_to_world(0, 0));
    // The art's far corner centres at frame (1278, 718): 55.4 and 28.2.
    try std.testing.expectEqual(Point2D{ .x = 55, .y = 28 }, art_to_world(319, 179));
}

pub const Waypoint = struct {
    id: WaypointId,
    room: EntityId,
    pos: Point2D,
    name: []const u8,
};

pub const Edge = struct {
    from: WaypointId,
    to: WaypointId,
    cost: u32,
};

pub const SpatialGraph = struct {
    allocator: std.mem.Allocator,
    waypoints: std.array_list.Managed(Waypoint),
    edges: std.array_list.Managed(Edge),

    pub fn init(allocator: std.mem.Allocator) SpatialGraph {
        return SpatialGraph{
            .allocator = allocator,
            .waypoints = std.array_list.Managed(Waypoint).init(allocator),
            .edges = std.array_list.Managed(Edge).init(allocator),
        };
    }

    pub fn deinit(self: *SpatialGraph) void {
        for (self.waypoints.items) |wp| {
            self.allocator.free(wp.name);
        }
        self.waypoints.deinit();
        self.edges.deinit();
    }

    /// Adds a waypoint in a given room.
    pub fn add_waypoint(self: *SpatialGraph, room: EntityId, x: i32, y: i32, name: []const u8) !WaypointId {
        if (self.waypoints.items.len >= std.math.maxInt(WaypointId)) return error.WaypointLimitExceeded;
        const id: WaypointId = @intCast(self.waypoints.items.len + 1);
        const owned_name = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned_name);
        try self.waypoints.append(.{
            .id = id,
            .room = room,
            .pos = .{ .x = x, .y = y },
            .name = owned_name,
        });
        return id;
    }

    /// Gets waypoint by ID.
    pub fn get_waypoint(self: *const SpatialGraph, id: WaypointId) ?Waypoint {
        if (id == 0 or id > self.waypoints.items.len) return null;
        return self.waypoints.items[id - 1];
    }

    /// Finds a waypoint by name.
    pub fn find_waypoint(self: *const SpatialGraph, name: []const u8) ?WaypointId {
        for (self.waypoints.items) |wp| {
            if (std.mem.eql(u8, wp.name, name)) return wp.id;
        }
        return null;
    }

    /// Counts waypoints in a given room/scene (P12-02, D-014).
    pub fn count_waypoints_in_room(self: *const SpatialGraph, room: EntityId) usize {
        var count: usize = 0;
        for (self.waypoints.items) |wp| {
            if (wp.room == room) count += 1;
        }
        return count;
    }

    /// Finds a waypoint by name within a specific room/scene (P12-02, D-014).
    pub fn find_waypoint_in_room(self: *const SpatialGraph, room: EntityId, name: []const u8) ?WaypointId {
        for (self.waypoints.items) |wp| {
            if (wp.room == room and std.mem.eql(u8, wp.name, name)) return wp.id;
        }
        return null;
    }

    /// Returns the first waypoint registered in a room/scene (P12-02, D-014).
    pub fn get_first_waypoint_in_room(self: *const SpatialGraph, room: EntityId) ?WaypointId {
        for (self.waypoints.items) |wp| {
            if (wp.room == room) return wp.id;
        }
        return null;
    }

    /// Connects two waypoints bidirectionally. If cost is null, uses Euclidean distance.
    pub fn connect(self: *SpatialGraph, a: WaypointId, b: WaypointId, cost: ?u32) !void {
        const wp_a = self.get_waypoint(a) orelse return error.WaypointNotFound;
        const wp_b = self.get_waypoint(b) orelse return error.WaypointNotFound;
        const c = cost orelse wp_a.pos.distance_to(wp_b.pos);

        try self.edges.append(.{ .from = a, .to = b, .cost = c });
        try self.edges.append(.{ .from = b, .to = a, .cost = c });
    }

    /// Moves a waypoint and resets every incident edge to the new Euclidean distance, so the
    /// A* heuristic (straight-line distance) stays admissible. Explicit edge costs on the moved
    /// node are replaced; the compiler, its only caller, connects marks by distance (P25-01).
    pub fn move_waypoint(self: *SpatialGraph, id: WaypointId, pos: Point2D) !void {
        if (id == 0 or id > self.waypoints.items.len) return error.WaypointNotFound;
        self.waypoints.items[id - 1].pos = pos;
        for (self.edges.items) |*edge| {
            if (edge.from != id and edge.to != id) continue;
            const a = self.waypoints.items[edge.from - 1].pos;
            const b = self.waypoints.items[edge.to - 1].pos;
            edge.cost = a.distance_to(b);
        }
    }

    /// Finds optimal path between two waypoints using A* pathfinding (P3-01).
    pub fn find_path(
        self: *const SpatialGraph,
        start: WaypointId,
        goal: WaypointId,
        allocator: std.mem.Allocator,
    ) !?[]WaypointId {
        return self.find_path_avoiding(start, goal, allocator, &.{});
    }

    /// Finds an optimal path while excluding locked waypoints (P24-02). The start may be blocked
    /// so an actor standing on a newly locked mark can still leave it; a blocked goal has no path.
    pub fn find_path_avoiding(
        self: *const SpatialGraph,
        start: WaypointId,
        goal: WaypointId,
        allocator: std.mem.Allocator,
        blocked: []const WaypointId,
    ) !?[]WaypointId {
        // A caller can name an id this graph does not hold: a mark from another build, or a
        // route built before the scene changed. No id outside 1..len is a waypoint, so no such
        // route exists; checking here keeps the score arrays indexed by id in range (D-236).
        const goal_wp = self.get_waypoint(goal) orelse return null;
        if (std.mem.indexOfScalar(WaypointId, blocked, goal) != null) return null;
        if (self.get_waypoint(start) == null) return null;
        if (start == goal) {
            const result = try allocator.alloc(WaypointId, 1);
            result[0] = start;
            return result;
        }

        const max_id = self.waypoints.items.len + 1;

        var open_set = std.AutoHashMap(WaypointId, void).init(allocator);
        defer open_set.deinit();
        try open_set.put(start, {});

        var came_from = try allocator.alloc(?WaypointId, max_id);
        defer allocator.free(came_from);
        @memset(came_from, null);

        var g_score = try allocator.alloc(u32, max_id);
        defer allocator.free(g_score);
        @memset(g_score, std.math.maxInt(u32));
        g_score[start] = 0;

        var f_score = try allocator.alloc(u32, max_id);
        defer allocator.free(f_score);
        @memset(f_score, std.math.maxInt(u32));
        const start_wp = self.get_waypoint(start) orelse return null;
        f_score[start] = start_wp.pos.distance_to(goal_wp.pos);

        while (open_set.count() > 0) {
            // Find lowest f_score in open_set
            var current: WaypointId = 0;
            var min_f: u32 = std.math.maxInt(u32);
            var it = open_set.keyIterator();
            while (it.next()) |k| {
                if (f_score[k.*] < min_f) {
                    min_f = f_score[k.*];
                    current = k.*;
                }
            }

            if (current == goal) {
                // Reconstruct path
                var path_list = std.array_list.Managed(WaypointId).init(allocator);
                defer path_list.deinit();
                var curr: ?WaypointId = goal;
                while (curr) |c| {
                    try path_list.append(c);
                    curr = came_from[c];
                }
                // Reverse to get start -> goal order
                std.mem.reverse(WaypointId, path_list.items);
                const slice = try path_list.toOwnedSlice();
                return slice;
            }

            _ = open_set.remove(current);

            // Explore neighbors
            for (self.edges.items) |edge| {
                if (edge.from == current) {
                    const neighbor = edge.to;
                    // An edge can name a waypoint that is no longer present; the id indexes
                    // `g_score`, so it must be in range before it is used (D-236).
                    if (neighbor == 0 or neighbor >= max_id) continue;
                    if (std.mem.indexOfScalar(WaypointId, blocked, neighbor) != null) continue;
                    // Edge costs are distances within the stage, so this cannot overflow for a
                    // graph the compiler built; a package-fed or hand-built graph can still
                    // hand in costs near u32's end, and saturating reads that route as
                    // unreachable instead of wrapping to a cheap one (D-236).
                    const tentative_g = g_score[current] +| edge.cost;
                    if (tentative_g < g_score[neighbor]) {
                        came_from[neighbor] = current;
                        g_score[neighbor] = tentative_g;
                        const neighbor_wp = self.get_waypoint(neighbor) orelse continue;
                        f_score[neighbor] = tentative_g +| neighbor_wp.pos.distance_to(goal_wp.pos);
                        try open_set.put(neighbor, {});
                    }
                }
            }
        }

        return null; // No path found
    }
};

test "D-236: find_path_avoiding refuses ids off the graph and saturates an overflowing cost" {
    const testing = std.testing;
    var graph = SpatialGraph.init(testing.allocator);
    defer graph.deinit();
    const a = try graph.add_waypoint(.none, 0, 0, "A");
    const b = try graph.add_waypoint(.none, 10, 0, "B");
    const c = try graph.add_waypoint(.none, 20, 0, "C");

    // 0 and the id past the end are not waypoints, in either position.
    try testing.expect((try graph.find_path(0, b, testing.allocator)) == null);
    try testing.expect((try graph.find_path(a, 0, testing.allocator)) == null);
    try testing.expect((try graph.find_path(a, c + 1, testing.allocator)) == null);
    try testing.expect((try graph.find_path(c + 1, a, testing.allocator)) == null);
    try testing.expect((try graph.find_path(c + 1, c + 1, testing.allocator)) == null);

    // Two edges that sum past u32 read as no route, rather than wrapping to a cheap one; the
    // first step alone still fits, so the graph itself is sound.
    const half: u32 = std.math.maxInt(u32) / 2 + 1;
    try graph.connect(a, b, half);
    try graph.connect(b, c, half);
    try testing.expect((try graph.find_path(a, c, testing.allocator)) == null);
    const one = (try graph.find_path(a, b, testing.allocator)).?;
    defer testing.allocator.free(one);
    try testing.expectEqualSlices(WaypointId, &.{ a, b }, one);
}

/// Tracks active movement along a waypoint path for an entity (P3-02).
pub const MotorAgent = struct {
    entity: EntityId,
    pos: Point2D,
    current_wp: WaypointId,
    target_wp: ?WaypointId,
    path: ?[]WaypointId,
    path_index: usize,
    speed: u32, // units per tick
    is_moving: bool,
    arrived: bool,
    /// Set when a walk intent completes, including a walk to the waypoint the agent already
    /// stands on; cleared once the VM has evaluated arrival rules (P32-18, D-036). Unlike
    /// `arrived`, which stays true while the agent rests, this marks the arrival itself. A
    /// teleport (`transition_actor`) is not an arrival.
    arrival_pending: bool = false,
    /// The walk in progress brings the player over to act on something (D-092): its end is not
    /// an arrival, so the action's own handler decides what happens there (D-220). Any new
    /// walk clears it.
    to_act: bool = false,
    /// Where a walk goes on to after its last mark (P60-05, D-282): a world point a ground
    /// click picked on a walk area's floor. Held only while walking there; once reached the
    /// agent rests on it, off its mark, with `current_wp` the mark it walked through, whose line
    /// to the spot is on the floor, so the next walk goes back along that line first.
    spot: ?Point2D = null,
    /// The turns of a walk across a walk area's floor (P61-05, D-285), walked in order before
    /// the walk's mark or spot: a route the host planned round the floor's corners and people's
    /// feet when the player clicked. Held in place so a save and a snapshot copy it whole; only
    /// `via[via_index..via_len]` is still to walk. Every other walk clears it.
    via: [MAX_VIA]Point2D = @splat(.{ .x = 0, .y = 0 }),
    via_len: u8 = 0,
    via_index: u8 = 0,
    /// What this walker's last floor search that found no route learned (D-289), so it does
    /// not search again each tick while it walks on through and nobody moves. A cache, never
    /// saved: without it the next search finds the same.
    no_route: ?walk_area_mod.NoRoute = null,
    /// Ticks this walker has stood still because someone is in its way and it has no way round
    /// (D-291), up to `WAIT_TICKS`; at that it walks on through. Every new walk starts it at 0.
    /// Saved from save version 5, since it decides whether the walker moves next tick.
    waited: u8 = 0,

    /// How long a walker with no way round waits before it walks on through (D-291).
    pub const WAIT_TICKS: u8 = 2;

    /// The most turns a walk across the floor holds (D-285).
    pub const MAX_VIA: usize = 16;

    pub fn init(entity: EntityId, start_wp: WaypointId, pos: Point2D, speed: u32) MotorAgent {
        return MotorAgent{
            .entity = entity,
            .pos = pos,
            .current_wp = start_wp,
            .target_wp = null,
            .path = null,
            .path_index = 0,
            .speed = speed,
            .is_moving = false,
            .arrived = false,
        };
    }

    pub fn deinit(self: *MotorAgent, allocator: std.mem.Allocator) void {
        if (self.path) |p| {
            allocator.free(p);
            self.path = null;
        }
        self.forget_no_route(allocator);
    }

    /// Drops what a failed floor search learned (D-289).
    pub fn forget_no_route(self: *MotorAgent, allocator: std.mem.Allocator) void {
        if (self.no_route) |*nr| nr.deinit(allocator);
        self.no_route = null;
    }

    /// Sets a new path for this agent.
    pub fn set_path(self: *MotorAgent, allocator: std.mem.Allocator, path: []WaypointId) void {
        if (self.path) |p| allocator.free(p);
        self.to_act = false;
        self.spot = null;
        self.clear_via();
        self.path = path;
        // If first waypoint is current position, start moving toward second waypoint
        if (path.len > 0 and path[0] == self.current_wp) {
            self.path_index = 1;
        } else {
            self.path_index = 0;
        }
        self.is_moving = self.path_index < path.len;
        self.arrived = !self.is_moving;
        if (self.arrived and path.len > 0) self.arrival_pending = true;
        if (path.len > 0) {
            self.target_wp = path[path.len - 1];
        }
    }

    /// Drops a route's turns (D-285), as every new walk does, and starts its wait afresh
    /// (D-291). A replan of the same walk sets its turns without this (`route_on_floor`).
    pub fn clear_via(self: *MotorAgent) void {
        self.via_len = 0;
        self.via_index = 0;
        self.waited = 0;
    }

    /// The turns of a route across the floor still to walk (D-285).
    pub fn via_left(self: *const MotorAgent) []const Point2D {
        return self.via[self.via_index..self.via_len];
    }

    /// Where the walk heads next: a route's next turn (D-285), else the next mark on its path,
    /// else the spot past it (D-282).
    pub fn next_point(self: *const MotorAgent, graph: *const SpatialGraph) ?Point2D {
        if (!self.is_moving) return null;
        if (self.via_index < self.via_len) return self.via[self.via_index];
        if (self.path) |path| if (self.path_index < path.len) {
            const wp = graph.get_waypoint(path[self.path_index]) orelse return null;
            return wp.pos;
        };
        return self.spot;
    }

    /// Advances movement by 1 tick (P3-02).
    pub fn step_tick(self: *MotorAgent, graph: *const SpatialGraph) void {
        if (!self.is_moving) return;
        // A route's turns come first (D-285); reaching one is no arrival, and the walk's mark
        // or spot follows them as it would a walk with no turns.
        if (self.via_index < self.via_len) {
            if (self.speed == 0) return;
            if (self.step_toward(self.via[self.via_index])) self.via_index += 1;
            return;
        }
        const path: []const WaypointId = self.path orelse &.{};
        if (self.path == null and self.spot == null) return;

        if (self.path_index >= path.len) {
            // The marks are walked; a spot past them is walked to as a last leg (D-282).
            if (self.spot) |spot| {
                if (self.speed == 0) return;
                if (self.step_toward(spot)) {
                    self.spot = null;
                    self.is_moving = false;
                    self.arrived = true;
                    // A spot off the marks is not an arrival at a mark: no arrival rule or
                    // doorway reacts to it.
                    self.arrival_pending = false;
                }
                return;
            }
            self.is_moving = false;
            self.arrived = true;
            self.arrival_pending = !self.to_act;
            return;
        }

        const next_wp_id = path[self.path_index];
        const next_wp = graph.get_waypoint(next_wp_id) orelse {
            self.is_moving = false;
            return;
        };

        if (self.speed == 0) return;

        if (self.step_toward(next_wp.pos)) {
            self.current_wp = next_wp_id;
            self.path_index += 1;

            if (self.path_index >= path.len and self.spot == null) {
                self.is_moving = false;
                self.arrived = true;
                self.arrival_pending = !self.to_act;
            }
        }
    }

    /// Steps `speed` units toward `goal`, landing on it when it is that near. True on landing.
    fn step_toward(self: *MotorAgent, goal: Point2D) bool {
        const dist = self.pos.distance_to(goal);
        if (dist <= self.speed) {
            self.pos = goal;
            return true;
        }
        const dx: i64 = @as(i64, goal.x) - @as(i64, self.pos.x);
        const dy: i64 = @as(i64, goal.y) - @as(i64, self.pos.y);
        const spd: i64 = @intCast(self.speed);
        const d: i64 = @intCast(dist);
        var move_x: i32 = @intCast(@divTrunc(dx * spd, d));
        var move_y: i32 = @intCast(@divTrunc(dy * spd, d));
        // Prevent diagonal stall when speed == 1 and both axes truncate to 0.
        if (move_x == 0 and move_y == 0) {
            if (@abs(dx) >= @abs(dy)) {
                move_x = if (dx > 0) 1 else -1;
            } else {
                move_y = if (dy > 0) 1 else -1;
            }
        }
        self.pos.x += move_x;
        self.pos.y += move_y;
        return false;
    }
};

/// A static interactable scene region / prop (P7-01, D-009).
pub const Hotspot = struct {
    entity: EntityId,
    room: EntityId,
    pos: Point2D,
    radius: u32,
    name: []const u8,
    examine_text: []const u8,
};

/// Manages spatial world navigation, motor intents, and hotspots (P3-01, P3-02, P7-01).
pub const SpatialSystem = struct {
    pub const Portal = struct {
        entity: EntityId,
        room: EntityId,
        waypoint: u16,
    };

    allocator: std.mem.Allocator,
    graph: SpatialGraph,
    agents: std.AutoHashMap(EntityId, MotorAgent),
    hotspots: std.array_list.Managed(Hotspot),
    portals: std.array_list.Managed(Portal),
    /// Discrete grid overlays, at most one per room (P25-01, D-054). Geometry only: cell
    /// attributes live in World facts, so this list is program data and is never saved.
    grids: std.array_list.Managed(Grid),
    /// Each room's floor (P61-07, D-287): its walk areas and its scaler, copied from the art
    /// when a program compiles or loads (`set_floors`). Program data, like the graph and the
    /// grids, so it is never saved; every walk in a room with a floor routes over it.
    floors: std.array_list.Managed(RoomFloor),
    /// Props' walk-to points (P62-02, D-295) and areas (D-158), copied from the art with the
    /// floors: where a walk to a prop goes (`prop_reach`) and which way a walker that stops there
    /// faces. Program data, never saved.
    walk_tos: std.array_list.Managed(image_mod.WalkTo),
    prop_areas: std.array_list.Managed(image_mod.Area),
    /// The walkers whose walk ended on the last `step_tick_in`, in no order, so the facing step
    /// of the same tick can turn one that stopped at a prop's walk-to point (D-295). Replaced
    /// at every step and read within the tick, so it is never saved.
    stopped: std.array_list.Managed(EntityId),
    /// Floor searches run (D-289), so a test can tell a search that was skipped.
    floor_searches: u64 = 0,

    /// A room's floor (D-287): the walk areas a script's `walk area` lines give it (D-282) and
    /// the `scale` line that sizes the people on it (D-280), so their footprints (D-284) match
    /// how they are drawn.
    pub const RoomFloor = struct {
        room: EntityId,
        areas: []image_mod.WalkArea,
        scaler: ?image_mod.Scaler,
        /// The areas `AreaShut` facts shut, a bit each (D-297), read from the world when a
        /// tick begins and when a walk is planned. Derived from facts, so never saved.
        shut: u8 = 0,
        /// False until the mask is first read, and again after a save or rewind restores the
        /// walkers, so the first reading never replans a walk the restored run did not.
        known: bool = false,
        /// The mask changed since the last tick: walks under way in this room replan.
        replan: bool = false,
        /// Next-area tables for the sets of open areas walks here have used (P64-01, D-307),
        /// built when first needed and replaced oldest first. A cache, never saved.
        tables: [TABLES_KEPT]?CachedTable = @splat(null),
        tables_next: u8 = 0,

        pub const TABLES_KEPT = 4;
        pub const CachedTable = struct { open: u8, table: walk_area_mod.AreaTable };

        /// The table for the open areas `open`, built now when none is kept; null when it
        /// cannot be built, and walks search the whole floor.
        pub fn table_for(self: *RoomFloor, allocator: std.mem.Allocator, open: u8, areas: []const image_mod.WalkArea) ?*const walk_area_mod.AreaTable {
            for (&self.tables) |*slot| if (slot.*) |*c| if (c.open == open) return &c.table;
            const table = walk_area_mod.AreaTable.build(allocator, areas) catch return null;
            const slot = &self.tables[self.tables_next];
            if (slot.*) |*old| old.table.deinit(allocator);
            slot.* = .{ .open = open, .table = table };
            self.tables_next = (self.tables_next + 1) % TABLES_KEPT;
            return &slot.*.?.table;
        }

        fn free_tables(self: *RoomFloor, allocator: std.mem.Allocator) void {
            for (&self.tables) |*slot| if (slot.*) |*c| {
                c.table.deinit(allocator);
                slot.* = null;
            };
        }

        /// The size of feet at art pixel `at` here (D-280, D-297).
        pub fn percent(self: *const RoomFloor, at: image_mod.ArtPoint) u16 {
            return walk_area_mod.percent_at(self.areas, self.scaler, at.x, at.y);
        }
    };

    pub fn init(allocator: std.mem.Allocator) SpatialSystem {
        return SpatialSystem{
            .allocator = allocator,
            .graph = SpatialGraph.init(allocator),
            .agents = std.AutoHashMap(EntityId, MotorAgent).init(allocator),
            .hotspots = std.array_list.Managed(Hotspot).init(allocator),
            .portals = std.array_list.Managed(Portal).init(allocator),
            .grids = std.array_list.Managed(Grid).init(allocator),
            .floors = std.array_list.Managed(RoomFloor).init(allocator),
            .walk_tos = std.array_list.Managed(image_mod.WalkTo).init(allocator),
            .prop_areas = std.array_list.Managed(image_mod.Area).init(allocator),
            .stopped = std.array_list.Managed(EntityId).init(allocator),
        };
    }

    /// Takes each room's floor from `art` (D-287), and the props' walk-to points and areas
    /// (D-295), replacing any held before. The compiler and the package loader call this, so
    /// every host that runs a program walks its floors and reaches its props alike.
    pub fn set_floors(self: *SpatialSystem, art: *const image_mod.Art) !void {
        self.clear_floors();
        self.walk_tos.clearRetainingCapacity();
        try self.walk_tos.appendSlice(art.walk_tos);
        self.prop_areas.clearRetainingCapacity();
        try self.prop_areas.appendSlice(art.areas);
        for (art.walk_areas, 0..) |wa, i| {
            var seen = false;
            for (art.walk_areas[0..i]) |prior| if (prior.scene == wa.scene) {
                seen = true;
            };
            if (seen) continue;
            var count: usize = 0;
            for (art.walk_areas) |other| if (other.scene == wa.scene) {
                count += 1;
            };
            const areas = try self.allocator.alloc(image_mod.WalkArea, count);
            var filled: usize = 0;
            errdefer {
                for (areas[0..filled]) |a| self.allocator.free(a.points);
                self.allocator.free(areas);
            }
            for (art.walk_areas) |other| if (other.scene == wa.scene) {
                areas[filled] = other;
                areas[filled].points = try self.allocator.dupe(image_mod.ArtPoint, other.points);
                filled += 1;
            };
            try self.floors.append(.{ .room = wa.scene, .areas = areas, .scaler = art.scaler_for(wa.scene) });
        }
    }

    fn clear_floors(self: *SpatialSystem) void {
        for (self.floors.items) |*f| {
            f.free_tables(self.allocator);
            for (f.areas) |a| self.allocator.free(a.points);
            self.allocator.free(f.areas);
        }
        self.floors.clearRetainingCapacity();
    }

    /// Where a walk to `prop` in `room` goes (P62-02, D-295): the mark a walk there comes to,
    /// and on a floor the prop's walk-to point past it. The aim is the walk-to point, else the
    /// foot of the prop's area (D-158), else the prop's spot; the mark is the one nearest the
    /// aim as drawn in the 1280x720 frame, the measure clicks have always used. Null when the
    /// prop is not in `room` or the room has no mark.
    pub const PropReach = struct {
        mark: WaypointId,
        spot: ?Point2D,
        /// Where a walker that stops there stands: the spot, else the mark.
        stand: Point2D,
        /// The walk-to line's facing, if it names one.
        facing: ?image_mod.Direction,
        /// Whether the prop has a walk-to line, so a walker that stops at `stand` turns.
        walk_to: bool,
    };

    pub fn prop_reach(self: *const SpatialSystem, room: EntityId, prop: EntityId) ?PropReach {
        const hs = for (self.hotspots.items) |h| {
            if (h.entity == prop and h.room == room) break h;
        } else return null;
        const line: ?image_mod.WalkTo = for (self.walk_tos.items) |w| {
            if (w.entity == prop) break w;
        } else null;
        const area: ?image_mod.Area = for (self.prop_areas.items) |a| {
            if (a.entity == prop) break a;
        } else null;
        // The aim in frame pixels: a pixel's centre for a walk-to point; for an area the bottom
        // edge's middle, as the desktop window has measured it since D-158.
        const s = ART_FRAME_SCALE;
        const aim: Point2D = if (line) |w|
            .{ .x = @as(i32, w.at.x) * s + @divTrunc(s, 2), .y = @as(i32, w.at.y) * s + @divTrunc(s, 2) }
        else if (area) |a|
            .{ .x = @as(i32, a.x) * s + @divTrunc(@as(i32, a.w) * s, 2), .y = (@as(i32, a.y) + a.h) * s }
        else
            frame_point(hs.pos);
        var best: ?Waypoint = null;
        var best_d: i64 = std.math.maxInt(i64);
        for (self.graph.waypoints.items) |wp| {
            if (wp.room != room) continue;
            const at = frame_point(wp.pos);
            const dx: i64 = at.x - aim.x;
            const dy: i64 = at.y - aim.y;
            if (dx * dx + dy * dy < best_d) {
                best_d = dx * dx + dy * dy;
                best = wp;
            }
        }
        const mark = best orelse return null;
        const spot: ?Point2D = if (line) |w| (if (self.floor_in_room(room) != null) art_to_world(w.at.x, w.at.y) else null) else null;
        return .{
            .mark = mark.id,
            .spot = spot,
            .stand = spot orelse mark.pos,
            .facing = if (line) |w| w.facing else null,
            .walk_to = line != null,
        };
    }

    /// Where a prop is for a walker to turn toward (D-295): the middle of its area, else its spot.
    pub fn prop_point(self: *const SpatialSystem, room: EntityId, prop: EntityId) ?Point2D {
        for (self.prop_areas.items) |a| if (a.entity == prop) return art_to_world(@as(u32, a.x) + a.w / 2, @as(u32, a.y) + a.h / 2);
        for (self.hotspots.items) |h| if (h.entity == prop and h.room == room) return h.pos;
        return null;
    }

    /// The way a walk area turns `agent` where its feet stand (P62-03, D-297), or null when it
    /// stands in no area with a facing.
    pub fn area_facing(self: *const SpatialSystem, agent: *const MotorAgent) ?image_mod.Direction {
        const room = self.agent_room(agent) orelse return null;
        const floor = self.floor_in_room(room) orelse return null;
        const at = walk_area_mod.art_of(agent.pos);
        return walk_area_mod.facing_at(floor.areas, at.x, at.y);
    }

    /// Where an actor walks to act on something (P64-05, D-311): the mark the walk ends on, and
    /// the spot on the floor past it, if any, with `direct` when the line there is clear.
    pub const ActReach = struct { mark: WaypointId, spot: ?Point2D = null, direct: bool = false };

    /// Where `actor` walks to act on `target` as a click sends the player (D-092): beside a
    /// person on a room's floor (D-284), else onto the person's mark; to a prop's walk-to point
    /// on a floor (D-295), else the mark nearest it (`prop_reach`). Null when either has no
    /// place, or the target stands in another room, so the act is dropped. Read from the
    /// world's own positions, so every host and a headless run send the actor to one place.
    pub fn act_reach(self: *const SpatialSystem, actor: EntityId, target: EntityId) ?ActReach {
        const walker = self.agents.getPtr(actor) orelse return null;
        const room = self.agent_room(walker) orelse return null;
        if (self.agents.getPtr(target)) |person| {
            if (self.agent_room(person) != room) return null;
            if (self.floor_in_room(room)) |floor| {
                var areas_buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea = undefined;
                const areas = self.open_for(floor, actor, &areas_buf);
                // Everyone but the actor takes room, the target too, so the actor stands clear.
                var holes: [walk_area_mod.MAX_HOLES]walk_area_mod.Hole = undefined;
                var n: usize = 0;
                var it = self.agents.iterator();
                while (it.next()) |e| {
                    if (e.key_ptr.* == actor or n == holes.len) continue;
                    if (self.agent_room(e.value_ptr) != room) continue;
                    const at = walk_area_mod.art_of(e.value_ptr.pos);
                    holes[n] = walk_area_mod.footprint(at.x, at.y, floor.percent(at));
                    n += 1;
                }
                var marks: [64]walk_area_mod.Mark = undefined;
                var m: usize = 0;
                for (self.graph.waypoints.items) |wp| {
                    if (wp.room != room or m == marks.len) continue;
                    const at = walk_area_mod.art_of(wp.pos);
                    marks[m] = .{ .id = wp.id, .at = .{ .x = @intCast(std.math.clamp(at.x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(at.y, 0, image_mod.ART_HEIGHT - 1)) } };
                    m += 1;
                }
                const ground = walk_area_mod.Floor{ .areas = areas, .holes = holes[0..n] };
                const pf = walk_area_mod.art_of(person.pos);
                const hole = walk_area_mod.footprint(pf.x, pf.y, floor.percent(pf));
                const wf = walk_area_mod.art_of(walker.pos);
                const from: image_mod.ArtPoint = .{ .x = @intCast(std.math.clamp(wf.x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(wf.y, 0, image_mod.ART_HEIGHT - 1)) };
                if (walk_area_mod.beside(ground, hole, from)) |at| {
                    // Only a resting actor may walk straight to the spot (D-282).
                    if (walk_area_mod.resolve_floor(ground, marks[0..m], at.x, at.y, if (walker.is_moving) null else from)) |t|
                        return .{ .mark = t.mark, .spot = t.spot, .direct = t.direct };
                }
            }
            return .{ .mark = person.current_wp };
        }
        for (self.hotspots.items) |hs| {
            if (hs.entity != target) continue;
            if (hs.room != room) return null;
            const r = self.prop_reach(room, target) orelse return null;
            return .{ .mark = r.mark, .spot = r.spot };
        }
        return null;
    }

    /// The floor of `room`, or null when it has no walk area (D-287).
    pub fn floor_in_room(self: *const SpatialSystem, room: EntityId) ?*const RoomFloor {
        for (self.floors.items) |*f| if (f.room == room) return f;
        return null;
    }

    /// `floor_in_room`, for keeping its table cache (P64-01).
    fn floor_mut(self: *SpatialSystem, room: EntityId) ?*RoomFloor {
        for (self.floors.items) |*f| if (f.room == room) return f;
        return null;
    }

    /// The room an agent stands in: its last mark's.
    fn agent_room(self: *const SpatialSystem, agent: *const MotorAgent) ?EntityId {
        const wp = self.graph.get_waypoint(agent.current_wp) orelse return null;
        return wp.room;
    }

    /// Where one person stands as a tick begins, for the footprints a walker plans round
    /// (D-287). Taken for every agent before anyone moves, so no walker's plan depends on the
    /// order the others step in.
    const Person = struct { entity: EntityId, room: EntityId, pos: Point2D, moving: bool };

    fn people_now(self: *const SpatialSystem, out: *std.array_list.Managed(Person)) !void {
        var it = self.agents.iterator();
        while (it.next()) |e| {
            const room = self.agent_room(e.value_ptr) orelse continue;
            try out.append(.{ .entity = e.key_ptr.*, .room = room, .pos = e.value_ptr.pos, .moving = e.value_ptr.is_moving });
        }
    }

    /// The footprints `walker` routes round in `floor`'s room (D-284, D-287). Planning a walk,
    /// everyone else counts. A walker already under way yields only to people who stand still
    /// and to walkers with a lower entity id: the lower id keeps its way, so two walkers never
    /// both step aside for each other, and the higher id goes round.
    fn footprints(floor: *const RoomFloor, walker: EntityId, people: []const Person, under_way: bool, out: *[walk_area_mod.MAX_HOLES]walk_area_mod.Hole) []walk_area_mod.Hole {
        var n: usize = 0;
        for (people) |p| {
            if (p.room != floor.room or p.entity == walker) continue;
            if (under_way and p.moving and p.entity.to_int() > walker.to_int()) continue;
            if (n == out.len) break;
            const at = walk_area_mod.art_of(p.pos);
            out[n] = walk_area_mod.footprint(at.x, at.y, floor.percent(at));
            n += 1;
        }
        return out[0..n];
    }

    /// Adds a footprint for each blocked mark in `floor`'s room to `out` from `n` on (D-289): a
    /// mark a `WaypointBlocked` fact or a blocking grid cell shuts takes room as a person
    /// standing on it would, sized by the room's `scale` line, so a route goes round it. `skip`
    /// is the walk's own goal. Read when a walk is planned, as the graph reads them (P24-02).
    fn blocked_marks(self: *const SpatialSystem, world: *const World, floor: *const RoomFloor, skip: ?WaypointId, out: *[walk_area_mod.MAX_HOLES]walk_area_mod.Hole, n: usize) usize {
        var count = n;
        for (self.graph.waypoints.items) |wp| {
            if (count == out.len) break;
            if (wp.room != floor.room) continue;
            if (skip) |sk| if (sk == wp.id) continue;
            if (!self.waypoint_blocked(world, wp.id)) continue;
            const at = walk_area_mod.art_of(wp.pos);
            out[count] = walk_area_mod.footprint(at.x, at.y, floor.percent(at));
            count += 1;
        }
        return count;
    }

    /// The areas of `floor` `walker` may walk (D-297): the open ones, and a shut one it stands
    /// in, so it can walk off it; into `buf`.
    /// `open_for`'s areas as a bit each, the key of the room's table.
    fn open_mask_for(self: *const SpatialSystem, floor: *const RoomFloor, walker: EntityId) u8 {
        const keep: ?image_mod.ArtPoint = if (self.agents.getPtr(walker)) |a| blk: {
            const at = walk_area_mod.art_of(a.pos);
            break :blk .{ .x = @intCast(std.math.clamp(at.x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(at.y, 0, image_mod.ART_HEIGHT - 1)) };
        } else null;
        return walk_area_mod.open_mask(floor.areas, floor.shut, keep);
    }

    fn open_for(self: *const SpatialSystem, floor: *const RoomFloor, walker: EntityId, buf: *[image_mod.MAX_WALK_AREAS]image_mod.WalkArea) []image_mod.WalkArea {
        const keep: ?image_mod.ArtPoint = if (self.agents.getPtr(walker)) |a| blk: {
            const at = walk_area_mod.art_of(a.pos);
            break :blk .{ .x = @intCast(std.math.clamp(at.x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(at.y, 0, image_mod.ART_HEIGHT - 1)) };
        } else null;
        return walk_area_mod.open_areas(floor.areas, floor.shut, keep, buf);
    }

    /// `floor` less the room `walker` routes round: shut areas (D-297), people's footprints
    /// (D-284, D-287) and, with a world, blocked marks other than `skip` (D-289), into the
    /// buffers.
    fn obstacles(self: *const SpatialSystem, floor: *const RoomFloor, walker: EntityId, people: []const Person, under_way: bool, world_opt: ?*const World, skip: ?WaypointId, buf: *[walk_area_mod.MAX_HOLES]walk_area_mod.Hole, areas_buf: *[image_mod.MAX_WALK_AREAS]image_mod.WalkArea) walk_area_mod.Floor {
        var n = footprints(floor, walker, people, under_way, buf).len;
        if (world_opt) |world| n = self.blocked_marks(world, floor, skip, buf, n);
        return .{ .areas = self.open_for(floor, walker, areas_buf), .holes = buf[0..n] };
    }

    /// Reads which areas `AreaShut` facts shut in every floor (D-297). A change marks the floor
    /// so the next tick replans the walks under way there; the first reading after a load only
    /// learns the mask.
    pub fn refresh_shut(self: *SpatialSystem, world: *const World) void {
        for (self.floors.items) |*f| {
            const mask = walk_area_mod.shut_mask(world, f.areas);
            if (f.known and mask != f.shut) f.replan = true;
            f.shut = mask;
            f.known = true;
        }
    }

    /// Forgets the masks read so far, for a save or rewind that restores the walkers (D-297).
    pub fn forget_shut(self: *SpatialSystem) void {
        for (self.floors.items) |*f| {
            f.known = false;
            f.replan = false;
        }
    }

    /// Where a walk to `spot` on `floor` ends (D-290): `spot` itself, or, when it lies on the
    /// floor inside room someone takes (a footprint or a blocked mark), the world point nearest
    /// the free floor point nearest it, so a walker stops at the edge of a person instead of
    /// stepping into them. A spot off the floor is the click's own business and stays.
    fn free_spot(self: *const SpatialSystem, floor: *const RoomFloor, walker: EntityId, spot: Point2D, people: []const Person, under_way: bool, world_opt: ?*const World) Point2D {
        var holes_buf: [walk_area_mod.MAX_HOLES]walk_area_mod.Hole = undefined;
        var areas_buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea = undefined;
        const fl = self.obstacles(floor, walker, people, under_way, world_opt, null, &holes_buf, &areas_buf);
        const at = walk_area_mod.art_of(spot);
        if (!walk_area_mod.on_floor(fl.areas, at.x, at.y) or fl.contains(at.x, at.y)) return spot;
        const free = walk_area_mod.nearest_free(fl, at.x, at.y) orelse return spot;
        const near = art_to_world(@intCast(free.x), @intCast(free.y));
        // The world's grid is coarser than the art's (D-199): of the world points round the
        // free pixel, the one drawn on free floor nearest it, itself first.
        var best = near;
        var best_d: i64 = std.math.maxInt(i64);
        var dy: i32 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i32 = -1;
            while (dx <= 1) : (dx += 1) {
                const cand: Point2D = .{ .x = near.x + dx, .y = near.y + dy };
                const ca = walk_area_mod.art_of(cand);
                if (!fl.contains(ca.x, ca.y)) continue;
                const ex = @as(i64, ca.x) - free.x;
                const ey = @as(i64, ca.y) - free.y;
                const d = 2 * (ex * ex + ey * ey) + @intFromBool(dx != 0 or dy != 0);
                if (d >= best_d) continue;
                best = cand;
                best_d = d;
            }
        }
        return best;
    }

    /// The turns from where `agent` stands to `goal` over its room's floor (D-287), into
    /// `out`; null when the room has no floor or no route reaches the goal. A walk to a mark
    /// (`to_mark`) ends at the free floor point nearest it, and a last leg steps onto it. With
    /// a world, blocked marks other than `skip` take room too (D-289). A search the agent
    /// already learned finds no route is not run again (`MotorAgent.no_route`).
    fn plan_turns(self: *SpatialSystem, floor: *const RoomFloor, entity: EntityId, agent: *MotorAgent, goal: Point2D, to_mark: bool, people: []const Person, under_way: bool, world_opt: ?*const World, skip: ?WaypointId, out: *[MotorAgent.MAX_VIA]Point2D) ?usize {
        var holes_buf: [walk_area_mod.MAX_HOLES]walk_area_mod.Hole = undefined;
        var areas_buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea = undefined;
        var fl = self.obstacles(floor, entity, people, under_way, world_opt, skip, &holes_buf, &areas_buf);
        // The room's next-area table for the areas open to this walker (P64-01, D-307).
        if (self.floor_mut(floor.room)) |cache| fl.table = cache.table_for(self.allocator, self.open_mask_for(floor, entity), fl.areas);
        const at = walk_area_mod.art_of(goal);
        const goal_at = if (to_mark or !fl.contains(at.x, at.y)) (walk_area_mod.nearest_free(fl, at.x, at.y) orelse return null) else at;
        if (agent.no_route) |nr| if (nr.holds(fl, walk_area_mod.art_of(agent.pos), goal_at)) return null;
        self.floor_searches += 1;
        // A search the heap cannot hold is no route: the walk keeps its marks.
        return walk_area_mod.route_world(self.allocator, fl, agent.pos, goal_at, goal, out, &agent.no_route) catch null;
    }

    /// Routes the part of `agent`'s walk inside its room over the room's floor (D-287): to the
    /// last mark of the walk's unbroken run of marks in this room, or to its spot. The turns
    /// replace those marks; the walk goes on from that mark as before. Leaves the walk as it
    /// is when the room has no floor or no route reaches the goal.
    fn route_on_floor(self: *SpatialSystem, entity: EntityId, agent: *MotorAgent, people: []const Person, under_way: bool, world_opt: ?*const World) void {
        if (!agent.is_moving) return;
        const room = self.agent_room(agent) orelse return;
        const floor = self.floor_in_room(room) orelse return;
        var goal: Point2D = undefined;
        var mark_at: ?usize = null;
        if (agent.path) |path| if (agent.path_index < path.len) {
            var k = agent.path_index;
            const first = self.graph.get_waypoint(path[k]) orelse return;
            if (first.room != room) return;
            while (k + 1 < path.len) : (k += 1) {
                const next = self.graph.get_waypoint(path[k + 1]) orelse break;
                if (next.room != room) break;
            }
            mark_at = k;
            goal = (self.graph.get_waypoint(path[k]) orelse return).pos;
        };
        if (mark_at == null) {
            const spot = agent.spot orelse return;
            // Someone stepped onto the spot: the walk ends at their edge instead (D-290).
            goal = self.free_spot(floor, entity, spot, people, under_way, world_opt);
            agent.spot = goal;
        }
        const skip: ?WaypointId = if (mark_at) |k| agent.path.?[k] else null;
        var turns: [MotorAgent.MAX_VIA]Point2D = undefined;
        const n = self.plan_turns(floor, entity, agent, goal, mark_at != null, people, under_way, world_opt, skip, &turns) orelse return;
        // The same walk, replanned: its wait goes on (D-291), so not `clear_via`.
        agent.via_index = 0;
        for (turns[0..n], 0..) |t, i| agent.via[i] = t;
        agent.via_len = @intCast(n);
        if (mark_at) |k| agent.path_index = k;
    }

    /// `route_on_floor` for a walk just set, with everyone where they stand now.
    fn route_new_walk(self: *SpatialSystem, entity: EntityId, world_opt: ?*const World) void {
        const agent = self.agents.getPtr(entity) orelse return;
        if (self.floors.items.len == 0) return;
        // A walk set in the tick a script shut an area already goes round it (D-297).
        if (world_opt) |world| self.refresh_shut(world);
        var people = std.array_list.Managed(Person).init(self.allocator);
        defer people.deinit();
        self.people_now(&people) catch return;
        self.route_on_floor(entity, agent, people.items, false, world_opt);
    }

    /// Whether the next leg of `agent`'s walk crosses the footprint of someone it yields to
    /// (D-287). Only a leg inside its room's floor counts.
    fn leg_blocked(self: *const SpatialSystem, entity: EntityId, agent: *const MotorAgent, people: []const Person) bool {
        const room = self.agent_room(agent) orelse return false;
        const floor = self.floor_in_room(room) orelse return false;
        const next = agent.next_point(&self.graph) orelse return false;
        if (agent.via_index >= agent.via_len) if (agent.path) |path| if (agent.path_index < path.len) {
            const wp = self.graph.get_waypoint(path[agent.path_index]) orelse return false;
            if (wp.room != room) return false;
        };
        var holes_buf: [walk_area_mod.MAX_HOLES]walk_area_mod.Hole = undefined;
        var areas_buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea = undefined;
        const open = self.open_for(floor, entity, &areas_buf);
        const fl: walk_area_mod.Floor = .{ .areas = open, .holes = footprints(floor, entity, people, true, &holes_buf) };
        if (fl.holes.len == 0) return false;
        // The floor's own edges are the route's business; only people make a leg blocked.
        const bare: walk_area_mod.Floor = .{ .areas = open };
        const a = walk_area_mod.art_of(agent.pos);
        const b = walk_area_mod.art_of(next);
        return walk_area_mod.line_clear(bare, a, b) and !walk_area_mod.line_clear(fl, a, b);
    }

    pub fn deinit(self: *SpatialSystem) void {
        var it = self.agents.valueIterator();
        while (it.next()) |agent| {
            agent.deinit(self.allocator);
        }
        self.agents.deinit();
        self.graph.deinit();
        self.clear_hotspots();
        self.hotspots.deinit();
        self.portals.deinit();
        self.grids.deinit();
        self.clear_floors();
        self.floors.deinit();
        self.walk_tos.deinit();
        self.prop_areas.deinit();
        self.stopped.deinit();
    }

    /// Registers a grid overlay over a room. A room has at most one grid so every waypoint
    /// maps to at most one cell; a second grid for the room, or a reused grid entity, is an error.
    pub fn add_grid(self: *SpatialSystem, grid: Grid) !void {
        try grid_mod.validate_grid(grid);
        if (self.grids.items.len >= grid_mod.MAX_GRIDS) return grid_mod.Error.InvalidGrid;
        for (self.grids.items) |existing| {
            if (existing.room == grid.room) return grid_mod.Error.DuplicateRoomGrid;
            if (existing.entity == grid.entity) return grid_mod.Error.DuplicateGrid;
        }
        try self.grids.append(grid);
    }

    pub fn grid_in_room(self: *const SpatialSystem, room: EntityId) ?Grid {
        for (self.grids.items) |grid| if (grid.room == room) return grid;
        return null;
    }

    pub fn find_grid(self: *const SpatialSystem, entity: EntityId) ?Grid {
        for (self.grids.items) |grid| if (grid.entity == entity) return grid;
        return null;
    }

    /// The grid cell under a waypoint, through its room's overlay, or null when the room has
    /// no grid or the waypoint lies outside it.
    pub fn waypoint_cell(self: *const SpatialSystem, waypoint: WaypointId) ?struct { grid: Grid, cell: GridCell } {
        const wp = self.graph.get_waypoint(waypoint) orelse return null;
        const grid = self.grid_in_room(wp.room) orelse return null;
        const cell = grid.cell_at(wp.pos.x, wp.pos.y) orelse return null;
        return .{ .grid = grid, .cell = cell };
    }

    /// The grid cell an agent currently stands in, from its interpolated position.
    pub fn agent_cell(self: *const SpatialSystem, entity: EntityId) ?struct { grid: Grid, cell: GridCell } {
        const agent = self.agents.getPtr(entity) orelse return null;
        const wp = self.graph.get_waypoint(agent.current_wp) orelse return null;
        const grid = self.grid_in_room(wp.room) orelse return null;
        const cell = grid.cell_at(agent.pos.x, agent.pos.y) orelse return null;
        return .{ .grid = grid, .cell = cell };
    }

    /// Removes every hotspot and releases its owned labels. Hosts rebuilding a compiled scene
    /// must use this instead of clearing the public array directly.
    pub fn clear_hotspots(self: *SpatialSystem) void {
        for (self.hotspots.items) |h| {
            self.allocator.free(h.name);
            self.allocator.free(h.examine_text);
        }
        self.hotspots.clearRetainingCapacity();
    }

    /// Registers a transit portal (a time portal or teleport pad) located at a waypoint (D-026).
    pub fn register_portal(self: *SpatialSystem, entity: EntityId, room: EntityId, waypoint: u16) !void {
        for (self.portals.items) |*p| {
            if (p.entity == entity) {
                p.room = room;
                p.waypoint = waypoint;
                return;
            }
        }
        try self.portals.append(.{
            .entity = entity,
            .room = room,
            .waypoint = waypoint,
        });
    }

    /// Finds a registered portal located within a room (D-026).
    pub fn get_portal_in_room(self: *const SpatialSystem, room: EntityId) ?Portal {
        for (self.portals.items) |p| {
            if (p.room == room) return p;
        }
        return null;
    }

    /// Registers a static scene hotspot / inspectable prop (P7-01, D-009).
    /// If a hotspot for this entity already exists, updates it in-place to prevent duplication.
    /// Replaces a hotspot's LOOK text (`look <Thing>: "text"`, D-214). False when the entity
    /// has no hotspot.
    pub fn set_examine_text(self: *SpatialSystem, entity: EntityId, text: []const u8) !bool {
        for (self.hotspots.items) |*h| {
            if (h.entity != entity) continue;
            const copy = try self.allocator.dupe(u8, text);
            self.allocator.free(h.examine_text);
            h.examine_text = copy;
            return true;
        }
        return false;
    }

    pub fn add_hotspot(
        self: *SpatialSystem,
        entity: EntityId,
        room: EntityId,
        pos: Point2D,
        radius: u32,
        name: []const u8,
        examine_text: []const u8,
    ) !void {
        for (self.hotspots.items) |*h| {
            if (h.entity == entity) {
                self.allocator.free(h.name);
                self.allocator.free(h.examine_text);
                h.room = room;
                h.pos = pos;
                h.radius = radius;
                h.name = try self.allocator.dupe(u8, name);
                h.examine_text = try self.allocator.dupe(u8, examine_text);
                return;
            }
        }
        const owned_name = try self.allocator.dupe(u8, name);
        const owned_examine = try self.allocator.dupe(u8, examine_text);
        try self.hotspots.append(.{
            .entity = entity,
            .room = room,
            .pos = pos,
            .radius = radius,
            .name = owned_name,
            .examine_text = owned_examine,
        });
    }

    /// Finds a hotspot near a spatial position within its radius.
    pub fn find_hotspot_at(self: *const SpatialSystem, pos: Point2D) ?Hotspot {
        for (self.hotspots.items) |h| {
            if (h.pos.distance_to(pos) <= h.radius) {
                return h;
            }
        }
        return null;
    }

    /// Finds a hotspot near a spatial position within a specific room/scene (P12-02, D-014).
    pub fn find_hotspot_at_in_room(self: *const SpatialSystem, room: EntityId, pos: Point2D) ?Hotspot {
        for (self.hotspots.items) |h| {
            if (h.room == room and h.pos.distance_to(pos) <= h.radius) {
                return h;
            }
        }
        return null;
    }

    /// Counts hotspots in a specific room/scene (P12-02, D-014).
    pub fn count_hotspots_in_room(self: *const SpatialSystem, room: EntityId) usize {
        var count: usize = 0;
        for (self.hotspots.items) |h| {
            if (h.room == room) count += 1;
        }
        return count;
    }

    /// Repositions an actor onto an entry waypoint in a target scene/room (P12-02, D-014).
    pub fn transition_actor(self: *SpatialSystem, entity: EntityId, target_room: EntityId, entry_wp: ?WaypointId) !bool {
        const dest_wp_id = entry_wp orelse (self.graph.get_first_waypoint_in_room(target_room) orelse return false);
        const wp = self.graph.get_waypoint(dest_wp_id) orelse return false;

        if (self.agents.getPtr(entity)) |agent| {
            if (agent.path) |p| {
                self.allocator.free(p);
                agent.path = null;
            }
            agent.pos = wp.pos;
            agent.current_wp = dest_wp_id;
            agent.target_wp = null;
            agent.spot = null;
            agent.clear_via();
            agent.is_moving = false;
            agent.arrived = true;
            // Being placed is not arriving: arrival rules react to completed walks only (D-036).
            agent.arrival_pending = false;
            return true;
        } else {
            try self.register_entity(entity, dest_wp_id, 2);
            return true;
        }
    }

    /// Registers an entity at a starting waypoint.
    pub fn register_entity(
        self: *SpatialSystem,
        entity: EntityId,
        start_wp: WaypointId,
        speed: u32,
    ) !void {
        const wp = self.graph.get_waypoint(start_wp) orelse return error.WaypointNotFound;
        const agent = MotorAgent.init(entity, start_wp, wp.pos, speed);
        if (self.agents.getPtr(entity)) |existing| {
            var old = existing.*;
            existing.* = agent;
            old.deinit(self.allocator);
            return;
        }
        try self.agents.put(entity, agent);
    }

    /// Issues an asynchronous motor intent: walk entity to destination waypoint (P3-02).
    pub fn walk_to(self: *SpatialSystem, entity: EntityId, dest: WaypointId) !bool {
        return self.walk_to_with_world(null, entity, dest);
    }

    /// Unary states set on an agent for the hazard in the cell it stands in (P25-02, D-055).
    pub const HazardStates = [_]struct { attribute: grid_mod.Attribute, relation: []const u8 }{
        .{ .attribute = .burning, .relation = "InBurningCell" },
        .{ .attribute = .smoke, .relation = "InSmokeCell" },
        .{ .attribute = .liquid, .relation = "InLiquidCell" },
    };

    /// Mirrors each agent's cell hazards as predicate-presence facts on the agent (D-043), so a
    /// script reacts with ordinary edge-triggered rules (`when Hero is InBurningCell:`) and a
    /// rewind restores them. `host.tick` calls this after the automata step; the VM's rules see
    /// the result on the next tick. An agent outside every grid has no hazard states.
    pub fn update_grid_hazards(self: *const SpatialSystem, world: *World) !void {
        var relations: [HazardStates.len]RelationKind = undefined;
        for (HazardStates, 0..) |hazard, i| relations[i] = try world.intern_relation_kind(hazard.relation, .set, .number);
        var it = self.agents.iterator();
        while (it.next()) |entry| {
            const placed = self.agent_cell(entry.key_ptr.*);
            for (HazardStates, 0..) |hazard, i| {
                const on = if (placed) |p| grid_mod.has_attribute(world, p.grid, p.cell, hazard.attribute) else false;
                if (on) {
                    try world.remember(entry.key_ptr.*, relations[i], 0, 0);
                } else {
                    _ = world.forget(entry.key_ptr.*, relations[i], null);
                }
            }
        }
    }

    /// Walks the player over to act on something, as a click on a person or prop asks (D-092).
    /// The walk ends on the mark without arriving (D-220): the action the host then fires
    /// decides, so a `Uses` handler that walks to the same mark raises the one arrival.
    pub fn walk_to_act(self: *SpatialSystem, world_opt: ?*const World, entity: EntityId, dest: WaypointId) !bool {
        const ok = try self.walk_to_with_world(world_opt, entity, dest);
        if (ok) if (self.agents.getPtr(entity)) |agent| {
            agent.to_act = agent.is_moving;
        };
        return ok;
    }

    /// Issues a walk intent while honoring `WaypointBlocked` facts (P24-02). A waypoint is
    /// blocked when its same-named World entity carries the fact; a path initializer can assert
    /// it, so route selection mutates topology without rewriting the graph. Locks apply when a
    /// walk is planned; an agent already in transit keeps its path.
    pub fn walk_to_with_world(
        self: *SpatialSystem,
        world_opt: ?*const World,
        entity: EntityId,
        dest: WaypointId,
    ) !bool {
        if (world_opt) |world| {
            if (self.waypoint_blocked(world, dest)) return false;
        }
        const agent = self.agents.getPtr(entity) orelse return false;
        if (agent.current_wp == dest) {
            // `current_wp` is the last node reached, not necessarily the agent's current
            // position. If it has already left that node, a request for it means turn back
            // along the active edge. Build a one-node path whose first waypoint must not be
            // skipped by `set_path`, because that helper assumes paths begin at current_wp.
            const wp = self.graph.get_waypoint(dest) orelse return false;
            // Off the mark, walking or resting on a walk area's spot (D-282): walk back to it.
            if (agent.pos.x != wp.pos.x or agent.pos.y != wp.pos.y) {
                agent.to_act = false;
                agent.spot = null;
                agent.clear_via();
                const return_path = try self.allocator.alloc(WaypointId, 1);
                return_path[0] = dest;
                if (agent.path) |old_path| self.allocator.free(old_path);
                agent.path = return_path;
                agent.path_index = 0;
                agent.target_wp = dest;
                agent.is_moving = true;
                agent.arrived = false;
                agent.arrival_pending = false;
                self.route_new_walk(entity, world_opt);
                return true;
            }
            agent.arrived = true;
            agent.arrival_pending = true;
            return true;
        }

        var blocked = std.array_list.Managed(WaypointId).init(self.allocator);
        defer blocked.deinit();
        if (world_opt) |world| try self.collect_blocked_waypoints(world, &blocked);

        const path = try self.graph.find_path_avoiding(agent.current_wp, dest, self.allocator, blocked.items);
        if (path) |p| {
            const resting_off_mark = !agent.is_moving and !self.on_mark(agent);
            agent.set_path(self.allocator, p);
            // A walk from a walk area's spot (D-282) goes back to the mark it came through
            // first, along the line it came by, instead of cutting straight to the next mark.
            if (resting_off_mark and agent.path_index == 1) agent.path_index = 0;
            // On a floor, the walk routes over it instead (D-287).
            self.route_new_walk(entity, world_opt);
            return true;
        }
        // A walk to a mark in another scene that no walkway reaches, even through blocked marks
        // (D-218): the actor is set down on the mark and arrives there, as a finished walk would,
        // so arrival rules fire and the waiting routine carries on. A host that joined its rooms
        // with walkways keeps walking them.
        const to = self.graph.get_waypoint(dest) orelse return false;
        const from = self.graph.get_waypoint(agent.current_wp) orelse return false;
        if (to.room == from.room) return false;
        if (try self.graph.find_path_avoiding(agent.current_wp, dest, self.allocator, &.{})) |any| {
            self.allocator.free(any);
            return false;
        }
        _ = try self.transition_actor(entity, to.room, dest);
        if (self.agents.getPtr(entity)) |moved| {
            moved.arrived = true;
            moved.arrival_pending = true;
        }
        return true;
    }

    /// Whether `agent` stands on its mark: false while it walks or rests on a walk area's spot
    /// off the marks (D-282).
    pub fn on_mark(self: *const SpatialSystem, agent: *const MotorAgent) bool {
        const wp = self.graph.get_waypoint(agent.current_wp) orelse return false;
        return agent.pos.x == wp.pos.x and agent.pos.y == wp.pos.y;
    }

    /// Walks `entity` to `dest`, then straight on to `spot`, as a ground click on a walk area
    /// asks (P60-05, D-282). `direct` walks straight from where the entity rests to the spot,
    /// skipping the marks, and takes `dest` as the mark it came through. False when there is
    /// no way there.
    pub fn walk_to_spot(self: *SpatialSystem, world_opt: ?*const World, entity: EntityId, dest: WaypointId, asked: Point2D, direct: bool) !bool {
        const here = self.agents.getPtr(entity) orelse return false;
        // A spot inside room someone takes moves to its edge (D-290), on every host alike.
        const spot = self.spot_clear_of_people(entity, here, asked, world_opt);
        // On a floor, the walk routes over it straight to the spot, past no mark (D-287).
        if (self.spot_route(entity, here, dest, spot, world_opt)) |route| {
            return self.walk_floor(world_opt, entity, dest, route.turns[0..route.len], spot, false);
        }
        if (direct and !here.is_moving) {
            const wp = self.graph.get_waypoint(dest) orelse return false;
            const from = self.graph.get_waypoint(here.current_wp) orelse return false;
            if (wp.room != from.room) return false;
            if (here.path) |p| self.allocator.free(p);
            here.path = null;
            here.path_index = 0;
            here.current_wp = dest;
            here.target_wp = dest;
            here.to_act = false;
            here.arrival_pending = false;
            here.clear_via();
            here.spot = spot;
            here.is_moving = here.pos.x != spot.x or here.pos.y != spot.y;
            here.arrived = !here.is_moving;
            if (!here.is_moving) here.spot = null;
            return true;
        }
        if (!try self.walk_to_with_world(world_opt, entity, dest)) return false;
        const agent = self.agents.getPtr(entity) orelse return false;
        const wp = self.graph.get_waypoint(dest) orelse return false;
        if (wp.pos.x == spot.x and wp.pos.y == spot.y) return true;
        agent.spot = spot;
        agent.to_act = false;
        // A walk that ends on the mark goes on to the spot, so its end is no arrival.
        agent.arrival_pending = false;
        if (!agent.is_moving) {
            agent.is_moving = true;
            agent.arrived = false;
            // Resting on the mark already: the path is spent, so the spot is the only leg.
            if (agent.path) |p| agent.path_index = p.len;
        }
        return true;
    }

    /// `free_spot` in the walker's room, with everyone where they stand now; `spot` as it is
    /// when the room has no floor.
    fn spot_clear_of_people(self: *const SpatialSystem, entity: EntityId, agent: *const MotorAgent, spot: Point2D, world_opt: ?*const World) Point2D {
        const room = self.agent_room(agent) orelse return spot;
        const floor = self.floor_in_room(room) orelse return spot;
        var people = std.array_list.Managed(Person).init(self.allocator);
        defer people.deinit();
        self.people_now(&people) catch return spot;
        return self.free_spot(floor, entity, spot, people.items, false, world_opt);
    }

    const SpotRoute = struct { turns: [MotorAgent.MAX_VIA]Point2D, len: usize };

    /// The turns of a walk from where `agent` stands over its room's floor to `spot`, past mark
    /// `dest` in the same room (D-287); null when there is no floor or no route.
    fn spot_route(self: *SpatialSystem, entity: EntityId, agent: *MotorAgent, dest: WaypointId, spot: Point2D, world_opt: ?*const World) ?SpotRoute {
        const room = self.agent_room(agent) orelse return null;
        const floor = self.floor_in_room(room) orelse return null;
        const wp = self.graph.get_waypoint(dest) orelse return null;
        if (wp.room != room) return null;
        var people = std.array_list.Managed(Person).init(self.allocator);
        defer people.deinit();
        self.people_now(&people) catch return null;
        var route: SpotRoute = .{ .turns = undefined, .len = 0 };
        route.len = self.plan_turns(floor, entity, agent, spot, false, people.items, false, world_opt, null, &route.turns) orelse return null;
        return route;
    }

    /// Walks `entity` across its scene's floor (P61-05, D-285): through the turns `via` of a
    /// route the host planned, then on to `spot`, or to mark `dest` when `spot` is null. Ending
    /// on a spot, the walker rests off the marks with `dest` as the mark it came through, as
    /// D-282's spot walks do; ending on the mark, it arrives there unless `to_act` (D-220).
    /// The turns themselves are no arrival. False when `dest` is not in the walker's scene, is
    /// blocked, or the route has more than `MotorAgent.MAX_VIA` turns.
    pub fn walk_floor(self: *SpatialSystem, world_opt: ?*const World, entity: EntityId, dest: WaypointId, via: []const Point2D, spot: ?Point2D, to_act: bool) !bool {
        if (via.len > MotorAgent.MAX_VIA) return false;
        if (world_opt) |world| if (spot == null and self.waypoint_blocked(world, dest)) return false;
        const agent = self.agents.getPtr(entity) orelse return false;
        const wp = self.graph.get_waypoint(dest) orelse return false;
        const from = self.graph.get_waypoint(agent.current_wp) orelse return false;
        if (wp.room != from.room) return false;
        const path: ?[]WaypointId = if (spot == null) blk: {
            const p = try self.allocator.alloc(WaypointId, 1);
            p[0] = dest;
            break :blk p;
        } else null;
        if (agent.path) |p| self.allocator.free(p);
        agent.path = path;
        agent.path_index = 0;
        agent.target_wp = dest;
        agent.spot = spot;
        agent.to_act = spot == null and to_act;
        agent.arrival_pending = false;
        agent.clear_via();
        for (via, 0..) |p, i| agent.via[i] = p;
        agent.via_len = @intCast(via.len);
        const goal = spot orelse wp.pos;
        // A walk across the floor to a spot passes no mark: the one it names is where a later
        // walk from the spot leaves the floor for the marks (D-282).
        if (spot != null) agent.current_wp = dest;
        agent.is_moving = via.len > 0 or agent.pos.x != goal.x or agent.pos.y != goal.y;
        agent.arrived = !agent.is_moving;
        if (!agent.is_moving) {
            if (agent.path) |p| agent.path_index = p.len;
            agent.spot = null;
            if (spot == null) {
                agent.current_wp = dest;
                agent.arrival_pending = !agent.to_act;
            }
        }
        return true;
    }

    /// True when the waypoint's mark entity carries a `WaypointBlocked` fact (P24-02), the
    /// waypoint lies in a grid cell with the `blocking` attribute (P25-01, D-054), or it stands
    /// on a walk area an `AreaShut` fact shuts and on no open one (P62-03, D-297). All are read
    /// at walk planning, so a cell that becomes blocking does not stop an in-flight walk.
    pub fn waypoint_blocked(self: *const SpatialSystem, world: *const World, waypoint: WaypointId) bool {
        const wp = self.graph.get_waypoint(waypoint) orelse return false;
        if (self.waypoint_cell(waypoint)) |placed| {
            if (grid_mod.has_attribute(world, placed.grid, placed.cell, .blocking)) return true;
        }
        if (self.floor_in_room(wp.room)) |floor| {
            const mask = walk_area_mod.shut_mask(world, floor.areas);
            if (mask != 0) {
                const at = walk_area_mod.art_of(wp.pos);
                var buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea = undefined;
                const open = walk_area_mod.open_areas(floor.areas, mask, null, &buf);
                if (walk_area_mod.on_floor(floor.areas, at.x, at.y) and !walk_area_mod.on_floor(open, at.x, at.y)) return true;
            }
        }
        const relation = world.lookup_relation("WaypointBlocked") orelse return false;
        const mark = world.lookup_entity(wp.name) orelse return false;
        return world.has_fact(mark, relation, null);
    }

    fn collect_blocked_waypoints(
        self: *const SpatialSystem,
        world: *const World,
        out: *std.array_list.Managed(WaypointId),
    ) !void {
        for (self.graph.waypoints.items) |wp| {
            if (self.waypoint_blocked(world, wp.id)) try out.append(wp.id);
        }
    }

    /// The waypoint `entity` arrived at since arrivals were last cleared, or null (P32-18, D-036).
    pub fn pending_arrival(self: *const SpatialSystem, entity: EntityId) ?WaypointId {
        const agent = self.agents.getPtr(entity) orelse return null;
        return if (agent.arrival_pending) agent.current_wp else null;
    }

    /// Forgets every pending arrival. The VM calls this after evaluating arrival rules, so an
    /// arrival is visible to exactly one rule pass.
    pub fn clear_arrivals(self: *SpatialSystem) void {
        var it = self.agents.valueIterator();
        while (it.next()) |agent| agent.arrival_pending = false;
    }

    /// Advances all motor agents by 1 tick (P3-02), with no world: replans round people do not
    /// see blocked marks (D-289).
    pub fn step_tick(self: *SpatialSystem) void {
        self.step_tick_in(null);
    }

    /// Advances all motor agents by 1 tick, reading blocked marks from `world_opt` when a
    /// walker replans (P3-02, D-289). The VM calls this.
    pub fn step_tick_in(self: *SpatialSystem, world_opt: ?*const World) void {
        // A walker whose next leg on a floor now crosses someone it yields to routes round
        // them, planned from where everyone stood as the tick began (D-287); it does not
        // search again while nothing it planned round changes (D-289). With no way round, it
        // stands still for `WAIT_TICKS` ticks, in case they move, then walks on through
        // (D-291). Every walker decides from the same snapshot before any of them steps.
        var held = std.array_list.Managed(EntityId).init(self.allocator);
        defer held.deinit();
        if (self.floors.items.len > 0) {
            // A walk area that shut or opened since the last tick changes routes at once
            // (D-297): every walk under way in its room replans, in entity order, from where
            // everyone stood as the tick began.
            if (world_opt) |world| self.refresh_shut(world);
            var people = std.array_list.Managed(Person).init(self.allocator);
            defer people.deinit();
            if (self.people_now(&people)) {
                self.replan_shut(people.items, world_opt);
                var walkers = self.agents.iterator();
                while (walkers.next()) |e| {
                    const agent = e.value_ptr;
                    if (!agent.is_moving) continue;
                    if (!self.leg_blocked(e.key_ptr.*, agent, people.items)) {
                        agent.waited = 0;
                        continue;
                    }
                    // Done waiting: it walks on through, without searching again.
                    if (agent.waited >= MotorAgent.WAIT_TICKS) continue;
                    self.route_on_floor(e.key_ptr.*, agent, people.items, true, world_opt);
                    if (!self.leg_blocked(e.key_ptr.*, agent, people.items)) {
                        agent.waited = 0;
                        continue;
                    }
                    agent.waited += 1;
                    // A walker that cannot be held (no memory) walks on, as before D-291.
                    held.append(e.key_ptr.*) catch {};
                }
            } else |_| {}
        }
        self.stopped.clearRetainingCapacity();
        var it = self.agents.iterator();
        while (it.next()) |e| {
            const agent = e.value_ptr;
            const was_moving = agent.is_moving;
            if (std.mem.indexOfScalar(EntityId, held.items, e.key_ptr.*) == null) agent.step_tick(&self.graph);
            // A walker short of memory turns at no walk-to point; nothing else depends on it.
            if (was_moving and !agent.is_moving) self.stopped.append(e.key_ptr.*) catch {};
            // A walk that ended needs no memory of a search that failed on it, and no wait.
            if (!agent.is_moving) {
                agent.forget_no_route(self.allocator);
                agent.waited = 0;
            }
        }
    }

    /// Replans every walk under way in a room whose shut areas changed (D-297), lowest entity
    /// id first, so every host replans alike; then clears the rooms' marks.
    fn replan_shut(self: *SpatialSystem, people: []const Person, world_opt: ?*const World) void {
        var any = false;
        for (self.floors.items) |f| any = any or f.replan;
        if (!any) return;
        var ids: [MAX_REPLAN]EntityId = undefined;
        var n: usize = 0;
        var it = self.agents.iterator();
        while (it.next()) |e| {
            if (!e.value_ptr.is_moving or n == ids.len) continue;
            const room = self.agent_room(e.value_ptr) orelse continue;
            const floor = self.floor_in_room(room) orelse continue;
            if (!floor.replan) continue;
            ids[n] = e.key_ptr.*;
            n += 1;
        }
        std.mem.sort(EntityId, ids[0..n], {}, struct {
            fn lt(_: void, a: EntityId, b: EntityId) bool {
                return a.to_int() < b.to_int();
            }
        }.lt);
        for (ids[0..n]) |id| {
            const agent = self.agents.getPtr(id) orelse continue;
            // A search learned before the change may hold no longer.
            agent.forget_no_route(self.allocator);
            self.route_on_floor(id, agent, people, true, world_opt);
        }
        for (self.floors.items) |*f| f.replan = false;
    }

    /// The most walks one change of shut areas replans in a tick (D-297).
    const MAX_REPLAN: usize = 64;

    /// Policy governing party inventory transfers across entities (P21-01, D-025, D-026).
    pub const TransferPolicy = enum {
        remote,
        colocated,
        portal_anchored,
    };

    /// Evaluates whether two entities can transfer inventory under the given policy (P21-01, D-025, D-026).
    /// Remote transfers always succeed; colocated transfers require both entities to occupy the same room.
    pub fn can_transfer_item(
        self: *const SpatialSystem,
        from: EntityId,
        to: EntityId,
        policy: TransferPolicy,
    ) bool {
        return self.can_transfer_item_with_world(null, from, to, policy);
    }

    /// Evaluates whether an actor can physically reach and access their room's transit portal (D-026).
    /// Both sender and recipient must satisfy this invariant under .portal_anchored transfers.
    /// An actor is blocked while the portal is `PortalBlocked` or the actor is `Trapped`; a
    /// `Guarded` (or `Detained`) actor also needs `PassesGuard` or `DoingBusiness` / `InYard`.
    pub fn can_access_portal(
        self: *const SpatialSystem,
        world_opt: ?*const world_mod.World,
        actor: EntityId,
    ) bool {
        const agent = self.agents.get(actor) orelse return false;
        const wp = self.graph.get_waypoint(agent.current_wp) orelse return false;
        const portal = self.get_portal_in_room(wp.room) orelse return false;

        if (world_opt) |world| {
            // 1. The portal itself must not be blocked or unpowered (D-026)
            if (world.lookup_relation("PortalBlocked")) |blocked_rel| {
                if (world.has_fact(portal.entity, blocked_rel, null)) return false;
            }

            // 2. Physical obstacle/entanglement check: actor cannot reach portal while trapped (e.g. in tree branches)
            if (world.lookup_relation("Trapped")) |trapped_rel| {
                if (world.has_fact(actor, trapped_rel, null)) return false;
            }

            // 3. Guarded actors (P32-03c, D-041): a `Guarded` or `Detained` actor reaches the
            //    portal only while it holds `PassesGuard` (a disguise, a pass) or is let through
            //    (`DoingBusiness` / `InYard`, or standing at the portal itself). The script or host
            //    says who is guarded and what lets them pass; the engine names no one.
            const is_guarded = if (world.lookup_relation("Guarded")) |gr|
                world.has_fact(actor, gr, null)
            else if (world.lookup_relation("Detained")) |dr|
                world.has_fact(actor, dr, null)
            else
                false;

            if (is_guarded) {
                const passes = if (world.lookup_relation("PassesGuard")) |pr|
                    world.has_fact(actor, pr, null)
                else
                    false;

                const doing_business = if (world.lookup_relation("DoingBusiness")) |br|
                    world.has_fact(actor, br, null)
                else if (world.lookup_relation("InYard")) |yr|
                    world.has_fact(actor, yr, null)
                else
                    agent.current_wp == portal.waypoint;

                if (!passes and !doing_business) {
                    return false;
                }
            }
        }

        return true;
    }

    /// Evaluates inventory transfer eligibility with optional relational fact constraints (D-025, D-026).
    /// Under .portal_anchored, remote transfer succeeds transparently if both actors are co-located or
    /// both sender and recipient can physically access their respective room transit portals.
    pub fn can_transfer_item_with_world(
        self: *const SpatialSystem,
        world_opt: ?*const world_mod.World,
        from: EntityId,
        to: EntityId,
        policy: TransferPolicy,
    ) bool {
        switch (policy) {
            .remote => return true,
            .colocated => {
                const agent_from = self.agents.get(from) orelse return false;
                const agent_to = self.agents.get(to) orelse return false;
                const wp_from = self.graph.get_waypoint(agent_from.current_wp) orelse return false;
                const wp_to = self.graph.get_waypoint(agent_to.current_wp) orelse return false;
                return wp_from.room == wp_to.room;
            },
            .portal_anchored => {
                const agent_from = self.agents.get(from) orelse return false;
                const agent_to = self.agents.get(to) orelse return false;
                const wp_from = self.graph.get_waypoint(agent_from.current_wp) orelse return false;
                const wp_to = self.graph.get_waypoint(agent_to.current_wp) orelse return false;

                if (wp_from.room == wp_to.room) return true;

                // Both sender and recipient must be able to physically access their respective portals (D-026)
                return self.can_access_portal(world_opt, from) and self.can_access_portal(world_opt, to);
            },
        }
    }

    /// Checks if an entity is currently moving.
    pub fn is_moving(self: *const SpatialSystem, entity: EntityId) bool {
        if (self.agents.get(entity)) |agent| {
            return agent.is_moving;
        }
        return false;
    }

    /// Checks if an entity has reached its destination.
    pub fn has_arrived(self: *const SpatialSystem, entity: EntityId) bool {
        if (self.agents.get(entity)) |agent| {
            return agent.arrived;
        }
        return false;
    }

    /// Gets current position of an entity.
    pub fn get_position(self: *const SpatialSystem, entity: EntityId) ?Point2D {
        if (self.agents.get(entity)) |agent| {
            return agent.pos;
        }
        return null;
    }

    /// Gets current waypoint of an entity.
    pub fn get_current_waypoint(self: *const SpatialSystem, entity: EntityId) ?WaypointId {
        if (self.agents.get(entity)) |agent| {
            return agent.current_wp;
        }
        return null;
    }

    /// Computes a pre-cognitive vector conduit showing an actor's ahead-of-time path to destination (P31-02, D-027).
    pub fn compute_vector_conduit(
        self: *const SpatialSystem,
        entity: EntityId,
        destination_wp: WaypointId,
    ) !?VectorConduit {
        const agent = self.agents.get(entity) orelse return null;
        const dest = self.graph.get_waypoint(destination_wp) orelse return null;

        const path = try self.graph.find_path(agent.current_wp, destination_wp, self.allocator);
        if (path) |p| {
            defer self.allocator.free(p);
            var conduit = VectorConduit{
                .entity = entity,
                .points = undefined,
                .point_count = 0,
                .origin = agent.pos,
                .destination = dest.pos,
                .terminal_waypoint = destination_wp,
                .active = true,
            };

            conduit.points[0] = agent.pos;
            conduit.point_count = 1;

            for (p) |w_id| {
                if (conduit.point_count >= MAX_CONDUIT_POINTS) break;
                if (self.graph.get_waypoint(w_id)) |wp| {
                    conduit.points[conduit.point_count] = wp.pos;
                    conduit.point_count += 1;
                }
            }
            return conduit;
        }
        return null;
    }

    /// Returns the active vector conduit for an actor currently executing motor transit (P31-02, D-027).
    pub fn get_agent_vector_conduit(self: *const SpatialSystem, entity: EntityId) ?VectorConduit {
        const agent = self.agents.get(entity) orelse return null;
        if (!agent.is_moving or agent.path == null) return null;

        const p = agent.path.?;
        if (p.len == 0 or agent.path_index >= p.len) return null;

        const terminal_id = p[p.len - 1];
        const dest_wp = self.graph.get_waypoint(terminal_id) orelse return null;

        var conduit = VectorConduit{
            .entity = entity,
            .points = undefined,
            .point_count = 0,
            .origin = agent.pos,
            .destination = dest_wp.pos,
            .terminal_waypoint = terminal_id,
            .active = true,
        };

        conduit.points[0] = agent.pos;
        conduit.point_count = 1;

        var i: usize = agent.path_index;
        while (i < p.len) : (i += 1) {
            if (conduit.point_count >= MAX_CONDUIT_POINTS) break;
            if (self.graph.get_waypoint(p[i])) |wp| {
                conduit.points[conduit.point_count] = wp.pos;
                conduit.point_count += 1;
            }
        }
        return conduit;
    }

    /// Orders an actor to follow another entity's pre-cognitive vector conduit to its destination (P31-02, D-027).
    pub fn follow_conduit(self: *SpatialSystem, follower: EntityId, conduit: VectorConduit) !bool {
        return self.walk_to(follower, conduit.terminal_waypoint);
    }
};

pub const MAX_CONDUIT_POINTS = 16;

/// Pre-cognitive Fourth-Dimensional vector conduit extruding from an actor's position (P31-02, D-027).
/// Shows an actor's planned A* path ahead of time.
pub const VectorConduit = struct {
    entity: EntityId,
    points: [MAX_CONDUIT_POINTS]Point2D,
    point_count: usize,
    origin: Point2D,
    destination: Point2D,
    terminal_waypoint: WaypointId,
    active: bool = true,
};

/// Synchronized prop pair across distinct epochs for live bitemporal materialization (P31-02, D-027).
pub const SynchronizedPropPair = struct {
    past_prop: EntityId,
    future_prop: EntityId,
    mutation_relation: RelationKind,
};

/// Concurrent Bitemporal Transceiver synchronizing physical mutations across eras in real time (Frequency model) (P31-02, D-027).
pub const BitemporalTransceiver = struct {
    past_scene: EntityId,
    future_scene: EntityId,
    pairs: std.array_list.Managed(SynchronizedPropPair),

    pub fn init(allocator: std.mem.Allocator, past_scene: EntityId, future_scene: EntityId) BitemporalTransceiver {
        return BitemporalTransceiver{
            .past_scene = past_scene,
            .future_scene = future_scene,
            .pairs = std.array_list.Managed(SynchronizedPropPair).init(allocator),
        };
    }

    pub fn deinit(self: *BitemporalTransceiver) void {
        self.pairs.deinit();
    }

    pub fn register_pair(self: *BitemporalTransceiver, past_prop: EntityId, future_prop: EntityId, mutation: RelationKind) !void {
        try self.pairs.append(.{
            .past_prop = past_prop,
            .future_prop = future_prop,
            .mutation_relation = mutation,
        });
    }

    /// Propagates a physical alteration from a past prop directly to its future counterpart in real time.
    pub fn sync_past_mutation(self: *const BitemporalTransceiver, world: *world_mod.World, past_prop: EntityId, val: u32) !bool {
        for (self.pairs.items) |p| {
            if (p.past_prop == past_prop) {
                _ = try world.remember(p.future_prop, p.mutation_relation, val, 0);
                return true;
            }
        }
        return false;
    }
};

/// Existence decay after a change to the past (P31-02, D-027): a thing fades from 1000 per
/// mille at the fracture tick to 0 when the fade ends. Integer per mille, not a float, because
/// tick-driven simulation logic stays in integers (AGENTS.md, D-073).
pub const CausalDecayTracker = struct {
    pub const FULL: u16 = 1000;

    /// Remaining existence in per mille, rounded down; 1000 at or before the fracture.
    pub fn existence_permille(current_tick: u64, fracture_tick: u64, fade_duration_ticks: u64) u16 {
        if (current_tick <= fracture_tick) return FULL;
        const elapsed = current_tick - fracture_tick;
        if (elapsed >= fade_duration_ticks) return 0;
        return @intCast((fade_duration_ticks - elapsed) * FULL / fade_duration_ticks);
    }

    /// True once the whole fade has elapsed. Decided from ticks, not from the rounded per
    /// mille, so a long fade is not called erased while a sliver remains.
    pub fn is_erased(current_tick: u64, fracture_tick: u64, fade_duration_ticks: u64) bool {
        return current_tick > fracture_tick and current_tick - fracture_tick >= fade_duration_ticks;
    }
};

// --- Unit Tests (P3-01, P3-02) ---

test "P3-01: spatial graph topology and A* pathfinding" {
    const testing = std.testing;
    var graph = SpatialGraph.init(testing.allocator);
    defer graph.deinit();

    const tavern = EntityId.from_int(1);
    const cellar = EntityId.from_int(2);

    // Create tavern waypoints
    const hearth = try graph.add_waypoint(tavern, 0, 0, "Hearth");
    const bar = try graph.add_waypoint(tavern, 50, 0, "Bar");
    const stairs = try graph.add_waypoint(tavern, 100, 0, "CellarStairs");

    // Create cellar waypoint
    const cellar_landing = try graph.add_waypoint(cellar, 100, 50, "CellarLanding");

    // Connect waypoints: Hearth <-> Bar <-> CellarStairs <-> CellarLanding
    try graph.connect(hearth, bar, null);
    try graph.connect(bar, stairs, null);
    try graph.connect(stairs, cellar_landing, null);

    // Find path: Hearth -> CellarLanding
    const path = (try graph.find_path(hearth, cellar_landing, testing.allocator)).?;
    defer testing.allocator.free(path);

    try testing.expectEqual(@as(usize, 4), path.len);
    try testing.expectEqual(hearth, path[0]);
    try testing.expectEqual(bar, path[1]);
    try testing.expectEqual(stairs, path[2]);
    try testing.expectEqual(cellar_landing, path[3]);
}

test "P3-02: motor agent stepping and walk intent arrival" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = EntityId.from_int(1);
    const guard = EntityId.from_int(10);

    const wp1 = try spatial.graph.add_waypoint(tavern, 0, 0, "WP1");
    const wp2 = try spatial.graph.add_waypoint(tavern, 10, 0, "WP2");
    const wp3 = try spatial.graph.add_waypoint(tavern, 20, 0, "WP3");

    try spatial.graph.connect(wp1, wp2, null);
    try spatial.graph.connect(wp2, wp3, null);

    // Guard starts at WP1 with speed 5 units/tick
    try spatial.register_entity(guard, wp1, 5);
    try testing.expectEqual(wp1, spatial.get_current_waypoint(guard).?);
    try testing.expectEqual(@as(i32, 0), spatial.get_position(guard).?.x);

    // Command: walk Guard to WP3
    try testing.expect(try spatial.walk_to(guard, wp3));
    try testing.expect(spatial.is_moving(guard));

    // Tick 1: move 5 units toward WP2 (pos: x=5)
    spatial.step_tick();
    try testing.expectEqual(@as(i32, 5), spatial.get_position(guard).?.x);

    // Tick 2: move 5 units, reaches WP2 (pos: x=10)
    spatial.step_tick();
    try testing.expectEqual(@as(i32, 10), spatial.get_position(guard).?.x);
    try testing.expectEqual(wp2, spatial.get_current_waypoint(guard).?);

    // Tick 3: move 5 units toward WP3 (pos: x=15)
    spatial.step_tick();
    try testing.expectEqual(@as(i32, 15), spatial.get_position(guard).?.x);

    // Tick 4: reaches WP3 (pos: x=20), arrival complete!
    spatial.step_tick();
    try testing.expectEqual(@as(i32, 20), spatial.get_position(guard).?.x);
    try testing.expectEqual(wp3, spatial.get_current_waypoint(guard).?);
    try testing.expect(!spatial.is_moving(guard));
    try testing.expect(spatial.has_arrived(guard));
}

test "P24-02: WaypointBlocked facts reroute walks without mutating the graph" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = EntityId.from_int(1);
    const start = try spatial.graph.add_waypoint(room, 0, 0, "Start");
    const locked = try spatial.graph.add_waypoint(room, 10, 0, "Locked");
    const safe = try spatial.graph.add_waypoint(room, 0, 10, "Safe");
    const goal = try spatial.graph.add_waypoint(room, 10, 10, "Goal");
    try spatial.graph.connect(start, locked, 10);
    try spatial.graph.connect(locked, goal, 10);
    try spatial.graph.connect(start, safe, 10);
    try spatial.graph.connect(safe, goal, 10);

    const hero = try world.intern_entity("Hero");
    const locked_mark = try world.intern_entity("Locked");
    const blocked = try world.intern_relation("WaypointBlocked", .set);
    try world.remember(locked_mark, blocked, 0, 0);
    try spatial.register_entity(hero, start, 5);

    try testing.expect(try spatial.walk_to_with_world(&world, hero, goal));
    const agent = spatial.agents.get(hero).?;
    try testing.expect(agent.path != null);
    try testing.expect(std.mem.indexOfScalar(WaypointId, agent.path.?, locked) == null);
    try testing.expect(std.mem.indexOfScalar(WaypointId, agent.path.?, safe) != null);

    // The graph still contains the locked node; only routed walks avoid it.
    try testing.expect(spatial.graph.get_waypoint(locked) != null);
    try testing.expect(!(try spatial.walk_to_with_world(&world, hero, locked)));

    _ = world.forget(locked_mark, blocked, null);
    try testing.expect(!spatial.waypoint_blocked(&world, locked));
}

test "P25-01: blocking grid cells reroute walks and map waypoints to cells" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = try world.intern_entity("GridRoom");
    const other_room = try world.intern_entity("OtherRoom");
    const start = try spatial.graph.add_waypoint(room, 5, 5, "GridStart");
    const hot = try spatial.graph.add_waypoint(room, 15, 5, "GridHot");
    const safe = try spatial.graph.add_waypoint(room, 5, 15, "GridSafe");
    const goal = try spatial.graph.add_waypoint(room, 15, 15, "GridGoal");
    const outside = try spatial.graph.add_waypoint(other_room, 15, 5, "Elsewhere");
    try spatial.graph.connect(start, hot, 10);
    try spatial.graph.connect(hot, goal, 10);
    try spatial.graph.connect(start, safe, 10);
    try spatial.graph.connect(safe, goal, 10);

    const grid = Grid{ .entity = try world.intern_entity("GridFloor"), .room = room, .width = 2, .height = 2, .cell_size = 10 };
    try spatial.add_grid(grid);
    try testing.expectError(grid_mod.Error.DuplicateRoomGrid, spatial.add_grid(.{ .entity = try world.intern_entity("GridFloor2"), .room = room, .width = 1, .height = 1, .cell_size = 10 }));
    try testing.expectError(grid_mod.Error.DuplicateGrid, spatial.add_grid(.{ .entity = grid.entity, .room = other_room, .width = 1, .height = 1, .cell_size = 10 }));

    try testing.expectEqual(GridCell{ .x = 1, .y = 0 }, spatial.waypoint_cell(hot).?.cell);
    try testing.expect(spatial.waypoint_cell(outside) == null);

    try grid_mod.set_attribute(&world, grid, .{ .x = 1, .y = 0 }, .blocking, true);
    try testing.expect(spatial.waypoint_blocked(&world, hot));
    // Only the overlay's own room is affected; the same coordinates elsewhere stay open.
    try testing.expect(!spatial.waypoint_blocked(&world, outside));

    const hero = try world.intern_entity("GridHero");
    try spatial.register_entity(hero, start, 5);
    try testing.expectEqual(GridCell{ .x = 0, .y = 0 }, spatial.agent_cell(hero).?.cell);
    try testing.expect(try spatial.walk_to_with_world(&world, hero, goal));
    const agent = spatial.agents.get(hero).?;
    try testing.expect(std.mem.indexOfScalar(WaypointId, agent.path.?, hot) == null);
    try testing.expect(std.mem.indexOfScalar(WaypointId, agent.path.?, safe) != null);
    try testing.expect(!(try spatial.walk_to_with_world(&world, hero, hot)));
    // The lock-free graph walk ignores cell attributes, as it ignores WaypointBlocked.
    try testing.expect(try spatial.walk_to(hero, hot));

    try grid_mod.set_attribute(&world, grid, .{ .x = 1, .y = 0 }, .blocking, false);
    try testing.expect(!spatial.waypoint_blocked(&world, hot));
}

test "P25-02: agents carry hazard states for the cell they stand in" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = try world.intern_entity("HazardRoom");
    const dry = try spatial.graph.add_waypoint(room, 5, 5, "HazardDry");
    const hot = try spatial.graph.add_waypoint(room, 15, 5, "HazardHot");
    try spatial.graph.connect(dry, hot, 10);
    const grid = Grid{ .entity = try world.intern_entity("HazardFloor"), .room = room, .width = 2, .height = 1, .cell_size = 10 };
    try spatial.add_grid(grid);
    try grid_mod.set_attribute(&world, grid, .{ .x = 1, .y = 0 }, .burning, true);
    try grid_mod.set_attribute(&world, grid, .{ .x = 1, .y = 0 }, .smoke, true);

    const hero = try world.intern_entity("HazardHero");
    try spatial.register_entity(hero, dry, 10);
    try spatial.update_grid_hazards(&world);
    const in_fire = world.lookup_relation("InBurningCell").?;
    const in_smoke = world.lookup_relation("InSmokeCell").?;
    try testing.expect(!world.has_fact(hero, in_fire, null));

    try testing.expect(try spatial.walk_to(hero, hot));
    spatial.step_tick();
    try spatial.update_grid_hazards(&world);
    try testing.expect(world.has_fact(hero, in_fire, null));
    try testing.expect(world.has_fact(hero, in_smoke, null));

    // The fire goes out; the state clears, producing the falling edge scripts can react to.
    try grid_mod.set_attribute(&world, grid, .{ .x = 1, .y = 0 }, .burning, false);
    try spatial.update_grid_hazards(&world);
    try testing.expect(!world.has_fact(hero, in_fire, null));
    try testing.expect(world.has_fact(hero, in_smoke, null));
}

test "P32-25: walk intent toward the waypoint just left turns the agent back" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = EntityId.from_int(1);
    const actor = EntityId.from_int(10);
    const left = try spatial.graph.add_waypoint(room, 0, 0, "Left");
    const right = try spatial.graph.add_waypoint(room, 20, 0, "Right");
    try spatial.graph.connect(left, right, null);
    try spatial.register_entity(actor, left, 5);

    try testing.expect(try spatial.walk_to(actor, right));
    spatial.step_tick();
    try testing.expectEqual(@as(i32, 5), spatial.get_position(actor).?.x);
    try testing.expectEqual(left, spatial.get_current_waypoint(actor).?);

    try testing.expect(try spatial.walk_to(actor, left));
    try testing.expect(spatial.is_moving(actor));
    try testing.expectEqual(left, spatial.agents.get(actor).?.target_wp.?);
    try testing.expect(spatial.pending_arrival(actor) == null);

    spatial.step_tick();
    try testing.expectEqual(@as(i32, 0), spatial.get_position(actor).?.x);
    try testing.expectEqual(left, spatial.get_current_waypoint(actor).?);
    try testing.expect(!spatial.is_moving(actor));
    try testing.expectEqual(left, spatial.pending_arrival(actor).?);
}

test "P7-01: spatial system registers and hit-tests scene hotspots" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = EntityId.from_int(1);
    const fireplace = EntityId.from_int(50);

    try spatial.add_hotspot(
        fireplace,
        tavern,
        .{ .x = 0, .y = -5 },
        10,
        "Fireplace",
        "A roaring stone hearth.",
    );

    try testing.expectEqual(@as(usize, 1), spatial.hotspots.items.len);

    // Hit test within radius
    const hit = spatial.find_hotspot_at(.{ .x = 2, .y = -3 });
    try testing.expect(hit != null);
    try testing.expectEqual(fireplace, hit.?.entity);
    try testing.expectEqualStrings("Fireplace", hit.?.name);
    try testing.expectEqualStrings("A roaring stone hearth.", hit.?.examine_text);

    // Hit test outside radius
    const miss = spatial.find_hotspot_at(.{ .x = 50, .y = 50 });
    try testing.expect(miss == null);
}

test "P12-02: spatial graph room partitioning and actor transition between scenes" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = EntityId.from_int(10);
    const cellar = EntityId.from_int(20);
    const hero = EntityId.from_int(100);

    // Add waypoints in tavern
    const hearth_wp = try spatial.graph.add_waypoint(tavern, 0, 0, "Hearth");
    const bar_wp = try spatial.graph.add_waypoint(tavern, 20, 0, "Bar");
    try spatial.graph.connect(hearth_wp, bar_wp, null);

    // Add waypoints in cellar
    const cellar_entry_wp = try spatial.graph.add_waypoint(cellar, 100, 50, "Cellar Entry");
    const casks_wp = try spatial.graph.add_waypoint(cellar, 120, 50, "Wine Casks");
    try spatial.graph.connect(cellar_entry_wp, casks_wp, null);

    // Add hotspots in each room
    try spatial.add_hotspot(EntityId.from_int(201), tavern, .{ .x = 0, .y = -5 }, 10, "Fireplace", "Warm flames.");
    try spatial.add_hotspot(EntityId.from_int(202), cellar, .{ .x = 120, .y = 45 }, 10, "Cask", "Old oak cask.");

    // Verify room partitioning counts and queries
    try testing.expectEqual(@as(usize, 2), spatial.graph.count_waypoints_in_room(tavern));
    try testing.expectEqual(@as(usize, 2), spatial.graph.count_waypoints_in_room(cellar));
    try testing.expectEqual(hearth_wp, spatial.graph.find_waypoint_in_room(tavern, "Hearth").?);
    try testing.expectEqual(casks_wp, spatial.graph.find_waypoint_in_room(cellar, "Wine Casks").?);
    try testing.expect(spatial.graph.find_waypoint_in_room(tavern, "Wine Casks") == null);

    try testing.expectEqual(@as(usize, 1), spatial.count_hotspots_in_room(tavern));
    try testing.expectEqual(@as(usize, 1), spatial.count_hotspots_in_room(cellar));
    try testing.expect(spatial.find_hotspot_at_in_room(tavern, .{ .x = 120, .y = 45 }) == null);
    try testing.expect(spatial.find_hotspot_at_in_room(cellar, .{ .x = 120, .y = 45 }) != null);

    // Register Hero in Tavern at Hearth
    try spatial.register_entity(hero, hearth_wp, 5);
    try testing.expectEqual(hearth_wp, spatial.get_current_waypoint(hero).?);

    // Transition Hero from Tavern to Cellar
    const ok = try spatial.transition_actor(hero, cellar, null);
    try testing.expect(ok);
    try testing.expectEqual(cellar_entry_wp, spatial.get_current_waypoint(hero).?);
    try testing.expectEqual(@as(i32, 100), spatial.get_position(hero).?.x);
    try testing.expectEqual(@as(i32, 50), spatial.get_position(hero).?.y);
    try testing.expect(spatial.has_arrived(hero));
}

test "P21-01: can_transfer_item respects remote and colocated policies" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room_past = EntityId.from_int(10);
    const room_present = EntityId.from_int(20);

    const wp_past_hero = try spatial.graph.add_waypoint(room_past, 0, 0, "ColonialDesk");
    const wp_present_hero = try spatial.graph.add_waypoint(room_present, 100, 0, "MotelDesk");
    const wp_clerk = try spatial.graph.add_waypoint(room_present, 110, 0, "MotelLobby");

    const past_hero = EntityId.from_int(1);
    const present_hero = EntityId.from_int(2);
    const clerk = EntityId.from_int(3);

    try spatial.register_entity(past_hero, wp_past_hero, 2);
    try spatial.register_entity(present_hero, wp_present_hero, 2);
    try spatial.register_entity(clerk, wp_clerk, 2);

    // Remote policy: can transfer across different rooms/eras (through a portal)
    try testing.expect(spatial.can_transfer_item(past_hero, present_hero, .remote));
    try testing.expect(spatial.can_transfer_item(present_hero, past_hero, .remote));

    // Colocated policy: past_hero and present_hero are in different rooms -> fails
    try testing.expect(!spatial.can_transfer_item(past_hero, present_hero, .colocated));

    // Colocated policy: present_hero and clerk are both in room_present -> succeeds
    try testing.expect(spatial.can_transfer_item(present_hero, clerk, .colocated));
}

test "D-026: can_transfer_item respects portal_anchored policy and relational constraints" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const room_west = EntityId.from_int(10);
    const room_east = EntityId.from_int(20);
    const room_keep = EntityId.from_int(30);
    const room_void = EntityId.from_int(40);

    const wp_ann = try spatial.graph.add_waypoint(room_west, 0, 0, "WestYard");
    const wp_gate_west = try spatial.graph.add_waypoint(room_west, 10, 0, "WestGate");
    const wp_ben = try spatial.graph.add_waypoint(room_east, 100, 0, "EastDesk");
    const wp_gate_east = try spatial.graph.add_waypoint(room_east, 110, 0, "EastGate");
    const wp_cora = try spatial.graph.add_waypoint(room_keep, 200, 0, "Cell");
    const wp_gate_keep = try spatial.graph.add_waypoint(room_keep, 210, 0, "KeepGate");
    const wp_drifter = try spatial.graph.add_waypoint(room_void, 300, 0, "VoidSpot");

    const ann = try world.intern_entity("Ann");
    const ben = try world.intern_entity("Ben");
    const cora = try world.intern_entity("Cora");
    const drifter = try world.intern_entity("Drifter");

    try spatial.register_entity(ann, wp_ann, 2);
    try spatial.register_entity(ben, wp_ben, 2);
    try spatial.register_entity(cora, wp_cora, 2);
    try spatial.register_entity(drifter, wp_drifter, 2);

    const portal_west = EntityId.from_int(101);
    const portal_east = EntityId.from_int(102);
    const portal_keep = EntityId.from_int(103);

    try spatial.register_portal(portal_west, room_west, wp_gate_west);
    try spatial.register_portal(portal_east, room_east, wp_gate_east);
    try spatial.register_portal(portal_keep, room_keep, wp_gate_keep);

    // 1. Both Ann and Ben have portals in their respective rooms -> succeeds
    try testing.expect(spatial.can_transfer_item_with_world(&world, ann, ben, .portal_anchored));
    try testing.expect(spatial.can_transfer_item_with_world(&world, ben, ann, .portal_anchored));

    // 2. Drifter is in room_void without a portal -> transfer fails under portal_anchored
    try testing.expect(!spatial.can_transfer_item_with_world(&world, ben, drifter, .portal_anchored));
    try testing.expect(!spatial.can_transfer_item_with_world(&world, drifter, ben, .portal_anchored));

    // 3. Relational constraint: Cora is trapped -> transfer fails
    const trapped_rel = try world.intern_relation("Trapped", .set);
    _ = try world.remember(cora, trapped_rel, 1, 0);
    try testing.expect(!spatial.can_access_portal(&world, cora));
    try testing.expect(!spatial.can_transfer_item_with_world(&world, ben, cora, .portal_anchored));
    try testing.expect(!spatial.can_transfer_item_with_world(&world, cora, ben, .portal_anchored));

    // 4. Cora freed, but guarded with no pass and not let through -> transfer fails (D-026, D-041)
    _ = world.forget(cora, trapped_rel, 1);
    const guarded_rel = try world.intern_relation("Guarded", .set);
    _ = try world.remember(cora, guarded_rel, 1, 0);
    try testing.expect(!spatial.can_access_portal(&world, cora));
    try testing.expect(!spatial.can_transfer_item_with_world(&world, ben, cora, .portal_anchored));

    // 4b. Cora is 'doing her business' in the yard -> can access portal!
    const doing_biz_rel = try world.intern_relation("DoingBusiness", .set);
    _ = try world.remember(cora, doing_biz_rel, 1, 0);
    try testing.expect(spatial.can_access_portal(&world, cora));
    try testing.expect(spatial.can_transfer_item_with_world(&world, ben, cora, .portal_anchored));
    _ = world.forget(cora, doing_biz_rel, 1);
    try testing.expect(!spatial.can_access_portal(&world, cora));

    // 4c. Cora holds a pass -> can access portal!
    const pass_rel = try world.intern_relation("PassesGuard", .set);
    _ = try world.remember(cora, pass_rel, 1, 0);
    try testing.expect(spatial.can_access_portal(&world, cora));
    try testing.expect(spatial.can_transfer_item_with_world(&world, ben, cora, .portal_anchored));

    // 4d. No one is guarded by name: an unguarded actor at the cell reaches the portal (D-041).
    _ = world.forget(cora, guarded_rel, 1);
    _ = world.forget(cora, pass_rel, 1);
    try testing.expect(spatial.can_access_portal(&world, cora));

    // 5. Relational constraint: west portal blocked/unpowered -> transfer fails
    const blocked_rel = try world.intern_relation("PortalBlocked", .set);
    _ = try world.remember(portal_west, blocked_rel, 1, 0);
    try testing.expect(!spatial.can_transfer_item_with_world(&world, ann, ben, .portal_anchored));

    // Unblock west portal -> succeeds again
    _ = world.forget(portal_west, blocked_rel, 1);
    try testing.expect(spatial.can_transfer_item_with_world(&world, ann, ben, .portal_anchored));
}

test "P31-02: pre-cognitive vector conduits project ahead-of-time deterministic paths" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = EntityId.from_int(1);
    const wp_bedroom = try spatial.graph.add_waypoint(room, 50, 50, "Bedroom");
    const wp_hallway = try spatial.graph.add_waypoint(room, 100, 50, "Hallway");
    const wp_street = try spatial.graph.add_waypoint(room, 150, 100, "Street");
    const wp_far = try spatial.graph.add_waypoint(room, 200, 150, "Elsewhere");

    try spatial.graph.connect(wp_bedroom, wp_hallway, null);
    try spatial.graph.connect(wp_hallway, wp_street, null);
    try spatial.graph.connect(wp_street, wp_far, null);

    const hero = EntityId.from_int(10);
    const friend = EntityId.from_int(11);
    try spatial.register_entity(hero, wp_bedroom, 4);
    try spatial.register_entity(friend, wp_bedroom, 4);

    // 1. Compute pre-cognitive vector conduit from Bedroom to Golf Course
    const conduit = (try spatial.compute_vector_conduit(hero, wp_far)).?;
    try testing.expectEqual(hero, conduit.entity);
    try testing.expectEqual(wp_far, conduit.terminal_waypoint);
    try testing.expect(conduit.point_count >= 4);

    // 2. The hero starts walking -> active agent vector conduit is exposed
    _ = try spatial.walk_to(hero, wp_far);
    const active_conduit = spatial.get_agent_vector_conduit(hero).?;
    try testing.expectEqual(wp_far, active_conduit.terminal_waypoint);

    // 3. A friend follows the hero's vector conduit
    const followed = try spatial.follow_conduit(friend, conduit);
    try testing.expect(followed);
    const friend_agent = spatial.agents.get(friend).?;
    try testing.expect(friend_agent.is_moving);
}

test "P31-02: bitemporal transceiver synchronizes physical prop mutations in real time" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const scene_1969 = try world.intern_entity("Workshop1969");
    const scene_1999 = try world.intern_entity("LivingRoom1999");
    const desk_1969 = try world.intern_entity("Desk1969");
    const desk_1999 = try world.intern_entity("Desk1999");
    const scorched = try world.intern_relation("ScorchedInscription", .set);

    var transceiver = BitemporalTransceiver.init(testing.allocator, scene_1969, scene_1999);
    defer transceiver.deinit();

    try transceiver.register_pair(desk_1969, desk_1999, scorched);

    // Father in 1969 carves message into wooden desk -> instantly materializes in 1999!
    const ok = try transceiver.sync_past_mutation(&world, desk_1969, 1);
    try testing.expect(ok);
    try testing.expect(world.has_fact(desk_1999, scorched, 1));
}

test "P31-02: causal ripple existence decays in integer per mille" {
    const testing = std.testing;
    try testing.expectEqual(@as(u16, 1000), CausalDecayTracker.existence_permille(100, 100, 100));
    try testing.expectEqual(@as(u16, 500), CausalDecayTracker.existence_permille(150, 100, 100));
    try testing.expectEqual(@as(u16, 0), CausalDecayTracker.existence_permille(200, 100, 100));
    try testing.expect(CausalDecayTracker.is_erased(200, 100, 100));
    try testing.expect(!CausalDecayTracker.is_erased(199, 100, 100));
    // Rounded down to 0 per mille with one tick of 2,000 left: not erased yet.
    try testing.expectEqual(@as(u16, 0), CausalDecayTracker.existence_permille(1999, 0, 2000));
    try testing.expect(!CausalDecayTracker.is_erased(1999, 0, 2000));
}

test "P48-25: register_entity releases prior walk path when re-registering an existing agent" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = try world.intern_entity("Room");
    const hero = try world.intern_entity("Hero");
    const wp1 = try spatial.graph.add_waypoint(room, 0, 0, "A");
    const wp2 = try spatial.graph.add_waypoint(room, 10, 0, "B");
    try spatial.graph.connect(wp1, wp2, null);

    try spatial.register_entity(hero, wp1, 2);
    try testing.expect(try spatial.walk_to(hero, wp2));
    try testing.expect(spatial.agents.get(hero).?.path != null);
    try spatial.register_entity(hero, wp1, 2);
    try testing.expect(spatial.agents.get(hero).?.path == null);
}

test "spatial: distance_to avoids i32 overflow, speed 1 diagonal steps without stalling, speed 0 stays put" {
    const testing = std.testing;

    // Extreme i32 coordinates must not overflow distance_to.
    const p_min = Point2D{ .x = std.math.minInt(i32), .y = std.math.minInt(i32) };
    const p_max = Point2D{ .x = std.math.maxInt(i32), .y = std.math.maxInt(i32) };
    try testing.expectEqual(std.math.maxInt(u32), p_min.distance_to(p_max));

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = try world.intern_entity("Room");
    const hero = try world.intern_entity("Hero");
    const sleeper = try world.intern_entity("Sleeper");
    const wp1 = try spatial.graph.add_waypoint(room, 0, 0, "Start");
    const wp2 = try spatial.graph.add_waypoint(room, 10, 10, "Diag");
    try spatial.graph.connect(wp1, wp2, null);

    // speed == 1 on diagonal (0,0) -> (10,10) previously stalled forever with move_x=0, move_y=0.
    try spatial.register_entity(hero, wp1, 1);
    try testing.expect(try spatial.walk_to(hero, wp2));
    for (0..30) |_| {
        spatial.step_tick();
        if (spatial.agents.get(hero).?.arrived) break;
    }
    try testing.expect(spatial.agents.get(hero).?.arrived);
    try testing.expectEqual(wp2, spatial.agents.get(hero).?.current_wp);

    // speed == 0 never moves.
    try spatial.register_entity(sleeper, wp1, 0);
    try testing.expect(try spatial.walk_to(sleeper, wp2));
    spatial.step_tick();
    try testing.expectEqual(Point2D{ .x = 0, .y = 0 }, spatial.agents.get(sleeper).?.pos);
    try testing.expect(!spatial.agents.get(sleeper).?.arrived);
}

test "D-218: a walk to another scene's mark sets the actor down there; a walkway is still walked; a blocked one is not jumped" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const yard = EntityId.from_int(1);
    const hall = EntityId.from_int(2);
    const cellar = EntityId.from_int(3);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const rack = try spatial.graph.add_waypoint(hall, 0, 0, "Rack");
    const door = try spatial.graph.add_waypoint(hall, 10, 0, "Door");
    const stair = try spatial.graph.add_waypoint(cellar, 0, 0, "Stair");
    try spatial.graph.connect(door, stair, 10);

    const guard = try world.intern_entity("Guard");
    try spatial.register_entity(guard, gate, 5);

    // No walkway joins the yard to the hall: the guard is set down and has arrived.
    try testing.expect(try spatial.walk_to_with_world(&world, guard, rack));
    var agent = spatial.agents.get(guard).?;
    try testing.expectEqual(rack, agent.current_wp);
    try testing.expect(agent.arrived and agent.arrival_pending);
    try testing.expect(!spatial.is_moving(guard));

    // A walkway joins the hall to the cellar, so that walk is walked, not jumped.
    try spatial.graph.connect(rack, door, 10);
    try testing.expect(try spatial.walk_to_with_world(&world, guard, stair));
    agent = spatial.agents.get(guard).?;
    try testing.expectEqual(rack, agent.current_wp);
    try testing.expect(spatial.is_moving(guard));

    // A walkway that exists but is blocked refuses the walk rather than jumping past the block.
    const door_mark = try world.intern_entity("Door");
    const blocked = try world.intern_relation("WaypointBlocked", .set);
    try world.remember(door_mark, blocked, 0, 0);
    try testing.expect(!(try spatial.walk_to_with_world(&world, guard, stair)));
    try testing.expectEqual(rack, spatial.agents.get(guard).?.current_wp);
}

test "D-220: a walk over to act ends without arriving; the next walk, even in place, arrives" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 10, 0, "Well");
    try spatial.graph.connect(gate, well, 10);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 10);

    try testing.expect(try spatial.walk_to_act(null, hero, well));
    spatial.step_tick();
    var agent = spatial.agents.get(hero).?;
    try testing.expectEqual(well, agent.current_wp);
    try testing.expect(agent.arrived and !agent.arrival_pending);

    // The action's handler walks to the same mark: that is the one arrival (D-036).
    try testing.expect(try spatial.walk_to(hero, well));
    agent = spatial.agents.get(hero).?;
    try testing.expect(agent.arrival_pending);

    // An ordinary walk afterwards arrives as before.
    spatial.clear_arrivals();
    try testing.expect(try spatial.walk_to(hero, gate));
    spatial.step_tick();
    try testing.expect(spatial.agents.get(hero).?.arrival_pending);
}

test "D-287: every walk in a room with a floor routes round the people on it, and steps round one who steps in" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const floor_pts = [_]image_mod.ArtPoint{ .{ .x = 0, .y = 60 }, .{ .x = 319, .y = 60 }, .{ .x = 319, .y = 179 }, .{ .x = 0, .y = 179 } };
    const art: image_mod.Art = .{ .walk_areas = &.{.{ .scene = yard, .points = &floor_pts }} };
    try spatial.set_floors(&art);
    try testing.expect(spatial.floor_in_room(yard) != null);
    try testing.expect(spatial.floor_in_room(EntityId.from_int(2)) == null);

    // Gate (-10, 0) and Well (10, 0) on one row; Pike stands halfway, on the line.
    const gate = try spatial.graph.add_waypoint(yard, -10, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 10, 0, "Well");
    const middle = try spatial.graph.add_waypoint(yard, 0, 0, "Middle");
    try spatial.graph.connect(gate, well, null);
    const hero = EntityId.from_int(7);
    const pike = EntityId.from_int(9);
    try spatial.register_entity(hero, gate, 2);
    try spatial.register_entity(pike, middle, 2);
    const at = walk_area_mod.art_of(.{ .x = 0, .y = 0 });
    const feet = walk_area_mod.footprint(at.x, at.y, 100);

    // A plain walk, as a script asks for, goes round Pike's feet and arrives on Well.
    try testing.expect(try spatial.walk_to(hero, well));
    try testing.expect(spatial.agents.get(hero).?.via_left().len >= 1);
    var ticks: usize = 0;
    while (spatial.is_moving(hero) and ticks < 40) : (ticks += 1) {
        spatial.step_tick();
        const here = walk_area_mod.art_of(spatial.agents.get(hero).?.pos);
        try testing.expect(!feet.covers(here.x, here.y));
    }
    var agent = spatial.agents.get(hero).?;
    try testing.expectEqual(well, agent.current_wp);
    try testing.expect(agent.arrival_pending and spatial.on_mark(&agent));

    // Back to Gate with Pike out of the way: a straight walk. Pike steps onto the line after
    // the walk starts; the next tick the walker goes round him.
    spatial.clear_arrivals();
    const aside = try spatial.graph.add_waypoint(yard, 0, -8, "Aside");
    _ = try spatial.transition_actor(pike, yard, aside);
    try testing.expect(try spatial.walk_to(hero, gate));
    try testing.expectEqual(@as(usize, 0), spatial.agents.get(hero).?.via_left().len);
    spatial.step_tick();
    _ = try spatial.transition_actor(pike, yard, middle);
    spatial.step_tick();
    try testing.expect(spatial.agents.get(hero).?.via_left().len >= 1);
    ticks = 0;
    while (spatial.is_moving(hero) and ticks < 40) : (ticks += 1) {
        spatial.step_tick();
        const here = walk_area_mod.art_of(spatial.agents.get(hero).?.pos);
        try testing.expect(!feet.covers(here.x, here.y));
    }
    try testing.expectEqual(gate, spatial.agents.get(hero).?.current_wp);

    // Right of way: under way, a walker yields to people standing still and to walkers with a
    // lower id. The hero (7) walks through Middle while Pike (9) walks there too: the hero
    // keeps on, and Pike would step round the hero.
    const south = try spatial.graph.add_waypoint(yard, 0, 6, "South");
    try spatial.graph.connect(middle, south, null);
    try testing.expect(try spatial.walk_to(pike, south));
    try testing.expect(try spatial.walk_to(hero, well));
    const h = spatial.agents.getPtr(hero).?;
    h.clear_via();
    h.path_index = h.path.?.len - 1;
    spatial.agents.getPtr(pike).?.pos = .{ .x = 0, .y = 0 };
    var people = std.array_list.Managed(SpatialSystem.Person).init(testing.allocator);
    defer people.deinit();
    try spatial.people_now(&people);
    try testing.expect(!spatial.leg_blocked(hero, h, people.items));
    const yard_floor = spatial.floor_in_room(yard).?;
    var holes: [walk_area_mod.MAX_HOLES]walk_area_mod.Hole = undefined;
    try testing.expectEqual(@as(usize, 0), SpatialSystem.footprints(yard_floor, hero, people.items, true, &holes).len);
    try testing.expectEqual(@as(usize, 1), SpatialSystem.footprints(yard_floor, pike, people.items, true, &holes).len);
    // Planning a walk, everyone counts; and Pike standing still blocks the hero's leg.
    try testing.expectEqual(@as(usize, 1), SpatialSystem.footprints(yard_floor, hero, people.items, false, &holes).len);
    spatial.agents.getPtr(pike).?.is_moving = false;
    people.clearRetainingCapacity();
    try spatial.people_now(&people);
    try testing.expect(spatial.leg_blocked(hero, h, people.items));
    _ = &holes;
}

test "P64-01: a room keeps a door table for each set of open areas its walks use, and walks cross by its doors" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    // Two rows joined at their right ends by a third area, a bridge a fact may shut.
    const top = [_]image_mod.ArtPoint{ .{ .x = 10, .y = 80 }, .{ .x = 300, .y = 80 }, .{ .x = 300, .y = 100 }, .{ .x = 10, .y = 100 } };
    const bottom = [_]image_mod.ArtPoint{ .{ .x = 10, .y = 140 }, .{ .x = 300, .y = 140 }, .{ .x = 300, .y = 160 }, .{ .x = 10, .y = 160 } };
    const bridge = [_]image_mod.ArtPoint{ .{ .x = 260, .y = 100 }, .{ .x = 300, .y = 100 }, .{ .x = 300, .y = 140 }, .{ .x = 260, .y = 140 } };
    const art: image_mod.Art = .{ .walk_areas = &.{
        .{ .scene = yard, .points = &top },
        .{ .scene = yard, .points = &bottom },
        .{ .scene = yard, .points = &bridge, .name = EntityId.from_int(3) },
    } };
    try spatial.set_floors(&art);
    const a = art_to_world(20, 90);
    const b = art_to_world(20, 150);
    const start = try spatial.graph.add_waypoint(yard, a.x, a.y, "Start");
    const end = try spatial.graph.add_waypoint(yard, b.x, b.y, "End");
    try spatial.graph.connect(start, end, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, start, 2);

    // The walk goes along the top, over the bridge, and back along the bottom: its turns are
    // on the bridge's doors, never across the gap between the rows.
    try testing.expect(try spatial.walk_to(hero, end));
    const turns = spatial.agents.get(hero).?.via_left();
    try testing.expect(turns.len >= 2);
    for (turns) |t| try testing.expect(walk_area_mod.art_of(t).x >= 250);
    const floor = spatial.floor_mut(yard).?;
    try testing.expectEqual(@as(u8, 0b111), floor.tables[0].?.open);
    try testing.expect(floor.tables[1] == null);

    // With the bridge shut, the next walk builds a table for the two rows, which have no door,
    // and finds no way: the walk keeps its marks. Opening it again uses the first table.
    floor.shut = 0b100;
    try testing.expect(try spatial.walk_to(hero, start));
    try testing.expect(try spatial.walk_to(hero, end));
    try testing.expectEqual(@as(u8, 0b011), floor.tables[1].?.open);
    try testing.expectEqual(@as(u16, 0), floor.tables[1].?.table.len[0][1]);
    floor.shut = 0;
    try testing.expect(try spatial.walk_to(hero, end));
    try testing.expect(floor.tables[2] == null);
}

test "D-289: a blocked mark takes room on the floor, and a walker with no way round does not search again until someone moves" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const floor_pts = [_]image_mod.ArtPoint{ .{ .x = 0, .y = 60 }, .{ .x = 319, .y = 60 }, .{ .x = 319, .y = 179 }, .{ .x = 0, .y = 179 } };
    const art: image_mod.Art = .{ .walk_areas = &.{.{ .scene = yard, .points = &floor_pts }} };
    try spatial.set_floors(&art);
    const gate = try spatial.graph.add_waypoint(yard, -10, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 10, 0, "Well");
    const cart = try spatial.graph.add_waypoint(yard, 0, 0, "Cart");
    try spatial.graph.connect(gate, well, null);
    const hero = try world.intern_entity("Hero");
    try spatial.register_entity(hero, gate, 2);
    const blocked = try world.intern_relation("WaypointBlocked", .set);
    try world.remember(try world.intern_entity("Cart"), blocked, 0, 0);
    const at = walk_area_mod.art_of(.{ .x = 0, .y = 0 });
    const room_taken = walk_area_mod.footprint(at.x, at.y, 100);

    // With the world, the walk goes round the blocked Cart and arrives on Well.
    try testing.expect(try spatial.walk_to_with_world(&world, hero, well));
    try testing.expect(spatial.agents.get(hero).?.via_left().len >= 1);
    var ticks: usize = 0;
    while (spatial.is_moving(hero) and ticks < 40) : (ticks += 1) {
        spatial.step_tick_in(&world);
        const here = walk_area_mod.art_of(spatial.agents.get(hero).?.pos);
        try testing.expect(!room_taken.covers(here.x, here.y));
    }
    try testing.expectEqual(well, spatial.agents.get(hero).?.current_wp);
    // Unblocked, the walk back is straight.
    _ = world.forget(world.lookup_entity("Cart").?, blocked, null);
    try testing.expect(try spatial.walk_to_with_world(&world, hero, gate));
    try testing.expectEqual(@as(usize, 0), spatial.agents.get(hero).?.via_left().len);
    while (spatial.is_moving(hero)) spatial.step_tick_in(&world);
    _ = cart;

    // A lane five rows deep: Pike standing in it shuts it. The hero finds no way round,
    // waits (D-291), and searches once while nobody moves.
    var lane_spatial = SpatialSystem.init(testing.allocator);
    defer lane_spatial.deinit();
    const lane_pts = [_]image_mod.ArtPoint{ .{ .x = 0, .y = @intCast(at.y - 2) }, .{ .x = 319, .y = @intCast(at.y - 2) }, .{ .x = 319, .y = @intCast(at.y + 2) }, .{ .x = 0, .y = @intCast(at.y + 2) } };
    const lane_art: image_mod.Art = .{ .walk_areas = &.{.{ .scene = yard, .points = &lane_pts }} };
    try lane_spatial.set_floors(&lane_art);
    const west = try lane_spatial.graph.add_waypoint(yard, -10, 0, "West");
    const east = try lane_spatial.graph.add_waypoint(yard, 10, 0, "East");
    const mid = try lane_spatial.graph.add_waypoint(yard, 0, 0, "Mid");
    const away = try lane_spatial.graph.add_waypoint(EntityId.from_int(2), 0, 0, "Away");
    const nearer = try lane_spatial.graph.add_waypoint(yard, -4, 0, "Nearer");
    try lane_spatial.graph.connect(west, east, null);
    const walker = EntityId.from_int(7);
    const pike = EntityId.from_int(9);
    try lane_spatial.register_entity(walker, west, 1);
    try lane_spatial.register_entity(pike, away, 1);
    try testing.expect(try lane_spatial.walk_to(walker, east));
    _ = try lane_spatial.transition_actor(pike, yard, mid);
    const searches = lane_spatial.floor_searches;
    lane_spatial.step_tick();
    lane_spatial.step_tick();
    try testing.expectEqual(searches + 1, lane_spatial.floor_searches);
    try testing.expect(lane_spatial.agents.get(walker).?.no_route != null);
    // Done waiting, it walks on through without searching.
    lane_spatial.step_tick();
    lane_spatial.step_tick();
    try testing.expectEqual(searches + 1, lane_spatial.floor_searches);
    _ = try lane_spatial.transition_actor(pike, EntityId.from_int(2), away);
    ticks = 0;
    while (lane_spatial.is_moving(walker) and ticks < 60) : (ticks += 1) lane_spatial.step_tick();
    try testing.expectEqual(east, lane_spatial.agents.get(walker).?.current_wp);
    try testing.expect(lane_spatial.agents.get(walker).?.no_route == null);

    // Back west: Pike steps in, then a step nearer, still in the way. Someone moved, so the
    // second tick searches again.
    try testing.expect(try lane_spatial.walk_to(walker, west));
    _ = try lane_spatial.transition_actor(pike, yard, mid);
    const again = lane_spatial.floor_searches;
    lane_spatial.step_tick();
    try testing.expectEqual(again + 1, lane_spatial.floor_searches);
    _ = try lane_spatial.transition_actor(pike, yard, nearer);
    lane_spatial.step_tick();
    try testing.expectEqual(again + 2, lane_spatial.floor_searches);
}

test "D-290: a walk to a spot inside someone's room stops at their edge, and moves there when someone steps onto it" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const floor_pts = [_]image_mod.ArtPoint{ .{ .x = 0, .y = 60 }, .{ .x = 319, .y = 60 }, .{ .x = 319, .y = 179 }, .{ .x = 0, .y = 179 } };
    const art: image_mod.Art = .{ .walk_areas = &.{.{ .scene = yard, .points = &floor_pts }} };
    try spatial.set_floors(&art);
    const gate = try spatial.graph.add_waypoint(yard, -10, 0, "Gate");
    const middle = try spatial.graph.add_waypoint(yard, 0, 0, "Middle");
    const bench = try spatial.graph.add_waypoint(yard, 8, -6, "Bench");
    _ = try spatial.graph.add_waypoint(yard, -6, 8, "Cart");
    const hero = try world.intern_entity("Hero");
    const pike = try world.intern_entity("Pike");
    try spatial.register_entity(hero, gate, 2);
    try spatial.register_entity(pike, middle, 2);
    const blocked = try world.intern_relation("WaypointBlocked", .set);
    try world.remember(try world.intern_entity("Cart"), blocked, 0, 0);

    const Case = struct { spot: Point2D };
    for ([_]Case{ .{ .spot = .{ .x = 0, .y = 0 } }, .{ .spot = .{ .x = -6, .y = 8 } } }) |case| {
        const at = walk_area_mod.art_of(case.spot);
        const room_taken = walk_area_mod.footprint(at.x, at.y, 100);
        try testing.expect(try spatial.walk_to_spot(&world, hero, gate, case.spot, false));
        const spot = spatial.agents.get(hero).?.spot.?;
        const spot_at = walk_area_mod.art_of(spot);
        try testing.expect(!room_taken.covers(spot_at.x, spot_at.y));
        var ticks: usize = 0;
        while (spatial.is_moving(hero) and ticks < 40) : (ticks += 1) spatial.step_tick_in(&world);
        const here = walk_area_mod.art_of(spatial.agents.get(hero).?.pos);
        try testing.expect(!room_taken.covers(here.x, here.y));
        try testing.expect(try spatial.walk_to_with_world(&world, hero, gate));
        while (spatial.is_moving(hero)) spatial.step_tick_in(&world);
    }

    // A free spot, then Pike steps onto it: the walk ends at his edge instead.
    const free: Point2D = .{ .x = 8, .y = -6 };
    try testing.expect(try spatial.walk_to_spot(&world, hero, gate, free, false));
    try testing.expectEqual(free, spatial.agents.get(hero).?.spot.?);
    _ = try spatial.transition_actor(pike, yard, bench);
    spatial.step_tick_in(&world);
    const moved = spatial.agents.get(hero).?.spot.?;
    try testing.expect(moved.x != free.x or moved.y != free.y);
    const bench_at = walk_area_mod.art_of(free);
    const pike_feet = walk_area_mod.footprint(bench_at.x, bench_at.y, 100);
    var ticks: usize = 0;
    while (spatial.is_moving(hero) and ticks < 40) : (ticks += 1) spatial.step_tick_in(&world);
    const here = walk_area_mod.art_of(spatial.agents.get(hero).?.pos);
    try testing.expect(!pike_feet.covers(here.x, here.y));
}

test "D-291: a walker with no way round waits two ticks, then walks on through; it goes on at once when the way clears" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const at = walk_area_mod.art_of(.{ .x = 0, .y = 0 });
    const lane_pts = [_]image_mod.ArtPoint{ .{ .x = 0, .y = @intCast(at.y - 2) }, .{ .x = 319, .y = @intCast(at.y - 2) }, .{ .x = 319, .y = @intCast(at.y + 2) }, .{ .x = 0, .y = @intCast(at.y + 2) } };
    const art: image_mod.Art = .{ .walk_areas = &.{.{ .scene = yard, .points = &lane_pts }} };
    try spatial.set_floors(&art);
    const west = try spatial.graph.add_waypoint(yard, -10, 0, "West");
    const east = try spatial.graph.add_waypoint(yard, 10, 0, "East");
    const mid = try spatial.graph.add_waypoint(yard, 0, 0, "Mid");
    const away = try spatial.graph.add_waypoint(EntityId.from_int(2), 0, 0, "Away");
    try spatial.graph.connect(west, east, null);
    const walker = EntityId.from_int(7);
    const pike = EntityId.from_int(9);
    try spatial.register_entity(walker, west, 1);
    try spatial.register_entity(pike, away, 1);

    try testing.expect(try spatial.walk_to(walker, east));
    spatial.step_tick();
    _ = try spatial.transition_actor(pike, yard, mid);
    const before = spatial.agents.get(walker).?.pos;
    for (1..MotorAgent.WAIT_TICKS + 1) |n| {
        spatial.step_tick();
        try testing.expectEqual(before, spatial.agents.get(walker).?.pos);
        try testing.expectEqual(@as(u8, @intCast(n)), spatial.agents.get(walker).?.waited);
    }
    spatial.step_tick();
    try testing.expect(spatial.agents.get(walker).?.pos.x > before.x);
    // On through Pike to East; arriving clears the wait.
    var ticks: usize = 0;
    while (spatial.is_moving(walker) and ticks < 60) : (ticks += 1) spatial.step_tick();
    try testing.expectEqual(east, spatial.agents.get(walker).?.current_wp);
    try testing.expectEqual(@as(u8, 0), spatial.agents.get(walker).?.waited);

    // Back west with Pike still in the way: it waits a tick, he leaves, it goes on at once.
    try testing.expect(try spatial.walk_to(walker, west));
    const held_at = spatial.agents.get(walker).?.pos;
    spatial.step_tick();
    try testing.expectEqual(held_at, spatial.agents.get(walker).?.pos);
    try testing.expectEqual(@as(u8, 1), spatial.agents.get(walker).?.waited);
    _ = try spatial.transition_actor(pike, EntityId.from_int(2), away);
    spatial.step_tick();
    try testing.expect(spatial.agents.get(walker).?.pos.x < held_at.x);
    try testing.expectEqual(@as(u8, 0), spatial.agents.get(walker).?.waited);
}

test "D-285: a floor walk takes its turns in order, then arrives on its mark or rests on its spot" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 20, 0, "Well");
    const hall = try spatial.graph.add_waypoint(EntityId.from_int(2), 0, 0, "Hall");
    try spatial.graph.connect(gate, well, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 10);

    // Round an obstacle: down, across, and up onto Well. The turns are no arrival.
    const turns = [_]Point2D{ .{ .x = 0, .y = 10 }, .{ .x = 20, .y = 10 } };
    try testing.expect(try spatial.walk_floor(null, hero, well, &turns, null, false));
    try testing.expectEqual(Point2D{ .x = 0, .y = 10 }, spatial.agents.get(hero).?.next_point(&spatial.graph).?);
    spatial.step_tick();
    var agent = spatial.agents.get(hero).?;
    try testing.expectEqual(Point2D{ .x = 0, .y = 10 }, agent.pos);
    try testing.expect(agent.is_moving and !agent.arrival_pending);
    try testing.expectEqual(gate, agent.current_wp);
    // Two ticks across at speed 10, one up onto Well.
    for (0..3) |_| spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expectEqual(Point2D{ .x = 20, .y = 0 }, agent.pos);
    try testing.expectEqual(well, agent.current_wp);
    try testing.expect(!agent.is_moving and agent.arrival_pending and spatial.on_mark(&agent));
    try testing.expectEqual(@as(usize, 0), agent.via_left().len);

    // On to a spot round the same way: it rests off the marks, through Well.
    spatial.clear_arrivals();
    try testing.expect(try spatial.walk_floor(null, hero, well, &.{.{ .x = 20, .y = 10 }}, .{ .x = 30, .y = 10 }, false));
    spatial.step_tick();
    spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expectEqual(Point2D{ .x = 30, .y = 10 }, agent.pos);
    try testing.expect(!agent.is_moving and agent.arrived and !agent.arrival_pending);
    try testing.expectEqual(well, agent.current_wp);

    // A walk over to act ends without arriving (D-220); a script's walk drops any turns left.
    try testing.expect(try spatial.walk_floor(null, hero, gate, &.{.{ .x = 0, .y = 10 }}, null, true));
    try testing.expect(try spatial.walk_to(hero, well));
    try testing.expectEqual(@as(usize, 0), spatial.agents.get(hero).?.via_left().len);
    try testing.expect(try spatial.walk_floor(null, hero, gate, &.{}, null, true));
    for (0..4) |_| spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expectEqual(gate, agent.current_wp);
    try testing.expect(!agent.is_moving and !agent.arrival_pending);

    // Another scene's mark, or more turns than a walk holds, is no floor walk.
    try testing.expect(!try spatial.walk_floor(null, hero, hall, &.{}, null, false));
    const many: [MotorAgent.MAX_VIA + 1]Point2D = @splat(.{ .x = 1, .y = 1 });
    try testing.expect(!try spatial.walk_floor(null, hero, well, &many, null, false));
}

test "P62-02: a walk to a prop aims at its walk-to point, else its area's foot; on a floor it ends on the point" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    // Gate is drawn at art (69, 94) and Door at (114, 94).
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const door = try spatial.graph.add_waypoint(yard, 10, 0, "Door");
    const well = EntityId.from_int(5);
    const post = EntityId.from_int(6);
    try spatial.add_hotspot(well, yard, .{ .x = 0, .y = -5 }, 1, "Well", "");
    try spatial.add_hotspot(post, yard, .{ .x = 10, .y = -5 }, 1, "Post", "");
    const walk_tos = [_]image_mod.WalkTo{.{ .entity = well, .at = .{ .x = 110, .y = 100 }, .facing = .up }};
    const areas = [_]image_mod.Area{.{ .entity = post, .x = 60, .y = 70, .w = 20, .h = 30 }};
    // No floor: the mark nearest the point, though the well's own spot is nearer the gate.
    try spatial.set_floors(&.{ .walk_tos = &walk_tos, .areas = &areas });
    const r = spatial.prop_reach(yard, well).?;
    try testing.expectEqual(door, r.mark);
    try testing.expect(r.spot == null and r.walk_to and r.facing.? == .up);
    try testing.expectEqual(spatial.graph.get_waypoint(door).?.pos, r.stand);
    // An area and no walk-to line: the mark nearest the area's foot, and no turn.
    const p = spatial.prop_reach(yard, post).?;
    try testing.expectEqual(gate, p.mark);
    try testing.expect(!p.walk_to and p.spot == null);
    // A prop elsewhere is not reached from this room.
    try testing.expect(spatial.prop_reach(EntityId.from_int(2), well) == null);
    // With a floor, the walk ends on the point itself.
    const floor_pts = [_]image_mod.ArtPoint{ .{ .x = 20, .y = 90 }, .{ .x = 300, .y = 90 }, .{ .x = 300, .y = 170 }, .{ .x = 20, .y = 170 } };
    try spatial.set_floors(&.{ .walk_tos = &walk_tos, .areas = &areas, .walk_areas = &.{.{ .scene = yard, .points = &floor_pts }} });
    const f = spatial.prop_reach(yard, well).?;
    try testing.expectEqual(art_to_world(110, 100), f.spot.?);
    try testing.expectEqual(f.spot.?, f.stand);
}

test "P62-03: a shut walk area changes routes at once, someone in it walks off, and a ruled area turns people" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const bridge = try world.intern_entity("Bridge");
    // Two banks joined by a bridge across the middle and a long way round the bottom.
    const west_pts = [_]image_mod.ArtPoint{ .{ .x = 0, .y = 60 }, .{ .x = 100, .y = 60 }, .{ .x = 100, .y = 179 }, .{ .x = 0, .y = 179 } };
    const east_pts = [_]image_mod.ArtPoint{ .{ .x = 220, .y = 60 }, .{ .x = 319, .y = 60 }, .{ .x = 319, .y = 179 }, .{ .x = 220, .y = 179 } };
    const bridge_pts = [_]image_mod.ArtPoint{ .{ .x = 100, .y = 80 }, .{ .x = 220, .y = 80 }, .{ .x = 220, .y = 110 }, .{ .x = 100, .y = 110 } };
    const long_pts = [_]image_mod.ArtPoint{ .{ .x = 100, .y = 150 }, .{ .x = 220, .y = 150 }, .{ .x = 220, .y = 179 }, .{ .x = 100, .y = 179 } };
    const art: image_mod.Art = .{ .walk_areas = &.{
        .{ .scene = yard, .points = &west_pts },
        .{ .scene = yard, .points = &east_pts },
        .{ .scene = yard, .points = &bridge_pts, .name = bridge, .facing = .right },
        .{ .scene = yard, .points = &long_pts },
    } };
    try spatial.set_floors(&art);
    // West is drawn at art (25, 95), East at (250, 95), Mid at (115, 95) on the bridge.
    const west = try spatial.graph.add_waypoint(yard, -10, 0, "West");
    const east = try spatial.graph.add_waypoint(yard, 40, 0, "East");
    const mid = try spatial.graph.add_waypoint(yard, 10, 0, "Mid");
    try spatial.graph.connect(west, east, null);
    try spatial.graph.connect(mid, east, null);
    const hero = try world.intern_entity("Hero");
    try spatial.register_entity(hero, west, 2);
    const shut = try world.intern_relation(walk_area_mod.AREA_SHUT_RELATION, .set);

    // Open, the walk crosses the bridge straight.
    try testing.expect(try spatial.walk_to_with_world(&world, hero, east));
    try testing.expectEqual(@as(usize, 0), spatial.agents.get(hero).?.via_left().len);
    spatial.step_tick_in(&world);
    // Shut on the way: the next tick replans round the bottom, and nobody steps on the bridge.
    try world.remember(bridge, shut, 0, 0);
    var went_round = false;
    var ticks: usize = 0;
    while (spatial.is_moving(hero) and ticks < 80) : (ticks += 1) {
        spatial.step_tick_in(&world);
        const here = walk_area_mod.art_of(spatial.agents.get(hero).?.pos);
        // World points round to the art (D-199), so a turn hugging a bank's corner may land a
        // few pixels past it; the bridge's middle is what must stay empty.
        try testing.expect(!(here.x > 105 and here.x < 214 and here.y < 140));
        if (here.y >= 150) went_round = true;
    }
    try testing.expect(went_round);
    try testing.expectEqual(east, spatial.agents.get(hero).?.current_wp);

    // Someone standing on the bridge when it shuts may still walk off it.
    const rook = try world.intern_entity("Rook");
    try spatial.register_entity(rook, mid, 2);
    try testing.expectEqual(image_mod.Direction.right, spatial.area_facing(spatial.agents.getPtr(rook).?).?);
    try testing.expect(try spatial.walk_to_with_world(&world, rook, east));
    ticks = 0;
    while (spatial.is_moving(rook) and ticks < 80) : (ticks += 1) spatial.step_tick_in(&world);
    try testing.expectEqual(east, spatial.agents.get(rook).?.current_wp);
    try testing.expect(spatial.area_facing(spatial.agents.getPtr(rook).?) == null);

    // A save or rewind forgets the mask; the first reading after it learns it and replans
    // nothing, and only a change after that marks the room.
    spatial.forget_shut();
    spatial.refresh_shut(&world);
    try testing.expect(!spatial.floor_in_room(yard).?.replan and spatial.floor_in_room(yard).?.shut == 0b100);
    _ = world.forget(bridge, shut, null);
    spatial.refresh_shut(&world);
    try testing.expect(spatial.floor_in_room(yard).?.replan and spatial.floor_in_room(yard).?.shut == 0);
}

test "D-282: a walk goes on past its mark to a spot, rests off the mark, and walks back through it" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 20, 0, "Well");
    const door = try spatial.graph.add_waypoint(yard, 20, 20, "Door");
    try spatial.graph.connect(gate, well, null);
    try spatial.graph.connect(well, door, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 10);

    // Gate to Well, then on to (20, -8): two ticks of marks, one of the last leg.
    try testing.expect(try spatial.walk_to_spot(null, hero, well, .{ .x = 20, .y = -8 }, false));
    try testing.expectEqual(Point2D{ .x = 20, .y = 0 }, spatial.agents.get(hero).?.next_point(&spatial.graph).?);
    spatial.step_tick();
    spatial.step_tick();
    var agent = spatial.agents.get(hero).?;
    try testing.expectEqual(well, agent.current_wp);
    try testing.expect(agent.is_moving and !agent.arrival_pending);
    try testing.expectEqual(Point2D{ .x = 20, .y = -8 }, agent.next_point(&spatial.graph).?);
    spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expectEqual(Point2D{ .x = 20, .y = -8 }, agent.pos);
    try testing.expect(!agent.is_moving and agent.arrived and !agent.arrival_pending);
    try testing.expect(!spatial.on_mark(&agent));
    try testing.expectEqual(@as(?Point2D, null), agent.spot);

    // The next walk, to Door, goes back to Well first rather than cutting across.
    try testing.expect(try spatial.walk_to(hero, door));
    try testing.expectEqual(Point2D{ .x = 20, .y = 0 }, spatial.agents.get(hero).?.next_point(&spatial.graph).?);
    spatial.step_tick();
    try testing.expectEqual(Point2D{ .x = 20, .y = 0 }, spatial.agents.get(hero).?.pos);
    spatial.step_tick();
    spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expectEqual(door, agent.current_wp);
    try testing.expect(agent.arrival_pending and spatial.on_mark(&agent));

    // A direct walk skips the marks and takes the given mark as the one it came through.
    spatial.clear_arrivals();
    try testing.expect(try spatial.walk_to_spot(null, hero, well, .{ .x = 26, .y = 20 }, true));
    spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expectEqual(Point2D{ .x = 26, .y = 20 }, agent.pos);
    try testing.expectEqual(well, agent.current_wp);
    try testing.expect(!agent.is_moving and !agent.arrival_pending);

    // A walk to the mark it came through, from the spot, walks back and arrives there.
    try testing.expect(try spatial.walk_to(hero, well));
    try testing.expect(spatial.agents.get(hero).?.is_moving);
    for (0..3) |_| spatial.step_tick();
    agent = spatial.agents.get(hero).?;
    try testing.expect(spatial.on_mark(&agent) and agent.arrival_pending);
}
