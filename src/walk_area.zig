//! Walk areas (P60-05, D-282): a room's `walk area` polygons, in art pixels, say where the
//! floor is. A ground click with WALK goes to the point clicked when it is on the floor, or to
//! the nearest point on the floor's edge when it is not. The walk follows the mark graph to the
//! mark nearest that point with a clear straight line to it, then walks the line.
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
    if (on_floor(areas, x, y)) return .{ .x = @intCast(std.math.clamp(x, 0, image_mod.ART_WIDTH - 1)), .y = @intCast(std.math.clamp(y, 0, image_mod.ART_HEIGHT - 1)) };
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
                    if (cx < 0 or cy < 0 or cx >= image_mod.ART_WIDTH or cy >= image_mod.ART_HEIGHT) continue;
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
    if (areas.len == 0 or marks.len == 0) return null;
    const goal = nearest_floor(areas, x, y) orelse return null;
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
        if (!line_on_floor(areas, m.at, goal)) continue;
        if (d < clear_d or (d == clear_d and m.id < clear.?.id)) {
            clear_d = d;
            clear = m;
        }
    }
    const m = clear orelse return .{ .mark = any.id, .spot = null };
    const spot = spatial_mod.art_to_world(goal.x, goal.y);
    const mark_world = spatial_mod.art_to_world(m.at.x, m.at.y);
    if (spot.x == mark_world.x and spot.y == mark_world.y) return .{ .mark = m.id, .spot = null };
    const direct = if (from) |f| line_on_floor(areas, f, goal) else false;
    return .{ .mark = m.id, .spot = spot, .direct = direct };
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
