//! The phone panel (P76-05, D-387): what the window draws as words, as rows a page can show as
//! text and buttons. A row of drawn text is 16 of the frame's 1280 pixels, so on a phone it is
//! under 5 CSS pixels tall; there the page shows these rows below the picture instead.
//!
//! The rows are read from the window and its frame each time, in the order a page shows them,
//! so the panel can never say something the picture does not. Pressing one is
//! `WasmRuntime.press_row`, which does what a click on the drawn thing does.
const std = @import("std");
const display_mod = @import("display.zig");
const renderer = @import("display/renderer.zig");
const menu_mod = @import("display/menu.zig");
const text_limits = @import("text_limits.zig");

/// What a row is. The numbers are what a page reads, so they are only ever added to.
pub const Kind = enum(u8) {
    /// The open menu: its title, its notes, and its rows. `arg` is the row, and a volume's
    /// `value` its step.
    title = 0,
    note = 1,
    entry = 2,
    volume = 3,
    /// The player's status line, and the message log's lines, oldest first.
    status = 4,
    log = 5,
    /// A message or an open dialogue. `arg` of a choice is its place in the set.
    speaker = 6,
    heading = 7,
    line = 8,
    next = 9,
    choice = 10,
    /// The typed-command field, whose text is what it says while empty, and its button.
    type = 11,
    send = 12,
    /// The verb and what is under the finger.
    sentence = 13,
    verb = 14,
    item = 15,
    member = 16,
    /// A note of the distaff; `arg` is its degree.
    note_key = 17,
    hint = 18,
};

/// Bits of a row's second byte.
pub const PICKED: u8 = 1;
/// Pressing it now does nothing.
pub const WAITS: u8 = 2;

/// Bytes before each row's text: kind, flags, `arg`, `value`, and the text's length, low byte
/// first.
pub const HEAD: usize = 6;
/// Room for the longest page: a prompt, its nine choices, the log, and the bars under them.
pub const CAPACITY: usize = 8192;

pub const Rows = struct {
    buf: [CAPACITY]u8 = undefined,
    len: usize = 0,

    /// Adds a row; text past the room left ends in "...".
    fn add(self: *Rows, kind: Kind, flags: u8, arg: usize, value: u8, text: []const u8) void {
        if (self.len + HEAD > CAPACITY) return;
        const shown = text_limits.fit(self.buf[self.len + HEAD ..], text);
        self.buf[self.len..][0..HEAD].* = .{ @intFromEnum(kind), flags, @intCast(arg), value, @intCast(shown.len & 0xFF), @intCast(shown.len >> 8) };
        self.len += HEAD + shown.len;
    }

    /// A line of words; an empty one is no row.
    fn say(self: *Rows, kind: Kind, text: []const u8) void {
        if (text.len > 0) self.add(kind, 0, 0, 0, text);
    }

    pub fn bytes(self: *const Rows) []const u8 {
        return self.buf[0..self.len];
    }
};

pub const Row = struct { kind: Kind, flags: u8, arg: u8, value: u8, text: []const u8 };

/// Reads the rows back, as a page does.
pub const Reader = struct {
    rest: []const u8,

    pub fn next(self: *Reader) ?Row {
        if (self.rest.len < HEAD) return null;
        const h = self.rest[0..HEAD];
        const n = @as(usize, h[4]) | @as(usize, h[5]) << 8;
        defer self.rest = self.rest[HEAD + n ..];
        return .{ .kind = @enumFromInt(h[0]), .flags = h[1], .arg = h[2], .value = h[3], .text = self.rest[HEAD..][0..n] };
    }
};

/// What the runtime knows that its window does not.
pub const State = struct {
    /// A scripted beat or an ended game takes no click on the world (D-274, D-275).
    locked: bool = false,
    /// The script has goals to give hints about.
    hints: bool = false,
};

pub fn build(out: *Rows, w: *renderer.DisplayWindow, frame: *const display_mod.RenderFrame, state: State) void {
    out.len = 0;
    // The menu lies over the game, which waits behind it.
    if (w.menu.open) return menu_rows(out, w);
    const chrome = w.chrome_visible(frame);
    if (chrome and !w.dev_hud) out.say(.status, frame.get_status());
    if (chrome and w.log_visible) for (0..w.log_count) |i| out.say(.log, w.log_line(i));

    const waiting = w.messages.front();
    if (waiting) |beat| {
        out.say(.speaker, beat.speaker());
        out.say(.line, beat.text());
        out.add(.next, 0, 0, 0, w.menu.words(.touch_continue));
    } else if (w.active_balloon) |*b| {
        out.say(.speaker, b.get_speaker_name());
        out.say(.heading, b.get_heading());
        out.say(.line, b.get_text());
        for (0..b.choice_count) |i| out.add(.choice, if (state.locked) WAITS else 0, i, 0, b.get_choice(i));
    }
    // `speech: above` lines are over their speakers' heads, and in the log only if it shows.
    for (w.balloons.items[0..w.balloons.count]) |*b| if (!b.boxed) {
        out.say(.speaker, renderer.words(b.who()));
        out.say(.line, b.text());
    };
    if (!chrome) return;

    if (w.command_bar_shown(frame)) {
        out.add(.type, 0, 0, 0, if (frame.asking()) frame.get_ask_prompt() else w.menu.words(.touch_type));
        out.add(.send, 0, 0, 0, w.menu.words(.touch_send));
    }
    // A click with a message up reads it, so the bars wait for that too.
    const held: u8 = if (state.locked or waiting != null) WAITS else 0;
    const vs = w.sync_verbset(frame);
    var sentence_buf: [128]u8 = undefined;
    // With only an item in hand the sentence is mouse help, and the item reads as picked.
    if (w.hovered_actor != null or w.hovered_hotspot != null or w.hovered_wp != null) {
        if (w.action_sentence(frame, vs, &sentence_buf)) |sentence| out.say(.sentence, sentence);
    }
    if (vs) |set| {
        for (set.verbs, 0..) |v, i| out.add(.verb, held | picked(i == w.active_custom_verb), i, 0, v.label);
    } else for (std.enums.values(renderer.AdventureVerb), 0..) |v, i| {
        out.add(.verb, held | picked(v == w.active_verb), i, 0, v.label());
    }
    for (frame.inventory[0..frame.inventory_count], 0..) |*item, i| {
        out.add(.item, held | picked(w.selected_inventory_item == i), i, 0, renderer.words(item.get_name()));
    }
    if (frame.party_count > 1) for (frame.party[0..frame.party_count], 0..) |*member, i| {
        out.add(.member, held | picked(i == frame.active_party_index), i, 0, renderer.words(member.get_name()));
    };
    if (frame.distaff.enabled) for (renderer.DISTAFF_NOTE_NAMES[0..frame.distaff.effective_slots()], 0..) |name, i| {
        out.add(.note_key, held | if (i < frame.distaff.reach) 0 else WAITS, i, 0, name);
    };
    if (state.hints) out.add(.hint, held, 0, 0, w.menu.words(.touch_hint));
}

fn picked(yes: bool) u8 {
    return if (yes) PICKED else 0;
}

fn menu_rows(out: *Rows, w: *renderer.DisplayWindow) void {
    const menu = &w.menu;
    // The State page is a developer's graph, which only the picture can show.
    out.say(.title, menu.title());
    if (menu.page == .ending) out.say(.note, menu.ended());
    out.say(.note, menu.status());
    if (menu.page == .help) {
        // The drawn page's own lines name a mouse and keys, unless the game wrote them.
        const own = menu.words(.menu_help_text);
        out.say(.note, if (own.len > 0) own else menu.words(if (w.show_stage_chrome) .help_tap else .help_typed));
    }
    var list: [menu_mod.MAX_ROWS]menu_mod.Row = undefined;
    for (menu.rows(&list), 0..) |row, i| {
        const on = picked(i == menu.selected);
        switch (row) {
            .volume => |volume| out.add(.volume, on, i, menu.level(volume), menu.row_label(row)),
            .slot => |slot| {
                const says = w.slot_words(slot);
                var buf: [180]u8 = undefined;
                const text = if (says.time().len > 0)
                    std.fmt.bufPrint(&buf, "{d}. {s}\n{s}", .{ slot + 1, says.name(), says.time() }) catch says.name()
                else
                    std.fmt.bufPrint(&buf, "{d}. {s}", .{ slot + 1, says.name() }) catch says.name();
                const empty = menu.page == .load and !menu.occupied[slot];
                out.add(.entry, on | if (empty) WAITS else 0, i, 0, text);
            },
            else => out.add(.entry, on, i, 0, menu.row_label(row)),
        }
    }
}

test "P76-05: rows read back as they were written, and text past the room is cut" {
    const testing = std.testing;
    var rows = Rows{};
    rows.add(.choice, WAITS, 3, 0, "Leave.");
    rows.say(.line, "");
    const long: [CAPACITY]u8 = @splat('x');
    rows.add(.line, 0, 0, 7, &long);
    rows.add(.verb, 0, 0, 0, "LOOK");
    try testing.expect(rows.len <= CAPACITY);
    var it = Reader{ .rest = rows.bytes() };
    const first = it.next().?;
    try testing.expectEqual(Kind.choice, first.kind);
    try testing.expectEqual(@as(u8, 3), first.arg);
    try testing.expectEqual(WAITS, first.flags);
    try testing.expectEqualStrings("Leave.", first.text);
    const cut = it.next().?;
    try testing.expectEqual(@as(u8, 7), cut.value);
    try testing.expect(cut.text.len > 256 and std.mem.endsWith(u8, cut.text, "..."));
    try testing.expect(it.next() == null);
}
