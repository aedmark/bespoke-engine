//! Pixel art in the package (P46-01, D-151, D-152, D-166, D-182).
//!
//! A game carries any number of images: sprite sheets and backdrops. Every pixel is full colour
//! with binary alpha, opaque or fully transparent, and a transparent pixel is stored as all
//! zeroes so equal art compares equal (D-166). A script's `palette:` is a style rule the
//! compiler checks; it never reaches the package. The package stores each image as a QOI
//! stream (`qoi.zig`, D-182) and loads it back to these pixels. Art is drawn at 320x180 and scaled
//! 4x to the 1280x720 frame (D-097), so a frame (one cell of a sheet, or a whole backdrop) is at
//! most 320x180. A sheet is a grid of equal frames read left to right, then top to bottom.
//!
//! Art is presentation data. It is never written to the World, never saved in `.sav`, and never
//! rewound, so it cannot change a replay (D-151). Names are plain text for the same reason:
//! interning them would add entities to the fact table that no rule can use. The one exception
//! is a layer's trigger colours (D-279): the host reads them against world positions on the tick
//! clock, and the fact it writes follows from the world and the package alone, so a replay still
//! matches.
//!
//! Every value here may come from a package file, which is untrusted input. `Art.validate` is the
//! one gate: the package loader and `Art.dupe` both pass through it, so a renderer can index a
//! sheet with `frame_pixel` without checking again.
const std = @import("std");
const EntityId = @import("world.zig").EntityId;
const height_mod = @import("height.zig");

/// The art resolution (D-152). A frame never exceeds it.
pub const ART_WIDTH: u16 = 320;
pub const ART_HEIGHT: u16 = 180;
/// The widest a room may be, in art pixels (P64-02, D-308): its backdrop is 320 to this wide
/// and 180 high, and the camera shows 320 of it at once.
pub const MAX_ROOM_WIDTH: u16 = 1280;
/// Whole-number scale from art pixels to the 1280x720 frame (D-097, D-152).
pub const SCALE: u16 = 4;
/// The most colours a script's `palette:` may declare (D-182). Art without a palette has no
/// colour limit.
pub const MAX_COLOURS: usize = 256;
/// Upper bounds a well-formed package never reaches (D-153, D-182). They keep a corrupt count
/// or size from asking for memory before the bytes behind it are read; the total keeps a game's
/// decoded art within 8 MiB, half the browser heap (D-071), so the rest has room.
pub const MAX_IMAGES: usize = 1024;
pub const MAX_SHEET_SIDE: u16 = 2048;
pub const MAX_SHEET_PIXELS: usize = 1024 * 1024;
pub const MAX_ART_PIXELS: usize = 2 * 1024 * 1024;
pub const MAX_NAME: usize = 64;

pub const Error = error{
    InvalidImagePalette,
    InvalidImageCount,
    InvalidImageName,
    InvalidImageSize,
    InvalidImageIndex,
    InvalidImagePixel,
    InvalidImageData,
    InvalidImageBinding,
};

/// A palette colour, as a script declares one.
pub const Colour = struct { r: u8, g: u8, b: u8 };

/// One art pixel. Alpha is 0 or 255 (D-166).
pub const Pixel = extern struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8,

    pub fn opaque_colour(c: Colour) Pixel {
        return .{ .r = c.r, .g = c.g, .b = c.b, .a = 255 };
    }
};

/// The pixel drawn as nothing; every transparent pixel is stored this way.
pub const TRANSPARENT = Pixel{ .r = 0, .g = 0, .b = 0, .a = 0 };

/// Pixels from palette indices, index 0 transparent: art built in code, such as a test's or a
/// proof's, is often easiest to write this way (D-166 keeps palettes as a style).
pub fn from_indices(comptime palette: []const Colour, comptime indices: []const u8) [indices.len]Pixel {
    var out: [indices.len]Pixel = undefined;
    for (indices, &out) |index, *p| p.* = if (index == 0) TRANSPARENT else Pixel.opaque_colour(palette[index]);
    return out;
}

/// One image. `pixels` holds `width * height` pixels, row by row.
pub const Image = struct {
    name: []const u8,
    width: u16,
    height: u16,
    frame_width: u16,
    frame_height: u16,
    pixels: []const Pixel,

    pub fn columns(self: Image) u32 {
        return self.width / self.frame_width;
    }

    pub fn frame_count(self: Image) u32 {
        return self.columns() * (self.height / self.frame_height);
    }

    /// The pixel at (x, y) inside `frame`. The caller keeps x and y inside the frame
    /// and `frame` below `frame_count`; a validated image then never reads past `pixels`.
    pub fn frame_pixel(self: Image, frame: u32, x: u16, y: u16) Pixel {
        std.debug.assert(frame < self.frame_count() and x < self.frame_width and y < self.frame_height);
        const left = (frame % self.columns()) * self.frame_width;
        const top = (frame / self.columns()) * self.frame_height;
        return self.pixels[(top + y) * @as(usize, self.width) + left + x];
    }

    /// Checks one image. The order is the order a loader meets the fields in, so a package
    /// reports the first thing wrong with it.
    pub fn validate(self: Image) Error!void {
        try validate_name(self.name);
        try validate_size(self.width, self.height, self.frame_width, self.frame_height);
        if (self.pixels.len != @as(usize, self.width) * self.height) return Error.InvalidImageSize;
        try validate_pixels(self.pixels);
    }
};

/// Names are printable ASCII so a diagnostic or the inspector can show one from an untrusted
/// package without escaping it.
pub fn validate_name(name: []const u8) Error!void {
    if (name.len == 0 or name.len > MAX_NAME) return Error.InvalidImageName;
    for (name) |c| if (c < 0x20 or c > 0x7e) return Error.InvalidImageName;
}

/// A frame fits the art resolution and tiles the sheet exactly; the sheet stays inside the
/// side and pixel limits, so `width * height` bytes is a bounded read.
pub fn validate_size(width: u16, height: u16, frame_width: u16, frame_height: u16) Error!void {
    if (frame_width == 0 or frame_height == 0) return Error.InvalidImageSize;
    // A frame fits the widest room (D-308); an older reader's 320 refuses a wide backdrop.
    if (frame_width > MAX_ROOM_WIDTH or frame_height > ART_HEIGHT) return Error.InvalidImageSize;
    if (width == 0 or height == 0 or width > MAX_SHEET_SIDE or height > MAX_SHEET_SIDE) return Error.InvalidImageSize;
    if (@as(usize, width) * height > MAX_SHEET_PIXELS) return Error.InvalidImageSize;
    if (width % frame_width != 0 or height % frame_height != 0) return Error.InvalidImageSize;
}

/// Indexed art from a package older than version 34: index 0 is transparent, and every index
/// is inside the palette that came with it.
pub fn validate_indices(pixels: []const u8, colour_count: usize) Error!void {
    for (pixels) |index| if (index >= colour_count) return Error.InvalidImageIndex;
}

/// Alpha is 0 or 255, and a transparent pixel is all zeroes, so a renderer can test alpha
/// alone and two equal images hold equal bytes.
pub fn validate_pixels(pixels: []const Pixel) Error!void {
    for (pixels) |p| {
        if (p.a == 255) continue;
        if (!std.meta.eql(p, TRANSPARENT)) return Error.InvalidImagePixel;
    }
}

/// What a sprite is doing, which picks its animation (P46-03, D-155). A person walking takes the
/// walk for the direction of the mark it is heading to; one standing takes the stand loop for
/// the way it faces (P60-04, D-281); one standing while its line shows takes the talk loop for
/// the way it faces (P62-04, D-298); everything else idles. The first five are the 1.0 loops,
/// written in the sprite and look sections; the walks and stands after them ride in the `DIRS`
/// section, and the talk loops in the `TALK` section.
pub const Anim = enum(u8) {
    idle,
    walk_up,
    walk_down,
    walk_left,
    walk_right,
    walk_up_left,
    walk_up_right,
    walk_down_left,
    walk_down_right,
    stand_up,
    stand_down,
    stand_left,
    stand_right,
    stand_up_left,
    stand_up_right,
    stand_down_left,
    stand_down_right,
    talk,
    talk_up,
    talk_down,
    talk_left,
    talk_right,
    talk_up_left,
    talk_up_right,
    talk_down_left,
    talk_down_right,

    pub fn fromInt(raw: u8) ?Anim {
        return if (raw < ANIM_COUNT) @fromBackingInt(@intCast(raw)) else null;
    }

    /// The walk toward `dir`.
    pub fn walk(dir: Direction) Anim {
        return @fromBackingInt(@intCast(@backingInt(Anim.walk_up) + @as(u8, @backingInt(dir))));
    }

    /// The stand loop facing `dir`.
    pub fn stand(dir: Direction) Anim {
        return @fromBackingInt(@intCast(@backingInt(Anim.stand_up) + @as(u8, @backingInt(dir))));
    }

    /// The talk loop facing `dir`.
    pub fn talking(dir: Direction) Anim {
        return @fromBackingInt(@intCast(@backingInt(Anim.talk_up) + @as(u8, @backingInt(dir))));
    }

    /// The script's words for this loop, as `idle`, `walk up-left`, or `stand down`.
    pub fn words(self: Anim) []const u8 {
        return switch (self) {
            .idle => "idle",
            inline else => |a| comptime blk: {
                const tag = @tagName(a);
                var out: [tag.len]u8 = undefined;
                for (tag, 0..) |ch, k| out[k] = if (ch == '_') (if (k == std.mem.indexOfScalar(u8, tag, '_').?) ' ' else '-') else ch;
                const final = out;
                break :blk &final;
            },
        };
    }
};
pub const ANIM_COUNT = @typeInfo(Anim).@"enum".field_names.len;
/// The loops a 1.0 sprite or look section holds; later ones are in `DIRS` (D-281).
pub const LEGACY_ANIM_COUNT: usize = 5;
/// The end of the loops `DIRS` holds; the talk loops from here on ride in `TALK` (D-298), so a
/// 1.6 reader, which refuses a `DIRS` mirror bit it does not know, never sees one.
pub const DIRS_ANIM_END: usize = @backingInt(Anim.talk);
/// One bit per `Anim`: the loops drawn flipped left to right (D-281).
pub const MirrorSet = u32;
/// The mirror bits `DIRS` carries, and the ones `TALK` carries.
pub const DIRS_MIRRORS: MirrorSet = (@as(MirrorSet, 1) << DIRS_ANIM_END) - 1;
pub const TALK_MIRRORS: MirrorSet = ((@as(MirrorSet, 1) << ANIM_COUNT) - 1) & ~DIRS_MIRRORS;
comptime {
    if (ANIM_COUNT > @bitSizeOf(MirrorSet)) @compileError("one mirror bit per loop");
}

/// The eight ways a person can face or walk (P60-04, D-281), in the order of the walk and stand
/// loops. The first four match the 1.0 walks.
pub const Direction = enum(u3) {
    up,
    down,
    left,
    right,
    up_left,
    up_right,
    down_left,
    down_right,

    /// The entity names a `Faces(Actor, Direction)` fact uses.
    pub fn entity_name(self: Direction) []const u8 {
        return switch (self) {
            .up => "Up",
            .down => "Down",
            .left => "Left",
            .right => "Right",
            .up_left => "UpLeft",
            .up_right => "UpRight",
            .down_left => "DownLeft",
            .down_right => "DownRight",
        };
    }

    pub fn from_entity_name(name: []const u8) ?Direction {
        inline for (@typeInfo(Direction).@"enum".field_names) |field| {
            const d = @field(Direction, field);
            if (std.mem.eql(u8, name, d.entity_name())) return d;
        }
        return null;
    }

    /// The left or right half of a diagonal, or the direction itself.
    pub fn horizontal(self: Direction) Direction {
        return switch (self) {
            .up_left, .down_left => .left,
            .up_right, .down_right => .right,
            else => self,
        };
    }

    /// The direction from one point toward another, in world units, as the four 1.0 walks pick
    /// it (D-155): the larger axis, horizontal on a tie. World y grows down the screen.
    pub fn four_way(dx: i32, dy: i32) ?Direction {
        if (dx == 0 and dy == 0) return null;
        if (@abs(dx) >= @abs(dy)) return if (dx < 0) .left else .right;
        return if (dy < 0) .up else .down;
    }

    /// The direction from one point toward another in eight ways (D-281). A world unit is 4.5
    /// art pixels across and 3 down, so the distances are compared as drawn (3:2); a heading
    /// within about 22 degrees of a diagonal is that diagonal, and anything else is its
    /// four-way direction. Whole numbers only, so every host picks the same loop.
    pub fn eight_way(dx: i32, dy: i32) ?Direction {
        const four = four_way(dx, dy) orelse return null;
        const ax: i64 = @as(i64, @abs(dx)) * 3;
        const ay: i64 = @as(i64, @abs(dy)) * 2;
        const lo = @min(ax, ay);
        const hi = @max(ax, ay);
        // tan(22.5 degrees) is about 0.414; 2/5 keeps the test in whole numbers.
        if (lo * 5 < hi * 2) return four;
        if (dy < 0) return if (dx < 0) .up_left else .up_right;
        return if (dx < 0) .down_left else .down_right;
    }
};

/// How a person stands or moves in a frame, which picks its loop (D-281): walking toward
/// `walk` (with `walk4`, its four-way direction, as the fallback), or standing facing `face`,
/// talking when `talk` is set (D-298). The host sets `talk`; it never enters the world.
pub const Pose = struct {
    walk: ?Direction = null,
    walk4: ?Direction = null,
    face: ?Direction = null,
    talk: bool = false,
};

/// The loop a pose shows and whether it is drawn flipped. A walk falls back to its four-way
/// walk, then to idle, and wins over talking (D-298); a talk falls back from a diagonal to its
/// left or right half, then to the plain `talk`, then to the stand loops; a stand falls back
/// from a diagonal to its left or right half, then to idle; no idle shows frame 0 (`frame_in`).
pub const Pick = struct { anim: Anim, mirror: bool };

pub fn pick(animations: [ANIM_COUNT][]const Step, mirror: MirrorSet, pose: Pose) Pick {
    var tries: [5]?Anim = @splat(null);
    if (pose.walk) |w| {
        tries[0] = Anim.walk(w);
        if (pose.walk4) |w4| tries[1] = Anim.walk(w4);
    } else if (pose.face) |f| {
        if (pose.talk) tries[0..3].* = .{ Anim.talking(f), Anim.talking(f.horizontal()), .talk };
        tries[3..5].* = .{ Anim.stand(f), Anim.stand(f.horizontal()) };
    } else if (pose.talk) {
        tries[0] = .talk;
    }
    for (tries) |t| {
        const a = t orelse continue;
        if (animations[@backingInt(a)].len > 0) return .{ .anim = a, .mirror = mirror & bit(a) != 0 };
    }
    return .{ .anim = .idle, .mirror = mirror & bit(.idle) != 0 };
}

pub fn bit(a: Anim) MirrorSet {
    return @as(MirrorSet, 1) << @intCast(@backingInt(a));
}
/// Upper bounds a well-formed package never reaches (D-155).
pub const MAX_STEPS: usize = 64;
pub const MAX_DURATION: u16 = 600;
pub const MAX_BINDINGS: usize = 1024;
/// Colour cycling bounds (P49-01, D-190).
pub const MAX_CYCLES: usize = 64;
pub const DEFAULT_CYCLE_INTERVAL: u16 = 6;

/// One palette colour cycle (P49-01, D-190): `colours` rotate forward by one step every
/// `every` 60 Hz display frames.
pub const ColourCycle = struct {
    colours: []const Colour,
    every: u16 = DEFAULT_CYCLE_INTERVAL,

    pub fn step_at(self: ColourCycle, clock: u64) usize {
        std.debug.assert(self.colours.len >= 2 and self.every > 0);
        return @intCast((clock / self.every) % self.colours.len);
    }

    /// The colour drawn at display frame `clock` for pixels painted with `colours[index]`.
    pub fn colour_at(self: ColourCycle, index: usize, clock: u64) Colour {
        const k = self.step_at(clock);
        return self.colours[(index + self.colours.len - k) % self.colours.len];
    }
};

/// Per-frame RGB lookup built once before drawing a frame's art (P49-01, D-190). When no
/// cycle has stepped (`count == 0`), `remap` is a fast no-op.
pub const ColourMap = struct {
    pub const CAPACITY: usize = 512;
    const Entry = struct { key: u32 = 0, value: Pixel = TRANSPARENT };

    entries: [CAPACITY]Entry = @splat(.{}),
    count: usize = 0,

    fn pack(c: Colour) u32 {
        return (@as(u32, 0xff) << 24) | (@as(u32, c.r) << 16) | (@as(u32, c.g) << 8) | @as(u32, c.b);
    }

    fn slot_index(key: u32) usize {
        return @intCast((key *% 2654435761) & (CAPACITY - 1));
    }

    pub fn from_cycles(cycles: []const ColourCycle, clock: u64) ColourMap {
        var map = ColourMap{};
        for (cycles) |cycle| {
            if (cycle.colours.len < 2 or cycle.every == 0) continue;
            const k = cycle.step_at(clock);
            if (k == 0) continue;
            for (cycle.colours, 0..) |c, i| {
                const key = pack(c);
                var idx = slot_index(key);
                while (map.entries[idx].key != 0 and map.entries[idx].key != key) {
                    idx = (idx + 1) & (CAPACITY - 1);
                }
                if (map.entries[idx].key == 0) map.count += 1;
                map.entries[idx] = .{
                    .key = key,
                    .value = Pixel.opaque_colour(cycle.colours[(i + cycle.colours.len - k) % cycle.colours.len]),
                };
            }
        }
        return map;
    }

    /// The frame's whole colour map with palette effects (D-299): every colour a cycle, a
    /// palette in the blend, or a holding shade touches, drawn as `effect_colour` says.
    pub fn from_effects(art: *const Art, clock: u64, fx: Effects) ColourMap {
        var map = ColourMap{};
        for (art.cycles) |cycle| for (cycle.colours) |c| map.put_effect(art, c, clock, fx);
        if (fx.from) |p| for (p.recolours) |r| map.put_effect(art, r.from, clock, fx);
        if (fx.to) |p| for (p.recolours) |r| map.put_effect(art, r.from, clock, fx);
        for (art.shades, 0..) |shade, k| {
            if (k >= 64 or fx.shaded & (@as(u64, 1) << @intCast(k)) == 0) continue;
            // A shaded colour may be shown by a cycle from another of its colours; those are
            // already keys above.
            for (shade.colours) |c| map.put_effect(art, c, clock, fx);
        }
        return map;
    }

    fn put_effect(self: *ColourMap, art: *const Art, c: Colour, clock: u64, fx: Effects) void {
        const out = effect_colour(art, c, clock, fx);
        if (std.meta.eql(out, c)) return;
        const key = pack(c);
        var idx = slot_index(key);
        while (self.entries[idx].key != 0 and self.entries[idx].key != key) idx = (idx + 1) & (CAPACITY - 1);
        if (self.entries[idx].key == 0) {
            // A full map leaves the colour as painted rather than loop; 255 palette colours fit.
            if (self.count + 1 >= CAPACITY) return;
            self.count += 1;
        }
        self.entries[idx] = .{ .key = key, .value = Pixel.opaque_colour(out) };
    }

    pub fn remap(self: *const ColourMap, p: Pixel) Pixel {
        if (self.count == 0 or p.a == 0) return p;
        const key = (@as(u32, 0xff) << 24) | (@as(u32, p.r) << 16) | (@as(u32, p.g) << 8) | @as(u32, p.b);
        var idx = slot_index(key);
        while (self.entries[idx].key != 0) {
            if (self.entries[idx].key == key) return self.entries[idx].value;
            idx = (idx + 1) & (CAPACITY - 1);
        }
        return p;
    }
};

/// Palette effects (P62-05, D-299). A shade darkens a run of palette colours while a
/// `Shaded(<Name>)` fact holds; a second palette gives new colours for the base palette's codes
/// while `Palette(<Name>)` holds, blended in over `over` display frames; `fade` darkens the stage
/// out and in over that many frames when the room changes. The facts are the state a save keeps;
/// the blend and the fade are drawn only.
pub const MAX_SHADES: usize = 64;
/// `Shaded(<Shade>)` turns a shade on; `Palette(<Palette>)` picks a second palette. When several
/// `Palette` facts hold, the palette declared first wins.
pub const SHADED_RELATION = "Shaded";
pub const PALETTE_RELATION = "Palette";
pub const MAX_PALETTES: usize = 16;
/// The blend of `over` when a `palette <Name>:` line names none: one second.
pub const DEFAULT_PALETTE_OVER: u16 = 60;
/// A blend runs from 0 (the palette shown before) to `BLEND_ONE` (the one shown after).
pub const BLEND_ONE: u16 = 256;

pub const Shade = struct {
    name: EntityId,
    /// How bright the shaded colours are drawn, 0 (black) to 100 (as painted).
    percent: u8,
    colours: []const Colour,
};

/// One base palette colour and the colour a second palette draws it in.
pub const Recolour = struct { from: Colour, to: Colour };

pub const AltPalette = struct {
    name: EntityId,
    /// Display frames a change to or from this palette blends over; 0 is at once.
    over: u16 = DEFAULT_PALETTE_OVER,
    recolours: []const Recolour,

    pub fn colour_of(self: *const AltPalette, c: Colour) Colour {
        for (self.recolours) |r| if (std.meta.eql(r.from, c)) return r.to;
        return c;
    }
};

/// What a frame's palette effects are: the palette blending from and to (null is the base
/// palette), how far the blend has come, and which shades hold, one bit per `Art.shades` index.
pub const Effects = struct {
    from: ?*const AltPalette = null,
    to: ?*const AltPalette = null,
    blend: u16 = BLEND_ONE,
    shaded: u64 = 0,

    pub fn none(self: Effects) bool {
        return self.shaded == 0 and (self.to == null or self.blend == 0) and (self.from == null or self.blend >= BLEND_ONE);
    }
};

fn blend_channel(a: u8, b: u8, t: u16) u8 {
    return @intCast((@as(u32, a) * (BLEND_ONE - t) + @as(u32, b) * t) / BLEND_ONE);
}

/// The colour `c` is drawn in at display frame `clock` with `fx`: the colour its cycle shows
/// now, then that colour in the blended palettes, then darkened by each shade holding it.
/// Whole numbers only, so every host draws the same pixels.
pub fn effect_colour(art: *const Art, c: Colour, clock: u64, fx: Effects) Colour {
    var shown = c;
    for (art.cycles) |cycle| {
        if (cycle.colours.len < 2 or cycle.every == 0) continue;
        for (cycle.colours, 0..) |cc, i| if (std.meta.eql(cc, c)) {
            shown = cycle.colour_at(i, clock);
        };
    }
    const a = if (fx.from) |p| p.colour_of(shown) else shown;
    const b = if (fx.to) |p| p.colour_of(shown) else shown;
    const t = @min(fx.blend, BLEND_ONE);
    var out = Colour{ .r = blend_channel(a.r, b.r, t), .g = blend_channel(a.g, b.g, t), .b = blend_channel(a.b, b.b, t) };
    for (art.shades, 0..) |shade, k| {
        if (k >= 64 or fx.shaded & (@as(u64, 1) << @intCast(k)) == 0) continue;
        for (shade.colours) |sc| if (std.meta.eql(sc, shown)) {
            out = .{ .r = @intCast(@as(u32, out.r) * shade.percent / 100), .g = @intCast(@as(u32, out.g) * shade.percent / 100), .b = @intCast(@as(u32, out.b) * shade.percent / 100) };
        };
    }
    return out;
}

/// One step of an animation: a frame of the sheet and how many 60 Hz display frames it shows
/// (D-152 point 3).
pub const Step = struct { frame: u16, duration: u16 };

/// A scene drawn over a backdrop image instead of the neutral stage.
pub const Backdrop = struct { scene: EntityId, image: u16 };

/// A prop's clickable region on the art, in art pixels (P46-05, D-158): the window or door
/// painted on a backdrop, or the whole of a lamp. A click anywhere inside acts on the prop, the
/// hover outline is this rectangle, and a prop with an area and no sprite draws nothing of its
/// own, because the art already shows it.
pub const Area = struct {
    entity: EntityId,
    x: u16,
    y: u16,
    w: u16,
    h: u16,

    pub fn valid(self: Area) bool {
        return self.entity != .none and self.w > 0 and self.h > 0 and
            @as(u32, self.x) + self.w <= MAX_ROOM_WIDTH and @as(u32, self.y) + self.h <= ART_HEIGHT;
    }
};

/// A person or prop drawn from a sprite sheet. An empty animation falls back to idle, and an
/// empty idle shows frame 0.
pub const Sprite = struct {
    entity: EntityId,
    image: u16,
    animations: [ANIM_COUNT][]const Step = @splat(@as([]const Step, &.{})),
    /// The loops a `mirror` line declared, drawn flipped left to right (D-281).
    mirror: MirrorSet = 0,

    /// The frame to show for `anim` at display frame `clock`. The clock is the host's counter
    /// of shown frames; it never enters the world, so a replay draws the same frames when the
    /// host replays the same clock (D-152).
    pub fn frame_at(self: Sprite, anim: Anim, clock: u64) u16 {
        return frame_in(self.animations, anim, clock);
    }
};

/// The frame `animations` show for `anim` at display frame `clock`: the walk falls back to the
/// idle, and no idle shows frame 0. Shared by sprites and looks.
pub fn frame_in(animations: [ANIM_COUNT][]const Step, anim: Anim, clock: u64) u16 {
    var steps = animations[@backingInt(anim)];
    if (steps.len == 0) steps = animations[@backingInt(Anim.idle)];
    if (steps.len == 0) return 0;
    var total: u64 = 0;
    for (steps) |step| total += step.duration;
    var t = clock % total;
    for (steps) |step| {
        if (t < step.duration) return step.frame;
        t -= step.duration;
    }
    unreachable;
}

/// A named way of showing an image with its own animations (P48-11, D-181), so several looks
/// can share one sheet. A `Looks(Thing, Look)` fact picks one for a thing.
pub const Look = struct {
    name: []const u8,
    image: u16,
    animations: [ANIM_COUNT][]const Step = @splat(@as([]const Step, &.{})),
    mirror: MirrorSet = 0,

    pub fn frame_at(self: Look, anim: Anim, clock: u64) u16 {
        return frame_in(self.animations, anim, clock);
    }
};

/// A part drawn with its host at an offset in art pixels from the host's anchor (P48-11,
/// D-181); it follows the host's walking and heading and is clicked as the host.
pub const Part = struct {
    entity: EntityId,
    host: EntityId,
    dx: i16,
    dy: i16,
};

/// The furthest a part may sit from its host's anchor, in art pixels.
pub const MAX_PART_OFFSET: i16 = ART_WIDTH;

/// What one colour of a scene's layer image does (P60-02, D-279).
pub const LayerKind = enum(u8) {
    /// Backdrop pixels under this colour are drawn over anything whose feet stand above `y`:
    /// walk-behind depth.
    behind,
    /// A walker whose feet enter this colour fires `Steps(Walker, prop)` once per entry.
    trigger,
    /// Walkways whose line crosses this colour are not walked; the compiler leaves them out of
    /// the graph, so this rule never reaches a host's per-tick work.
    no_go,
};

/// One room line mapping a layer colour to its meaning (P60-02, D-279).
pub const LayerRule = struct {
    kind: LayerKind,
    colour: Colour,
    /// `behind`: the art row of the colour's baseline; feet above it are behind.
    y: u16 = 0,
    /// `trigger`: the prop the cue names.
    prop: EntityId = .none,
};

/// A scene's layer image and what its colours mean (P60-02, D-279). The image is one 320x180
/// frame laid over the backdrop and never drawn itself. Depth is presentation; triggers are
/// read on the tick clock from the walker's world position, so they are as deterministic as
/// any other fact the host writes.
pub const Layer = struct {
    scene: EntityId,
    image: u16,
    rules: []const LayerRule,

    /// The rule for the layer pixel at art (x, y), if its colour has one. A transparent pixel
    /// has none.
    pub fn rule_at(self: Layer, art: *const Art, x: u32, y: u32) ?LayerRule {
        const img = art.images[self.image];
        if (x >= img.width or y >= ART_HEIGHT) return null;
        const p = img.pixels[y * @as(usize, img.width) + x];
        if (p.a == 0) return null;
        for (self.rules) |rule| {
            if (rule.colour.r == p.r and rule.colour.g == p.g and rule.colour.b == p.b) return rule;
        }
        return null;
    }

    /// Whether the backdrop pixel at art (x, y) is in front of feet standing on art row `foot`.
    pub fn covers(self: Layer, art: *const Art, x: u32, y: u32, foot: i32) bool {
        const rule = self.rule_at(art, x, y) orelse return false;
        return rule.kind == .behind and @as(i32, rule.y) > foot;
    }

    pub fn has(self: Layer, kind: LayerKind) bool {
        for (self.rules) |rule| if (rule.kind == kind) return true;
        return false;
    }
};

/// The most colour lines one layer may map (D-279).
pub const MAX_LAYER_RULES: usize = 64;

/// The smallest and largest size a scaler may give, in percent (P60-03, D-280).
pub const MIN_SCALE: u16 = 10;
pub const MAX_SCALE: u16 = 400;

/// A scene's scaler (P60-03, D-280): a person whose feet stand on art row `far_y` is drawn at
/// `far_pct` percent, one on `near_y` at `near_pct`, sizes between in proportion, and rows past
/// either end keep that end's size. Presentation only: the world never sees it.
pub const Scaler = struct {
    scene: EntityId,
    far_y: u16,
    far_pct: u16,
    near_y: u16,
    near_pct: u16,

    /// The size, in percent, of feet standing on art row `row`. Integer arithmetic, so every
    /// host draws the same frame.
    pub fn percent_at(self: Scaler, row: i32) u16 {
        const fy: i32 = self.far_y;
        const ny: i32 = self.near_y;
        const lo = @min(fy, ny);
        const hi = @max(fy, ny);
        const r = std.math.clamp(row, lo, hi);
        const fp: i32 = self.far_pct;
        const np: i32 = self.near_pct;
        return @intCast(fp + @divTrunc((np - fp) * (r - fy), ny - fy));
    }

    pub fn valid(self: Scaler) bool {
        return self.scene != .none and self.far_y != self.near_y and
            self.far_y < ART_HEIGHT and self.near_y < ART_HEIGHT and
            self.far_pct >= MIN_SCALE and self.far_pct <= MAX_SCALE and
            self.near_pct >= MIN_SCALE and self.near_pct <= MAX_SCALE;
    }
};

/// The most corners one walk area may have, and the most walk areas one scene may have
/// (P60-05, D-282).
pub const MAX_WALK_POINTS: usize = 32;
pub const MAX_WALK_AREAS: usize = 8;

/// A pixel of the 320x180 art.
pub const ArtPoint = struct { x: u16, y: u16 };

/// Where a walk to a prop ends (P62-02, D-295): a room's `walk to <Prop> at <x> <y> [facing
/// <Direction>]` line, in art pixels. On a floor the walk ends on the point; without one, on the
/// mark nearest it. A walker that stops there faces `facing`, or toward the prop when null. One
/// per prop, as a prop has one area.
pub const WalkTo = struct {
    entity: EntityId,
    at: ArtPoint,
    facing: ?Direction = null,

    pub fn valid(self: WalkTo) bool {
        return self.entity != .none and self.at.x < MAX_ROOM_WIDTH and self.at.y < ART_HEIGHT;
    }
};

/// One `walk area` polygon of a scene (P60-05, D-282), its corners in art pixels in the order
/// written. A ground click maps to a point on the floor it encloses (`walk_area.zig`), and
/// walks route over it (D-287). A named area (P62-03, D-297) is shut while its entity carries an
/// `AreaShut` fact; `facing` turns whoever stands or walks in it, and `scale` sizes them there in
/// place of the room's scaler (its `scene` is the area's). `height` draws whoever stands in it
/// that many art pixels above the floor, or below it when negative (P64-03, D-309).
pub const WalkArea = struct {
    scene: EntityId,
    points: []const ArtPoint,
    name: EntityId = .none,
    facing: ?Direction = null,
    scale: ?Scaler = null,
    height: i16 = 0,

    pub fn valid(self: WalkArea) bool {
        if (self.scene == .none or self.points.len < 3 or self.points.len > MAX_WALK_POINTS) return false;
        if (self.height < height_mod.MIN_HEIGHT or self.height > height_mod.MAX_HEIGHT) return false;
        for (self.points) |p| if (p.x >= MAX_ROOM_WIDTH or p.y >= ART_HEIGHT) return false;
        if (self.scale) |sc| if (!sc.valid() or sc.scene != self.scene) return false;
        return true;
    }

    /// Whether the area carries a rule a package keeps in its `WKRL` section (D-297).
    pub fn ruled(self: WalkArea) bool {
        return self.name != .none or self.facing != null or self.scale != null;
    }
};

/// A game's images and what they are attached to. Empty for a game drawn by code.
pub const Art = struct {
    images: []const Image = &.{},
    backdrops: []const Backdrop = &.{},
    sprites: []const Sprite = &.{},
    areas: []const Area = &.{},
    looks: []const Look = &.{},
    parts: []const Part = &.{},
    cycles: []const ColourCycle = &.{},
    /// Scenes' layer images (P60-02, D-279).
    layers: []const Layer = &.{},
    /// Scenes' scalers (P60-03, D-280).
    scalers: []const Scaler = &.{},
    /// Scenes' walk areas (P60-05, D-282).
    walk_areas: []const WalkArea = &.{},
    /// Props' walk-to points (P62-02, D-295).
    walk_tos: []const WalkTo = &.{},
    /// Shades and second palettes (P62-05, D-299).
    shades: []const Shade = &.{},
    palettes: []const AltPalette = &.{},
    /// Display frames a room change fades the stage out and in over; 0 cuts (D-299).
    fade: u16 = 0,

    pub fn is_empty(self: Art) bool {
        return self.images.len == 0 and self.areas.len == 0 and self.looks.len == 0 and self.parts.len == 0 and self.cycles.len == 0 and self.walk_areas.len == 0 and self.walk_tos.len == 0 and self.shades.len == 0 and self.palettes.len == 0 and self.fade == 0;
    }

    pub fn palette_index(self: *const Art, name: EntityId) ?usize {
        for (self.palettes, 0..) |p, i| if (p.name == name) return i;
        return null;
    }

    pub fn shade_index(self: *const Art, name: EntityId) ?usize {
        for (self.shades, 0..) |sh, i| if (sh.name == name) return i;
        return null;
    }

    pub fn walk_to_for(self: *const Art, entity: EntityId) ?WalkTo {
        for (self.walk_tos) |w| if (w.entity == entity) return w;
        return null;
    }

    /// The art pixel a walk to `entity` aims at (D-158, D-295): its walk-to point, else the foot
    /// of its area; null when it has neither, so the caller uses the prop's spot.
    pub fn reach_point(self: *const Art, entity: EntityId) ?ArtPoint {
        if (self.walk_to_for(entity)) |w| return w.at;
        const a = self.area_for(entity) orelse return null;
        return .{ .x = a.x + a.w / 2, .y = @min(a.y + a.h, ART_HEIGHT - 1) };
    }

    pub fn layer_for(self: *const Art, scene: EntityId) ?*const Layer {
        for (self.layers) |*l| if (l.scene == scene) return l;
        return null;
    }

    pub fn scaler_for(self: *const Art, scene: EntityId) ?Scaler {
        for (self.scalers) |sc| if (sc.scene == scene) return sc;
        return null;
    }

    pub fn look_named(self: *const Art, name: []const u8) ?*const Look {
        for (self.looks) |*look| if (std.mem.eql(u8, look.name, name)) return look;
        return null;
    }

    pub fn part_for(self: *const Art, entity: EntityId) ?Part {
        for (self.parts) |part| if (part.entity == entity) return part;
        return null;
    }

    pub fn area_for(self: *const Art, entity: EntityId) ?Area {
        for (self.areas) |a| if (a.entity == entity) return a;
        return null;
    }

    pub fn find(self: *const Art, name: []const u8) ?*const Image {
        for (self.images) |*image| if (std.mem.eql(u8, image.name, name)) return image;
        return null;
    }

    /// How wide `scene` is, in art pixels (D-308): its backdrop's width, or one screen.
    pub fn room_width(self: *const Art, scene: EntityId) u16 {
        const b = self.backdrop_for(scene) orelse return ART_WIDTH;
        return b.width;
    }

    pub fn backdrop_for(self: *const Art, scene: EntityId) ?*const Image {
        for (self.backdrops) |b| if (b.scene == scene) return &self.images[b.image];
        return null;
    }

    pub fn sprite_for(self: *const Art, entity: EntityId) ?*const Sprite {
        for (self.sprites) |*sprite| if (sprite.entity == entity) return sprite;
        return null;
    }

    pub fn validate(self: Art) Error!void {
        if (self.images.len > MAX_IMAGES) return Error.InvalidImageCount;
        var total: usize = 0;
        for (self.images, 0..) |image, i| {
            try image.validate();
            total += image.pixels.len;
            if (total > MAX_ART_PIXELS) return Error.InvalidImageSize;
            for (self.images[0..i]) |prior| if (std.mem.eql(u8, prior.name, image.name)) return Error.InvalidImageName;
        }
        if (self.backdrops.len > MAX_BINDINGS or self.sprites.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.backdrops, 0..) |b, i| {
            if (b.scene == .none or b.image >= self.images.len) return Error.InvalidImageBinding;
            const image = self.images[b.image];
            // A backdrop is one frame, 180 high and one to four screens wide (D-152, D-308).
            if (image.width < ART_WIDTH or image.width > MAX_ROOM_WIDTH or image.height != ART_HEIGHT or image.frame_count() != 1) return Error.InvalidImageBinding;
            for (self.backdrops[0..i]) |prior| if (prior.scene == b.scene) return Error.InvalidImageBinding;
        }
        for (self.sprites, 0..) |sprite, i| {
            if (sprite.entity == .none or sprite.image >= self.images.len) return Error.InvalidImageBinding;
            const frames = self.images[sprite.image].frame_count();
            for (sprite.animations) |steps| {
                if (steps.len > MAX_STEPS) return Error.InvalidImageBinding;
                for (steps) |step| {
                    if (step.frame >= frames or step.duration == 0 or step.duration > MAX_DURATION) return Error.InvalidImageBinding;
                }
            }
            for (self.sprites[0..i]) |prior| if (prior.entity == sprite.entity) return Error.InvalidImageBinding;
        }
        if (self.looks.len > MAX_BINDINGS or self.parts.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.looks, 0..) |look, i| {
            validate_name(look.name) catch return Error.InvalidImageBinding;
            if (look.image >= self.images.len) return Error.InvalidImageBinding;
            const frames = self.images[look.image].frame_count();
            for (look.animations) |steps| {
                if (steps.len > MAX_STEPS) return Error.InvalidImageBinding;
                for (steps) |step| {
                    if (step.frame >= frames or step.duration == 0 or step.duration > MAX_DURATION) return Error.InvalidImageBinding;
                }
            }
            for (self.looks[0..i]) |prior| if (std.mem.eql(u8, prior.name, look.name)) return Error.InvalidImageBinding;
        }
        for (self.parts, 0..) |part, i| {
            if (part.entity == .none or part.host == .none or part.entity == part.host) return Error.InvalidImageBinding;
            if (@abs(part.dx) > MAX_PART_OFFSET or @abs(part.dy) > MAX_PART_OFFSET) return Error.InvalidImageBinding;
            for (self.parts[0..i]) |prior| if (prior.entity == part.entity) return Error.InvalidImageBinding;
            var cur = part.host;
            var hops: usize = 0;
            while (hops < self.parts.len) : (hops += 1) {
                const parent = self.part_for(cur) orelse break;
                if (parent.host == part.entity) return Error.InvalidImageBinding;
                cur = parent.host;
            }
        }
        if (self.areas.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.areas, 0..) |a, i| {
            if (!a.valid()) return Error.InvalidImageBinding;
            for (self.areas[0..i]) |prior| if (prior.entity == a.entity) return Error.InvalidImageBinding;
        }
        if (self.cycles.len > MAX_CYCLES) return Error.InvalidImageBinding;
        var total_cycled: usize = 0;
        for (self.cycles, 0..) |cycle, ci| {
            if (cycle.colours.len < 2 or cycle.colours.len >= MAX_COLOURS) return Error.InvalidImageBinding;
            if (cycle.every == 0 or cycle.every > MAX_DURATION) return Error.InvalidImageBinding;
            total_cycled += cycle.colours.len;
            if (total_cycled >= MAX_COLOURS) return Error.InvalidImageBinding;
            for (cycle.colours, 0..) |c, j| {
                for (cycle.colours[0..j]) |prior| if (std.meta.eql(prior, c)) return Error.InvalidImageBinding;
                for (self.cycles[0..ci]) |other| {
                    for (other.colours) |prior| if (std.meta.eql(prior, c)) return Error.InvalidImageBinding;
                }
            }
        }
        if (self.layers.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.layers, 0..) |layer, li| {
            if (layer.scene == .none or layer.image >= self.images.len) return Error.InvalidImageBinding;
            const image = self.images[layer.image];
            // A layer lies pixel for pixel over the backdrop, so it is one frame the room's size.
            if (image.width != self.room_width(layer.scene) or image.height != ART_HEIGHT or image.frame_count() != 1) return Error.InvalidImageBinding;
            if (layer.rules.len == 0 or layer.rules.len > MAX_LAYER_RULES) return Error.InvalidImageBinding;
            for (layer.rules, 0..) |rule, ri| {
                switch (rule.kind) {
                    .behind => if (rule.y > ART_HEIGHT or rule.prop != .none) return Error.InvalidImageBinding,
                    .trigger => if (rule.prop == .none or rule.y != 0) return Error.InvalidImageBinding,
                    .no_go => if (rule.prop != .none or rule.y != 0) return Error.InvalidImageBinding,
                }
                for (layer.rules[0..ri]) |prior| if (std.meta.eql(prior.colour, rule.colour)) return Error.InvalidImageBinding;
            }
            for (self.layers[0..li]) |prior| if (prior.scene == layer.scene) return Error.InvalidImageBinding;
        }
        if (self.scalers.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.scalers, 0..) |sc, si| {
            if (!sc.valid()) return Error.InvalidImageBinding;
            for (self.scalers[0..si]) |prior| if (prior.scene == sc.scene) return Error.InvalidImageBinding;
        }
        if (self.walk_areas.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.walk_areas, 0..) |wa, wi| {
            if (!wa.valid()) return Error.InvalidImageBinding;
            // Corners lie inside their room, however wide it is (D-308).
            for (wa.points) |p| if (p.x >= self.room_width(wa.scene)) return Error.InvalidImageBinding;
            var same: usize = 0;
            for (self.walk_areas[0..wi]) |prior| if (prior.scene == wa.scene) {
                same += 1;
            };
            if (same >= MAX_WALK_AREAS) return Error.InvalidImageBinding;
            // One area answers to a name, so an `AreaShut` fact shuts exactly one (D-297).
            if (wa.name != .none) for (self.walk_areas[0..wi]) |prior| if (prior.name == wa.name) return Error.InvalidImageBinding;
        }
        if (self.walk_tos.len > MAX_BINDINGS) return Error.InvalidImageBinding;
        for (self.walk_tos, 0..) |w, wi| {
            if (!w.valid()) return Error.InvalidImageBinding;
            for (self.walk_tos[0..wi]) |prior| if (prior.entity == w.entity) return Error.InvalidImageBinding;
        }
        // One shade or palette answers to a name, so its fact means one thing (D-299).
        if (self.shades.len > MAX_SHADES) return Error.InvalidImageBinding;
        for (self.shades, 0..) |sh, si| {
            if (sh.name == .none or sh.percent > 100) return Error.InvalidImageBinding;
            if (sh.colours.len == 0 or sh.colours.len >= MAX_COLOURS) return Error.InvalidImageBinding;
            for (sh.colours, 0..) |c, j| for (sh.colours[0..j]) |prior| if (std.meta.eql(prior, c)) return Error.InvalidImageBinding;
            for (self.shades[0..si]) |prior| if (prior.name == sh.name) return Error.InvalidImageBinding;
        }
        if (self.palettes.len > MAX_PALETTES) return Error.InvalidImageBinding;
        for (self.palettes, 0..) |p, pi| {
            if (p.name == .none or p.over > MAX_DURATION) return Error.InvalidImageBinding;
            if (p.recolours.len == 0 or p.recolours.len >= MAX_COLOURS) return Error.InvalidImageBinding;
            for (p.recolours, 0..) |r, j| for (p.recolours[0..j]) |prior| if (std.meta.eql(prior.from, r.from)) return Error.InvalidImageBinding;
            for (self.palettes[0..pi]) |prior| if (prior.name == p.name) return Error.InvalidImageBinding;
        }
        if (self.fade > MAX_DURATION) return Error.InvalidImageBinding;
    }

    /// Validates, then copies everything into memory owned by `allocator`.
    pub fn dupe(allocator: std.mem.Allocator, source: Art) (Error || std.mem.Allocator.Error)!Art {
        try source.validate();
        var art = Art{};
        errdefer art.deinit_owned(allocator);
        const images = try allocator.alloc(Image, source.images.len);
        @memset(images, .{ .name = &.{}, .width = 0, .height = 0, .frame_width = 0, .frame_height = 0, .pixels = &.{} });
        art.images = images;
        for (source.images, images) |image, *copy| {
            copy.* = image;
            copy.name = &.{};
            copy.pixels = &.{};
            copy.name = try allocator.dupe(u8, image.name);
            copy.pixels = try allocator.dupe(Pixel, image.pixels);
        }
        art.backdrops = try allocator.dupe(Backdrop, source.backdrops);
        art.areas = try allocator.dupe(Area, source.areas);
        art.parts = try allocator.dupe(Part, source.parts);
        const looks = try allocator.alloc(Look, source.looks.len);
        for (looks) |*look| look.* = .{ .name = &.{}, .image = 0 };
        art.looks = looks;
        for (source.looks, looks) |look, *copy| {
            copy.image = look.image;
            copy.name = try allocator.dupe(u8, look.name);
            copy.mirror = look.mirror;
            for (look.animations, &copy.animations) |steps, *own| own.* = try allocator.dupe(Step, steps);
        }
        const sprites = try allocator.alloc(Sprite, source.sprites.len);
        for (sprites) |*sprite| sprite.* = .{ .entity = .none, .image = 0 };
        art.sprites = sprites;
        for (source.sprites, sprites) |sprite, *copy| {
            copy.entity = sprite.entity;
            copy.image = sprite.image;
            copy.mirror = sprite.mirror;
            for (sprite.animations, &copy.animations) |steps, *own| own.* = try allocator.dupe(Step, steps);
        }
        const cycles = try allocator.alloc(ColourCycle, source.cycles.len);
        for (cycles) |*cycle| cycle.* = .{ .colours = &.{} };
        art.cycles = cycles;
        for (source.cycles, cycles) |cycle, *copy| {
            copy.every = cycle.every;
            copy.colours = try allocator.dupe(Colour, cycle.colours);
        }
        const layers = try allocator.alloc(Layer, source.layers.len);
        for (layers) |*layer| layer.* = .{ .scene = .none, .image = 0, .rules = &.{} };
        art.layers = layers;
        for (source.layers, layers) |layer, *copy| {
            copy.scene = layer.scene;
            copy.image = layer.image;
            copy.rules = try allocator.dupe(LayerRule, layer.rules);
        }
        art.scalers = try allocator.dupe(Scaler, source.scalers);
        const walk_areas = try allocator.alloc(WalkArea, source.walk_areas.len);
        for (walk_areas) |*wa| wa.* = .{ .scene = .none, .points = &.{} };
        art.walk_areas = walk_areas;
        for (source.walk_areas, walk_areas) |wa, *copy| {
            // The copy owns its corners before it takes the rest, so a failed copy never
            // frees the source's.
            const points = try allocator.dupe(ArtPoint, wa.points);
            copy.* = wa;
            copy.points = points;
        }
        art.walk_tos = try allocator.dupe(WalkTo, source.walk_tos);
        const shades = try allocator.alloc(Shade, source.shades.len);
        for (shades) |*sh| sh.* = .{ .name = .none, .percent = 0, .colours = &.{} };
        art.shades = shades;
        for (source.shades, shades) |sh, *copy| {
            const colours = try allocator.dupe(Colour, sh.colours);
            copy.* = sh;
            copy.colours = colours;
        }
        const palettes = try allocator.alloc(AltPalette, source.palettes.len);
        for (palettes) |*p| p.* = .{ .name = .none, .recolours = &.{} };
        art.palettes = palettes;
        for (source.palettes, palettes) |p, *copy| {
            const recolours = try allocator.dupe(Recolour, p.recolours);
            copy.* = p;
            copy.recolours = recolours;
        }
        art.fade = source.fade;
        return art;
    }

    pub fn deinit_owned(self: *Art, allocator: std.mem.Allocator) void {
        for (self.images) |image| free_image(allocator, image);
        allocator.free(self.images);
        allocator.free(self.backdrops);
        allocator.free(self.areas);
        allocator.free(self.parts);
        for (self.looks) |look| {
            allocator.free(look.name);
            for (look.animations) |steps| allocator.free(steps);
        }
        allocator.free(self.looks);
        for (self.sprites) |sprite| for (sprite.animations) |steps| allocator.free(steps);
        allocator.free(self.sprites);
        for (self.cycles) |cycle| allocator.free(cycle.colours);
        allocator.free(self.cycles);
        for (self.layers) |layer| allocator.free(layer.rules);
        allocator.free(self.layers);
        allocator.free(self.scalers);
        for (self.walk_areas) |wa| allocator.free(wa.points);
        allocator.free(self.walk_areas);
        allocator.free(self.walk_tos);
        for (self.shades) |sh| allocator.free(sh.colours);
        allocator.free(self.shades);
        for (self.palettes) |p| allocator.free(p.recolours);
        allocator.free(self.palettes);
        self.* = .{};
    }
};

pub fn free_image(allocator: std.mem.Allocator, image: Image) void {
    allocator.free(image.name);
    allocator.free(image.pixels);
}

/// A test pixel: 0 is transparent, and any other value an opaque grey of that level.
fn grey(n: u8) Pixel {
    return if (n == 0) TRANSPARENT else .{ .r = n, .g = n, .b = n, .a = 255 };
}

fn greys(comptime levels: []const u8) [levels.len]Pixel {
    var out: [levels.len]Pixel = undefined;
    for (levels, &out) |n, *p| p.* = grey(n);
    return out;
}

test "P46-01: a sheet's frames read left to right, then top to bottom" {
    // A 4x2 sheet of four 2x1 frames in two columns and two rows.
    const pixels = greys(&.{ 1, 1, 2, 2, 3, 3, 0, 1 });
    const sheet = Image{ .name = "Sheet", .width = 4, .height = 2, .frame_width = 2, .frame_height = 1, .pixels = &pixels };
    try sheet.validate();
    try std.testing.expectEqual(@as(u32, 4), sheet.frame_count());
    try std.testing.expectEqual(grey(2), sheet.frame_pixel(1, 0, 0));
    try std.testing.expectEqual(grey(3), sheet.frame_pixel(2, 1, 0));
    try std.testing.expectEqual(grey(1), sheet.frame_pixel(3, 1, 0));
}

test "P48-12: art validation names what is wrong" {
    const ok = greys(&.{ 0, 1, 1, 0 });
    const good = Image{ .name = "Lamp", .width = 2, .height = 2, .frame_width = 2, .frame_height = 2, .pixels = &ok };
    try (Art{ .images = &.{good} }).validate();
    try (Art{}).validate();

    // Alpha is 0 or 255, and a transparent pixel holds no colour.
    var image = good;
    const half = [_]Pixel{ grey(1), .{ .r = 1, .g = 1, .b = 1, .a = 128 }, grey(1), grey(1) };
    image.pixels = &half;
    try std.testing.expectError(Error.InvalidImagePixel, (Art{ .images = &.{image} }).validate());
    const ghost = [_]Pixel{ grey(1), .{ .r = 9, .g = 0, .b = 0, .a = 0 }, grey(1), grey(1) };
    image.pixels = &ghost;
    try std.testing.expectError(Error.InvalidImagePixel, (Art{ .images = &.{image} }).validate());

    image = good;
    image.frame_width = 3;
    try std.testing.expectError(Error.InvalidImageSize, (Art{ .images = &.{image} }).validate());
    image = good;
    image.name = "";
    try std.testing.expectError(Error.InvalidImageName, (Art{ .images = &.{image} }).validate());
    try std.testing.expectError(Error.InvalidImageName, (Art{ .images = &.{ good, good } }).validate());
    try std.testing.expectError(Error.InvalidImageIndex, validate_indices(&.{ 0, 1, 2 }, 2));
}

test "P48-12: a game's images together stay under the total pixel cap" {
    const many = try std.testing.allocator.alloc(Pixel, MAX_SHEET_PIXELS);
    defer std.testing.allocator.free(many);
    @memset(many, TRANSPARENT);
    var sheets: [3]Image = undefined;
    const names = [_][]const u8{ "A", "B", "C" };
    for (&sheets, names) |*sheet, name| sheet.* = .{ .name = name, .width = 1024, .height = 1024, .frame_width = 32, .frame_height = 32, .pixels = many };
    try (Art{ .images = sheets[0..2] }).validate();
    try std.testing.expectError(Error.InvalidImageSize, (Art{ .images = &sheets }).validate());
}

test "P46-01: a backdrop is one frame up to the widest room, and a larger frame is refused" {
    try validate_size(ART_WIDTH, ART_HEIGHT, ART_WIDTH, ART_HEIGHT);
    // A frame may be as wide as the widest room (D-308), never taller than the art.
    try validate_size(MAX_ROOM_WIDTH, ART_HEIGHT, MAX_ROOM_WIDTH, ART_HEIGHT);
    try std.testing.expectError(Error.InvalidImageSize, validate_size(MAX_ROOM_WIDTH + 1, ART_HEIGHT, MAX_ROOM_WIDTH + 1, ART_HEIGHT));
    try std.testing.expectError(Error.InvalidImageSize, validate_size(ART_WIDTH, ART_HEIGHT + 1, ART_WIDTH, ART_HEIGHT + 1));
    try std.testing.expectError(Error.InvalidImageSize, validate_size(MAX_SHEET_SIDE, MAX_SHEET_SIDE, 32, 32));
    try validate_size(1024, 1024, 32, 32);
}

test "P46-01: dupe copies art into owned memory" {
    var pixels = greys(&.{ 1, 0 });
    var art = try Art.dupe(std.testing.allocator, .{ .images = &.{.{ .name = "Dot", .width = 2, .height = 1, .frame_width = 1, .frame_height = 1, .pixels = &pixels }} });
    defer art.deinit_owned(std.testing.allocator);
    pixels[0] = TRANSPARENT;
    try std.testing.expectEqual(grey(1), art.find("Dot").?.pixels[0]);
    try std.testing.expectEqual(@as(u32, 2), art.find("Dot").?.frame_count());
    try std.testing.expect(art.find("Missing") == null);
}

test "P46-03: a sprite plays its steps by display frame and falls back to idle, then frame 0" {
    const walk = [_]Step{ .{ .frame = 2, .duration = 6 }, .{ .frame = 3, .duration = 4 } };
    const idle = [_]Step{.{ .frame = 1, .duration = 30 }};
    var sprite = Sprite{ .entity = EntityId.from_int(1), .image = 0 };
    try std.testing.expectEqual(@as(u16, 0), sprite.frame_at(.walk_left, 99));
    sprite.animations[@backingInt(Anim.idle)] = &idle;
    try std.testing.expectEqual(@as(u16, 1), sprite.frame_at(.walk_left, 99));
    sprite.animations[@backingInt(Anim.walk_left)] = &walk;
    try std.testing.expectEqual(@as(u16, 2), sprite.frame_at(.walk_left, 0));
    try std.testing.expectEqual(@as(u16, 2), sprite.frame_at(.walk_left, 5));
    try std.testing.expectEqual(@as(u16, 3), sprite.frame_at(.walk_left, 6));
    try std.testing.expectEqual(@as(u16, 3), sprite.frame_at(.walk_left, 9));
    try std.testing.expectEqual(@as(u16, 2), sprite.frame_at(.walk_left, 10));
    try std.testing.expectEqual(@as(u16, 2), sprite.frame_at(.walk_left, 10 * 1000));
}

test "P46-03: bindings name real images, a backdrop is one 320x180 frame, and steps stay in the sheet" {
    const sheet_px = greys(&.{ 1, 0, 0, 1 });
    const sheet = Image{ .name = "Sheet", .width = 2, .height = 2, .frame_width = 1, .frame_height = 2, .pixels = &sheet_px };
    const step_ok = [_]Step{.{ .frame = 1, .duration = 6 }};
    const step_bad = [_]Step{.{ .frame = 2, .duration = 6 }};
    var sprite = Sprite{ .entity = EntityId.from_int(3), .image = 0 };
    sprite.animations[0] = &step_ok;
    try (Art{ .images = &.{sheet}, .sprites = &.{sprite} }).validate();
    sprite.animations[0] = &step_bad;
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .images = &.{sheet}, .sprites = &.{sprite} }).validate());
    // The sheet is not a 320x180 backdrop, and image 1 does not exist.
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .images = &.{sheet}, .backdrops = &.{.{ .scene = EntityId.from_int(4), .image = 0 }} }).validate());
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .images = &.{sheet}, .backdrops = &.{.{ .scene = EntityId.from_int(4), .image = 1 }} }).validate());

    sprite.animations[0] = &step_ok;
    var art = try Art.dupe(std.testing.allocator, .{ .images = &.{sheet}, .sprites = &.{sprite} });
    defer art.deinit_owned(std.testing.allocator);
    try std.testing.expectEqual(@as(u16, 1), art.sprite_for(EntityId.from_int(3)).?.frame_at(.idle, 0));
    try std.testing.expect(art.sprite_for(EntityId.from_int(9)) == null);
}

test "P46-05: an area stays on the art and names one prop once" {
    const room = Area{ .entity = EntityId.from_int(5), .x = 300, .y = 170, .w = 20, .h = 10 };
    try std.testing.expect(room.valid());
    // An area may lie anywhere in the widest room (D-308), never past it or below the art.
    var past = room;
    past.x = MAX_ROOM_WIDTH - 20;
    try std.testing.expect(past.valid());
    past.w = 21;
    try std.testing.expect(!past.valid());
    past = room;
    past.h = 11;
    try std.testing.expect(!past.valid());
    try (Art{ .areas = &.{room} }).validate();
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .areas = &.{ room, room } }).validate());
    try std.testing.expect(!(Art{ .areas = &.{room} }).is_empty());
    try std.testing.expectEqual(@as(u16, 300), (Art{ .areas = &.{room} }).area_for(EntityId.from_int(5)).?.x);
}

test "P48-25: part attachment cycles (2-node and 3-node) are rejected by Art.validate" {
    const a = EntityId.from_int(1);
    const b = EntityId.from_int(2);
    const c = EntityId.from_int(3);
    const two = Art{ .parts = &.{
        .{ .entity = a, .host = b, .dx = 0, .dy = 0 },
        .{ .entity = b, .host = a, .dx = 0, .dy = 0 },
    } };
    try std.testing.expectError(Error.InvalidImageBinding, two.validate());

    const three = Art{ .parts = &.{
        .{ .entity = a, .host = b, .dx = 0, .dy = 0 },
        .{ .entity = b, .host = c, .dx = 0, .dy = 0 },
        .{ .entity = c, .host = a, .dx = 0, .dy = 0 },
    } };
    try std.testing.expectError(Error.InvalidImageBinding, three.validate());
}

test "P49-01: colour cycles rotate forward and validate bounds and disjoint RGBs" {
    const a = Colour{ .r = 10, .g = 20, .b = 30 };
    const b = Colour{ .r = 40, .g = 50, .b = 60 };
    const c = Colour{ .r = 70, .g = 80, .b = 90 };
    const d = Colour{ .r = 100, .g = 110, .b = 120 };
    const cycle = ColourCycle{ .colours = &.{ a, b, c }, .every = 8 };

    try std.testing.expectEqual(a, cycle.colour_at(0, 0));
    try std.testing.expectEqual(c, cycle.colour_at(0, 8));
    try std.testing.expectEqual(a, cycle.colour_at(1, 8));
    try std.testing.expectEqual(b, cycle.colour_at(2, 8));
    try std.testing.expectEqual(b, cycle.colour_at(0, 16));
    try std.testing.expectEqual(a, cycle.colour_at(0, 24));

    const map0 = ColourMap.from_cycles(&.{cycle}, 0);
    try std.testing.expectEqual(@as(usize, 0), map0.count);
    try std.testing.expectEqual(Pixel.opaque_colour(a), map0.remap(Pixel.opaque_colour(a)));

    const map8 = ColourMap.from_cycles(&.{cycle}, 8);
    try std.testing.expectEqual(@as(usize, 3), map8.count);
    try std.testing.expectEqual(Pixel.opaque_colour(c), map8.remap(Pixel.opaque_colour(a)));
    try std.testing.expectEqual(Pixel.opaque_colour(a), map8.remap(Pixel.opaque_colour(b)));
    try std.testing.expectEqual(Pixel.opaque_colour(b), map8.remap(Pixel.opaque_colour(c)));
    try std.testing.expectEqual(Pixel.opaque_colour(d), map8.remap(Pixel.opaque_colour(d)));
    try std.testing.expectEqual(TRANSPARENT, map8.remap(TRANSPARENT));

    try (Art{ .cycles = &.{cycle} }).validate();
    try std.testing.expect(!(Art{ .cycles = &.{cycle} }).is_empty());

    var owned = try Art.dupe(std.testing.allocator, .{ .cycles = &.{cycle} });
    defer owned.deinit_owned(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), owned.cycles.len);
    try std.testing.expectEqual(@as(u16, 8), owned.cycles[0].every);
    try std.testing.expectEqualSlices(Colour, &.{ a, b, c }, owned.cycles[0].colours);

    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .cycles = &.{.{ .colours = &.{a}, .every = 6 }} }).validate());
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .cycles = &.{.{ .colours = &.{ a, b }, .every = 0 }} }).validate());
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .cycles = &.{.{ .colours = &.{ a, b }, .every = MAX_DURATION + 1 }} }).validate());
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .cycles = &.{.{ .colours = &.{ a, b, a }, .every = 6 }} }).validate());
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .cycles = &.{
        .{ .colours = &.{ a, b }, .every = 6 },
        .{ .colours = &.{ b, c }, .every = 6 },
    } }).validate());

    var too_many: [MAX_CYCLES + 1]ColourCycle = undefined;
    for (&too_many) |*slot| slot.* = .{ .colours = &.{ a, b }, .every = 6 };
    try std.testing.expectError(Error.InvalidImageBinding, (Art{ .cycles = &too_many }).validate());
}

test "D-280: a scaler gives each feet row its size, in proportion between its rows and held past them" {
    const sc = Scaler{ .scene = EntityId.from_int(2), .far_y = 60, .far_pct = 50, .near_y = 160, .near_pct = 100 };
    try std.testing.expect(sc.valid());
    try std.testing.expectEqual(@as(u16, 50), sc.percent_at(60));
    try std.testing.expectEqual(@as(u16, 75), sc.percent_at(110));
    try std.testing.expectEqual(@as(u16, 100), sc.percent_at(160));
    try std.testing.expectEqual(@as(u16, 50), sc.percent_at(0));
    try std.testing.expectEqual(@as(u16, 100), sc.percent_at(179));
    // Growing up-screen works the same way round.
    const up = Scaler{ .scene = EntityId.from_int(2), .far_y = 20, .far_pct = 200, .near_y = 120, .near_pct = 100 };
    try std.testing.expectEqual(@as(u16, 150), up.percent_at(70));
    try std.testing.expect(!(Scaler{ .scene = EntityId.from_int(2), .far_y = 60, .far_pct = 5, .near_y = 160, .near_pct = 100 }).valid());
    try std.testing.expect(!(Scaler{ .scene = EntityId.from_int(2), .far_y = 60, .far_pct = 50, .near_y = 60, .near_pct = 100 }).valid());
}

test "D-281: eight-way headings, loop words, and the pick's fallbacks" {
    const t = std.testing;
    // Straight lines keep their four-way direction; a drawn diagonal is a diagonal. One world
    // unit is 4.5 art pixels across and 3 down, so (2, 3) is 9 by 9 art pixels.
    try t.expectEqual(Direction.right, Direction.eight_way(10, 1).?);
    try t.expectEqual(Direction.up, Direction.eight_way(0, -4).?);
    try t.expectEqual(Direction.down_right, Direction.eight_way(2, 3).?);
    try t.expectEqual(Direction.up_left, Direction.eight_way(-2, -3).?);
    try t.expect(Direction.eight_way(0, 0) == null);
    try t.expectEqual(Direction.left, Direction.four_way(-2, -2).?);
    try t.expectEqualStrings("walk up-left", Anim.walk_up_left.words());
    try t.expectEqualStrings("stand down", Anim.stand_down.words());
    try t.expectEqualStrings("idle", Anim.idle.words());
    try t.expectEqual(Anim.walk_down_right, Anim.walk(.down_right));
    try t.expectEqual(Anim.stand_left, Anim.stand(.left));
    try t.expectEqual(Direction.up_right, Direction.from_entity_name("UpRight").?);

    var anims: [ANIM_COUNT][]const Step = @splat(@as([]const Step, &.{}));
    const one = [_]Step{.{ .frame = 1, .duration = 6 }};
    anims[@backingInt(Anim.walk_right)] = &one;
    anims[@backingInt(Anim.walk_left)] = &one;
    anims[@backingInt(Anim.stand_left)] = &one;
    const mirror = bit(.walk_left);
    // A diagonal with no loop of its own takes its four-way walk, mirrored where declared.
    try t.expectEqual(Pick{ .anim = .walk_left, .mirror = true }, pick(anims, mirror, .{ .walk = .up_left, .walk4 = .left }));
    try t.expectEqual(Pick{ .anim = .walk_right, .mirror = false }, pick(anims, mirror, .{ .walk = .down_right, .walk4 = .right }));
    // A walk with no loop at all idles.
    try t.expectEqual(Anim.idle, pick(anims, mirror, .{ .walk = .up, .walk4 = .up }).anim);
    // Standing: a diagonal facing falls back to its left or right half, then to idle.
    try t.expectEqual(Anim.stand_left, pick(anims, mirror, .{ .face = .down_left }).anim);
    try t.expectEqual(Anim.idle, pick(anims, mirror, .{ .face = .right }).anim);
    try t.expectEqual(Anim.idle, pick(anims, mirror, .{}).anim);
}

test "D-298: a talking pose takes its way's talk loop, then the plain talk, then the stand; a walk wins" {
    const t = std.testing;
    try t.expectEqualStrings("talk", Anim.talk.words());
    try t.expectEqualStrings("talk down-left", Anim.talk_down_left.words());
    try t.expectEqual(Anim.talk_up_right, Anim.talking(.up_right));
    try t.expectEqual(@as(MirrorSet, 0), DIRS_MIRRORS & TALK_MIRRORS);
    try t.expect(TALK_MIRRORS & bit(.talk) != 0 and DIRS_MIRRORS & bit(.stand_down_right) != 0);

    var anims: [ANIM_COUNT][]const Step = @splat(@as([]const Step, &.{}));
    const one = [_]Step{.{ .frame = 1, .duration = 6 }};
    anims[@backingInt(Anim.walk_left)] = &one;
    anims[@backingInt(Anim.stand_left)] = &one;
    anims[@backingInt(Anim.stand_right)] = &one;
    anims[@backingInt(Anim.talk_left)] = &one;
    anims[@backingInt(Anim.talk)] = &one;
    const mirror = bit(.talk);
    // A diagonal takes its left or right half's talk loop.
    try t.expectEqual(Pick{ .anim = .talk_left, .mirror = false }, pick(anims, mirror, .{ .face = .up_left, .talk = true }));
    // With no talk loop for the way, the plain talk, mirrored where declared.
    try t.expectEqual(Pick{ .anim = .talk, .mirror = true }, pick(anims, mirror, .{ .face = .right, .talk = true }));
    try t.expectEqual(Anim.talk, pick(anims, mirror, .{ .talk = true }).anim);
    // Not talking, the same facing stands.
    try t.expectEqual(Anim.stand_right, pick(anims, mirror, .{ .face = .right }).anim);
    // Walking wins over talking.
    try t.expectEqual(Anim.walk_left, pick(anims, mirror, .{ .walk = .left, .walk4 = .left, .face = .left, .talk = true }).anim);
    // With no talk loop at all, a talking person stands.
    var plain: [ANIM_COUNT][]const Step = @splat(@as([]const Step, &.{}));
    plain[@backingInt(Anim.stand_right)] = &one;
    try t.expectEqual(Anim.stand_right, pick(plain, 0, .{ .face = .right, .talk = true }).anim);
}

test "D-299: palette effects blend a second palette, darken shaded colours, and follow cycles" {
    const t = std.testing;
    const lamp = Colour{ .r = 200, .g = 200, .b = 100 };
    const glow = Colour{ .r = 250, .g = 240, .b = 120 };
    const sky = Colour{ .r = 100, .g = 160, .b = 240 };
    const dusk_sky = Colour{ .r = 60, .g = 40, .b = 120 };
    const art = Art{
        .cycles = &.{.{ .colours = &.{ lamp, glow }, .every = 10 }},
        .shades = &.{.{ .name = EntityId.from_int(5), .percent = 50, .colours = &.{glow} }},
        .palettes = &.{.{ .name = EntityId.from_int(6), .over = 120, .recolours = &.{.{ .from = sky, .to = dusk_sky }} }},
        .fade = 20,
    };
    try art.validate();
    try t.expect(!(Art{ .fade = 20 }).is_empty());
    const dusk = &art.palettes[0];
    // Halfway through a blend to dusk.
    const half = effect_colour(&art, sky, 0, .{ .to = dusk, .blend = BLEND_ONE / 2 });
    try t.expectEqual(Colour{ .r = 80, .g = 100, .b = 180 }, half);
    try t.expectEqual(dusk_sky, effect_colour(&art, sky, 0, .{ .to = dusk }));
    // And back: from dusk to the base palette.
    try t.expectEqual(sky, effect_colour(&art, sky, 0, .{ .from = dusk }));
    // A shade darkens what the cycle shows now: at clock 10 the lamp shows glow, which the
    // shade holds; at clock 0 it shows itself, which the shade does not.
    try t.expectEqual(Colour{ .r = 125, .g = 120, .b = 60 }, effect_colour(&art, lamp, 10, .{ .shaded = 1 }));
    try t.expectEqual(lamp, effect_colour(&art, lamp, 0, .{ .shaded = 1 }));
    try t.expectEqual(glow, effect_colour(&art, lamp, 10, .{}));
    // The map holds the same colours the function gives.
    const map = ColourMap.from_effects(&art, 0, .{ .to = dusk, .shaded = 1 });
    try t.expectEqual(Pixel.opaque_colour(dusk_sky), map.remap(Pixel.opaque_colour(sky)));
    try t.expectEqual(Pixel.opaque_colour(.{ .r = 125, .g = 120, .b = 60 }), map.remap(Pixel.opaque_colour(glow)));
    try t.expectEqual(Pixel.opaque_colour(lamp), map.remap(Pixel.opaque_colour(lamp)));
    try t.expect((Effects{}).none() and (Effects{ .from = dusk, .blend = BLEND_ONE }).none() and !(Effects{ .to = dusk }).none());
    // Owned copies, and validation.
    var owned = try Art.dupe(t.allocator, art);
    defer owned.deinit_owned(t.allocator);
    try t.expectEqual(@as(u16, 120), owned.palettes[0].over);
    try t.expectEqual(@as(u16, 20), owned.fade);
    try t.expectError(Error.InvalidImageBinding, (Art{ .shades = &.{.{ .name = EntityId.from_int(5), .percent = 101, .colours = &.{lamp} }} }).validate());
    try t.expectError(Error.InvalidImageBinding, (Art{ .palettes = &.{ .{ .name = EntityId.from_int(6), .recolours = &.{.{ .from = sky, .to = sky }} }, .{ .name = EntityId.from_int(6), .recolours = &.{.{ .from = sky, .to = sky }} } } }).validate());
    try t.expectError(Error.InvalidImageBinding, (Art{ .fade = MAX_DURATION + 1 }).validate());
}
