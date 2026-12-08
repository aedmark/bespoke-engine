//! Walk areas (P60-05, D-282): a room's `walk area` polygons, in art pixels, say where the
//! floor is. A ground click with WALK goes to the point clicked when it is on the floor, or to
//! the nearest point on the floor's edge when it is not. The walk follows the mark graph to the
//! mark nearest that point with a clear straight line to it, then walks the line.
//!
//! People take room on the floor (P61-04, D-284): each person other than the walker blocks a
//! small footprint at their feet, scaled as they are drawn, so a click inside one walks to its
//! edge and the last straight leg goes round it. Walking to a person stops beside them.
//!
//! The player's walks route across the floor (P61-05, D-285): `plan_route` finds the shortest
//! way over the floor, round its corners and people's feet, and the world walks its turns.
//!
//! A search that finds no route remembers which pixels it reached (D-289, `NoRoute`), so a
//! walker that cannot get round need not search again until someone moves.
//!
//! A room's walks cross by its doors (P64-01, D-307): `AreaTable` holds the doors between its
//! walk areas, a walk searches them from where it stands, and pixels are searched only over
//! the stretch of a leg someone blocks.
//!
//! This is input mapping, read by the window and the browser when a click lands: the world only
//! ever sees a mark to walk to and the spot past it (`MotorAgent.spot`). Every test here is
//! integer arithmetic on art pixels, so every host picks the same spot for the same click.
const std = @import("std");
const image_mod = @import("image.zig");
const spatial_mod = @import("spatial.zig");

const ArtPoint = image_mod.ArtPoint;
const WalkArea = image_mod.WalkArea;
const Point2D = spatial_mod.Point2D;
const WaypointId = spatial_mod.WaypointId;

/// Whether art pixel (`x`, `y`) is on the floor of `points`: inside the polygon by the even-odd
/// rule, or on its edge. Edges count as floor so a point snapped to the edge is walkable.
pub fn inside(points: []const ArtPoint, x: i32, y: i32) bool {
    var in = false;
    var j = points.len - 1;
    for (points, 0..) |pi, i| {
        const pj = points[j];
        j = i;
        const xi: i64 = pi.x;
        const yi: i64 = pi.y;
        const xj: i64 = pj.x;
        const yj: i64 = pj.y;
        if (on_segment(xi, yi, xj, yj, x, y)) return true;
        // The edge straddles row `y` (half-open, so a vertex on the row counts once), and the
        // crossing lies right of `x`: compare cross-multiplied, keeping the sign of dy.
        if ((yi > y) != (yj > y)) {
            const lhs = (@as(i64, x) - xi) * (yj - yi);
            const rhs = (xj - xi) * (@as(i64, y) - yi);
            if (if (yj > yi) lhs < rhs else lhs > rhs) in = !in;
        }
    }
    return in;
}

fn on_segment(ax: i64, ay: i64, bx: i64, by: i64, x: i64, y: i64) bool {
    const cross = (bx - ax) * (y - ay) - (by - ay) * (x - ax);
    if (cross != 0) return false;
    return x >= @min(ax, bx) and x <= @max(ax, bx) and y >= @min(ay, by) and y <= @max(ay, by);
}

/// Whether (`x`, `y`) is on the floor of any of `areas`.
pub fn on_floor(areas: []const WalkArea, x: i32, y: i32) bool {
    for (areas) |a| if (inside(a.points, x, y)) return true;
    return false;
}

/// The point on the floor nearest (`x`, `y`): the point itself when it is on the floor,
/// otherwise the nearest point on any area's edge, rounded to a pixel that is on the floor.
pub fn nearest_floor(areas: []const WalkArea, x: i32, y: i32) ?ArtPoint {
    if (areas.len == 0) return null;
    if (on_floor(areas, x, y)) return .{ .x = @intCast(std.math.clamp(x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(y, 0, image_mod.ART_HEIGHT - 1)) };
    var best: ?ArtPoint = null;
    var best_d: i64 = std.math.maxInt(i64);
    for (areas) |a| {
        var j = a.points.len - 1;
        for (a.points, 0..) |pi, i| {
            const pj = a.points[j];
            j = i;
            const p = nearest_on_segment(pj, pi, x, y);
            // Rounding may leave the projection a pixel off the floor; take the nearest of it
            // and its eight neighbours that is on this area's floor.
            var pick: ?ArtPoint = null;
            var pick_d: i64 = std.math.maxInt(i64);
            var dy: i32 = -1;
            while (dy <= 1) : (dy += 1) {
                var dx: i32 = -1;
                while (dx <= 1) : (dx += 1) {
                    const cx = @as(i32, p.x) + dx;
                    const cy = @as(i32, p.y) + dy;
                    if (cx < 0 or cy < 0 or cx >= image_mod.MAX_ROOM_WIDTH or cy >= image_mod.ART_HEIGHT) continue;
                    if (!inside(a.points, cx, cy)) continue;
                    const d = dist_sq(cx, cy, x, y);
                    if (d < pick_d) {
                        pick_d = d;
                        pick = .{ .x = @intCast(cx), .y = @intCast(cy) };
                    }
                }
            }
            if (pick) |q| if (pick_d < best_d) {
                best_d = pick_d;
                best = q;
            };
        }
    }
    return best;
}

/// The point of segment `a`-`b` nearest (`x`, `y`), rounded to the nearest pixel.
fn nearest_on_segment(a: ArtPoint, b: ArtPoint, x: i32, y: i32) ArtPoint {
    const ax: i64 = a.x;
    const ay: i64 = a.y;
    const dx: i64 = @as(i64, b.x) - ax;
    const dy: i64 = @as(i64, b.y) - ay;
    const len2 = dx * dx + dy * dy;
    if (len2 == 0) return a;
    const dot = std.math.clamp((@as(i64, x) - ax) * dx + (@as(i64, y) - ay) * dy, 0, len2);
    return .{ .x = @intCast(ax + round_div(dx * dot, len2)), .y = @intCast(ay + round_div(dy * dot, len2)) };
}

fn round_div(a: i64, b: i64) i64 {
    return if (a >= 0) @divTrunc(a + @divTrunc(b, 2), b) else -@divTrunc(-a + @divTrunc(b, 2), b);
}

fn dist_sq(ax: i32, ay: i32, bx: i32, by: i32) i64 {
    const dx: i64 = @as(i64, ax) - bx;
    const dy: i64 = @as(i64, ay) - by;
    return dx * dx + dy * dy;
}

/// Whether the straight line from `a` to `b` stays on the floor: every pixel a one-pixel step
/// along it reaches is on some area's floor. Sampling keeps it exact for the pixels a walker's
/// feet cross, and a concave corner the line clips by under a pixel does not stop it.
pub fn line_on_floor(areas: []const WalkArea, a: ArtPoint, b: ArtPoint) bool {
    const dx: i32 = @as(i32, b.x) - @as(i32, a.x);
    const dy: i32 = @as(i32, b.y) - @as(i32, a.y);
    const steps: i32 = @intCast(@max(@abs(dx), @abs(dy)));
    if (steps == 0) return on_floor(areas, a.x, a.y);
    var s: i32 = 0;
    while (s <= steps) : (s += 1) {
        const x = @as(i32, a.x) + @as(i32, @intCast(round_div(@as(i64, dx) * s, steps)));
        const y = @as(i32, a.y) + @as(i32, @intCast(round_div(@as(i64, dy) * s, steps)));
        if (!on_floor(areas, x, y)) return false;
    }
    return true;
}

/// A mark the click may walk through: its id and where it stands on the art.
pub const Mark = struct { id: WaypointId, at: ArtPoint };

/// Where a ground click sends the player: walk the mark graph to `mark`, then straight on to
/// `spot` (a world point), or stop on the mark when `spot` is null. `direct` means the line
/// from where the player stands to the spot is on the floor, so the walk skips the marks.
pub const Target = struct { mark: WaypointId, spot: ?Point2D, direct: bool = false };

/// Resolves a ground click at art pixel (`x`, `y`) in a scene with `areas`. `from` is where the
/// resting player stands, if the player rests in this scene. Null when the scene has no walk
/// area or no mark. The mark is the one nearest the spot whose line to it is on the floor (the
/// lowest id on a tie); with none, the mark nearest the spot, and the walk stops there.
pub fn resolve(areas: []const WalkArea, marks: []const Mark, x: i32, y: i32, from: ?ArtPoint) ?Target {
    return resolve_floor(.{ .areas = areas }, marks, x, y, from);
}

/// A person's footprint at full size, in art pixels either side of their feet (D-284): about a
/// pair of boots across, so two people side by side stand a sprite's width apart, and deep
/// enough (D-286) that a walker passing in front or behind keeps a few rows clear, so the two
/// sprites read as one in front of the other rather than one standing in the other.
pub const FOOT_HALF_W: i32 = 5;
pub const FOOT_HALF_H: i32 = 4;
/// The most footprints one click weighs: the people on one stage.
pub const MAX_HOLES: usize = 32;

/// A person's footprint (D-284): the art pixels strictly within `hw` across and `hh` down of
/// their feet at (`x`, `y`). Its edge is floor, so a walker can stand against it.
pub const Hole = struct {
    x: i32,
    y: i32,
    hw: i32,
    hh: i32,

    pub fn covers(self: Hole, x: i32, y: i32) bool {
        return @abs(x - self.x) < self.hw and @abs(y - self.y) < self.hh;
    }
};

/// The footprint of a person whose feet stand at art (`x`, `y`), drawn at `pct` percent (D-280).
pub fn footprint(x: i32, y: i32, pct: u16) Hole {
    return .{
        .x = x,
        .y = y,
        .hw = @intCast(@max(1, round_div(@as(i64, FOOT_HALF_W) * pct, 100))),
        .hh = @intCast(@max(1, round_div(@as(i64, FOOT_HALF_H) * pct, 100))),
    };
}

/// The floor a walker may stand on: the walk areas less the other people's footprints.
pub const Floor = struct {
    areas: []const WalkArea,
    holes: []const Hole = &.{},
    /// The next-area table for exactly these `areas` (P64-01, D-307), when the caller has one:
    /// `plan_route` then walks door to door and searches pixels only where a leg is blocked.
    table: ?*const AreaTable = null,

    pub fn contains(self: Floor, x: i32, y: i32) bool {
        if (!on_floor(self.areas, x, y)) return false;
        for (self.holes) |h| if (h.covers(x, y)) return false;
        return true;
    }
};

/// The free point nearest (`x`, `y`): the point itself when it is free, otherwise the nearest
/// of the areas' edge points and the footprints' edge points that is free.
pub fn nearest_free(floor: Floor, x: i32, y: i32) ?ArtPoint {
    if (floor.holes.len == 0) return nearest_floor(floor.areas, x, y);
    if (floor.areas.len == 0) return null;
    if (floor.contains(x, y)) return .{ .x = @intCast(std.math.clamp(x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(y, 0, image_mod.ART_HEIGHT - 1)) };
    var best: ?ArtPoint = null;
    var best_d: i64 = std.math.maxInt(i64);
    const Pick = struct {
        fn near(fl: Floor, p: ArtPoint, tx: i32, ty: i32, b: *?ArtPoint, bd: *i64) void {
            var dy: i32 = -1;
            while (dy <= 1) : (dy += 1) {
                var dx: i32 = -1;
                while (dx <= 1) : (dx += 1) {
                    const cx = @as(i32, p.x) + dx;
                    const cy = @as(i32, p.y) + dy;
                    if (cx < 0 or cy < 0 or cx >= image_mod.MAX_ROOM_WIDTH or cy >= image_mod.ART_HEIGHT) continue;
                    if (!fl.contains(cx, cy)) continue;
                    const d = dist_sq(cx, cy, tx, ty);
                    if (d < bd.*) {
                        bd.* = d;
                        b.* = .{ .x = @intCast(cx), .y = @intCast(cy) };
                    }
                }
            }
        }
        fn clamp_art(px: i32, py: i32) ArtPoint {
            return .{ .x = @intCast(std.math.clamp(px, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(py, 0, image_mod.ART_HEIGHT - 1)) };
        }
    };
    for (floor.areas) |a| {
        var j = a.points.len - 1;
        for (a.points, 0..) |pi, i| {
            const pj = a.points[j];
            j = i;
            Pick.near(floor, nearest_on_segment(pj, pi, x, y), x, y, &best, &best_d);
        }
    }
    // Each footprint's four sides, at the point of each nearest the click.
    for (floor.holes) |h| {
        const cx = std.math.clamp(x, h.x - h.hw, h.x + h.hw);
        const cy = std.math.clamp(y, h.y - h.hh, h.y + h.hh);
        Pick.near(floor, Pick.clamp_art(h.x - h.hw, cy), x, y, &best, &best_d);
        Pick.near(floor, Pick.clamp_art(h.x + h.hw, cy), x, y, &best, &best_d);
        Pick.near(floor, Pick.clamp_art(cx, h.y - h.hh), x, y, &best, &best_d);
        Pick.near(floor, Pick.clamp_art(cx, h.y + h.hh), x, y, &best, &best_d);
    }
    return best;
}

/// `line_on_floor`, with the footprints: no pixel the line crosses may lie in one, except one
/// holding the line's start, so a walker standing in a crowd can still step out of it.
pub fn line_clear(floor: Floor, a: ArtPoint, b: ArtPoint) bool {
    if (!line_on_floor(floor.areas, a, b)) return false;
    if (floor.holes.len == 0) return true;
    const dx: i32 = @as(i32, b.x) - @as(i32, a.x);
    const dy: i32 = @as(i32, b.y) - @as(i32, a.y);
    const steps: i32 = @intCast(@max(@abs(dx), @abs(dy)));
    var s: i32 = 0;
    while (s <= steps) : (s += 1) {
        const x = @as(i32, a.x) + (if (steps == 0) 0 else @as(i32, @intCast(round_div(@as(i64, dx) * s, steps))));
        const y = @as(i32, a.y) + (if (steps == 0) 0 else @as(i32, @intCast(round_div(@as(i64, dy) * s, steps))));
        for (floor.holes) |h| {
            if (h.covers(x, y) and !h.covers(a.x, a.y)) return false;
        }
    }
    return true;
}

/// `resolve` on a floor with footprints (D-284): a click inside a footprint goes to its edge,
/// and the mark the walk leaves from needs a line to the spot that crosses no footprint.
pub fn resolve_floor(floor: Floor, marks: []const Mark, x: i32, y: i32, from: ?ArtPoint) ?Target {
    if (floor.areas.len == 0 or marks.len == 0) return null;
    const goal = nearest_free(floor, x, y) orelse return null;
    var clear: ?Mark = null;
    var clear_d: i64 = std.math.maxInt(i64);
    var any: Mark = marks[0];
    var any_d: i64 = std.math.maxInt(i64);
    for (marks) |m| {
        const d = dist_sq(m.at.x, m.at.y, goal.x, goal.y);
        if (d < any_d or (d == any_d and m.id < any.id)) {
            any_d = d;
            any = m;
        }
        if (!line_clear(floor, m.at, goal)) continue;
        if (d < clear_d or (d == clear_d and m.id < clear.?.id)) {
            clear_d = d;
            clear = m;
        }
    }
    const m = clear orelse return .{ .mark = any.id, .spot = null };
    const spot = spatial_mod.art_to_world(goal.x, goal.y);
    const mark_world = spatial_mod.art_to_world(m.at.x, m.at.y);
    if (spot.x == mark_world.x and spot.y == mark_world.y) return .{ .mark = m.id, .spot = null };
    const direct = if (from) |f| line_clear(floor, f, goal) else false;
    return .{ .mark = m.id, .spot = spot, .direct = direct };
}

/// Where a walker stops to act on a person (D-284): beside them, on the side the walker comes
/// from (left when level or unknown), feet a sprite's width apart at the person's size. When
/// that point is taken or off the floor, the other side; failing both, the free point nearest
/// the first choice.
pub fn beside(floor: Floor, person: Hole, from: ?ArtPoint) ?ArtPoint {
    const gap = 2 * person.hw + 2;
    const left_first = if (from) |f| @as(i32, f.x) <= person.x else true;
    const first_x = if (left_first) person.x - gap else person.x + gap;
    const second_x = if (left_first) person.x + gap else person.x - gap;
    if (floor.contains(first_x, person.y)) return .{ .x = @intCast(first_x), .y = @intCast(person.y) };
    if (floor.contains(second_x, person.y)) return .{ .x = @intCast(second_x), .y = @intCast(person.y) };
    return nearest_free(floor, first_x, person.y);
}

/// The most points a floor route keeps (P61-05, D-285): the turns of a walk round the floor's
/// corners and people's feet, the last of them its goal. A route that needs more is refused,
/// and the click walks the marks as before.
pub const MAX_ROUTE: usize = 16;

/// A walk across the floor (D-285): straight lines from the walker through each point in turn.
pub const Route = struct {
    points: [MAX_ROUTE]ArtPoint = undefined,
    len: usize = 0,

    pub fn slice(self: *const Route) []const ArtPoint {
        return self.points[0..self.len];
    }

    fn push(self: *Route, p: ArtPoint) bool {
        if (self.len == MAX_ROUTE) return false;
        self.points[self.len] = p;
        self.len += 1;
        return true;
    }
};

/// The pixels a walker from `from` may cross: the floor less every footprint but one that
/// holds `from`, so a walker standing in a crowd can step out of it (as `line_clear`). One
/// byte a pixel over the areas' bounding box, which bounds every search.
const Grid = struct {
    x0: i32,
    y0: i32,
    w: i32,
    h: i32,
    open: []u8,

    fn build(allocator: std.mem.Allocator, floor: Floor, from: ArtPoint, clip: ?Box) !?Grid {
        var x0: i32 = image_mod.MAX_ROOM_WIDTH;
        var y0: i32 = image_mod.ART_HEIGHT;
        var x1: i32 = -1;
        var y1: i32 = -1;
        for (floor.areas) |a| for (a.points) |p| {
            x0 = @min(x0, p.x);
            y0 = @min(y0, p.y);
            x1 = @max(x1, p.x);
            y1 = @max(y1, p.y);
        };
        x0 = @max(x0, 0);
        y0 = @max(y0, 0);
        x1 = @min(x1, image_mod.MAX_ROOM_WIDTH - 1);
        y1 = @min(y1, image_mod.ART_HEIGHT - 1);
        // A leg's search (P64-01) looks only near the leg: pixels outside the box are shut.
        if (clip) |c| {
            x0 = @max(x0, c.x0);
            y0 = @max(y0, c.y0);
            x1 = @min(x1, c.x1);
            y1 = @min(y1, c.y1);
        }
        if (x1 < x0 or y1 < y0) return null;
        const w = x1 - x0 + 1;
        const h = y1 - y0 + 1;
        const open = try allocator.alloc(u8, @intCast(w * h));
        // The same pixels `open_px` opens, found area by area and footprint by footprint
        // (P61-10): a pixel is tested only against the areas whose bounds hold it, and each
        // footprint closes its own pixels, instead of every pixel testing every area and
        // footprint. A busy room searches every few ticks, and this loop was most of a search.
        @memset(open, 0);
        for (floor.areas) |a| {
            var ax0: i32 = x1;
            var ay0: i32 = y1;
            var ax1: i32 = x0;
            var ay1: i32 = y0;
            for (a.points) |p| {
                ax0 = @min(ax0, p.x);
                ay0 = @min(ay0, p.y);
                ax1 = @max(ax1, p.x);
                ay1 = @max(ay1, p.y);
            }
            ax0 = @max(ax0, x0);
            ay0 = @max(ay0, y0);
            ax1 = @min(ax1, x1);
            ay1 = @min(ay1, y1);
            var ay = ay0;
            while (ay <= ay1) : (ay += 1) {
                var ax = ax0;
                while (ax <= ax1) : (ax += 1) {
                    const cell: usize = @intCast((ay - y0) * w + (ax - x0));
                    if (open[cell] == 0 and inside(a.points, ax, ay)) open[cell] = 1;
                }
            }
        }
        for (floor.holes) |hole| {
            if (hole.covers(from.x, from.y)) continue;
            // `covers` is strict on both sides: the pixels inside the footprint's edges.
            const hy0 = @max(hole.y - hole.hh + 1, y0);
            const hy1 = @min(hole.y + hole.hh - 1, y1);
            const hx0 = @max(hole.x - hole.hw + 1, x0);
            const hx1 = @min(hole.x + hole.hw - 1, x1);
            var hy = hy0;
            while (hy <= hy1) : (hy += 1) {
                var hx = hx0;
                while (hx <= hx1) : (hx += 1) open[@intCast((hy - y0) * w + (hx - x0))] = 0;
            }
        }
        return .{ .x0 = x0, .y0 = y0, .w = w, .h = h, .open = open };
    }

    fn at(self: Grid, x: i32, y: i32) bool {
        const gx = x - self.x0;
        const gy = y - self.y0;
        if (gx < 0 or gy < 0 or gx >= self.w or gy >= self.h) return false;
        return self.open[@intCast(gy * self.w + gx)] != 0;
    }

    fn index(self: Grid, p: ArtPoint) u32 {
        return @intCast((@as(i32, p.y) - self.y0) * self.w + (@as(i32, p.x) - self.x0));
    }

    fn point(self: Grid, i: u32) ArtPoint {
        const w: u32 = @intCast(self.w);
        return .{ .x = @intCast(self.x0 + @as(i32, @intCast(i % w))), .y = @intCast(self.y0 + @as(i32, @intCast(i / w))) };
    }

    /// Whether every pixel a one-pixel step along `a`-`b` reaches is open, sampled as
    /// `line_on_floor` samples, so two neighbouring open pixels always see each other.
    fn sees(self: Grid, a: ArtPoint, b: ArtPoint) bool {
        const dx: i32 = @as(i32, b.x) - @as(i32, a.x);
        const dy: i32 = @as(i32, b.y) - @as(i32, a.y);
        const steps: i32 = @intCast(@max(@abs(dx), @abs(dy)));
        if (steps == 0) return self.at(a.x, a.y);
        var s: i32 = 0;
        while (s <= steps) : (s += 1) {
            const x = @as(i32, a.x) + @as(i32, @intCast(round_div(@as(i64, dx) * s, steps)));
            const y = @as(i32, a.y) + @as(i32, @intCast(round_div(@as(i64, dy) * s, steps)));
            if (!self.at(x, y)) return false;
        }
        return true;
    }
};

/// Whether a walker from `from` may cross art pixel (`x`, `y`), as `Grid` holds it: on the art
/// and the floor, and in no footprint but one that holds `from`.
fn open_px(floor: Floor, from: ArtPoint, x: i32, y: i32) bool {
    if (x < 0 or y < 0 or x >= image_mod.MAX_ROOM_WIDTH or y >= image_mod.ART_HEIGHT) return false;
    if (!on_floor(floor.areas, x, y)) return false;
    for (floor.holes) |hole| if (hole.covers(x, y) and !hole.covers(from.x, from.y)) return false;
    return true;
}

/// `Grid.sees` without the grid: whether every pixel a one-pixel step along `a`-`b` reaches is
/// open to a walker from `from`.
fn sees_open(floor: Floor, from: ArtPoint, a: ArtPoint, b: ArtPoint) bool {
    const dx: i32 = @as(i32, b.x) - @as(i32, a.x);
    const dy: i32 = @as(i32, b.y) - @as(i32, a.y);
    const steps: i32 = @intCast(@max(@abs(dx), @abs(dy)));
    if (steps == 0) return open_px(floor, from, a.x, a.y);
    var s: i32 = 0;
    while (s <= steps) : (s += 1) {
        const x = @as(i32, a.x) + @as(i32, @intCast(round_div(@as(i64, dx) * s, steps)));
        const y = @as(i32, a.y) + @as(i32, @intCast(round_div(@as(i64, dy) * s, steps)));
        if (!open_px(floor, from, x, y)) return false;
    }
    return true;
}

/// Where a search from `from` starts, as `plan_route` picks it: `from` itself when it is open,
/// or the free point nearest it when the world's rounding left it off the floor.
fn search_start(floor: Floor, from: ArtPoint) ?ArtPoint {
    if (open_px(floor, from, from.x, from.y)) return from;
    const start = nearest_free(floor, from.x, from.y) orelse return null;
    return if (open_px(floor, from, start.x, start.y)) start else null;
}

/// What decides which pixels a search from `from` to `goal` may cross: the floor, the goal,
/// each footprint, and which footprints hold `from` (they stay open, `Grid.build`).
fn search_key(floor: Floor, from: ArtPoint, goal: ArtPoint) u64 {
    var h = std.hash.Wyhash.init(0);
    const head = [_]i64{ @intCast(@intFromPtr(floor.areas.ptr)), @intCast(floor.areas.len), goal.x, goal.y };
    h.update(std.mem.asBytes(&head));
    for (floor.holes) |hole| {
        const row = [_]i32{ hole.x, hole.y, hole.hw, hole.hh, @intFromBool(hole.covers(from.x, from.y)) };
        h.update(std.mem.asBytes(&row));
    }
    return h.final();
}

/// What a search that found no route learned (D-289). `reached` is every open pixel joined to
/// the search's start, over the floor's bounding box, or null when the goal itself was not
/// open, so no start reached it. A search under the same key from any reached pixel explores
/// the same pixels and fails the same way, so a walker that found no route need not search
/// again while the key holds and it stands on them. It is a cache, never saved: a world
/// without it searches again and finds the same.
pub const NoRoute = struct {
    key: u64,
    x0: i32 = 0,
    y0: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    reached: ?[]bool = null,

    pub fn deinit(self: *NoRoute, allocator: std.mem.Allocator) void {
        if (self.reached) |r| allocator.free(r);
        self.reached = null;
    }

    /// Whether `plan_route(floor, from, goal)` finds no route, as this search learned. False
    /// when it cannot tell: the search must run.
    pub fn holds(self: NoRoute, floor: Floor, from: ArtPoint, goal: ArtPoint) bool {
        if (self.key != search_key(floor, from, goal)) return false;
        const reached = self.reached orelse return true;
        const start = search_start(floor, from) orelse return false;
        // The straight look comes before the search (`plan_route`), and a line may slip
        // between corners a step never cuts.
        if (sees_open(floor, from, start, goal)) return false;
        const gx = @as(i32, start.x) - self.x0;
        const gy = @as(i32, start.y) - self.y0;
        if (gx < 0 or gy < 0 or gx >= self.w or gy >= self.h) return false;
        return reached[@intCast(gy * self.w + gx)];
    }
};

/// One entry of the search's open list: its estimated total, its distance still to go (the
/// first tie-break, so the search leans toward the goal), and its pixel (the last).
const Open = struct { f: u32, h: u32, i: u32 };

fn open_before(a: Open, b: Open) bool {
    if (a.f != b.f) return a.f < b.f;
    if (a.h != b.h) return a.h < b.h;
    return a.i < b.i;
}

/// The eight steps to a neighbouring pixel, straight ones first, at 10 a straight step and 14 a
/// diagonal one (the octile metric in whole numbers).
const STEPS = [_]struct { dx: i32, dy: i32, cost: u32 }{
    .{ .dx = 1, .dy = 0, .cost = 10 },  .{ .dx = -1, .dy = 0, .cost = 10 },
    .{ .dx = 0, .dy = 1, .cost = 10 },  .{ .dx = 0, .dy = -1, .cost = 10 },
    .{ .dx = 1, .dy = 1, .cost = 14 },  .{ .dx = -1, .dy = 1, .cost = 14 },
    .{ .dx = 1, .dy = -1, .cost = 14 }, .{ .dx = -1, .dy = -1, .cost = 14 },
};

fn octile(a: ArtPoint, b: ArtPoint) u32 {
    const dx: u32 = @abs(@as(i32, a.x) - @as(i32, b.x));
    const dy: u32 = @abs(@as(i32, a.y) - @as(i32, b.y));
    return 10 * @max(dx, dy) + 4 * @min(dx, dy);
}

/// A route across `floor` from where a walker stands, `from`, to `goal` (P61-05, D-285): the
/// shortest chain of pixels on the floor that crosses no other person's footprint (A* over art
/// pixels, eight ways, never cutting a blocked corner), pulled taut into straight legs that
/// each stay on that floor. The points are the turns and then `goal`; the first is where a
/// walker off the floor (by the world's rounding) steps on, when it is not `from` itself.
/// Null when `goal` is not open floor or no route reaches it, or it needs more than
/// `MAX_ROUTE` points. Integer arithmetic throughout, with every tie broken by pixel order,
/// so every host finds the same route. `allocator` holds the search for the call only.
pub fn plan_route(allocator: std.mem.Allocator, floor: Floor, from: ArtPoint, goal: ArtPoint) !?Route {
    return plan_route_learning(allocator, floor, from, goal, null);
}

/// `plan_route`, which also puts in `learned`, when given, what a search that finds no route
/// learned (D-289): the pixels it reached, or that the goal is shut. Anything `learned` held
/// is freed first; it is left null when the search finds a route or fails for another reason
/// (a start it cannot place, too many turns).
pub fn plan_route_learning(allocator: std.mem.Allocator, floor: Floor, from: ArtPoint, goal: ArtPoint, learned: ?*?NoRoute) !?Route {
    if (learned) |l| if (l.*) |*old| {
        old.deinit(allocator);
        l.* = null;
    };
    if (floor.areas.len == 0) return null;
    // A goal in plain sight needs no grid (P61-10): with the start and the goal open and the
    // line between them open, the grid below would return the goal alone, by the same pixel
    // tests (`open_px`, `sees_open`), so this answers first without building it. A busy room
    // starts a walk every few ticks, and most of them see where they are going.
    if (open_px(floor, from, from.x, from.y) and open_px(floor, from, goal.x, goal.y) and sees_open(floor, from, from, goal)) {
        var direct: Route = .{};
        _ = direct.push(goal);
        return direct;
    }
    // With a next-area table (P64-01, D-307), a walk goes door to door and searches pixels
    // only for a leg it cannot see along; a goal that is not open fails as the search below
    // would, and a walk the doors cannot make falls back to the search over the whole floor.
    if (floor.table) |table| {
        if (!open_px(floor, from, goal.x, goal.y)) {
            if (learned) |l| l.* = .{ .key = search_key(floor, from, goal) };
            return null;
        }
        if (try route_by_areas(allocator, floor, table, from, goal)) |r| return r;
    }
    return search_pixels(allocator, floor, from, from, goal, null, learned);
}

/// The pixel search of `plan_route` (D-285) for a walker who stands at `origin`, whose own
/// footprints stay open to it, from `from` to `goal`, over the floor's pixels within `clip`
/// when given. A clipped search learns nothing: its failure says nothing about the floor.
fn search_pixels(allocator: std.mem.Allocator, floor: Floor, origin: ArtPoint, from: ArtPoint, goal: ArtPoint, clip: ?Box, learned_opt: ?*?NoRoute) !?Route {
    const learned = if (clip == null) learned_opt else null;
    const grid = (try Grid.build(allocator, floor, origin, clip)) orelse return null;
    defer allocator.free(grid.open);
    if (!grid.at(goal.x, goal.y)) {
        if (learned) |l| l.* = .{ .key = search_key(floor, from, goal) };
        return null;
    }
    var route: Route = .{};
    // A walker the world's rounding left off the open floor steps onto it first.
    var start = from;
    if (!grid.at(from.x, from.y)) {
        start = nearest_free(floor, from.x, from.y) orelse return null;
        if (!grid.at(start.x, start.y)) return null;
        _ = route.push(start);
    }
    if (grid.sees(start, goal)) {
        if (start.x != goal.x or start.y != goal.y) _ = route.push(goal);
        if (route.len == 0) _ = route.push(goal);
        return route;
    }

    const n: usize = grid.open.len;
    const cost = try allocator.alloc(u32, n);
    defer allocator.free(cost);
    const came = try allocator.alloc(u32, n);
    defer allocator.free(came);
    const done = try allocator.alloc(bool, n);
    // A failed search hands `done`, the pixels it reached, to `learned`.
    var keep_done = false;
    defer if (!keep_done) allocator.free(done);
    @memset(cost, std.math.maxInt(u32));
    @memset(done, false);
    var heap = std.ArrayList(Open).empty;
    defer heap.deinit(allocator);

    const s = grid.index(start);
    const g = grid.index(goal);
    cost[s] = 0;
    came[s] = s;
    try heap_push(allocator, &heap, .{ .f = octile(start, goal), .h = octile(start, goal), .i = s });
    var found = false;
    while (heap.items.len > 0) {
        const top = heap_pop(&heap);
        if (done[top.i]) continue;
        done[top.i] = true;
        if (top.i == g) {
            found = true;
            break;
        }
        const p = grid.point(top.i);
        for (STEPS) |st| {
            const nx = @as(i32, p.x) + st.dx;
            const ny = @as(i32, p.y) + st.dy;
            if (!grid.at(nx, ny)) continue;
            // A diagonal step needs both straight neighbours open, so a route never slips
            // between two blocked pixels that touch at a corner.
            if (st.dx != 0 and st.dy != 0 and !(grid.at(nx, p.y) and grid.at(p.x, ny))) continue;
            const q: ArtPoint = .{ .x = @intCast(nx), .y = @intCast(ny) };
            const qi = grid.index(q);
            if (done[qi]) continue;
            const c = cost[top.i] + st.cost;
            if (c >= cost[qi]) continue;
            cost[qi] = c;
            came[qi] = top.i;
            const h = octile(q, goal);
            try heap_push(allocator, &heap, .{ .f = c + h, .h = h, .i = qi });
        }
    }
    if (!found) {
        if (learned) |l| {
            l.* = .{ .key = search_key(floor, from, goal), .x0 = grid.x0, .y0 = grid.y0, .w = grid.w, .h = grid.h, .reached = done };
            keep_done = true;
        }
        return null;
    }

    // The chain from start to goal, then pulled taut: from each turn, the farthest pixel of
    // the chain it still sees in a straight line is the next turn.
    var chain = std.ArrayList(u32).empty;
    defer chain.deinit(allocator);
    var at_i = g;
    while (true) {
        try chain.append(allocator, at_i);
        if (at_i == s) break;
        at_i = came[at_i];
    }
    std.mem.reverse(u32, chain.items);
    var turns: [MAX_ROUTE + 1]usize = undefined;
    var count: usize = 1;
    turns[0] = 0;
    const last = chain.items.len - 1;
    while (turns[count - 1] < last) {
        const anchor = turns[count - 1];
        var j = last;
        const a = grid.point(chain.items[anchor]);
        while (j > anchor + 1 and !grid.sees(a, grid.point(chain.items[j]))) j -= 1;
        if (count == turns.len) return null;
        turns[count] = j;
        count += 1;
    }
    // Pulling from each turn overshoots a corner by the chain's slack; each turn between two
    // others moves to the chain pixel between them that both still see and that makes the
    // two legs shortest, so a walk hugs the corner it rounds.
    var k: usize = 1;
    while (k + 1 < count) : (k += 1) {
        const prev = grid.point(chain.items[turns[k - 1]]);
        const next = grid.point(chain.items[turns[k + 1]]);
        var best = turns[k];
        var best_len = leg(prev, grid.point(chain.items[best])) + leg(grid.point(chain.items[best]), next);
        var c = turns[k - 1] + 1;
        while (c < turns[k + 1]) : (c += 1) {
            const q = grid.point(chain.items[c]);
            const len = leg(prev, q) + leg(q, next);
            if (len >= best_len) continue;
            if (!grid.sees(prev, q) or !grid.sees(q, next)) continue;
            best = c;
            best_len = len;
        }
        turns[k] = best;
    }
    for (turns[1..count]) |t| if (!route.push(grid.point(chain.items[t]))) return null;
    return route;
}

/// A box of art pixels, both corners inside.
const Box = struct { x0: i32, y0: i32, x1: i32, y1: i32 };

/// How far round a blocked leg its search looks (P64-01): room to step round a person or two.
const LEG_MARGIN: i32 = 8;

/// The most walk areas one table relates: a room's limit (D-282).
const MAX_AREAS = image_mod.MAX_WALK_AREAS;

/// One row of a door: art pixels `x0` to `x1` on row `y`.
const Run = struct { y: i16, x0: i16, x1: i16 };


/// A room's doors between walk areas (P64-01, D-307): the table a walk crosses the floor by.
/// A door is the pixels in both of two areas, or in one beside a pixel of the other, kept as
/// runs along rows. Built from the open areas alone, once per room and set of open areas, so
/// a shut area rebuilds it; footprints never enter it. A cache: never saved, and a world
/// without it walks the pixel search instead.
pub const AreaTable = struct {
    n: u8 = 0,
    /// Each door's runs, `runs[first..first + len]`, the same both ways; no runs, no door.
    first: [MAX_AREAS][MAX_AREAS]u16 = @splat(@splat(0)),
    len: [MAX_AREAS][MAX_AREAS]u16 = @splat(@splat(0)),
    runs: []Run = &.{},

    pub fn deinit(self: *AreaTable, allocator: std.mem.Allocator) void {
        allocator.free(self.runs);
        self.runs = &.{};
    }

    fn door(self: *const AreaTable, a: usize, b: usize) []const Run {
        return self.runs[self.first[a][b]..][0..self.len[a][b]];
    }

    /// The doors of `areas`, in their order (at most `MAX_AREAS`).
    pub fn build(allocator: std.mem.Allocator, areas: []const WalkArea) !AreaTable {
        var t: AreaTable = .{ .n = @intCast(@min(areas.len, MAX_AREAS)) };
        const n = t.n;
        if (n == 0) return t;
        var x0: i32 = image_mod.MAX_ROOM_WIDTH;
        var y0: i32 = image_mod.ART_HEIGHT;
        var x1: i32 = -1;
        var y1: i32 = -1;
        for (areas[0..n]) |a| for (a.points) |p| {
            x0 = @min(x0, p.x);
            y0 = @min(y0, p.y);
            x1 = @max(x1, p.x);
            y1 = @max(y1, p.y);
        };
        x1 = @min(x1, image_mod.MAX_ROOM_WIDTH - 1);
        y1 = @min(y1, image_mod.ART_HEIGHT - 1);
        const w = x1 - x0 + 1;
        const h = y1 - y0 + 1;
        // Which areas hold each pixel of the areas' bounds, a bit each.
        const held = try allocator.alloc(u8, @intCast(w * h));
        defer allocator.free(held);
        @memset(held, 0);
        for (areas[0..n], 0..) |a, i| {
            var ax0: i32 = x1;
            var ay0: i32 = y1;
            var ax1: i32 = x0;
            var ay1: i32 = y0;
            for (a.points) |p| {
                ax0 = @min(ax0, p.x);
                ay0 = @min(ay0, p.y);
                ax1 = @max(ax1, p.x);
                ay1 = @max(ay1, p.y);
            }
            ax1 = @min(ax1, x1);
            ay1 = @min(ay1, y1);
            var y = ay0;
            while (y <= ay1) : (y += 1) {
                var x = ax0;
                while (x <= ax1) : (x += 1) if (inside(a.points, x, y)) {
                    held[@intCast((y - y0) * w + (x - x0))] |= @as(u8, 1) << @intCast(i);
                };
            }
        }
        const Held = struct {
            fn at(hd: []const u8, gx0: i32, gy0: i32, gw: i32, gh: i32, x: i32, y: i32) u8 {
                if (x < gx0 or y < gy0 or x >= gx0 + gw or y >= gy0 + gh) return 0;
                return hd[@intCast((y - gy0) * gw + (x - gx0))];
            }
        };
        var runs = std.ArrayList(Run).empty;
        errdefer runs.deinit(allocator);
        var a: usize = 0;
        while (a < n) : (a += 1) {
            var b: usize = a + 1;
            while (b < n) : (b += 1) {
                t.first[a][b] = @intCast(runs.items.len);
                const ba = @as(u8, 1) << @intCast(a);
                const bb = @as(u8, 1) << @intCast(b);
                var y = y0;
                while (y <= y1) : (y += 1) {
                    var open: ?i32 = null;
                    var x = x0;
                    while (x <= x1 + 1) : (x += 1) {
                        const m = Held.at(held, x0, y0, w, h, x, y);
                        var near: u8 = 0;
                        for ([_][2]i32{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 } }) |d| near |= Held.at(held, x0, y0, w, h, x + d[0], y + d[1]);
                        const in_door = (m & ba != 0 and (m & bb != 0 or near & bb != 0)) or (m & bb != 0 and near & ba != 0);
                        if (in_door and x <= x1) {
                            if (open == null) open = x;
                        } else if (open) |o| {
                            try runs.append(allocator, .{ .y = @intCast(y), .x0 = @intCast(o), .x1 = @intCast(x - 1) });
                            open = null;
                        }
                    }
                }
                t.len[a][b] = @intCast(runs.items.len - t.first[a][b]);
                t.first[b][a] = t.first[a][b];
                t.len[b][a] = t.len[a][b];
            }
        }
        t.runs = try runs.toOwnedSlice(allocator);
        return t;
    }
};

/// The pixel of `runs` nearest `p`, the first on a tie.
fn nearest_in_runs(runs: []const Run, p: ArtPoint) ArtPoint {
    var best: ArtPoint = .{ .x = @intCast(runs[0].x0), .y = @intCast(runs[0].y) };
    var best_d: i64 = std.math.maxInt(i64);
    for (runs) |r| {
        const x = std.math.clamp(@as(i32, p.x), r.x0, r.x1);
        const d = dist_sq(x, r.y, p.x, p.y);
        if (d < best_d) {
            best_d = d;
            best = .{ .x = @intCast(x), .y = @intCast(r.y) };
        }
    }
    return best;
}

/// The pixel of `runs` on the shortest way from `a` to `b` through the door, the first on a
/// tie: along a row the way's length has one low point, found by halving.
fn crossing(runs: []const Run, a: ArtPoint, b: ArtPoint) ArtPoint {
    var best: ArtPoint = .{ .x = @intCast(runs[0].x0), .y = @intCast(runs[0].y) };
    var best_d: u64 = std.math.maxInt(u64);
    for (runs) |r| {
        var lo: i32 = r.x0;
        var hi: i32 = r.x1;
        const Way = struct {
            fn of(pa: ArtPoint, pb: ArtPoint, x: i32, y: i32) u64 {
                const q: ArtPoint = .{ .x = @intCast(x), .y = @intCast(y) };
                return leg(pa, q) + leg(q, pb);
            }
        };
        while (hi - lo > 2) {
            const m1 = lo + @divTrunc(hi - lo, 3);
            const m2 = hi - @divTrunc(hi - lo, 3);
            if (Way.of(a, b, m1, r.y) <= Way.of(a, b, m2, r.y)) hi = m2 else lo = m1;
        }
        var x = lo;
        while (x <= hi) : (x += 1) {
            const d = Way.of(a, b, x, r.y);
            if (d < best_d) {
                best_d = d;
                best = .{ .x = @intCast(x), .y = @intCast(r.y) };
            }
        }
    }
    return best;
}

/// The areas of `table`'s floor holding `p`, a bit each.
fn areas_at(areas: []const WalkArea, n: u8, p: ArtPoint) u8 {
    var m: u8 = 0;
    for (areas[0..n], 0..) |a, i| if (inside(a.points, p.x, p.y)) {
        m |= @as(u8, 1) << @intCast(i);
    };
    return m;
}

/// A route from `from` to an open `goal` door to door (P64-01, D-307). The way through the
/// doors is the shortest from where the walk starts: a search over the doors, each entered at
/// its point nearest the point before (at most two nodes a door, one for each area it leads
/// into, so a few dozen nodes), ties to the lower door. Then each door's point moves to the
/// shortest way on toward the next, the chain is pulled taut as `plan_route` pulls one, and a
/// leg that stays blocked (a person, a blocked mark, a bend in an area) is searched in pixels
/// near the leg. Null when the doors cannot make the walk, for the caller to search the whole
/// floor.
fn route_by_areas(allocator: std.mem.Allocator, floor: Floor, table: *const AreaTable, from: ArtPoint, goal: ArtPoint) !?Route {
    const n: usize = table.n;
    if (n != floor.areas.len) return null;
    const start = search_start(floor, from) orelse return null;
    const from_m = areas_at(floor.areas, table.n, start);
    const goal_m = areas_at(floor.areas, table.n, goal);
    if (from_m == 0 or goal_m == 0) return null;

    // Node `a * MAX_AREAS + b`: through the door between areas a and b, into b.
    const NODES = MAX_AREAS * MAX_AREAS;
    const NONE: u16 = 0xFFFF;
    var cost: [NODES]u64 = @splat(std.math.maxInt(u64));
    var at: [NODES]ArtPoint = undefined;
    var came: [NODES]u16 = @splat(NONE);
    var done: [NODES]bool = @splat(false);
    for (0..n) |a| {
        if (from_m & (@as(u8, 1) << @intCast(a)) == 0) continue;
        for (0..n) |b| {
            if (a == b or table.len[a][b] == 0) continue;
            const q = nearest_in_runs(table.door(a, b), start);
            const c = leg(start, q);
            const node = a * MAX_AREAS + b;
            if (c < cost[node]) {
                cost[node] = c;
                at[node] = q;
            }
        }
    }
    // The best way so far: straight from the start when it shares an area with the goal.
    var best: u64 = if (from_m & goal_m != 0) leg(start, goal) else std.math.maxInt(u64);
    var best_node: u16 = NONE;
    while (true) {
        var pick: u16 = NONE;
        for (0..NODES) |k| {
            if (done[k] or cost[k] == std.math.maxInt(u64)) continue;
            if (pick == NONE or cost[k] < cost[pick]) pick = @intCast(k);
        }
        if (pick == NONE or cost[pick] >= best) break;
        done[pick] = true;
        const into = pick % MAX_AREAS;
        const p = at[pick];
        if (goal_m & (@as(u8, 1) << @intCast(into)) != 0) {
            const total = cost[pick] + leg(p, goal);
            if (total < best) {
                best = total;
                best_node = pick;
            }
        }
        for (0..n) |b| {
            if (b == into or table.len[into][b] == 0) continue;
            const node = into * MAX_AREAS + b;
            if (done[node]) continue;
            const q = nearest_in_runs(table.door(into, b), p);
            const c = cost[pick] + leg(p, q);
            if (c < cost[node]) {
                cost[node] = c;
                at[node] = q;
                came[node] = pick;
            }
        }
    }
    if (best == std.math.maxInt(u64)) return null;

    // The doors in order, from the start.
    var doors: [MAX_AREAS * MAX_AREAS]u16 = undefined;
    var count: usize = 0;
    var k = best_node;
    while (k != NONE) : (k = came[k]) {
        if (count == MAX_AREAS) return null;
        doors[count] = k;
        count += 1;
    }
    std.mem.reverse(u16, doors[0..count]);
    // The chain: start, each door at the shortest way from the point before toward the next
    // door's point (or the goal), goal.
    var chain: [MAX_AREAS + 2]ArtPoint = undefined;
    var len: usize = 0;
    chain[len] = start;
    len += 1;
    for (doors[0..count], 0..) |d, i| {
        const aim = if (i + 1 < count) at[doors[i + 1]] else goal;
        chain[len] = crossing(table.door(d / MAX_AREAS, d % MAX_AREAS), chain[len - 1], aim);
        len += 1;
    }
    chain[len] = goal;
    len += 1;

    // Pulled taut: from each turn, the farthest point of the chain it sees is the next.
    var route: Route = .{};
    if (start.x != from.x or start.y != from.y) _ = route.push(start);
    var i: usize = 0;
    while (i < len - 1) {
        var j = len - 1;
        while (j > i + 1 and !sees_open(floor, from, chain[i], chain[j])) j -= 1;
        const a = chain[i];
        const b = chain[j];
        if (!sees_open(floor, from, a, b)) {
            if (!open_px(floor, from, b.x, b.y)) return null;
            const part = (try round_blocked(allocator, floor, from, a, b)) orelse return null;
            for (part.slice()) |p| if (!route.push(p)) return null;
        } else if (!route.push(b)) return null;
        i = j;
    }
    return route;
}

/// The way from `a` round what blocks the straight leg to open `b` (P64-01, D-307): a pixel
/// search over the stretch of the leg that is blocked, between the last open pixel before it
/// and the first after, with `LEG_MARGIN` round it; then over the whole leg's box; the legs
/// either side stay straight, and the whole is pulled taut. Null when neither search finds a
/// way, for the caller to search the floor.
fn round_blocked(allocator: std.mem.Allocator, floor: Floor, origin: ArtPoint, a: ArtPoint, b: ArtPoint) !?Route {
    const dx: i32 = @as(i32, b.x) - @as(i32, a.x);
    const dy: i32 = @as(i32, b.y) - @as(i32, a.y);
    const steps: i32 = @intCast(@max(@abs(dx), @abs(dy)));
    const Sample = struct {
        fn at(pa: ArtPoint, sx: i32, sy: i32, n: i32, k: i32) ArtPoint {
            if (n == 0) return pa;
            return .{
                .x = @intCast(@as(i32, pa.x) + @as(i32, @intCast(round_div(@as(i64, sx) * k, n)))),
                .y = @intCast(@as(i32, pa.y) + @as(i32, @intCast(round_div(@as(i64, sy) * k, n)))),
            };
        }
    };
    var first: ?i32 = null;
    var last: i32 = 0;
    var k: i32 = 0;
    while (k <= steps) : (k += 1) {
        const p = Sample.at(a, dx, dy, steps, k);
        if (open_px(floor, origin, p.x, p.y)) continue;
        if (first == null) first = k;
        last = k;
    }
    const enter = Sample.at(a, dx, dy, steps, @max(0, (first orelse 0) - 1));
    const leave = Sample.at(a, dx, dy, steps, @min(steps, last + 1));
    var chain: [MAX_ROUTE + 3]ArtPoint = undefined;
    var len: usize = 0;
    chain[len] = a;
    len += 1;
    const near: Box = .{
        .x0 = @as(i32, @min(enter.x, leave.x)) - LEG_MARGIN,
        .y0 = @as(i32, @min(enter.y, leave.y)) - LEG_MARGIN,
        .x1 = @as(i32, @max(enter.x, leave.x)) + LEG_MARGIN,
        .y1 = @as(i32, @max(enter.y, leave.y)) + LEG_MARGIN,
    };
    if (first != null and open_px(floor, origin, enter.x, enter.y) and open_px(floor, origin, leave.x, leave.y)) {
        if (try search_pixels(allocator, floor, origin, enter, leave, near, null)) |part| {
            if (enter.x != a.x or enter.y != a.y) {
                chain[len] = enter;
                len += 1;
            }
            for (part.slice()) |p| {
                if (len == chain.len - 1) return null;
                chain[len] = p;
                len += 1;
            }
            if (leave.x != b.x or leave.y != b.y) {
                chain[len] = b;
                len += 1;
            }
            return pull_taut(floor, origin, chain[0..len]);
        }
    }
    const whole: Box = .{
        .x0 = @as(i32, @min(a.x, b.x)) - LEG_MARGIN,
        .y0 = @as(i32, @min(a.y, b.y)) - LEG_MARGIN,
        .x1 = @as(i32, @max(a.x, b.x)) + LEG_MARGIN,
        .y1 = @as(i32, @max(a.y, b.y)) + LEG_MARGIN,
    };
    const part = (try search_pixels(allocator, floor, origin, a, b, whole, null)) orelse return null;
    for (part.slice()) |p| {
        if (len == chain.len) return null;
        chain[len] = p;
        len += 1;
    }
    return pull_taut(floor, origin, chain[0..len]);
}

/// `chain`'s points after its first, with every point the one before it sees past dropped.
fn pull_taut(floor: Floor, origin: ArtPoint, chain: []const ArtPoint) ?Route {
    var route: Route = .{};
    var i: usize = 0;
    while (i + 1 < chain.len) {
        var j = chain.len - 1;
        while (j > i + 1 and !sees_open(floor, origin, chain[i], chain[j])) j -= 1;
        if (!route.push(chain[j])) return null;
        i = j;
    }
    return route;
}

/// A leg's length in sixteenths of an art pixel, in whole numbers, so every host weighs it
/// the same.
fn leg(a: ArtPoint, b: ArtPoint) u64 {
    const dx: u64 = @abs(@as(i64, a.x) - @as(i64, b.x));
    const dy: u64 = @abs(@as(i64, a.y) - @as(i64, b.y));
    return std.math.sqrt(256 * (dx * dx + dy * dy));
}

/// The art pixel a world point is drawn at (D-199), clamped to the art.
pub fn art_of(p: Point2D) ArtPoint {
    const at = spatial_mod.world_to_art(p);
    return .{ .x = @intCast(at.x), .y = @intCast(at.y) };
}

/// A route from world point `from` to `goal_art` as world points to walk through before the
/// walk's end, `goal` (D-285, D-287): `plan_route`, with each point in world units. The goal
/// itself is not among them. A world point lands within a few art pixels of the turn it
/// rounds (D-199), which can put a turn that hugs a corner or a person's feet just inside
/// them, so each turn takes the nearest world point, itself first, whose legs from the turn
/// before and to the turn after stay clear on the floor; with none, it keeps its own. The
/// count of turns written to `out`, or null when `plan_route` finds no route; `learned` is as
/// `plan_route_learning` fills it.
pub fn route_world(allocator: std.mem.Allocator, floor: Floor, from: Point2D, goal_art: ArtPoint, goal: Point2D, out: *[MAX_ROUTE]Point2D, learned: ?*?NoRoute) !?usize {
    const route = (try plan_route_learning(allocator, floor, art_of(from), goal_art, learned)) orelse return null;
    var n: usize = 0;
    var last = from;
    for (route.slice()) |p| {
        const w = spatial_mod.art_to_world(p.x, p.y);
        if (w.x == last.x and w.y == last.y) continue;
        out[n] = w;
        n += 1;
        last = w;
    }
    if (n > 0 and last.x == goal.x and last.y == goal.y) n -= 1;
    var prev = from;
    for (out[0..n], 0..) |*turn, i| {
        const next = if (i + 1 < n) out[i + 1] else goal;
        const want = art_of(turn.*);
        var best = turn.*;
        var best_d: i64 = std.math.maxInt(i64);
        var dy: i32 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i32 = -1;
            while (dx <= 1) : (dx += 1) {
                const cand: Point2D = .{ .x = turn.x + dx, .y = turn.y + dy };
                const ca = art_of(cand);
                const ex = @as(i64, ca.x) - want.x;
                const ey = @as(i64, ca.y) - want.y;
                const d = ex * ex + ey * ey + @intFromBool(dx != 0 or dy != 0);
                if (d >= best_d) continue;
                if (!line_clear(floor, art_of(prev), ca)) continue;
                if (!line_clear(floor, ca, art_of(next))) continue;
                best = cand;
                best_d = d;
            }
        }
        turn.* = best;
        prev = best;
    }
    return n;
}

fn heap_push(allocator: std.mem.Allocator, heap: *std.ArrayList(Open), item: Open) !void {
    try heap.append(allocator, item);
    var i = heap.items.len - 1;
    while (i > 0) {
        const parent = (i - 1) / 2;
        if (!open_before(heap.items[i], heap.items[parent])) break;
        std.mem.swap(Open, &heap.items[i], &heap.items[parent]);
        i = parent;
    }
}

fn heap_pop(heap: *std.ArrayList(Open)) Open {
    const top = heap.items[0];
    const tail = heap.pop().?;
    if (heap.items.len == 0) return top;
    heap.items[0] = tail;
    var i: usize = 0;
    while (true) {
        const l = 2 * i + 1;
        const r = l + 1;
        var m = i;
        if (l < heap.items.len and open_before(heap.items[l], heap.items[m])) m = l;
        if (r < heap.items.len and open_before(heap.items[r], heap.items[m])) m = r;
        if (m == i) break;
        std.mem.swap(Open, &heap.items[i], &heap.items[m]);
        i = m;
    }
    return top;
}

/// The walk areas `art` gives `scene`, into `out`; the slice of `out` filled.
pub fn for_scene(art: *const image_mod.Art, scene: @import("world.zig").EntityId, out: []WalkArea) []WalkArea {
    var n: usize = 0;
    for (art.walk_areas) |a| if (a.scene == scene and n < out.len) {
        out[n] = a;
        n += 1;
    };
    return out[0..n];
}

/// The relation that shuts a named walk area (P62-03, D-297): `AreaShut(<Name>)`.
pub const AREA_SHUT_RELATION = "AreaShut";

/// Which of `areas` are shut, a bit each in order (D-297): a named area whose entity carries an
/// `AreaShut` fact. A room has at most `MAX_WALK_AREAS` (8) areas, so one byte holds them.
pub fn shut_mask(world: *const @import("world.zig").World, areas: []const WalkArea) u8 {
    const rel = world.lookup_relation(AREA_SHUT_RELATION) orelse return 0;
    var mask: u8 = 0;
    for (areas, 0..) |a, i| {
        if (i >= 8 or a.name == .none) continue;
        if (world.has_fact(a.name, rel, null)) mask |= @as(u8, 1) << @intCast(i);
    }
    return mask;
}

/// The areas of `areas` a walk may use, into `out` (D-297): each one `shut` leaves open, and a
/// shut one that holds `keep`, where the walker stands, so someone in an area that shuts can
/// still walk off it. Areas keep their order.
pub fn open_areas(areas: []const WalkArea, shut: u8, keep: ?ArtPoint, out: []WalkArea) []WalkArea {
    var n: usize = 0;
    const open = open_mask(areas, shut, keep);
    for (areas, 0..) |a, i| {
        if (n == out.len) break;
        if (i < 8 and open & (@as(u8, 1) << @intCast(i)) == 0) continue;
        out[n] = a;
        n += 1;
    }
    return out[0..n];
}

/// Which of `areas` `open_areas` keeps, a bit each in order: the key a room's next-area table
/// is cached under (P64-01, D-307).
pub fn open_mask(areas: []const WalkArea, shut: u8, keep: ?ArtPoint) u8 {
    var m: u8 = 0;
    for (areas, 0..) |a, i| {
        if (i >= 8) break;
        const bit = @as(u8, 1) << @intCast(i);
        if (shut & bit != 0) {
            const k = keep orelse continue;
            if (!inside(a.points, k.x, k.y)) continue;
        }
        m |= bit;
    }
    return m;
}

/// The way an area turns whoever stands or walks at art pixel (`x`, `y`) (D-297): the first of
/// `areas` holding it that names a facing, or null.
pub fn facing_at(areas: []const WalkArea, x: i32, y: i32) ?image_mod.Direction {
    for (areas) |a| if (a.facing) |dir| if (inside(a.points, x, y)) return dir;
    return null;
}

/// The size, in percent, of feet at art pixel (`x`, `y`) (D-280, D-297): the scale of the first
/// of `areas` holding them that has one, else `room`'s, else 100.
pub fn percent_at(areas: []const WalkArea, room: ?image_mod.Scaler, x: i32, y: i32) u16 {
    for (areas) |a| if (a.scale) |sc| if (inside(a.points, x, y)) return sc.percent_at(y);
    return if (room) |sc| sc.percent_at(y) else 100;
}

/// `percent_at` for `scene` in `art`, reading its areas in place.
pub fn scene_percent(art: *const image_mod.Art, scene: @import("world.zig").EntityId, x: i32, y: i32) u16 {
    for (art.walk_areas) |a| if (a.scene == scene) if (a.scale) |sc| if (inside(a.points, x, y)) return sc.percent_at(y);
    return if (art.scaler_for(scene)) |sc| sc.percent_at(y) else 100;
}

/// The height, in art pixels, at which feet at art pixel (`x`, `y`) of `scene` are drawn
/// (D-309): that of the first walk area holding them that has one, else 0 (on the floor).
pub fn scene_height(art: *const image_mod.Art, scene: @import("world.zig").EntityId, x: i32, y: i32) i16 {
    for (art.walk_areas) |a| if (a.scene == scene and a.height != 0 and inside(a.points, x, y)) return a.height;
    return 0;
}

const testing = std.testing;
const EntityId = @import("world.zig").EntityId;

test "D-282: a walk area's floor holds its inside and edge, not its outside" {
    const square = [_]ArtPoint{ .{ .x = 10, .y = 10 }, .{ .x = 20, .y = 10 }, .{ .x = 20, .y = 20 }, .{ .x = 10, .y = 20 } };
    try testing.expect(inside(&square, 15, 15));
    try testing.expect(inside(&square, 10, 15));
    try testing.expect(inside(&square, 20, 20));
    try testing.expect(!inside(&square, 21, 15));
    try testing.expect(!inside(&square, 15, 9));
    // A concave L: the notch at the top right is not floor.
    const ell = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 10, .y = 0 }, .{ .x = 10, .y = 10 }, .{ .x = 20, .y = 10 }, .{ .x = 20, .y = 20 }, .{ .x = 0, .y = 20 } };
    try testing.expect(inside(&ell, 5, 5));
    try testing.expect(!inside(&ell, 15, 5));
    try testing.expect(inside(&ell, 15, 15));
}

test "D-282: a click off the floor goes to the nearest edge point" {
    const square = [_]ArtPoint{ .{ .x = 10, .y = 10 }, .{ .x = 20, .y = 10 }, .{ .x = 20, .y = 20 }, .{ .x = 10, .y = 20 } };
    const areas = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &square }};
    try testing.expectEqual(ArtPoint{ .x = 15, .y = 15 }, nearest_floor(&areas, 15, 15).?);
    try testing.expectEqual(ArtPoint{ .x = 20, .y = 14 }, nearest_floor(&areas, 30, 14).?);
    try testing.expectEqual(ArtPoint{ .x = 10, .y = 10 }, nearest_floor(&areas, 2, 3).?);
    try testing.expectEqual(ArtPoint{ .x = 17, .y = 20 }, nearest_floor(&areas, 17, 90).?);
}

test "D-282: a click walks via the nearest mark with a clear line, then straight on" {
    // An L-shaped floor: a mark in each arm. A spot in the bottom arm's far end is reached from
    // the bottom mark, never through the notch from the top one, though the top one is nearer.
    const ell = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 40, .y = 0 }, .{ .x = 40, .y = 40 }, .{ .x = 160, .y = 40 }, .{ .x = 160, .y = 80 }, .{ .x = 0, .y = 80 } };
    const areas = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &ell }};
    const marks = [_]Mark{ .{ .id = 1, .at = .{ .x = 40, .y = 30 } }, .{ .id = 2, .at = .{ .x = 10, .y = 70 } } };
    const t = resolve(&areas, &marks, 150, 50, null).?;
    try testing.expectEqual(@as(WaypointId, 2), t.mark);
    try testing.expectEqual(spatial_mod.art_to_world(150, 50), t.spot.?);
    try testing.expect(!t.direct);
    // From (20, 10) the line to (150, 50) cuts the notch, so the walk is not direct.
    try testing.expect(!resolve(&areas, &marks, 150, 50, .{ .x = 20, .y = 10 }).?.direct);
    try testing.expect(resolve(&areas, &marks, 150, 50, .{ .x = 100, .y = 70 }).?.direct);
    // A click on a mark's own world point stops on the mark.
    try testing.expectEqual(@as(?Point2D, null), resolve(&areas, &marks, 40, 30, null).?.spot);
    // A click past the notch's top goes to the edge below it.
    const edge = resolve(&areas, &marks, 100, 10, null).?;
    try testing.expectEqual(spatial_mod.art_to_world(100, 40), edge.spot.?);
    // No walk area: the click is not this module's to resolve.
    try testing.expectEqual(@as(?Target, null), resolve(&.{}, &marks, 150, 50, null));
}

test "D-284: a footprint takes its inside off the floor, and a click in it goes to its edge" {
    const square = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }, .{ .x = 100, .y = 60 }, .{ .x = 0, .y = 60 } };
    const areas = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &square }};
    const pike = footprint(50, 30, 100);
    try testing.expectEqual(Hole{ .x = 50, .y = 30, .hw = 5, .hh = 4 }, pike);
    // At half size the footprint halves, never below a pixel.
    try testing.expectEqual(Hole{ .x = 50, .y = 30, .hw = 3, .hh = 2 }, footprint(50, 30, 50));
    try testing.expectEqual(Hole{ .x = 50, .y = 30, .hw = 1, .hh = 1 }, footprint(50, 30, 10));
    const floor = Floor{ .areas = &areas, .holes = &.{pike} };
    try testing.expect(!floor.contains(50, 30));
    try testing.expect(!floor.contains(54, 31));
    try testing.expect(floor.contains(55, 30));
    try testing.expect(!floor.contains(50, 33));
    try testing.expect(floor.contains(50, 34));
    // A click on the feet goes to the nearest side: up, three rows.
    try testing.expectEqual(ArtPoint{ .x = 50, .y = 26 }, nearest_free(floor, 50, 29).?);
    try testing.expectEqual(ArtPoint{ .x = 55, .y = 30 }, nearest_free(floor, 54, 30).?);
    // A line through the footprint is not clear; one past it is, and so is one leaving it.
    try testing.expect(!line_clear(floor, .{ .x = 30, .y = 30 }, .{ .x = 70, .y = 30 }));
    try testing.expect(line_clear(floor, .{ .x = 30, .y = 34 }, .{ .x = 70, .y = 34 }));
    try testing.expect(line_clear(floor, .{ .x = 50, .y = 30 }, .{ .x = 70, .y = 30 }));
}

test "D-284: a walker stops beside a person, on the side it comes from" {
    const square = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }, .{ .x = 100, .y = 60 }, .{ .x = 0, .y = 60 } };
    const areas = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &square }};
    const pike = footprint(50, 30, 100);
    const floor = Floor{ .areas = &areas, .holes = &.{pike} };
    try testing.expectEqual(ArtPoint{ .x = 38, .y = 30 }, beside(floor, pike, .{ .x = 10, .y = 50 }).?);
    try testing.expectEqual(ArtPoint{ .x = 62, .y = 30 }, beside(floor, pike, .{ .x = 90, .y = 10 }).?);
    // Against the left wall, the left side is off the floor: the right side it is.
    const wall = footprint(6, 30, 100);
    const by_wall = Floor{ .areas = &areas, .holes = &.{wall} };
    try testing.expectEqual(ArtPoint{ .x = 18, .y = 30 }, beside(by_wall, wall, .{ .x = 2, .y = 30 }).?);
    // A click resolves round the person: from the mark at the far left, the spot past Pike is
    // reached from the mark whose line misses him.
    const marks = [_]Mark{ .{ .id = 1, .at = .{ .x = 40, .y = 30 } }, .{ .id = 2, .at = .{ .x = 20, .y = 58 } } };
    try testing.expectEqual(@as(WaypointId, 2), resolve_floor(floor, &marks, 80, 30, null).?.mark);
    try testing.expectEqual(@as(WaypointId, 1), resolve(&areas, &marks, 80, 30, null).?.mark);
}

test "D-285: a floor route turns round a concave corner and round a person's feet" {
    // The L from D-282's test: from the top arm to the bottom arm's far end, the straight line
    // cuts the notch, so the route turns once, at the notch's corner, and then goes straight.
    const ell = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 40, .y = 0 }, .{ .x = 40, .y = 40 }, .{ .x = 160, .y = 40 }, .{ .x = 160, .y = 80 }, .{ .x = 0, .y = 80 } };
    const areas = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &ell }};
    const r = (try plan_route(testing.allocator, .{ .areas = &areas }, .{ .x = 20, .y = 10 }, .{ .x = 150, .y = 50 })).?;
    try testing.expectEqual(@as(usize, 2), r.len);
    try testing.expect(@abs(@as(i32, r.points[0].x) - 40) <= 1 and @abs(@as(i32, r.points[0].y) - 40) <= 1);
    try testing.expectEqual(ArtPoint{ .x = 150, .y = 50 }, r.points[1]);
    for (r.slice()) |p| try testing.expect(on_floor(&areas, p.x, p.y));
    // A clear line is one leg.
    const straight = (try plan_route(testing.allocator, .{ .areas = &areas }, .{ .x = 20, .y = 70 }, .{ .x = 150, .y = 50 })).?;
    try testing.expectEqual(@as(usize, 1), straight.len);

    // A person standing on the line: the route steps round their footprint, every leg clear.
    const square = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }, .{ .x = 100, .y = 60 }, .{ .x = 0, .y = 60 } };
    const room = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &square }};
    const pike = footprint(50, 30, 100);
    const floor = Floor{ .areas = &room, .holes = &.{pike} };
    const round = (try plan_route(testing.allocator, floor, .{ .x = 20, .y = 30 }, .{ .x = 80, .y = 30 })).?;
    try testing.expect(round.len >= 2);
    var prev: ArtPoint = .{ .x = 20, .y = 30 };
    for (round.slice()) |p| {
        try testing.expect(line_clear(floor, prev, p));
        prev = p;
    }
    try testing.expectEqual(ArtPoint{ .x = 80, .y = 30 }, prev);
    // The same click finds the same route.
    const again = (try plan_route(testing.allocator, floor, .{ .x = 20, .y = 30 }, .{ .x = 80, .y = 30 })).?;
    try testing.expectEqualSlices(ArtPoint, round.slice(), again.slice());
}

test "D-289: a search that finds no route knows every start that finds none, and nothing more" {
    const lane = [_]ArtPoint{ .{ .x = 0, .y = 10 }, .{ .x = 100, .y = 10 }, .{ .x = 100, .y = 14 }, .{ .x = 0, .y = 14 } };
    const areas = [_]WalkArea{.{ .scene = EntityId.from_int(1), .points = &lane }};
    // Pike stands in the lane and shuts it; a child further on leaves room to pass.
    const shut = Floor{ .areas = &areas, .holes = &.{ footprint(50, 12, 100), footprint(75, 12, 50) } };
    const goal: ArtPoint = .{ .x = 90, .y = 12 };
    var learned: ?NoRoute = null;
    defer if (learned) |*l| l.deinit(testing.allocator);
    try testing.expectEqual(@as(?Route, null), try plan_route_learning(testing.allocator, shut, .{ .x = 10, .y = 12 }, goal, &learned));
    const nr = learned.?;
    // Further along on the same side: no route, as the search would find.
    try testing.expect(nr.holds(shut, .{ .x = 30, .y = 11 }, goal));
    try testing.expectEqual(@as(?Route, null), try plan_route(testing.allocator, shut, .{ .x = 30, .y = 11 }, goal));
    // Past Pike (round the child, out of sight of the goal), or with Pike smaller, or to
    // another goal: the search must run, and finds one.
    try testing.expect(!nr.holds(shut, .{ .x = 60, .y = 12 }, goal));
    try testing.expect(try plan_route(testing.allocator, shut, .{ .x = 60, .y = 12 }, goal) != null);
    const narrow = Floor{ .areas = &areas, .holes = &.{footprint(50, 12, 50)} };
    try testing.expect(!nr.holds(narrow, .{ .x = 10, .y = 12 }, goal));
    try testing.expect(try plan_route(testing.allocator, narrow, .{ .x = 10, .y = 12 }, goal) != null);
    try testing.expect(!nr.holds(shut, .{ .x = 10, .y = 12 }, .{ .x = 20, .y = 12 }));
    // A goal inside a footprint: no start reaches it. A route found clears what was learned.
    try testing.expectEqual(@as(?Route, null), try plan_route_learning(testing.allocator, shut, .{ .x = 10, .y = 12 }, .{ .x = 50, .y = 12 }, &learned));
    try testing.expect(learned.?.reached == null and learned.?.holds(shut, .{ .x = 95, .y = 12 }, .{ .x = 50, .y = 12 }));
    try testing.expect(try plan_route_learning(testing.allocator, shut, .{ .x = 10, .y = 12 }, .{ .x = 20, .y = 12 }, &learned) != null);
    try testing.expect(learned == null);
}

test "D-285: no route to another floor or into a footprint; a walker inside one steps out" {
    const left = [_]ArtPoint{ .{ .x = 0, .y = 0 }, .{ .x = 40, .y = 0 }, .{ .x = 40, .y = 40 }, .{ .x = 0, .y = 40 } };
    const right = [_]ArtPoint{ .{ .x = 60, .y = 0 }, .{ .x = 100, .y = 0 }, .{ .x = 100, .y = 40 }, .{ .x = 60, .y = 40 } };
    const areas = [_]WalkArea{ .{ .scene = EntityId.from_int(1), .points = &left }, .{ .scene = EntityId.from_int(1), .points = &right } };
    try testing.expectEqual(@as(?Route, null), try plan_route(testing.allocator, .{ .areas = &areas }, .{ .x = 10, .y = 10 }, .{ .x = 80, .y = 10 }));
    const pike = footprint(20, 20, 100);
    const floor = Floor{ .areas = &areas, .holes = &.{pike} };
    try testing.expectEqual(@as(?Route, null), try plan_route(testing.allocator, floor, .{ .x = 5, .y = 5 }, .{ .x = 20, .y = 20 }));
    // Standing on Pike's feet, the walker may leave across them.
    const out = (try plan_route(testing.allocator, floor, .{ .x = 20, .y = 20 }, .{ .x = 35, .y = 20 })).?;
    try testing.expectEqual(@as(usize, 1), out.len);
    // A walker the world's rounding left just off the floor steps on first.
    const back = (try plan_route(testing.allocator, .{ .areas = &areas }, .{ .x = 42, .y = 20 }, .{ .x = 10, .y = 20 })).?;
    try testing.expectEqual(ArtPoint{ .x = 40, .y = 20 }, back.points[0]);
}

test "P61-10: the search grid opens exactly the pixels open_px opens, and a goal in sight is one leg" {
    // Overlapping areas (an L and a slanted quad), a footprint at the art's edge, one past
    // the floor, and one holding the start, which stays open so a walker can step out.
    const ell = [_]ArtPoint{ .{ .x = 4, .y = 83 }, .{ .x = 120, .y = 83 }, .{ .x = 120, .y = 96 }, .{ .x = 60, .y = 96 }, .{ .x = 60, .y = 118 }, .{ .x = 4, .y = 118 } };
    const quad = [_]ArtPoint{ .{ .x = 100, .y = 90 }, .{ .x = 316, .y = 84 }, .{ .x = 300, .y = 117 }, .{ .x = 90, .y = 110 } };
    const areas = [_]WalkArea{ .{ .scene = EntityId.from_int(1), .points = &ell }, .{ .scene = EntityId.from_int(1), .points = &quad } };
    const from: ArtPoint = .{ .x = 30, .y = 100 };
    const holes = [_]Hole{ footprint(30, 100, 100), footprint(150, 100, 85), footprint(2, 117, 100), footprint(318, 90, 70) };
    const floor = Floor{ .areas = &areas, .holes = &holes };
    const grid = (try Grid.build(testing.allocator, floor, from, null)).?;
    defer testing.allocator.free(grid.open);
    var y: i32 = -2;
    while (y < image_mod.ART_HEIGHT + 2) : (y += 1) {
        var x: i32 = -2;
        while (x < image_mod.ART_WIDTH + 2) : (x += 1) try testing.expectEqual(open_px(floor, from, x, y), grid.at(x, y));
    }
    // In plain sight of the goal, the route is the goal alone, as the grid's own test gives.
    const r = (try plan_route(testing.allocator, floor, from, .{ .x = 50, .y = 88 })).?;
    try testing.expectEqualSlices(ArtPoint, &.{.{ .x = 50, .y = 88 }}, r.slice());
}

test "D-297: a shut area leaves the floor but for a walker standing in it; an area's facing and scale hold inside it" {
    const yard = EntityId.from_int(1);
    const left = [_]ArtPoint{ .{ .x = 0, .y = 80 }, .{ .x = 100, .y = 80 }, .{ .x = 100, .y = 170 }, .{ .x = 0, .y = 170 } };
    const stairs = [_]ArtPoint{ .{ .x = 100, .y = 80 }, .{ .x = 140, .y = 80 }, .{ .x = 140, .y = 170 }, .{ .x = 100, .y = 170 } };
    const ramp: image_mod.Scaler = .{ .scene = yard, .far_y = 80, .far_pct = 40, .near_y = 170, .near_pct = 80 };
    const areas = [_]WalkArea{
        .{ .scene = yard, .points = &left },
        .{ .scene = yard, .points = &stairs, .name = EntityId.from_int(9), .facing = .up, .scale = ramp },
    };
    var buf: [image_mod.MAX_WALK_AREAS]WalkArea = undefined;
    try testing.expectEqual(@as(usize, 2), open_areas(&areas, 0, null, &buf).len);
    // Shut, the stairs leave the floor, unless the walker stands on them.
    const shut = open_areas(&areas, 0b10, null, &buf);
    try testing.expectEqual(@as(usize, 1), shut.len);
    try testing.expect(!on_floor(shut, 120, 120));
    try testing.expectEqual(@as(usize, 2), open_areas(&areas, 0b10, .{ .x = 120, .y = 120 }, &buf).len);
    try testing.expectEqual(@as(usize, 1), open_areas(&areas, 0b10, .{ .x = 50, .y = 120 }, &buf).len);
    // The stairs turn people up and size them by their own ramp; the floor beside keeps the
    // room's scaler.
    try testing.expectEqual(image_mod.Direction.up, facing_at(&areas, 120, 120).?);
    try testing.expect(facing_at(&areas, 50, 120) == null);
    const room: image_mod.Scaler = .{ .scene = yard, .far_y = 80, .far_pct = 100, .near_y = 170, .near_pct = 100 };
    try testing.expectEqual(@as(u16, 40), percent_at(&areas, room, 120, 80));
    try testing.expectEqual(@as(u16, 100), percent_at(&areas, room, 50, 80));
    try testing.expectEqual(@as(u16, 100), percent_at(&areas[0..1].*, null, 120, 80));
}

fn route_length(from: ArtPoint, r: Route) u64 {
    var total: u64 = 0;
    var prev = from;
    for (r.slice()) |p| {
        total += leg(prev, p);
        prev = p;
    }
    return total;
}

test "P64-01: door routes cross a floor of many areas clear of people, and close to the pixel search" {
    // Harbour's quay (P61-03): seven areas round a desk and a pile of cargo.
    const quay = [_][]const ArtPoint{
        &.{ .{ .x = 4, .y = 83 }, .{ .x = 316, .y = 83 }, .{ .x = 316, .y = 100 }, .{ .x = 4, .y = 100 } },
        &.{ .{ .x = 4, .y = 100 }, .{ .x = 50, .y = 100 }, .{ .x = 50, .y = 108 }, .{ .x = 4, .y = 108 } },
        &.{ .{ .x = 88, .y = 100 }, .{ .x = 316, .y = 100 }, .{ .x = 316, .y = 104 }, .{ .x = 88, .y = 104 } },
        &.{ .{ .x = 88, .y = 104 }, .{ .x = 140, .y = 104 }, .{ .x = 140, .y = 108 }, .{ .x = 88, .y = 108 } },
        &.{ .{ .x = 186, .y = 104 }, .{ .x = 316, .y = 104 }, .{ .x = 316, .y = 112 }, .{ .x = 186, .y = 112 } },
        &.{ .{ .x = 4, .y = 108 }, .{ .x = 140, .y = 108 }, .{ .x = 140, .y = 112 }, .{ .x = 4, .y = 112 } },
        &.{ .{ .x = 4, .y = 112 }, .{ .x = 316, .y = 112 }, .{ .x = 316, .y = 118 }, .{ .x = 4, .y = 118 } },
    };
    var areas: [quay.len]WalkArea = undefined;
    for (quay, 0..) |pts, i| areas[i] = .{ .scene = EntityId.from_int(1), .points = pts };
    var table = try AreaTable.build(testing.allocator, &areas);
    defer table.deinit(testing.allocator);
    // The desk's gap (51 to 87 on rows 100 to 108) and the cargo's (141 to 185 on 104 to 112)
    // are no area, so the desk's two sides have no door; the top row meets both, along row 100.
    try testing.expectEqual(@as(u16, 0), table.len[1][2]);
    try testing.expect(table.len[0][1] > 0 and table.len[0][2] > 0);

    const people = [_]Hole{ footprint(160, 92, 85), footprint(60, 115, 100), footprint(250, 102, 90) };
    var worst: u64 = 0;
    var routes: usize = 0;
    var y: i32 = 84;
    while (y <= 117) : (y += 11) {
        var x: i32 = 6;
        while (x <= 314) : (x += 44) {
            var gy: i32 = 85;
            while (gy <= 117) : (gy += 8) {
                var gx: i32 = 10;
                while (gx <= 314) : (gx += 38) {
                    const from: ArtPoint = .{ .x = @intCast(x), .y = @intCast(y) };
                    const goal: ArtPoint = .{ .x = @intCast(gx), .y = @intCast(gy) };
                    for ([_][]const Hole{ &.{}, &people }) |holes| {
                        const plain = Floor{ .areas = &areas, .holes = holes };
                        const tabled = Floor{ .areas = &areas, .holes = holes, .table = &table };
                        const old = try plan_route(testing.allocator, plain, from, goal);
                        const new = try plan_route(testing.allocator, tabled, from, goal);
                        // The doors find a route exactly when the pixel search does.
                        try testing.expectEqual(old == null, new == null);
                        const r = new orelse continue;
                        routes += 1;
                        // A walker off the floor steps onto it first, as the search has it.
                        const off = !open_px(plain, from, from.x, from.y);
                        var prev = if (off) r.points[0] else from;
                        for (r.slice()[@intFromBool(off)..]) |p| {
                            try testing.expect(sees_open(plain, from, prev, p));
                            prev = p;
                        }
                        try testing.expectEqual(goal, prev);
                        const ratio = route_length(from, r) * 100 / @max(1, route_length(from, old.?));
                        worst = @max(worst, ratio);
                    }
                }
            }
        }
    }
    // Door to door and pulled taut, no route here is more than a quarter longer than the
    // pixel search's shortest (121 percent at worst when written).
    try testing.expect(routes > 2000);
    try testing.expect(worst <= 125);
}
