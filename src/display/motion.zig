//! Smooth motion between ticks (P65-01, D-312). The world moves walkers once a tick; the window
//! draws each person a tick behind, partway from where the previous tick left them to where
//! this tick put them, by the fraction of the tick interval the host says has passed. The
//! camera glides the same way. Presentation only: nothing here reaches the world, saves, or
//! transcripts, and a window no host feeds a fraction draws each tick's own positions.
const std = @import("std");
const display_mod = @import("../display.zig");
const image_mod = @import("../image.zig");

const RenderFrame = display_mod.RenderFrame;
const EntityId = display_mod.EntityId;

/// Thousandths of the tick interval: 0 draws the previous tick, 1000 this one.
pub const FULL: u16 = 1000;
/// A camera that moves farther than this in one tick, in art pixels, cuts rather than glides:
/// a `camera at` cut, or a pan faster than half a screen a tick.
pub const CAMERA_SNAP_ART_PX: i32 = 160;

const MAX = 64;

const Spot = struct { entity: EntityId, x: i32, y: i32 };

const Spots = struct {
    items: [MAX]Spot = undefined,
    len: usize = 0,

    fn take(self: *Spots, frame: *const RenderFrame) void {
        self.len = @min(frame.entity_count, MAX);
        for (frame.entities[0..self.len], 0..) |e, i| self.items[i] = .{ .entity = e.entity, .x = e.x, .y = e.y };
    }

    fn find(self: *const Spots, entity: EntityId) ?Spot {
        for (self.items[0..self.len]) |s| if (s.entity == entity) return s;
        return null;
    }
};

/// The last two ticks the window has seen. `observe` reads every frame it is given, raw from
/// the world; the positions a frame carries are only ever the tick's own, so watching the same
/// tick again changes nothing but a position the host moved within it.
pub const Motion = struct {
    tick: ?u64 = null,
    scene: EntityId = .none,
    prev: Spots = .{},
    last: Spots = .{},
    cam_prev: i32 = 0,
    cam_last: i32 = 0,

    /// Takes `frame` as the latest tick. One tick forward rolls the last tick into the previous
    /// one; anything else (the first frame, a change of scene, a rewind, a scrub, a load, a
    /// jump of several ticks) starts afresh, so everyone snaps. Returns true on a new tick.
    pub fn observe(self: *Motion, frame: *const RenderFrame) bool {
        const cam: i32 = @intCast(frame.camera_x);
        if (self.tick) |t| if (frame.scene_entity == self.scene) {
            if (frame.tick == t) {
                self.last.take(frame);
                self.cam_last = cam;
                return false;
            }
            if (frame.tick == t + 1) {
                self.prev = self.last;
                self.last.take(frame);
                self.cam_prev = self.cam_last;
                self.cam_last = cam;
                self.tick = frame.tick;
                return true;
            }
        };
        self.tick = frame.tick;
        self.scene = frame.scene_entity;
        self.last.take(frame);
        self.prev = self.last;
        self.cam_prev = cam;
        self.cam_last = cam;
        return true;
    }

    /// Moves each person in `frame` to where `progress` puts them between the previous tick
    /// and this one. A person new to the stage, or one who moved farther than their own walking
    /// speed (`place`, a door), stands where this tick put them.
    pub fn apply(self: *const Motion, frame: *RenderFrame, progress: u16) void {
        const p: i64 = @min(progress, FULL);
        for (frame.entities[0..@min(frame.entity_count, MAX)]) |*e| {
            const from = self.prev.find(e.entity) orelse continue;
            const dx: i64 = @as(i64, e.x) - from.x;
            const dy: i64 = @as(i64, e.y) - from.y;
            if (dx == 0 and dy == 0) continue;
            // `step_toward` moves at most `speed` a tick; a little slack covers its rounding.
            const reach: i64 = @as(i64, e.speed) + 2;
            if (e.speed == 0 or dx * dx + dy * dy > reach * reach) continue;
            e.x = @intCast(from.x + @divTrunc(dx * p, FULL));
            e.y = @intCast(from.y + @divTrunc(dy * p, FULL));
        }
    }

    /// The camera's drawn left edge in screen pixels at `progress`: a glide from the previous
    /// tick's edge to this one's, or this one's when it cut.
    pub fn camera_px(self: *const Motion, progress: u16) i32 {
        const to = self.cam_last * image_mod.SCALE;
        const gap = self.cam_last - self.cam_prev;
        if (gap == 0 or @abs(gap) > CAMERA_SNAP_ART_PX) return to;
        const from = self.cam_prev * image_mod.SCALE;
        const p: i32 = @min(progress, FULL);
        return from + @divTrunc((to - from) * p, FULL);
    }
};

const testing = std.testing;

fn test_frame(tick: u64, x: i32, cam: u32) RenderFrame {
    var f: RenderFrame = undefined;
    f.tick = tick;
    f.scene_entity = EntityId.from_int(7);
    f.camera_x = cam;
    f.entity_count = 1;
    f.entities[0] = .{ .entity = EntityId.from_int(3), .name = undefined, .name_len = 0, .x = x, .y = 50, .current_wp = 1, .is_moving = true, .speed = 10 };
    return f;
}

test "D-312: a walker glides a tick behind, and the camera with it" {
    var m: Motion = .{};
    var f = test_frame(4, 100, 0);
    try testing.expect(m.observe(&f));
    f = test_frame(5, 110, 12);
    try testing.expect(m.observe(&f));
    // The same tick again is no new tick.
    try testing.expect(!m.observe(&f));
    m.apply(&f, 0);
    try testing.expectEqual(@as(i32, 100), f.entities[0].x);
    f = test_frame(5, 110, 12);
    m.apply(&f, 500);
    try testing.expectEqual(@as(i32, 105), f.entities[0].x);
    f = test_frame(5, 110, 12);
    m.apply(&f, FULL);
    try testing.expectEqual(@as(i32, 110), f.entities[0].x);
    try testing.expectEqual(@as(i32, 0), m.camera_px(0));
    try testing.expectEqual(@as(i32, 6 * image_mod.SCALE), m.camera_px(500));
    try testing.expectEqual(@as(i32, 12 * image_mod.SCALE), m.camera_px(FULL));
}

test "D-312: a rewind, a change of scene, a long move, and a camera cut snap" {
    var m: Motion = .{};
    var f = test_frame(4, 100, 0);
    _ = m.observe(&f);
    // A move longer than the walker's speed, such as `place`, is drawn where it lands.
    f = test_frame(5, 180, 0);
    _ = m.observe(&f);
    m.apply(&f, 500);
    try testing.expectEqual(@as(i32, 180), f.entities[0].x);
    // A rewind starts afresh: no glide from the future.
    f = test_frame(3, 90, 0);
    _ = m.observe(&f);
    m.apply(&f, 0);
    try testing.expectEqual(@as(i32, 90), f.entities[0].x);
    // A new scene starts afresh too.
    f = test_frame(4, 95, 0);
    f.scene_entity = EntityId.from_int(8);
    _ = m.observe(&f);
    m.apply(&f, 0);
    try testing.expectEqual(@as(i32, 95), f.entities[0].x);
    // A camera cut farther than half a screen is drawn where it lands.
    f = test_frame(5, 95, 400);
    f.scene_entity = EntityId.from_int(8);
    _ = m.observe(&f);
    try testing.expectEqual(@as(i32, 400 * image_mod.SCALE), m.camera_px(0));
}
