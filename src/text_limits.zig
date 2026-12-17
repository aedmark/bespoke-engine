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
