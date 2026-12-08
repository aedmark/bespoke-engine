//! Palette effects as the window draws them (P62-05, D-299). The facts say which second
//! palette is picked and which shades hold; this keeps the motion between them, a blend from
//! one palette to the next and a fade between rooms, counted in shown display frames on the
//! window's clock. Nothing here is saved: a window that has drawn nothing shows the facts'
//! palette at once, so a reloaded game opens on its end state.

const std = @import("std");
const EntityId = @import("../world.zig").EntityId;
const image_mod = @import("../image.zig");

/// The blend between the palette shown before and the one the facts pick now, by index into
/// `Art.palettes`; null is the base palette.
pub const Blend = struct {
    seen: bool = false,
    from: ?usize = null,
    to: ?usize = null,
    start: u64 = 0,
    over: u16 = 0,

    /// Follows the palette the facts pick at display frame `clock`. The first frame shows it at
    /// once; a change blends from the palette last picked over the `over` of the palette blended
    /// to, or, back to the base palette, of the one left.
    pub fn follow(self: *Blend, art: *const image_mod.Art, want: ?usize, clock: u64) void {
        if (!self.seen) {
            self.* = .{ .seen = true, .from = want, .to = want };
            return;
        }
        if (want == self.to) return;
        const over_of = if (want orelse self.to) |i| art.palettes[i].over else 0;
        self.* = .{ .seen = true, .from = self.to, .to = want, .start = clock, .over = over_of };
    }

    /// How far the blend has come at `clock`, 0 to `BLEND_ONE`. A clock that runs backwards (a
    /// host that resets it) ends the blend.
    pub fn progress(self: *const Blend, clock: u64) u16 {
        if (self.over == 0 or clock < self.start) return image_mod.BLEND_ONE;
        const t = clock - self.start;
        if (t >= self.over) return image_mod.BLEND_ONE;
        return @intCast(t * image_mod.BLEND_ONE / self.over);
    }

    pub fn effects(self: *const Blend, art: *const image_mod.Art, clock: u64, shaded: u64) image_mod.Effects {
        return .{
            .from = if (self.from) |i| &art.palettes[i] else null,
            .to = if (self.to) |i| &art.palettes[i] else null,
            .blend = self.progress(clock),
            .shaded = shaded,
        };
    }
};

/// The palette `Palette` facts pick: the first declared of those named, or null.
pub fn picked_palette(art: *const image_mod.Art, on: []const EntityId) ?usize {
    var best: ?usize = null;
    for (on) |name| if (art.palette_index(name)) |i| {
        if (best == null or i < best.?) best = i;
    };
    return best;
}

/// One bit per `Art.shades` index for each shade a `Shaded` fact names.
pub fn shaded_mask(art: *const image_mod.Art, on: []const EntityId) u64 {
    var mask: u64 = 0;
    for (on) |name| if (art.shade_index(name)) |i| {
        if (i < 64) mask |= @as(u64, 1) << @intCast(i);
    };
    return mask;
}

/// The stage's fade between rooms: the first half of `frames` darkens the room left, as last
/// drawn, to black; the second half brings the new room up from black.
pub const Fade = struct {
    scene: EntityId = .none,
    start: u64 = 0,
    frames: u16 = 0,
    /// Fade-out frames already applied to the canvas, which keeps the room left.
    applied: u64 = 0,

    pub const Phase = union(enum) {
        none,
        /// Multiply the canvas by `num / den`: the step from the level applied to the next.
        out: struct { num: u64, den: u64 },
        /// Draw the room, then multiply the stage by `num / den`.
        in: struct { num: u64, den: u64 },
    };

    /// Notes the frame's room at `clock`; a change from one room to another starts a fade.
    pub fn follow(self: *Fade, scene: EntityId, frames: u16, clock: u64) void {
        if (scene == self.scene) return;
        const had = self.scene != .none;
        self.scene = scene;
        if (!had or frames < 2) return;
        self.* = .{ .scene = scene, .start = clock, .frames = frames };
    }

    /// What the frame at `clock` does. Fading out, it records the step it returns.
    pub fn phase(self: *Fade, clock: u64) Phase {
        if (self.frames == 0 or clock < self.start) return .none;
        const half: u64 = self.frames / 2;
        const t = clock - self.start;
        if (t < half) {
            const e = t + 1;
            const step: Phase = .{ .out = .{ .num = half - e, .den = half - self.applied } };
            self.applied = e;
            return step;
        }
        const rest: u64 = self.frames - half;
        const k = t - half + 1;
        if (k >= rest) {
            self.frames = 0;
            return .none;
        }
        return .{ .in = .{ .num = k, .den = rest } };
    }
};

/// Multiplies the RGB of `rows` rows of a `width`-pixel RGBA canvas by `num / den`.
pub fn darken(pixels: []u8, width: usize, rows: usize, num: u64, den: u64) void {
    if (den == 0 or num >= den) return;
    const end = @min(pixels.len, width * rows * 4);
    var i: usize = 0;
    while (i + 3 < end) : (i += 4) {
        inline for (0..3) |c| pixels[i + c] = @intCast(@as(u64, pixels[i + c]) * num / den);
    }
}

/// Moves the top `rows` rows of a `width`-pixel RGBA canvas by (`dx`, `dy`) pixels, for a
/// screen shake (D-310), and paints the edge it uncovers black. The caller draws the window's
/// furniture afterwards, so only the stage moves.
pub fn shift(pixels: []u8, width: usize, rows: usize, dx: i32, dy: i32) void {
    if (dx == 0 and dy == 0) return;
    const h: i32 = @intCast(@min(rows, pixels.len / (width * 4)));
    const w: i32 = @intCast(width);
    if (@abs(dx) >= w or @abs(dy) >= h) {
        @memset(pixels[0..@as(usize, @intCast(h)) * width * 4], 0);
        return;
    }
    const stride = width * 4;
    // Rows move one at a time, in the order that never reads a row already written.
    var k: i32 = 0;
    while (k < h) : (k += 1) {
        const y: i32 = if (dy > 0) h - 1 - k else k;
        const row = pixels[@as(usize, @intCast(y)) * stride ..][0..stride];
        const from = y - dy;
        if (from < 0 or from >= h) {
            @memset(row, 0);
            continue;
        }
        const src_row = pixels[@as(usize, @intCast(from)) * stride ..][0..stride];
        const n: usize = @intCast((w - @as(i32, @intCast(@abs(dx)))) * 4);
        const gap: usize = @intCast(@abs(dx) * 4);
        if (dx >= 0) {
            std.mem.copyBackwards(u8, row[gap..][0..n], src_row[0..n]);
            @memset(row[0..gap], 0);
        } else {
            std.mem.copyForwards(u8, row[0..n], src_row[gap..][0..n]);
            @memset(row[n..], 0);
        }
    }
    // Black is opaque.
    var i: usize = 3;
    while (i < @as(usize, @intCast(h)) * stride) : (i += 4) pixels[i] = 255;
}

test "D-310: a shift moves the stage and blacks the edge it uncovers" {
    // A 3x3 canvas whose red channel numbers each pixel.
    var px: [3 * 3 * 4]u8 = undefined;
    for (0..9) |k| px[k * 4 ..][0..4].* = .{ @intCast(k + 1), 0, 0, 255 };
    shift(&px, 3, 3, 1, 1);
    const red = struct {
        fn at(p: []const u8, x: usize, y: usize) u8 {
            return p[(y * 3 + x) * 4];
        }
    }.at;
    try std.testing.expectEqual(@as(u8, 0), red(&px, 0, 0));
    try std.testing.expectEqual(@as(u8, 0), red(&px, 2, 0));
    try std.testing.expectEqual(@as(u8, 0), red(&px, 0, 2));
    try std.testing.expectEqual(@as(u8, 1), red(&px, 1, 1));
    try std.testing.expectEqual(@as(u8, 5), red(&px, 2, 2));
    try std.testing.expectEqual(@as(u8, 255), px[3]);
    shift(&px, 3, 3, -1, -1);
    try std.testing.expectEqual(@as(u8, 1), red(&px, 0, 0));
    try std.testing.expectEqual(@as(u8, 0), red(&px, 2, 2));
}

test "D-299: a blend shows the facts' first palette at once, then blends each change over its time" {
    const t = std.testing;
    const sky = image_mod.Colour{ .r = 100, .g = 160, .b = 240 };
    const art = image_mod.Art{ .palettes = &.{
        .{ .name = EntityId.from_int(4), .over = 100, .recolours = &.{.{ .from = sky, .to = sky }} },
        .{ .name = EntityId.from_int(5), .over = 0, .recolours = &.{.{ .from = sky, .to = sky }} },
    } };
    try t.expectEqual(@as(?usize, 0), picked_palette(&art, &.{ EntityId.from_int(5), EntityId.from_int(4) }));
    try t.expect(picked_palette(&art, &.{EntityId.from_int(9)}) == null);
    var b = Blend{};
    // A reloaded game shows dusk at once.
    b.follow(&art, 0, 500);
    try t.expectEqual(image_mod.BLEND_ONE, b.progress(500));
    try t.expectEqual(@as(?usize, 0), b.from);
    try t.expectEqual(@as(?usize, 0), b.to);
    // Back to the base palette blends over the palette left's 100 frames.
    b.follow(&art, null, 1000);
    try t.expectEqual(@as(u16, 0), b.progress(1000));
    try t.expectEqual(image_mod.BLEND_ONE / 2, b.progress(1050));
    try t.expectEqual(image_mod.BLEND_ONE, b.progress(1100));
    try t.expectEqual(@as(?usize, 0), b.from);
    // A palette with `over 0` is at once.
    b.follow(&art, 1, 2000);
    try t.expectEqual(image_mod.BLEND_ONE, b.progress(2000));
}

test "D-299: a fade darkens the room left to black, then brings the new room up" {
    const t = std.testing;
    var f = Fade{};
    const a = EntityId.from_int(3);
    const b = EntityId.from_int(4);
    // The first room seen starts no fade.
    f.follow(a, 8, 10);
    try t.expectEqual(Fade.Phase.none, f.phase(10));
    f.follow(b, 8, 100);
    // Out over 4 frames: 3/4, then 2/3 (to 2/4), 1/2 (to 1/4), 0 (black).
    var px = [_]u8{ 200, 100, 40, 255 };
    const levels = [_]u8{ 150, 100, 50, 0 };
    for (levels, 0..) |want, k| {
        const step = f.phase(100 + k).out;
        darken(&px, 1, 1, step.num, step.den);
        try t.expectEqual(want, px[0]);
    }
    try t.expectEqual(@as(u8, 255), px[3]);
    // In over 4 frames: 1/4, 2/4, 3/4, then the room as drawn.
    try t.expectEqual(Fade.Phase{ .in = .{ .num = 1, .den = 4 } }, f.phase(104));
    try t.expectEqual(Fade.Phase{ .in = .{ .num = 3, .den = 4 } }, f.phase(106));
    try t.expectEqual(Fade.Phase.none, f.phase(107));
    try t.expectEqual(Fade.Phase.none, f.phase(200));
    // A script with no fade cuts.
    f.follow(a, 0, 300);
    try t.expectEqual(Fade.Phase.none, f.phase(300));
}
