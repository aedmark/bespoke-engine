//! Speech balloons (P72-04, D-352): under `speech: above` each `say` line is drawn over its
//! speaker's head for the line's talk time (`talk.frames_for`, D-298) instead of in the log or a
//! box. Presentation only: the lines live in the window, counted in shown display frames, never
//! in the world or a save, so a rewind or a load cannot leave a stale balloon in the facts.
//! This file is pure data and layout with no SDL, so the desktop window and the browser canvas
//! draw the same balloons.

const std = @import("std");
const font = @import("font.zig");
const limits = @import("../text_limits.zig");
const talk = @import("talk.zig");

/// Balloons held at once; a fifth line drops the oldest, as a crowd talking over itself would.
pub const CAPACITY: usize = 4;
pub const WHO_LEN: usize = 32;
pub const TEXT_LEN: usize = limits.BALLOON_TEXT;
/// Text scale of a balloon, its widest line in pixels, and how many lines it keeps. A longer
/// line is cut with "..." so one speech cannot cover the stage.
pub const SCALE: i32 = 2;
pub const MAX_WIDTH: i32 = 360;
pub const MAX_LINES: usize = 3;
pub const PAD: i32 = 4;
/// Frames a balloon stays after its speaker stops talking, so the last words can be read.
pub const LINGER_FRAMES: u64 = 30;

pub const Balloon = struct {
    who_buf: [WHO_LEN]u8 = undefined,
    who_len: usize = 0,
    text_buf: [TEXT_LEN]u8 = undefined,
    text_len: usize = 0,
    /// The display frame the balloon was first seen on; null until `expire` sees it.
    since: ?u64 = null,
    /// The line opened a message box because its speaker was not on the stage (D-352); the
    /// balloon is then spent and only waits to be dropped.
    boxed: bool = false,

    pub fn who(self: *const Balloon) []const u8 {
        return self.who_buf[0..self.who_len];
    }

    pub fn text(self: *const Balloon) []const u8 {
        return self.text_buf[0..self.text_len];
    }
};

pub const Balloons = struct {
    items: [CAPACITY]Balloon = undefined,
    count: usize = 0,

    /// Adds a line said by the entity named `who`; oldest first, newest last. Returns false when
    /// the line cannot be held (a name longer than `WHO_LEN` could match nobody, and an empty
    /// name has no speaker), so the caller shows it another way. Text with nothing to read in it
    /// is dropped and counts as handled.
    pub fn push(self: *Balloons, who: []const u8, text: []const u8) bool {
        if (who.len == 0 or who.len > WHO_LEN) return false;
        if (std.mem.trim(u8, text, " ").len == 0) return true;
        if (self.count == CAPACITY) {
            std.mem.copyForwards(Balloon, self.items[0 .. CAPACITY - 1], self.items[1..CAPACITY]);
            self.count -= 1;
        }
        const slot = &self.items[self.count];
        slot.* = .{};
        slot.who_len = who.len;
        @memcpy(slot.who_buf[0..who.len], who);
        // A line past the balloon's bytes ends in "..." as one past its three lines does (D-366).
        slot.text_len = limits.fit(&slot.text_buf, text).len;
        self.count += 1;
        return true;
    }

    /// Drops each balloon that has been on screen for its line's talk time plus `LINGER_FRAMES`,
    /// counted from the first call that saw it at `clock`. A clock set back restarts the wait.
    pub fn expire(self: *Balloons, clock: u64) void {
        var keep: usize = 0;
        for (self.items[0..self.count]) |*b| {
            const since = b.since orelse blk: {
                b.since = clock;
                break :blk clock;
            };
            if (clock < since) b.since = clock;
            const start = b.since.?;
            if (clock - start >= talk.frames_for(b.text_len) + LINGER_FRAMES) continue;
            self.items[keep] = b.*;
            keep += 1;
        }
        self.count = keep;
    }

    pub fn clear(self: *Balloons) void {
        self.count = 0;
    }
};

/// One wrapped line of a balloon: a slice of the text.
pub const Wrapped = struct {
    lines: [MAX_LINES][]const u8 = undefined,
    count: usize = 0,
    /// The widest line in pixels.
    width: i32 = 0,
    /// Whether the text was cut to fit `MAX_LINES`.
    cut: bool = false,
};

/// Breaks `text` at newlines and spaces into lines no wider than `MAX_WIDTH` pixels at `SCALE`, at most
/// `MAX_LINES`; a word wider than a line is split where it overflows. The last line of a cut
/// text ends in "..." in `ellipsis_buf`.
pub fn wrap(text: []const u8, ellipsis_buf: *[TEXT_LEN + 3]u8) Wrapped {
    var out = Wrapped{};
    const max_chars: usize = @intCast(@divTrunc(MAX_WIDTH, font.char_width(SCALE)));
    // Newlines break a row (P74-24); empty lines are skipped, since a balloon has three rows.
    var rest = std.mem.trim(u8, text, " \n");
    while (rest.len > 0) {
        if (out.count == MAX_LINES) {
            out.cut = true;
            break;
        }
        const line = rest[0 .. std.mem.indexOfScalar(u8, rest, '\n') orelse rest.len];
        var end = @min(line.len, max_chars);
        // Never split a UTF-8 sequence; a code point's bytes after the first start 10xxxxxx.
        while (end > 0 and end < line.len and (rest[end] & 0xC0) == 0x80) end -= 1;
        if (end < line.len) {
            if (std.mem.lastIndexOfScalar(u8, rest[0..end], ' ')) |sp| {
                if (sp > 0) end = sp;
            }
        }
        out.lines[out.count] = std.mem.trimEnd(u8, rest[0..end], " ");
        out.count += 1;
        rest = std.mem.trimStart(u8, rest[end..], " \n");
    }
    if (out.cut) {
        const last = out.lines[MAX_LINES - 1];
        var keep = @min(last.len, max_chars -| 3);
        // The cut can land inside a code point; back up to its first byte.
        while (keep > 0 and keep < last.len and (last[keep] & 0xC0) == 0x80) keep -= 1;
        @memcpy(ellipsis_buf[0..keep], last[0..keep]);
        @memcpy(ellipsis_buf[keep..][0..3], "...");
        out.lines[MAX_LINES - 1] = ellipsis_buf[0 .. keep + 3];
    }
    for (out.lines[0..out.count]) |line| out.width = @max(out.width, font.text_width(line, SCALE));
    return out;
}

pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };

fn overlaps(a: Rect, b: Rect) bool {
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h;
}

/// Where a balloon `w` by `h` goes: centred over `head_x`, its bottom `gap` above `head_y`,
/// kept inside a stage `stage_w` wide, then raised until it clears every rect in `placed`
/// (the balloons already set down), so the newest speaker sits highest. A stack that runs off
/// the top of the stage stays at the top and overlaps, which is the lesser harm to a reader.
pub fn place(head_x: i32, head_y: i32, w: i32, h: i32, gap: i32, stage_w: i32, placed: []const Rect) Rect {
    var r = Rect{
        .x = std.math.clamp(head_x - @divTrunc(w, 2), 4, @max(4, stage_w - w - 4)),
        .y = head_y - gap - h,
        .w = w,
        .h = h,
    };
    var again = true;
    while (again and r.y > 4) {
        again = false;
        for (placed) |p| if (overlaps(r, p)) {
            r.y = p.y - h - 2;
            again = true;
        };
    }
    r.y = @max(4, r.y);
    return r;
}

test "P72-04: a line wraps at spaces, within the widest line, and a long one is cut with an ellipsis" {
    var buf: [TEXT_LEN + 3]u8 = undefined;
    const short = wrap("Hello there.", &buf);
    try std.testing.expectEqual(@as(usize, 1), short.count);
    try std.testing.expectEqualStrings("Hello there.", short.lines[0]);
    try std.testing.expect(!short.cut);

    const long = wrap("The tide comes in over the quay and takes every rope it can reach before the morning bell has rung once", &buf);
    try std.testing.expect(long.count > 1);
    for (long.lines[0..long.count]) |line| try std.testing.expect(font.text_width(line, SCALE) <= MAX_WIDTH);
    try std.testing.expect(long.width <= MAX_WIDTH);

    var many: [200]u8 = undefined;
    for (0..40) |k| @memcpy(many[k * 5 ..][0..5], "word ");
    const huge = wrap(&many, &buf);
    try std.testing.expectEqual(MAX_LINES, huge.count);
    try std.testing.expect(huge.cut);
    try std.testing.expect(std.mem.endsWith(u8, huge.lines[MAX_LINES - 1], "..."));
    // A word wider than a line is split instead of looping.
    var solid_text: [100]u8 = undefined;
    @memset(&solid_text, 'A');
    const solid = wrap(&solid_text, &buf);
    try std.testing.expect(solid.count >= 2);
}

test "P72-04: a cut text never ends its last line inside a code point" {
    var buf: [TEXT_LEN + 3]u8 = undefined;
    // Two-byte letters in one long unbroken run, so every cut position is tried.
    var text: [TEXT_LEN]u8 = undefined;
    var shift: usize = 0;
    while (shift < 2) : (shift += 1) {
        @memset(&text, 'a');
        var k: usize = shift;
        while (k + 1 < text.len) : (k += 2) {
            text[k] = 0xC3;
            text[k + 1] = 0xA9;
        }
        const w = wrap(&text, &buf);
        try std.testing.expect(w.cut);
        try std.testing.expect(std.unicode.utf8ValidateSlice(w.lines[MAX_LINES - 1]));
    }
}

test "P72-04: a balloon stays inside the stage and overlapping speakers stack, newest highest" {
    const a = place(100, 200, 80, 30, 4, 640, &.{});
    try std.testing.expectEqual(@as(i32, 60), a.x);
    try std.testing.expectEqual(@as(i32, 166), a.y);
    // Near the left edge the balloon slides right; near the right edge, left.
    try std.testing.expectEqual(@as(i32, 4), place(5, 200, 80, 30, 4, 640, &.{}).x);
    try std.testing.expectEqual(@as(i32, 640 - 80 - 4), place(630, 200, 80, 30, 4, 640, &.{}).x);
    // A second balloon over the same head goes above the first, clear of it.
    const b = place(100, 200, 80, 30, 4, 640, &.{a});
    try std.testing.expect(b.y + b.h <= a.y);
    // Beside it, with no overlap, it stays put.
    try std.testing.expectEqual(a.y, place(400, 200, 80, 30, 4, 640, &.{a}).y);
    // A stack off the top stays on the stage.
    try std.testing.expect(place(100, 20, 80, 30, 4, 640, &.{}).y >= 4);
}

test "P72-04: balloons keep the newest four and drop each after its line's talk time" {
    var bs = Balloons{};
    try std.testing.expect(bs.push("Hero", "One."));
    // No speaker, or a name too long to match anyone, is refused so the host can box the line.
    try std.testing.expect(!bs.push("", "No speaker."));
    var long_name: [WHO_LEN + 1]u8 = undefined;
    @memset(&long_name, 'N');
    try std.testing.expect(!bs.push(&long_name, "Too long a name."));
    // Nothing to read is handled without a balloon.
    try std.testing.expect(bs.push("Hero", ""));
    try std.testing.expect(bs.push("Hero", "   "));
    try std.testing.expectEqual(@as(usize, 1), bs.count);
    _ = bs.push("Pilot", "Two.");
    _ = bs.push("Hero", "Three.");
    _ = bs.push("Pilot", "Four.");
    _ = bs.push("Hero", "Five.");
    try std.testing.expectEqual(CAPACITY, bs.count);
    try std.testing.expectEqualStrings("Two.", bs.items[0].text());
    try std.testing.expectEqualStrings("Five.", bs.items[3].text());

    bs.expire(100);
    try std.testing.expectEqual(CAPACITY, bs.count);
    // 5 bytes talk for the minimum, plus the linger.
    bs.expire(100 + talk.MIN_FRAMES + LINGER_FRAMES - 1);
    try std.testing.expectEqual(CAPACITY, bs.count);
    bs.expire(100 + talk.MIN_FRAMES + LINGER_FRAMES);
    try std.testing.expectEqual(@as(usize, 0), bs.count);
}

test "P74-17 / D-366: a line past the balloon's bytes is kept ending in dots" {
    const testing = std.testing;
    var bs = Balloons{};
    _ = bs.push("Hero", &@as([200]u8, @splat('x')));
    const kept = bs.items[0].text();
    try testing.expectEqual(TEXT_LEN, kept.len);
    try testing.expect(std.mem.endsWith(u8, kept, "..."));
}

test "P74-24: a balloon breaks at a newline and spends no row on an empty line" {
    var buf: [TEXT_LEN + 3]u8 = undefined;
    const w = wrap("Close enough.\n\n\n Goodbye.", &buf);
    try std.testing.expectEqual(@as(usize, 2), w.count);
    try std.testing.expectEqualStrings("Close enough.", w.lines[0]);
    try std.testing.expectEqualStrings("Goodbye.", w.lines[1]);
    try std.testing.expect(!w.cut);
    const four = wrap("One\nTwo\nThree\nFour", &buf);
    try std.testing.expect(four.cut);
    try std.testing.expectEqualStrings("Three...", four.lines[2]);
}
