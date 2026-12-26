//! The display limits on script text, in one table (P74-17, D-366). Each names the most bytes
//! one surface shows of a line; the run-time copy into that surface cuts a longer line and
//! ends it with `MARKER`, so a reader sees that something was left out, and the compiler warns
//! when a line's literal text already passes the surface it reaches. Pure data with no display
//! code, so the compiler, the VM, and both hosts read the same numbers.

const std = @import("std");

/// What ends a cut line. Plain ASCII, so every font draws it (balloons already end a cut line
/// this way).
pub const MARKER = "...";

/// A message box: `speech: click` and `speech: timed`, a `speech: above` line whose speaker is
/// off the stage, and narration under those styles (D-332, D-352).
pub const BOX_TEXT: usize = 256;
/// A speech balloon over its speaker (`speech: above`, D-352), before it wraps to three lines.
pub const BALLOON_TEXT: usize = 160;
/// One line of the message log under the stage, and the banner (D-099, D-333).
pub const LOG_LINE: usize = 512;
/// One choice's text in the dialogue panel (D-077).
pub const CHOICE_TEXT: usize = 160;
/// A choice set's prompt in the dialogue panel: its eight wrapped rows of 60 columns (P74-18,
/// D-367).
pub const PROMPT_TEXT: usize = 480;
/// A prompt's heading, on its own row under the speaker (P74-18, D-367).
pub const PROMPT_HEADING: usize = 64;
/// An `ask` prompt in the command bar (D-362).
pub const ASK_PROMPT: usize = 160;
/// Rows each surface shows (P74-24, D-377): a message box or a prompt, a prompt's heading, one
/// choice, and a balloon.
pub const BOX_ROWS: usize = 12;
pub const HEADING_ROWS: usize = 2;
pub const CHOICE_ROWS: usize = 5;
pub const BALLOON_ROWS: usize = 3;
/// A line after its placeholders are filled in (`{count ...}`, `{Rel(S)}`, D-227, D-356).
pub const RENDERED_LINE: usize = 512;
/// A speaker's display name over a message box.
pub const SPEAKER_NAME: usize = 32;
/// Message boxes waiting at once; a later one is dropped and counted, never blocking a tick.
pub const MESSAGE_QUEUE: usize = 8;
/// A status line's columns: one scale-2 row of the 1280-pixel stage inside its 20-pixel
/// margins holds 77; one is left for the cut marker's breathing room (P74-19, D-368).
pub const STATUS_COLUMNS: usize = 76;
/// A status line's bytes: four per column covers any UTF-8 character.
pub const STATUS_TEXT: usize = STATUS_COLUMNS * 4;

/// A game's title (P76-07, D-390): two rows of the opening card at a size read across a room.
pub const TITLE_COLUMNS: usize = 48;
pub const TITLE_TEXT: usize = TITLE_COLUMNS * 4;

/// The longest prefix of `text` within `max_bytes` that ends on a whole UTF-8 character.
pub fn utf8_prefix(text: []const u8, max_bytes: usize) []const u8 {
    if (text.len <= max_bytes) return text;
    var i: usize = 0;
    while (i < max_bytes) {
        const clen = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        if (i + clen > max_bytes) break;
        i += clen;
    }
    return text[0..i];
}

/// Copies `text` into `dest` and returns the bytes written. A line longer than `dest` keeps as
/// many whole characters as leave room for `MARKER`, then the marker, so the cut shows.
pub fn fit(dest: []u8, text: []const u8) []u8 {
    if (text.len <= dest.len) {
        @memcpy(dest[0..text.len], text);
        return dest[0..text.len];
    }
    if (dest.len < MARKER.len) {
        const kept = utf8_prefix(text, dest.len);
        @memcpy(dest[0..kept.len], kept);
        return dest[0..kept.len];
    }
    const kept = utf8_prefix(text, dest.len - MARKER.len);
    @memcpy(dest[0..kept.len], kept);
    @memcpy(dest[kept.len..][0..MARKER.len], MARKER);
    return dest[0 .. kept.len + MARKER.len];
}

/// The bytes of a line's text outside its `{...}` placeholders: what the line shows at the
/// least, since a placeholder may print nothing. The compiler warns on this measure.
pub fn literal_len(text: []const u8) usize {
    var len: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '{') {
            if (std.mem.indexOfScalarPos(u8, text, i + 1, '}')) |close| {
                i = close;
                continue;
            }
        }
        len += 1;
    }
    return len;
}

/// How a script writes a line break inside quoted text (P74-24, D-377). Any other backslash is
/// an ordinary character.
pub const BREAK = "\\n";

/// Whether `text`, as the script wrote it, holds a line break.
pub fn has_break(text: []const u8) bool {
    return std.mem.indexOf(u8, text, BREAK) != null;
}

/// Script text as players read it: each `\n` becomes a newline byte, and where the quoted
/// string itself runs onto the next script line, that newline and the indentation around it
/// become one space, so wrapping the source never breaks the shown text (P74-24, D-377). The
/// compiler calls this where it stores text; the AST keeps the source's own slice, which
/// diagnostics locate by address and the Studio writes back. Never longer than `text`.
pub fn authored(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    var out = try std.ArrayList(u8).initCapacity(allocator, text.len);
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < text.len) {
        if (std.mem.startsWith(u8, text[i..], BREAK)) {
            out.appendAssumeCapacity('\n');
            i += BREAK.len;
        } else if (text[i] == '\n') {
            while (out.items.len > 0 and std.mem.indexOfScalar(u8, " \t\r", out.items[out.items.len - 1]) != null) out.items.len -= 1;
            while (i < text.len and std.mem.indexOfScalar(u8, " \t\r\n", text[i]) != null) i += 1;
            // After a written break the next row starts clean, without the fold's space.
            if (out.items.len > 0 and out.items[out.items.len - 1] != '\n') out.appendAssumeCapacity(' ');
        } else {
            out.appendAssumeCapacity(text[i]);
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

/// The rows a text's own breaks make before any wrapping: the least it takes to show. `blanks`
/// counts empty rows between lines, which small surfaces drop.
pub fn break_rows(text: []const u8, blanks: bool) usize {
    var rows: usize = 0;
    var it = std.mem.splitScalar(u8, std.mem.trim(u8, text, " \n"), '\n');
    while (it.next()) |line| {
        if (blanks or std.mem.trim(u8, line, " ").len > 0) rows += 1;
    }
    return rows;
}

/// Prints text on one line, each break as the script writes it, for transcripts that hold one
/// event per line.
pub const OneLine = struct {
    text: []const u8,

    pub fn format(self: OneLine, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        var it = std.mem.splitScalar(u8, self.text, '\n');
        try writer.writeAll(it.first());
        while (it.next()) |line| {
            try writer.writeAll(BREAK);
            try writer.writeAll(line);
        }
    }
};

/// Whether `text` holds a `{...}` placeholder.
pub fn has_placeholder(text: []const u8) bool {
    const open = std.mem.indexOfScalar(u8, text, '{') orelse return false;
    return std.mem.indexOfScalarPos(u8, text, open + 1, '}') != null;
}

test "P74-17: fit keeps a short line and marks a cut one on a whole character" {
    const testing = std.testing;
    var buf: [8]u8 = undefined;
    try testing.expectEqualStrings("short", fit(&buf, "short"));
    try testing.expectEqualStrings("12345...", fit(&buf, "123456789"));
    // "é" is two bytes; the cut never splits it.
    try testing.expectEqualStrings("1234...", fit(&buf, "1234éé6789"));
    var tiny: [2]u8 = undefined;
    try testing.expectEqualStrings("ab", fit(&tiny, "abc"));
    try testing.expectEqual(@as(usize, 8), literal_len("Coins: {Coins(Hero)}."));
    try testing.expect(has_placeholder("Take {n}."));
    try testing.expect(!has_placeholder("A { lone brace"));
}

test "P74-24: a written break is a newline, a source line break is a space, other backslashes stay" {
    const testing = std.testing;
    const a = testing.allocator;
    const cases = [_][2][]const u8{
        .{ "One\\nTwo", "One\nTwo" },
        .{ "One\\n\\nTwo", "One\n\nTwo" },
        .{ "One \r\n    two", "One two" },
        .{ "One\\n\n    Two", "One\nTwo" },
        .{ "a\\b \\", "a\\b \\" },
    };
    for (cases) |case| {
        const got = try authored(a, case[0]);
        defer a.free(got);
        try testing.expectEqualStrings(case[1], got);
    }
    try testing.expectEqual(@as(usize, 3), break_rows("One\n\nTwo\n", true));
    try testing.expectEqual(@as(usize, 2), break_rows("One\n\nTwo\n", false));
    var buf: [32]u8 = undefined;
    try testing.expectEqualStrings("One\\n\\nTwo", try std.fmt.bufPrint(&buf, "{f}", .{OneLine{ .text = "One\n\nTwo" }}));
}
