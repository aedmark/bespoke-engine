//! Layer images (P60-02, D-279): a scene's second 320x180 image whose colours mean something
//! instead of being drawn. Room lines map each colour: `behind` gives walk-behind depth (drawn by
//! the renderer), `trigger` fires `Steps(Walker, Prop)` when a walker's feet enter it, and
//! `no-go` keeps walkways from crossing it (applied by the compiler when it builds the graph).
//!
//! Triggers are read here, once per tick, from each walker's world position, never from the
//! display's interpolated one, so a save, a rewind, and a replay see the same entries. The prop
//! a walker stands in is kept as one bookkeeping fact on the walker (D-164), so a restored world
//! does not fire a cue for an entry it already made.
const std = @import("std");
const world_mod = @import("world.zig");
const spatial_mod = @import("spatial.zig");
const image_mod = @import("image.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;
const SpatialSystem = spatial_mod.SpatialSystem;
const Point2D = spatial_mod.Point2D;

/// `#SteppedIn(Walker, Prop)`: the trigger prop under the walker's feet. A property, so it
/// holds one prop at a time.
pub const STEPPED_IN_RELATION = "#SteppedIn";
/// The cue a walker fires on entering a trigger colour.
pub const STEPS_CUE = "Steps";
/// The most entries one tick reports.
pub const MAX_STEPS: usize = 64;

pub const Entry = struct { walker: EntityId, prop: EntityId };

/// Updates every walker's `#SteppedIn` fact from the trigger colour under its feet and returns
/// the entries made this tick, in entity order so cues fire in the same order every run. A
/// program without a trigger never interned the relation, so this does nothing for it.
pub fn step(world: *World, spatial: *SpatialSystem, art: *const image_mod.Art, out: []Entry) !usize {
    const rel = world.lookup_relation(STEPPED_IN_RELATION) orelse return 0;
    var walkers: [MAX_STEPS]EntityId = undefined;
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
    var made: usize = 0;
    for (walkers[0..n]) |walker| {
        const agent = spatial.agents.get(walker) orelse continue;
        const prop = trigger_under(spatial, art, agent.current_wp, agent.pos);
        const held: EntityId = if (world.find_first(walker, rel, null)) |fact| EntityId.from_int(fact.object_or_value) else .none;
        if (prop == held) continue;
        if (held != .none) _ = world.forget(walker, rel, null);
        if (prop == .none) continue;
        try world.remember(walker, rel, prop.to_int(), 0);
        if (made < out.len) {
            out[made] = .{ .walker = walker, .prop = prop };
            made += 1;
        }
    }
    return made;
}

/// The trigger prop under world point `pos` in the room of waypoint `wp`, or none.
fn trigger_under(spatial: *const SpatialSystem, art: *const image_mod.Art, wp: spatial_mod.WaypointId, pos: Point2D) EntityId {
    const here = spatial.graph.get_waypoint(wp) orelse return .none;
    const layer = art.layer_for(here.room) orelse return .none;
    const px = spatial_mod.world_to_art(pos);
    const rule = layer.rule_at(art, px.x, px.y) orelse return .none;
    return if (rule.kind == .trigger) rule.prop else .none;
}

/// Whether the straight line between world points `a` and `b`, as drawn on the art, passes over
/// a pixel of `image` in one of `colours`. The compiler leaves such a walkway out (D-279). The
/// line is stepped one art pixel at a time with integer arithmetic, endpoints included.
pub fn line_crosses(image: *const image_mod.Image, colours: []const image_mod.Colour, a: Point2D, b: Point2D) bool {
    if (colours.len == 0) return false;
    const pa = spatial_mod.world_to_art(a);
    const pb = spatial_mod.world_to_art(b);
    var x: i32 = @intCast(pa.x);
    var y: i32 = @intCast(pa.y);
    const x1: i32 = @intCast(pb.x);
    const y1: i32 = @intCast(pb.y);
    const dx: i32 = @intCast(@abs(x1 - x));
    const dy: i32 = -@as(i32, @intCast(@abs(y1 - y)));
    const sx: i32 = if (x < x1) 1 else -1;
    const sy: i32 = if (y < y1) 1 else -1;
    var err = dx + dy;
    while (true) {
        const p = image.pixels[@as(usize, @intCast(y)) * image.width + @as(usize, @intCast(x))];
        if (p.a != 0) for (colours) |c| {
            if (c.r == p.r and c.g == p.g and c.b == p.b) return true;
        };
        if (x == x1 and y == y1) return false;
        const e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            x += sx;
        }
        if (e2 <= dx) {
            err += dx;
            y += sy;
        }
    }
}

fn blank_layer(allocator: std.mem.Allocator) ![]image_mod.Pixel {
    const pixels = try allocator.alloc(image_mod.Pixel, @as(usize, image_mod.ART_WIDTH) * image_mod.ART_HEIGHT);
    @memset(pixels, .{ .r = 0, .g = 0, .b = 0, .a = 0 });
    return pixels;
}

test "D-279: a line crosses a no-go colour only where it passes over one" {
    const pixels = try blank_layer(std.testing.allocator);
    defer std.testing.allocator.free(pixels);
    // A wall of red down column 160, rows 0 to 99.
    for (0..100) |y| pixels[y * image_mod.ART_WIDTH + 160] = .{ .r = 200, .g = 0, .b = 0, .a = 255 };
    const img = image_mod.Image{ .name = "L", .width = 320, .height = 180, .frame_width = 320, .frame_height = 180, .pixels = pixels };
    const red = [_]image_mod.Colour{.{ .r = 200, .g = 0, .b = 0 }};
    const above_l = spatial_mod.art_to_world(100, 50);
    const above_r = spatial_mod.art_to_world(220, 50);
    const below_l = spatial_mod.art_to_world(100, 150);
    const below_r = spatial_mod.art_to_world(220, 150);
    try std.testing.expect(line_crosses(&img, &red, above_l, above_r));
    try std.testing.expect(!line_crosses(&img, &red, below_l, below_r));
    // Another colour is not no-go.
    try std.testing.expect(!line_crosses(&img, &.{.{ .r = 1, .g = 2, .b = 3 }}, above_l, above_r));
}
