//! Dialogue panel layout (D-077): the speaker, the spoken line, and numbered choices, word-
//! wrapped into a panel of fixed width along the bottom of the stage. Pure layout over the
//! bitmap font's fixed advance, with no drawing and no SDL, so the desktop window and the
//! browser canvas draw the same rows and the window hit-tests choices against them.

const std = @import("std");
const font = @import("font.zig");
const world_mod = @import("../world.zig");
const ask_mod = @import("../ask.zig");
const limits = @import("../text_limits.zig");

/// Rows one panel may hold: a speaker, a heading of two rows, a prompt of `PROMPT_ROWS`, and
/// nine choices of `CHOICE_ROWS`, and the hint (P74-18, D-367; P74-24, D-377).
pub const MAX_ROWS: usize = 1 + HEADING_ROWS + PROMPT_ROWS + MAX_CHOICES * CHOICE_ROWS + 1;
/// Rows a prompt may wrap to. A 480-byte prompt (`text_limits.PROMPT_TEXT`) needs ten at the 52
/// columns a portrait leaves; two more absorb word breaks, so only a prompt with line breaks of its own
/// can pass it, and that one ends in "..." (P74-24, D-377).
pub const PROMPT_ROWS: usize = limits.BOX_ROWS;
/// Rows a heading may wrap to: 64 bytes (`text_limits.PROMPT_HEADING`) at 52 columns or more.
pub const HEADING_ROWS: usize = limits.HEADING_ROWS;
/// Rows one choice may wrap to: 160 bytes at 48 columns, one more for word breaks.
pub const CHOICE_ROWS: usize = limits.CHOICE_ROWS;
/// Choices one panel lays out; matches `dialogue.MAX_CHOICES`.
pub const MAX_CHOICES: usize = 9;
/// The longest row a panel shows, in characters, a choice's `[n] ` number included. Longer
/// lines wrap; writers should keep a line within it, since a short panel reads at a glance
/// (D-084).
pub const MAX_COLUMNS: usize = 60;

pub const Metrics = struct {
    /// Panel width in pixels, borders included.
    width: i32,
    /// Font scale: 2 on desktop, 1 in the 640x360 browser canvas.
    scale: i32,
    /// Inner padding on every side.
    pad: i32,
    /// Distance from one text row to the next.
    line_h: i32,
    /// Extra space between the prompt and the first choice, and between choices.
    gap: i32,

    pub const desktop = Metrics{ .width = 1240, .scale = 2, .pad = 12, .line_h = 18, .gap = 6 };
    pub const browser = Metrics{ .width = 616, .scale = 1, .pad = 6, .line_h = 10, .gap = 3 };

    /// Characters a row holds after `indent` pixels: what fits the width, at most
    /// `MAX_COLUMNS` counted from the panel's padding.
    fn columns(self: Metrics, indent: i32) usize {
        const cw = font.char_width(self.scale);
        const usable = self.width - 2 * self.pad - indent;
        const fits: usize = @intCast(@max(1, @divTrunc(usable, cw)));
        const indent_cols: usize = @intCast(@divTrunc(indent, cw));
        return @max(1, @min(fits, MAX_COLUMNS -| indent_cols));
    }
};

pub const RowKind = enum {
    speaker,
    /// A script prompt's heading, under the speaker (P74-18, D-367).
    heading,
    prompt,
    choice,
    /// The continue hint under a click-through message (D-080).
    hint,
};

pub const Row = struct {
    kind: RowKind,
    text: []const u8,
    /// Offsets from the panel's top-left corner.
    x: i32,
    y: i32,
    /// Choice rows: the choice's index into the caller's slice.
    choice: u8 = 0,
    /// The first row of a choice carries its number, drawn as `[n]` in the indent.
    numbered: bool = false,
    /// Text was left out after this row: it is drawn with "..." after it.
    cut: bool = false,

    /// Pixels the row takes, its cut marker included.
    pub fn text_width(self: Row, scale: i32) i32 {
        const marker: []const u8 = if (self.cut) limits.MARKER else "";
        return font.text_width(self.text, scale) + font.text_width(marker, scale);
    }
};

pub const Layout = struct {
    rows: [MAX_ROWS]Row = undefined,
    row_count: usize = 0,
    /// Vertical span of each laid-out choice, from the panel's top.
    choice_top: [MAX_CHOICES]i32 = @as([MAX_CHOICES]i32, @splat(0)),
    choice_bottom: [MAX_CHOICES]i32 = @as([MAX_CHOICES]i32, @splat(0)),
    choice_count: usize = 0,
    height: i32 = 0,
    /// The panel's width, borders included: its widest row plus padding, at most
    /// `Metrics.width` (D-084). Hosts centre the panel on it.
    width: i32 = 0,
    /// Pixels a choice's text sits right of the panel padding, leaving room for `[n] `.
    indent: i32 = 0,

    /// Width of any left-hand portrait inset plus gap (`row.x` starts at `text_x`).
    text_x: i32 = 0,
    inset_w: i32 = 0,
    inset_h: i32 = 0,

    /// Sets `width` from the widest row.
    fn fit(self: *Layout, m: Metrics) void {
        var widest: i32 = self.text_x;
        for (self.slice()) |row| widest = @max(widest, row.x + row.text_width(m.scale));
        self.width = @min(m.width, widest + m.pad);
    }

    pub fn slice(self: *const Layout) []const Row {
        return self.rows[0..self.row_count];
    }

    /// The choice under a point given relative to the panel's top-left corner.
    pub fn hit(self: *const Layout, x: i32, y: i32, width: i32) ?u8 {
        const min_x: i32 = if (self.inset_w > 0) self.text_x - 4 else 0;
        if (x < min_x or x >= width) return null;
        for (0..self.choice_count) |i| {
            if (y >= self.choice_top[i] and y < self.choice_bottom[i]) return @intCast(i);
        }
        return null;
    }

    fn push(self: *Layout, row: Row) void {
        if (self.row_count == MAX_ROWS) return;
        self.rows[self.row_count] = row;
        self.row_count += 1;
    }

    /// Marks the last row pushed as cut when `rows` stop before the end of `text`, trimming it
    /// so the "..." stays within `columns`.
    fn mark_cut(self: *Layout, text: []const u8, rows: []const []const u8, columns: usize) void {
        if (self.row_count == 0 or !was_cut(text, rows)) return;
        const row = &self.rows[self.row_count - 1];
        row.text = font.prefix_chars_fit(row.text, columns -| limits.MARKER.len, row.text.len);
        row.cut = true;
    }
};

/// Splits `text` into rows of at most `columns` codepoints, breaking at newlines (P74-24) and
/// spaces and splitting a word only when it alone is longer than a row. An empty line is an
/// empty row. Writes slices of `text` to `out`; returns how many it wrote, stopping when `out`
/// is full.
pub fn wrap(text: []const u8, columns: usize, out: [][]const u8) usize {
    return wrap_lines(text, columns, out, true);
}

/// `wrap` without the empty rows, for a surface too small to spend a row on a pause.
pub fn wrap_tight(text: []const u8, columns: usize, out: [][]const u8) usize {
    return wrap_lines(text, columns, out, false);
}

fn wrap_lines(text: []const u8, columns: usize, out: [][]const u8, blanks: bool) usize {
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, std.mem.trim(u8, text, " \n"), '\n');
    while (it.next()) |line| {
        if (count == out.len) break;
        const n = wrap_one(line, columns, out[count..]);
        count += n;
        if (n == 0 and blanks and it.buffer.len > 0) {
            // A slice of the text, not "", so `was_cut` can place it.
            out[count] = line[0..0];
            count += 1;
        }
    }
    return count;
}

/// Whether `rows`, wrapped from `text`, stop before its end.
fn was_cut(text: []const u8, rows: []const []const u8) bool {
    if (rows.len == 0) return false;
    const body = std.mem.trim(u8, text, " \n");
    const last = rows[rows.len - 1];
    return @intFromPtr(last.ptr) + last.len < @intFromPtr(body.ptr) + body.len;
}

fn wrap_one(text: []const u8, columns: usize, out: [][]const u8) usize {
    const cols = @max(columns, 1);
    var count: usize = 0;
    var rest = std.mem.trim(u8, text, " ");
    while (rest.len > 0 and count < out.len) {
        var i: usize = 0;
        var cp_count: usize = 0;
        var last_space: ?usize = null;
        while (i < rest.len and cp_count < cols) : (cp_count += 1) {
            if (rest[i] == ' ') last_space = i;
            const clen = @min(std.unicode.utf8ByteSequenceLength(rest[i]) catch 1, rest.len - i);
            i += clen;
        }
        if (i == rest.len) {
            out[count] = rest;
            count += 1;
            break;
        }
        var cut: usize = i;
        if (rest[i] == ' ') {
            cut = i;
        } else if (last_space) |space| {
            if (space > 0) cut = space;
        }
        out[count] = std.mem.trimEnd(u8, rest[0..cut], " ");
        count += 1;
        rest = std.mem.trimStart(u8, rest[cut..], " ");
    }
    return count;
}

/// The running program's `name` lines (D-179), copied when a host loads a program so the many
/// places that show a name from a raw identifier (`display_name`) read the declared text. A copy,
/// not a pointer to the World, so nothing outlives the world it came from. Left undefined until
/// set: the browser module must not carry it as initialised data (D-067).
const MAX_SHOWN = 256;
const SHOWN_KEY = 64;
const SHOWN_TEXT = 96;
var shown_keys: [MAX_SHOWN][SHOWN_KEY]u8 = undefined;
var shown_key_lens: [MAX_SHOWN]u8 = undefined;
var shown_texts: [MAX_SHOWN][SHOWN_TEXT]u8 = undefined;
var shown_text_lens: [MAX_SHOWN]u8 = undefined;
var shown_count: usize = 0;
var shown_owner: usize = 0;

/// Makes every displayed name read the program's `name` lines; call when a program loads. Names
/// past the table's size or length are left derived.
pub fn use_display_names(world: *const world_mod.World) void {
    shown_count = 0;
    shown_owner = @intFromPtr(world);
    var it = world.display_names.iterator();
    while (it.next()) |entry| {
        if (shown_count == MAX_SHOWN) break;
        const key = world.get_entity_name(world_mod.EntityId.from_int(entry.key_ptr.*)) orelse continue;
        const text = entry.value_ptr.*;
        if (key.len > SHOWN_KEY or text.len > SHOWN_TEXT) continue;
        @memcpy(shown_keys[shown_count][0..key.len], key);
        shown_key_lens[shown_count] = @intCast(key.len);
        @memcpy(shown_texts[shown_count][0..text.len], text);
        shown_text_lens[shown_count] = @intCast(text.len);
        shown_count += 1;
    }
}

pub fn clear_display_names() void {
    shown_count = 0;
    shown_owner = 0;
}

/// Clears the global display-name table only if it is currently owned by `world`.
pub fn clear_display_names_for(world: *const world_mod.World) void {
    if (shown_owner == @intFromPtr(world)) {
        shown_count = 0;
        shown_owner = 0;
    }
}

fn declared_name(name: []const u8) ?[]const u8 {
    for (0..shown_count) |i| {
        if (std.mem.eql(u8, shown_keys[i][0..shown_key_lens[i]], name)) return shown_texts[i][0..shown_text_lens[i]];
    }
    return null;
}

/// What players read for an entity (D-179): the script's `name` line when it has one, else
/// the name derived from its identifier (`derive_display_name`), or a typed answer as typed.
/// Null for an entity with no name.
pub fn entity_name(world: *const world_mod.World, entity: world_mod.EntityId, buf: []u8) ?[]const u8 {
    if (world.display_text(entity)) |text| return text;
    const name = world.get_entity_name(entity) orelse return null;
    // A typed answer (P74-10, D-362) reads exactly as the player typed it.
    if (ask_mod.text_of(name)) |text| return text;
    return derive_display_name(name, buf);
}

/// `entity_name` for a thing known by its script name, such as a scene an exit names; a name
/// that is no entity is derived as before.
pub fn named(world: *const world_mod.World, name: []const u8, buf: []u8) []const u8 {
    if (world.lookup_entity(name)) |entity| {
        if (world.display_text(entity)) |text| return text;
    }
    return derive_display_name(name, buf);
}

/// Pure identifier-to-display-name formatter without reading any global display-name table.
pub fn derive_display_name(name: []const u8, buf: []u8) []const u8 {
    if (std.mem.indexOfScalar(u8, name, ' ') != null) return name;
    var n: usize = 0;
    for (name, 0..) |ch, i| {
        const after_lower = i > 0 and std.ascii.isLower(name[i - 1]);
        const ends_acronym = i > 0 and std.ascii.isUpper(name[i - 1]) and i + 1 < name.len and std.ascii.isLower(name[i + 1]);
        // A number after a word starts its own word: `Berth12` reads "Berth 12".
        const starts_number = i > 0 and std.ascii.isDigit(ch) and std.ascii.isAlphabetic(name[i - 1]);
        const split = (std.ascii.isUpper(ch) and (after_lower or ends_acronym)) or starts_number;
        if (split) {
            if (n == buf.len) return name;
            buf[n] = ' ';
            n += 1;
        }
        if (n == buf.len) return name;
        buf[n] = ch;
        n += 1;
    }
    return buf[0..n];
}

/// A display name for an entity name: `HarbourWarden` reads `Harbour Warden`, `Deckhand2` stays
/// `Deckhand2`, and `NPCPorter` reads `NPC Porter`. A space goes before an uppercase letter that
/// follows a lowercase one, or that starts a word after an acronym, so acronyms stay whole. A
/// name with an inner capital (`McAllister`) splits wrongly; give it a space in the script.
/// Names already containing spaces are returned unchanged.
pub fn display_name(name: []const u8, buf: []u8) []const u8 {
    if (declared_name(name)) |text| return text;
    return derive_display_name(name, buf);
}

/// Lays out a panel: the speaker on its own row, the prompt wrapped below it, then each choice
/// wrapped with its continuation rows indented under its text. `speaker` should already be a
/// display name. The caller draws each choice's number, so a scrolled set can start above 1.
pub fn layout(m: Metrics, speaker: []const u8, prompt: []const u8, choices: []const []const u8) Layout {
    return layout_inset(m, speaker, prompt, choices, 0, 0);
}

/// Variant of `layout` reserving a `(inset_w, inset_h)` portrait frame on the left inside the
/// panel padding (P69-04, D-330).
pub fn layout_inset(m: Metrics, speaker: []const u8, prompt: []const u8, choices: []const []const u8, inset_w: i32, inset_h: i32) Layout {
    return layout_headed(m, speaker, "", prompt, choices, inset_w, inset_h);
}

/// Variant of `layout_inset` with a prompt heading on its own rows between the speaker and the
/// prompt (P74-18, D-367). An empty `heading` adds no row.
pub fn layout_headed(m: Metrics, speaker: []const u8, heading: []const u8, prompt: []const u8, choices: []const []const u8, inset_w: i32, inset_h: i32) Layout {
    var out = Layout{};
    const cw = font.char_width(m.scale);
    // "[9] " is four characters; numbers never exceed one digit (MAX_CHOICES is 9).
    out.indent = 4 * cw;
    const has_inset = inset_w > 0 and inset_h > 0;
    const extra = if (has_inset) inset_w + m.pad else 0;
    const text_x = m.pad + extra;
    out.text_x = text_x;
    out.inset_w = if (has_inset) inset_w else 0;
    out.inset_h = if (has_inset) inset_h else 0;
    var y: i32 = m.pad;

    if (speaker.len > 0) {
        out.push(.{ .kind = .speaker, .text = speaker, .x = text_x, .y = y });
        y += m.line_h;
    }

    var heads: [HEADING_ROWS][]const u8 = undefined;
    const heading_rows = wrap_tight(heading, m.columns(extra), &heads);
    for (heads[0..heading_rows]) |part| {
        out.push(.{ .kind = .heading, .text = part, .x = text_x, .y = y });
        y += m.line_h;
    }
    out.mark_cut(heading, heads[0..heading_rows], m.columns(extra));

    var parts: [PROMPT_ROWS][]const u8 = undefined;
    const prompt_rows = wrap(prompt, m.columns(extra), &parts);
    for (parts[0..prompt_rows]) |part| {
        out.push(.{ .kind = .prompt, .text = part, .x = text_x, .y = y });
        y += m.line_h;
    }
    out.mark_cut(prompt, parts[0..prompt_rows], m.columns(extra));

    const count = @min(choices.len, MAX_CHOICES);
    if (count > 0 and (speaker.len > 0 or heading_rows > 0 or prompt_rows > 0)) y += m.gap;
    for (choices[0..count], 0..) |text, i| {
        out.choice_top[i] = y - @divTrunc(m.gap, 2);
        const rows = wrap(text, m.columns(extra + out.indent), parts[0..CHOICE_ROWS]);
        for (parts[0..@max(rows, 1)], 0..) |part, r| {
            out.push(.{
                .kind = .choice,
                .text = if (rows == 0) "" else part,
                .x = text_x + out.indent,
                .y = y,
                .choice = @intCast(i),
                .numbered = r == 0,
            });
            y += m.line_h;
        }
        out.mark_cut(text, parts[0..rows], m.columns(extra + out.indent));
        out.choice_bottom[i] = y + @divTrunc(m.gap, 2);
        y += m.gap;
    }
    out.choice_count = count;
    const text_h = y + m.pad - (if (count > 0) m.gap else 0);
    out.height = @max(text_h, if (has_inset) inset_h + 2 * m.pad else 0);
    out.fit(m);
    return out;
}

/// Lays out a click-through message (D-080): the speaker, the wrapped text, and `hint` on the
/// panel's last row, set off by a gap. An empty `hint` adds no row (`speech: timed`, D-332). A message has no choices, so `hit` finds none; the host
/// treats any click as "continue".
pub fn layout_message(m: Metrics, speaker: []const u8, text: []const u8, hint: []const u8) Layout {
    return layout_message_inset(m, speaker, text, hint, 0, 0);
}

pub fn layout_message_inset(m: Metrics, speaker: []const u8, text: []const u8, hint: []const u8, inset_w: i32, inset_h: i32) Layout {
    var out = layout_inset(m, speaker, text, &.{}, inset_w, inset_h);
    if (hint.len == 0) return out;
    const content_bottom = if (out.row_count > 0) out.rows[out.row_count - 1].y + m.line_h else m.pad;
    const y = content_bottom + m.gap;
    out.push(.{ .kind = .hint, .text = hint, .x = out.text_x, .y = y });
    const text_h = y + m.line_h + m.pad;
    const has_inset = inset_w > 0 and inset_h > 0;
    out.height = @max(text_h, if (has_inset) inset_h + 2 * m.pad else 0);
    out.fit(m);
    return out;
}

test "D-080: a message lays out its text with the hint on the last row" {
    const testing = std.testing;
    const m = Metrics{ .width = 300, .scale = 1, .pad = 6, .line_h = 10, .gap = 3 };
    const l = layout_message(m, "Harbour Warden", "The tide waits for nobody, least of all you, and least of all today.", "Click to continue");
    try testing.expectEqual(@as(usize, 0), l.choice_count);
    const rows = l.slice();
    try testing.expectEqual(RowKind.speaker, rows[0].kind);
    try testing.expectEqual(RowKind.hint, rows[rows.len - 1].kind);
    try testing.expect(rows[rows.len - 1].y > rows[rows.len - 2].y + m.line_h - 1);
    try testing.expectEqual(l.height, rows[rows.len - 1].y + m.line_h + m.pad);
    try testing.expectEqual(@as(?u8, null), l.hit(50, rows[1].y, m.width));
}

test "D-084: a panel fits its widest row and wraps at the line limit" {
    const testing = std.testing;
    const m = Metrics.desktop;
    const short = layout(m, "Harbour Warden", "Well?", &.{ "Yes.", "No." });
    // Fitted: the widest row is the speaker's name.
    try testing.expectEqual(m.pad + font.text_width("Harbour Warden", m.scale) + m.pad, short.width);
    const long_line = "The tide waits for nobody, least of all you, and least of all today, on this dock, at dusk.";
    const long = layout(m, "Harbour Warden", long_line, &.{long_line});
    try testing.expect(long.width < m.width);
    try testing.expect(long.width <= 2 * m.pad + @as(i32, MAX_COLUMNS) * font.char_width(m.scale));
    for (long.slice()) |row| {
        const cols = @as(usize, @intCast(@divTrunc(row.x - m.pad, font.char_width(m.scale)))) + row.text.len;
        try testing.expect(cols <= MAX_COLUMNS);
        try testing.expect(row.x + font.text_width(row.text, m.scale) <= long.width - m.pad);
    }
    // A narrow canvas still caps the width.
    const narrow = Metrics{ .width = 200, .scale = 1, .pad = 6, .line_h = 10, .gap = 3 };
    try testing.expect(layout(narrow, "", long_line, &.{}).width <= 200);
}

test "D-077: wrap breaks at spaces, splits only overlong words, and trims" {
    const testing = std.testing;
    var rows: [8][]const u8 = undefined;
    var n = wrap("You wield that sword like a mop handle!", 16, &rows);
    try testing.expectEqual(@as(usize, 3), n);
    try testing.expectEqualStrings("You wield that", rows[0]);
    try testing.expectEqualStrings("sword like a mop", rows[1]);
    try testing.expectEqualStrings("handle!", rows[2]);

    n = wrap("Supercalifragilistic", 8, &rows);
    try testing.expectEqual(@as(usize, 3), n);
    try testing.expectEqualStrings("Supercal", rows[0]);
    try testing.expectEqualStrings("ifragili", rows[1]);

    try testing.expectEqual(@as(usize, 1), wrap("  short  ", 40, &rows));
    try testing.expectEqualStrings("short", rows[0]);
    try testing.expectEqual(@as(usize, 0), wrap("   ", 40, &rows));
    // Output is capped at the caller's buffer.
    try testing.expectEqual(@as(usize, 2), wrap("a b c d e f", 1, rows[0..2]));
}

test "D-077: display names split CamelCase and keep acronyms and spaced names" {
    const testing = std.testing;
    var buf: [32]u8 = undefined;
    try testing.expectEqualStrings("Harbour Warden", display_name("HarbourWarden", &buf));
    try testing.expectEqualStrings("Tamsin", display_name("Tamsin", &buf));
    try testing.expectEqualStrings("NPC Porter", display_name("NPCPorter", &buf));
    try testing.expectEqualStrings("Mira Holt", display_name("Mira Holt", &buf));
    try testing.expectEqualStrings("Berth 12", display_name("Berth12", &buf));
    try testing.expectEqualStrings("Signal Lamp 2207", display_name("SignalLamp2207", &buf));
    var tiny: [4]u8 = undefined;
    try testing.expectEqualStrings("HarbourWarden", display_name("HarbourWarden", &tiny));
}

test "D-077: a panel wraps the prompt and choices and hit-tests every row of a choice" {
    const testing = std.testing;
    const m = Metrics{ .width = 300, .scale = 1, .pad = 6, .line_h = 10, .gap = 3 };
    const choices = [_][]const u8{
        "Unfortunately for you, they'll be too busy picking apart your reputation.",
        "Er... is that the time?",
    };
    const l = layout(m, "Harbour Warden", "You'll be feeding the gulls by sundown!", &choices);
    try testing.expectEqual(@as(usize, 2), l.choice_count);
    // Every row fits inside the panel.
    for (l.slice()) |row| {
        try testing.expect(row.x + font.text_width(row.text, m.scale) <= m.width - m.pad);
        try testing.expect(row.y + m.line_h <= l.height);
    }
    // The long choice takes several rows; a click on its last row selects it.
    var last_row_y: i32 = 0;
    var first_rows: usize = 0;
    for (l.slice()) |row| if (row.kind == .choice and row.choice == 0) {
        last_row_y = row.y;
        first_rows += 1;
    };
    try testing.expect(first_rows >= 2);
    try testing.expectEqual(@as(?u8, 0), l.hit(50, last_row_y + 2, m.width));
    try testing.expectEqual(@as(?u8, 1), l.hit(50, l.choice_top[1] + 4, m.width));
    try testing.expectEqual(@as(?u8, null), l.hit(50, 2, m.width));
    try testing.expectEqual(@as(?u8, null), l.hit(m.width + 1, l.choice_top[1] + 4, m.width));
}

test "P48-25: wrap counts UTF-8 codepoints and never splits multi-byte characters" {
    const testing = std.testing;
    var out: [4][]const u8 = undefined;
    // Four 2-byte codepoints + space + word = 4 codepoints in row 0, "abc" in row 1.
    const spaced = "éèêë abc";
    try testing.expectEqual(@as(usize, 2), wrap(spaced, 4, &out));
    try testing.expectEqualStrings("éèêë", out[0]);
    try testing.expectEqualStrings("abc", out[1]);

    // Unspaced multi-byte word split on codepoints, valid UTF-8 on every row.
    const solid = "éééé";
    try testing.expectEqual(@as(usize, 2), wrap(solid, 2, &out));
    try testing.expectEqualStrings("éé", out[0]);
    try testing.expectEqualStrings("éé", out[1]);
    try testing.expect(std.unicode.utf8ValidateSlice(out[0]));
    try testing.expect(std.unicode.utf8ValidateSlice(out[1]));
}

test "entity_name, named, and clear_display_names_for isolate display names per world" {
    const testing = std.testing;
    var world_a = try world_mod.World.init(testing.allocator, 256 * 1024);
    defer world_a.deinit();
    var world_b = try world_mod.World.init(testing.allocator, 256 * 1024);
    defer world_b.deinit();

    const pilot_a = try world_a.intern_entity("Pilot");
    try world_a.set_display_name(pilot_a, "Old Mara");
    const pilot_b = try world_b.intern_entity("Pilot");

    use_display_names(&world_a);
    defer clear_display_names();

    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("Old Mara", display_name("Pilot", &buf));
    try testing.expectEqualStrings("Pilot", entity_name(&world_b, pilot_b, &buf).?);
    try testing.expectEqualStrings("Pilot", named(&world_b, "Pilot", &buf));

    // Clearing for world_b does not drop world_a's table; clearing for world_a does.
    clear_display_names_for(&world_b);
    try testing.expectEqualStrings("Old Mara", display_name("Pilot", &buf));
    clear_display_names_for(&world_a);
    try testing.expectEqualStrings("Pilot", display_name("Pilot", &buf));
}

test "P69-04 / D-330: layout_inset shifts text right, grows height to frame portrait, and excludes portrait box from hits" {
    const testing = std.testing;
    const m = Metrics.desktop;
    const plain = layout(m, "Elder", "Welcome.", &.{ "Ask.", "Leave." });
    const inset = layout_inset(m, "Elder", "Welcome.", &.{ "Ask.", "Leave." }, 96, 96);

    try testing.expectEqual(m.pad, plain.text_x);
    try testing.expectEqual(m.pad + 96 + m.pad, inset.text_x);
    try testing.expect(inset.width > plain.width);
    try testing.expectEqual(@as(i32, 96 + 2 * m.pad), inset.height);
    // Clicking the portrait square does not pick a choice; clicking text to its right does.
    try testing.expectEqual(@as(?u8, null), inset.hit(24, inset.choice_top[0] + 4, inset.width));
    try testing.expectEqual(@as(?u8, 0), inset.hit(inset.text_x + 4, inset.choice_top[0] + 4, inset.width));

    const msg = layout_message_inset(m, "Elder", "Look closely.", "Click or press Enter to continue", 96, 96);
    try testing.expectEqual(@as(i32, 96 + 2 * m.pad), msg.height);
    try testing.expectEqual(msg.text_x, msg.slice()[msg.slice().len - 1].x);
}

test "D-332: a message with an empty hint lays out no hint row" {
    const testing = std.testing;
    const with = layout_message(Metrics.desktop, "Elder", "Look closely.", "Click or press Enter to continue");
    const without = layout_message(Metrics.desktop, "Elder", "Look closely.", "");
    try testing.expectEqual(with.row_count - 1, without.row_count);
    for (without.slice()) |row| try testing.expect(row.kind != .hint);
    try testing.expect(without.height < with.height);
}

test "P74-18 / D-367: a heading sits between the speaker and the prompt, and a 480-byte prompt keeps every word" {
    const testing = std.testing;
    var body_buf: [480]u8 = undefined;
    for (&body_buf, 0..) |*b, i| b.* = if (i % 8 == 7) ' ' else 'w';
    const l = layout_headed(Metrics.desktop, "Elder", "Night Shift", &body_buf, &.{ "Ask.", "Leave." }, 96, 96);
    const rows = l.slice();
    try testing.expectEqual(RowKind.speaker, rows[0].kind);
    try testing.expectEqual(RowKind.heading, rows[1].kind);
    try testing.expectEqualStrings("Night Shift", rows[1].text);
    try testing.expectEqual(RowKind.prompt, rows[2].kind);
    var kept: usize = 0;
    for (rows) |row| if (row.kind == .prompt) {
        kept += std.mem.count(u8, row.text, "w");
    };
    try testing.expectEqual(@as(usize, 420), kept);
    // No heading, no row: the panel lays out as before.
    const plain = layout_headed(Metrics.desktop, "Elder", "", "Welcome.", &.{"Ask."}, 0, 0);
    try testing.expectEqual(RowKind.prompt, plain.slice()[1].kind);
}

test "P74-24: wrap breaks at newlines, keeps or drops empty rows, and a panel marks rows it cannot hold" {
    const testing = std.testing;
    var out: [8][]const u8 = undefined;
    const text = "You were just fine!\n\n\n You are not fine.\n";
    try testing.expectEqual(@as(usize, 4), wrap(text, 40, &out));
    try testing.expectEqualStrings("You were just fine!", out[0]);
    try testing.expectEqualStrings("", out[1]);
    try testing.expectEqualStrings("", out[2]);
    try testing.expectEqualStrings("You are not fine.", out[3]);
    try testing.expectEqual(@as(usize, 2), wrap_tight(text, 40, &out));
    try testing.expectEqualStrings("You are not fine.", out[1]);

    const m = Metrics.desktop;
    const whole = layout_message(m, "", text, "");
    try testing.expectEqual(@as(usize, 4), whole.row_count);
    try testing.expect(!whole.rows[3].cut);
    try testing.expectEqual(whole.rows[0].y + 3 * m.line_h, whole.rows[3].y);

    // Fourteen lines in a panel of twelve rows: the twelfth says that more was written.
    const tall = layout_message(m, "", "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14", "");
    try testing.expectEqual(PROMPT_ROWS, tall.row_count);
    try testing.expect(tall.rows[PROMPT_ROWS - 1].cut);
    try testing.expect(!tall.rows[PROMPT_ROWS - 2].cut);
    const pick = layout(m, "", "", &.{"a\nb\nc\nd\ne\nf"});
    try testing.expectEqual(CHOICE_ROWS, pick.row_count);
    try testing.expect(pick.rows[CHOICE_ROWS - 1].cut);
}
