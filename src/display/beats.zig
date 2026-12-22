//! Click-through messages (D-080): a short queue of lines, each shown alone in the dialogue
//! panel until the player clicks or presses a key, so a burst of results (a spoken line, who
//! took the round, the score) is read one piece at a time instead of crammed into one banner.
//! While any message waits, the panel's choices stay hidden and unanswerable. The queue holds
//! copies, not slices, so a host may queue text from a scratch buffer, and is pure data with
//! no SDL, so the desktop window and the browser canvas share it.

const std = @import("std");
const dialogue_panel = @import("dialogue_panel.zig");
const font = @import("font.zig");
const limits = @import("../text_limits.zig");

/// Messages one queue holds. A host queues a few per event; more are dropped and counted, not
/// failed (D-366). The sizes are the shared display limits (`text_limits.zig`).
pub const CAPACITY: usize = limits.MESSAGE_QUEUE;
pub const SPEAKER_LEN: usize = limits.SPEAKER_NAME;
pub const TEXT_LEN: usize = limits.BOX_TEXT;

/// `Speaker: text`, or the text alone for narration: how a dropped message reads in the log.
pub fn log_form(speaker: []const u8, text: []const u8, buf: []u8) []const u8 {
    if (speaker.len == 0 or std.mem.eql(u8, speaker, STAGE)) return limits.fit(buf, text);
    var raw_buf: [SPEAKER_LEN]u8 = undefined;
    var name_buf: [SPEAKER_LEN]u8 = undefined;
    const name = limits.fit(&name_buf, dialogue_panel.display_name(speaker, &raw_buf));
    return std.fmt.bufPrint(buf, "{s}: {s}", .{ name, text }) catch limits.fit(buf, text);
}

/// What the panel's last row says while a message shows.
pub const HINT = "Click or press Enter to continue";

pub const Beat = struct {
    speaker_buf: [SPEAKER_LEN]u8 = undefined,
    speaker_len: usize = 0,
    /// The speaker's entity name as queued, so the window can keep that person talking while
    /// the message waits (D-298); empty for narration.
    who_buf: [SPEAKER_LEN]u8 = undefined,
    who_len: usize = 0,
    text_buf: [TEXT_LEN]u8 = undefined,
    text_len: usize = 0,

    /// The speaker's display name; empty for narration.
    pub fn speaker(self: *const Beat) []const u8 {
        return self.speaker_buf[0..self.speaker_len];
    }

    /// The speaker's entity name, as queued; empty for narration or a name too long to keep.
    pub fn who(self: *const Beat) []const u8 {
        return self.who_buf[0..self.who_len];
    }

    pub fn text(self: *const Beat) []const u8 {
        return self.text_buf[0..self.text_len];
    }
};

/// The narrator of `say Scene:` and `narrate`, `parser.STAGE_SPEAKER`.
const STAGE = "Scene";

pub const Beats = struct {
    items: [CAPACITY]Beat = undefined,
    head: usize = 0,
    count: usize = 0,
    /// The display frame the message showing now was first seen on, for `speech: timed`
    /// (D-332); null until `expire` sees it. Kept per queue, not per beat, since only the front
    /// one is on screen.
    shown_since: ?u64 = null,
    /// `speech: timed` (D-332): boxes close on their own, so they show no "click to continue"
    /// hint. Set by the host from the script; `clear` keeps it, since it belongs to the game.
    timed: bool = false,
    /// Messages dropped because the queue was full (P74-17, D-366). The log still has each
    /// line; the developer HUD shows the count. `clear` resets it with the queue.
    dropped: u32 = 0,

    /// Queues one message. `speaker` is an entity name or empty; it is stored as a display name
    /// (`HarbourWarden` reads `Harbour Warden`, D-077). Text longer than `TEXT_LEN` is cut and
    /// ends in "..." (D-366); empty text is ignored, and a full queue counts the message as
    /// dropped, so a host never fails a tick over a message.
    pub fn push(self: *Beats, speaker: []const u8, text: []const u8) void {
        _ = self.push_or_drop(speaker, text);
    }

    /// `push`, saying whether the message was dropped for a full queue, so a host that has not
    /// logged the line yet can log it instead (D-366).
    pub fn push_or_drop(self: *Beats, speaker: []const u8, text: []const u8) bool {
        if (text.len == 0) return false;
        if (self.count == CAPACITY) {
            self.dropped +|= 1;
            return true;
        }
        const slot = &self.items[(self.head + self.count) % CAPACITY];
        slot.* = .{};
        var name_buf: [SPEAKER_LEN]u8 = undefined;
        // The stage narrates without a name (D-340), as in the log.
        if (!std.mem.eql(u8, speaker, STAGE)) slot.speaker_len = limits.fit(&slot.speaker_buf, dialogue_panel.display_name(speaker, &name_buf)).len;
        // A cut entity name would match nobody, so it is left empty rather than truncated.
        if (speaker.len <= SPEAKER_LEN) {
            slot.who_len = speaker.len;
            @memcpy(slot.who_buf[0..slot.who_len], speaker);
        }
        slot.text_len = limits.fit(&slot.text_buf, text).len;
        self.count += 1;
        return false;
    }

    /// The message showing now.
    pub fn front(self: *const Beats) ?*const Beat {
        if (self.count == 0) return null;
        return &self.items[self.head];
    }

    /// Dismisses the message showing now; true if there was one.
    pub fn advance(self: *Beats) bool {
        if (self.count == 0) return false;
        self.head = (self.head + 1) % CAPACITY;
        self.count -= 1;
        self.shown_since = null;
        return true;
    }

    /// `speech: timed` (D-332): dismisses the message showing now once it has been on screen for
    /// `frames` display frames, counted from the first call that saw it at `clock`. The caller
    /// passes the line's talk time (`talk.frames_for`), so a box closes as its speaker stops
    /// talking. True when a message was dismissed. A click still dismisses early.
    pub fn expire(self: *Beats, clock: u64, frames: u64) bool {
        if (self.count == 0) {
            self.shown_since = null;
            return false;
        }
        const since = self.shown_since orelse {
            self.shown_since = clock;
            return false;
        };
        // A clock set back (a page reload of the frame counter) restarts the wait, never wraps.
        if (clock < since) {
            self.shown_since = clock;
            return false;
        }
        if (clock - since < frames) return false;
        return self.advance();
    }

    /// The continue hint under the message showing now: none when boxes close on their own.
    pub fn hint(self: *const Beats) []const u8 {
        return if (self.timed) "" else HINT;
    }

    pub fn pending(self: *const Beats) bool {
        return self.count > 0;
    }

    pub fn clear(self: *Beats) void {
        self.head = 0;
        self.count = 0;
        self.dropped = 0;
        self.shown_since = null;
    }
};

test "D-080: messages show one at a time, in order, with display names" {
    const testing = std.testing;
    var q = Beats{};
    try testing.expect(q.front() == null);
    q.push("HarbourWarden", "The tide waits for nobody, least of all you.");
    q.push("", "Their point.");
    q.push("", "");
    q.push("", "Points: you 0, Harbour Warden 1.");
    try testing.expectEqual(@as(usize, 3), q.count);
    try testing.expectEqualStrings("Harbour Warden", q.front().?.speaker());
    try testing.expectEqualStrings("HarbourWarden", q.front().?.who());
    try testing.expect(q.advance());
    try testing.expectEqualStrings("", q.front().?.speaker());
    try testing.expectEqualStrings("Their point.", q.front().?.text());
    try testing.expect(q.advance());
    try testing.expectEqualStrings("Points: you 0, Harbour Warden 1.", q.front().?.text());
    try testing.expect(q.advance());
    try testing.expect(!q.advance());
    try testing.expect(!q.pending());
}

test "D-080: a full queue drops further messages and wraps after advancing" {
    const testing = std.testing;
    var q = Beats{};
    for (0..CAPACITY + 2) |_| q.push("", "line");
    try testing.expectEqual(CAPACITY, q.count);
    _ = q.advance();
    q.push("", "last");
    var seen: usize = 0;
    var last: []const u8 = "";
    while (q.front()) |b| : (_ = q.advance()) {
        last = b.text();
        seen += 1;
    }
    try testing.expectEqual(CAPACITY, seen);
    try testing.expectEqualStrings("last", last);
    // Copies, not slices: the source buffer may change after queueing.
    var scratch = [_]u8{ 'a', 'b' };
    q.push("", &scratch);
    scratch[0] = 'z';
    try testing.expectEqualStrings("ab", q.front().?.text());
}

test "D-332: a timed message closes after its frames, counted from when it was first seen" {
    const testing = std.testing;
    var q = Beats{};
    try testing.expect(!q.expire(10, 60));
    q.push("Osgood", "Docking in ten.");
    q.push("", "Second.");
    // First sight starts the wait; it is not dismissed on the same frame.
    try testing.expect(!q.expire(100, 60));
    try testing.expect(!q.expire(159, 60));
    try testing.expect(q.expire(160, 60));
    try testing.expectEqualStrings("Second.", q.front().?.text());
    // The next message waits its own full time from when it is first seen.
    try testing.expect(!q.expire(200, 60));
    try testing.expect(!q.expire(259, 60));
    // A clock set back restarts the wait instead of wrapping.
    try testing.expect(!q.expire(5, 60));
    try testing.expect(!q.expire(64, 60));
    try testing.expect(q.expire(65, 60));
    try testing.expect(!q.pending());
}

test "D-332: timed boxes show no continue hint" {
    const testing = std.testing;
    var q = Beats{};
    try testing.expectEqualStrings(HINT, q.hint());
    q.timed = true;
    q.clear();
    try testing.expectEqualStrings("", q.hint());
}

test "P74-17 / D-366: a long message ends in dots, and a ninth is dropped and counted" {
    const testing = std.testing;
    var q = Beats{};
    var long: [300]u8 = undefined;
    for (0..60) |k| @memcpy(long[k * 5 ..][0..5], "word ");
    q.push("", &long);
    const shown = q.front().?.text();
    try testing.expectEqual(TEXT_LEN, shown.len);
    try testing.expect(std.mem.endsWith(u8, shown, "..."));
    for (0..CAPACITY - 1) |_| q.push("Hero", "Hello.");
    try testing.expectEqual(@as(u32, 0), q.dropped);
    try testing.expect(q.push_or_drop("Hero", "One too many."));
    q.push("Hero", "And another.");
    try testing.expectEqual(@as(u32, 2), q.dropped);
    try testing.expectEqual(CAPACITY, q.count);
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("Harbour Warden: Mind the rope.", log_form("HarbourWarden", "Mind the rope.", &buf));
    try testing.expectEqualStrings("The tide turns.", log_form("", "The tide turns.", &buf));
    q.clear();
    try testing.expectEqual(@as(u32, 0), q.dropped);
}

test "D-340: a narrated message shows no speaker" {
    var beats = Beats{};
    beats.push("Scene", "The tide turns.");
    beats.push("Rook", "It does.");
    try std.testing.expectEqualStrings("", beats.front().?.speaker());
    _ = beats.advance();
    try std.testing.expectEqualStrings("Rook", beats.front().?.speaker());
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("The tide turns.", log_form("Scene", "The tide turns.", &buf));
}
