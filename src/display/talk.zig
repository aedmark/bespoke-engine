//! Who is talking (P62-04, D-298): each `say` line makes its speaker talk for a time set by the
//! line's length, counted in shown display frames, so a sprite's talk loop plays while the line
//! is read. Presentation only: the timer lives in the window, never in the world or a save, and
//! a replay that shows the same frames draws the same talking.

const std = @import("std");
const EntityId = @import("../world.zig").EntityId;

/// Display frames a byte of the line talks for (60 a second, D-152): 3 is 20 bytes a second.
pub const FRAMES_PER_BYTE: u64 = 3;
/// The shortest and longest talk, one and six seconds, so "No." still moves the mouth and a
/// long speech does not talk past the reader.
pub const MIN_FRAMES: u64 = 60;
pub const MAX_FRAMES: u64 = 360;
/// Speakers the timer holds at once; a further one takes the slot that ends soonest.
pub const CAPACITY: usize = 16;

/// One `say` line of a tick: its speaker and its length in bytes.
pub const Talker = struct { entity: EntityId, len: u16 };

/// How long a line of `len` bytes talks, in display frames.
pub fn frames_for(len: usize) u64 {
    return std.math.clamp(@as(u64, len) * FRAMES_PER_BYTE, MIN_FRAMES, MAX_FRAMES);
}

pub const Talk = struct {
    entities: [CAPACITY]EntityId = undefined,
    until: [CAPACITY]u64 = undefined,
    count: usize = 0,
    /// The tick whose lines were last heard. A host captures a frame many times in one tick;
    /// the lines start talking once, on the first frame that shows them.
    heard_tick: ?u64 = null,

    /// Starts each speaker of tick `tick` talking at display frame `clock`. A second line from
    /// one speaker in the same tick adds its time, since both are read in turn.
    pub fn hear(self: *Talk, tick: u64, lines: []const Talker, clock: u64) void {
        if (self.heard_tick == tick) return;
        self.heard_tick = tick;
        var added: [CAPACITY]bool = @splat(false);
        for (lines) |line| {
            const k = self.slot(line.entity, clock);
            const from = if (added[k]) self.until[k] else clock;
            self.until[k] = from + frames_for(line.len);
            added[k] = true;
        }
    }

    /// Whether `entity` is talking at display frame `clock`.
    pub fn talking(self: *const Talk, entity: EntityId, clock: u64) bool {
        for (self.entities[0..self.count], self.until[0..self.count]) |e, end| {
            if (e == entity) return clock < end;
        }
        return false;
    }

    /// Forgets every speaker, as when a run is reloaded or scrubbed.
    pub fn clear(self: *Talk) void {
        self.count = 0;
        self.heard_tick = null;
    }

    fn slot(self: *Talk, entity: EntityId, clock: u64) usize {
        for (self.entities[0..self.count], 0..) |e, k| if (e == entity) return k;
        if (self.count < CAPACITY) {
            self.entities[self.count] = entity;
            self.until[self.count] = clock;
            self.count += 1;
            return self.count - 1;
        }
        var soonest: usize = 0;
        for (self.until[0..self.count], 0..) |end, k| if (end < self.until[soonest]) {
            soonest = k;
        };
        self.entities[soonest] = entity;
        self.until[soonest] = clock;
        return soonest;
    }
};

test "D-298: a line talks for a time set by its length, heard once a tick" {
    const t = std.testing;
    const ada = EntityId.from_int(7);
    const bo = EntityId.from_int(8);
    try t.expectEqual(MIN_FRAMES, frames_for(3));
    try t.expectEqual(@as(u64, 120), frames_for(40));
    try t.expectEqual(MAX_FRAMES, frames_for(500));

    var talk = Talk{};
    talk.hear(1, &.{.{ .entity = ada, .len = 40 }}, 100);
    try t.expect(talk.talking(ada, 100) and talk.talking(ada, 219));
    try t.expect(!talk.talking(ada, 220));
    try t.expect(!talk.talking(bo, 150));
    // The same tick captured again starts nothing over.
    talk.hear(1, &.{.{ .entity = ada, .len = 40 }}, 200);
    try t.expect(!talk.talking(ada, 220));
    // Two lines from one speaker in one tick talk end to end.
    talk.hear(2, &.{ .{ .entity = bo, .len = 10 }, .{ .entity = bo, .len = 10 } }, 300);
    try t.expect(talk.talking(bo, 419) and !talk.talking(bo, 420));
    talk.clear();
    try t.expect(!talk.talking(bo, 310));
}
