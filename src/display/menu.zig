//! The game menu (P76-02, D-384): Resume, Save, Load, Restart, Sound, Help, the same in the
//! browser and on the desktop. This file holds what the menu offers, where its rows are, and
//! what a key or a click picks; the window draws it, and the host carries the choice out. It is
//! window state only: opening the menu is no turn, writes no fact, and is never saved.
//!
//! A script rewords an entry with its phrase (`phrase MenuSave: "Keep"`) and leaves one out by
//! giving it no text (`phrase MenuHelp: ""`). Its layout is the engine's.
const std = @import("std");
const world_mod = @import("../world.zig");
const phrase_mod = @import("../phrase.zig");
const command_mod = @import("../command.zig");
const audio_mod = @import("../audio.zig");
const World = world_mod.World;

/// Save slots a player sees. The first is also the one a typed SAVE and the desktop's F5 write.
pub const SLOTS: u8 = 4;
/// The most rows a page holds: every entry.
pub const MAX_ROWS: usize = @typeInfo(Entry).@"enum".field_names.len;

pub const Entry = enum { resume_game, save, load, restart, sound, help, state, quit };

pub const Page = enum {
    main,
    save,
    load,
    /// Asked first, because each throws away something the player cannot get back.
    confirm_restart,
    confirm_save,
    /// Sound on or off, and the two volumes (P76-03, D-385).
    sound,
    help,
    /// The state inspector (D-058), a developer's page: offered only with the developer HUD.
    state,
};

pub const Row = union(enum) { entry: Entry, slot: u8, confirm, sound_switch, volume: Volume, back };

pub const Volume = enum { music, effects };

/// What a key or a click picked. The menu has already closed or changed page itself.
pub const Choice = union(enum) {
    /// The menu dealt with it: a page opened, or nothing was there.
    none,
    closed,
    save: u8,
    load: u8,
    restart,
    /// The sound was turned on or off; the host does it, since a browser's page owns its sound.
    sound,
    /// `GameMenu.sound` holds a new volume.
    volume,
    quit,
};

/// What this host can do now. An entry shows when the host offers it and its phrase has text.
pub const Offers = struct {
    /// Slots the host can keep, up to `SLOTS`; with none, Save and Load are not shown.
    slots: u8 = 0,
    restart: bool = false,
    sound: bool = false,
    /// The game has music, so its volume is worth a row.
    music: bool = false,
    state: bool = false,
    quit: bool = false,
};

pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };

pub const Input = enum { up, down, left, right, enter, back, close };

pub const GameMenu = struct {
    open: bool = false,
    page: Page = .main,
    selected: usize = 0,
    offers: Offers = .{},
    /// Whose phrases the entries read; null reads English.
    world: ?*const World = null,
    /// The game has ended, so there is nothing to save.
    over: bool = false,
    /// What the player chose. The window passes it to the synthesizer.
    sound: audio_mod.PlayerSound = .{},
    /// Which slots hold a game, refreshed by the window before each key, click, and draw.
    occupied: [SLOTS]bool = @splat(false),
    /// A `clock: turns` game counts a slot's time in turns.
    turns: bool = false,
    /// The player's character never walks (D-375), so Help does not mention walking.
    unseen: bool = false,
    /// The script's buttons, borrowed from the program, for Help.
    buttons: []const command_mod.ButtonDecl = &.{},
    /// The slot a "save over this game?" question is about.
    pending: u8 = 0,
    status_buf: [96]u8 = undefined,
    status_len: usize = 0,

    pub fn words(self: *const GameMenu, key: phrase_mod.Key) []const u8 {
        return if (self.world) |w| phrase_mod.text(w, key) else phrase_mod.entry(key).english;
    }

    pub fn label(self: *const GameMenu, entry: Entry) []const u8 {
        return switch (entry) {
            .resume_game => self.words(.menu_resume),
            .save => self.words(.menu_save),
            .load => self.words(.menu_load),
            .restart => self.words(.menu_restart),
            .sound => self.words(.menu_sound),
            .help => self.words(.menu_help),
            .quit => self.words(.menu_quit),
            // A developer's page, so not a phrase.
            .state => "State",
        };
    }

    pub fn sound_label(self: *const GameMenu) []const u8 {
        return self.words(if (self.sound.on) .menu_sound_on else .menu_sound_off);
    }

    /// What a row says, but for a slot or a volume, which say more than one thing.
    pub fn row_label(self: *const GameMenu, row: Row) []const u8 {
        return switch (row) {
            .entry => |entry| self.label(entry),
            .confirm => self.label(if (self.page == .confirm_save) .save else .restart),
            .sound_switch => self.sound_label(),
            .volume => |volume| self.volume_label(volume),
            .back => self.words(.menu_back),
            .slot => "",
        };
    }

    pub fn volume_label(self: *const GameMenu, volume: Volume) []const u8 {
        return self.words(if (volume == .music) .menu_music else .menu_effects);
    }

    pub fn level(self: *const GameMenu, volume: Volume) u8 {
        return if (volume == .music) self.sound.music else self.sound.effects;
    }

    pub fn set_level(self: *GameMenu, volume: Volume, to: u8) Choice {
        const at = if (volume == .music) &self.sound.music else &self.sound.effects;
        const next = @min(to, audio_mod.VOLUME_STEPS);
        if (at.* == next) return .none;
        at.* = next;
        return .volume;
    }

    /// Whether the game leaves Save (or Load) in. Leaving one out turns off its keys and its
    /// typed word too, so a game that means to have no saves has none.
    pub fn keeps(self: *const GameMenu, entry: Entry) bool {
        return self.label(entry).len > 0;
    }

    pub fn shows(self: *const GameMenu, entry: Entry) bool {
        if (!self.keeps(entry)) return false;
        return switch (entry) {
            .resume_game, .help => true,
            .save => self.offers.slots > 0 and !self.over,
            .load => self.offers.slots > 0,
            .restart => self.offers.restart,
            .sound => self.offers.sound,
            .state => self.offers.state,
            .quit => self.offers.quit,
        };
    }

    /// The page's rows, top to bottom.
    pub fn rows(self: *const GameMenu, buf: *[MAX_ROWS]Row) []const Row {
        var n: usize = 0;
        switch (self.page) {
            .main => for (std.enums.values(Entry)) |entry| {
                if (!self.shows(entry)) continue;
                buf[n] = .{ .entry = entry };
                n += 1;
            },
            .save, .load => {
                for (0..@min(self.offers.slots, SLOTS)) |i| {
                    buf[n] = .{ .slot = @intCast(i) };
                    n += 1;
                }
                buf[n] = .back;
                n += 1;
            },
            .confirm_restart, .confirm_save => {
                buf[0] = .confirm;
                buf[1] = .back;
                n = 2;
            },
            .sound => {
                // A switch with one of its two words left out could not say what it would do.
                if (self.words(.menu_sound_on).len > 0 and self.words(.menu_sound_off).len > 0) {
                    buf[n] = .sound_switch;
                    n += 1;
                }
                for (std.enums.values(Volume)) |volume| {
                    if (self.volume_label(volume).len == 0 or (volume == .music and !self.offers.music)) continue;
                    buf[n] = .{ .volume = volume };
                    n += 1;
                }
                buf[n] = .back;
                n += 1;
            },
            .help => {
                buf[0] = .back;
                n = 1;
            },
            .state => {},
        }
        return buf[0..n];
    }

    pub fn show(self: *GameMenu, page: Page) void {
        self.open = true;
        self.go(page);
        self.status_len = 0;
    }

    pub fn close(self: *GameMenu) void {
        self.open = false;
        self.page = .main;
        self.selected = 0;
        self.status_len = 0;
    }

    fn go(self: *GameMenu, page: Page) void {
        self.page = page;
        // A question starts on Back, so a second press of Enter throws nothing away.
        self.selected = if (page == .confirm_restart or page == .confirm_save) 1 else 0;
    }

    /// A line under the title of the main page, such as "[Game saved.]"; goes there to show it.
    pub fn say(self: *GameMenu, text: []const u8) void {
        self.go(.main);
        self.status_len = @min(text.len, self.status_buf.len);
        @memcpy(self.status_buf[0..self.status_len], text[0..self.status_len]);
    }

    pub fn status(self: *const GameMenu) []const u8 {
        return self.status_buf[0..self.status_len];
    }

    pub fn input(self: *GameMenu, in: Input) Choice {
        var buf: [MAX_ROWS]Row = undefined;
        const list = self.rows(&buf);
        switch (in) {
            .up, .down => if (list.len > 0) {
                const at = @min(self.selected, list.len - 1);
                self.selected = if (in == .down) (at + 1) % list.len else (at + list.len - 1) % list.len;
            },
            .left, .right => if (self.selected < list.len and list[self.selected] == .volume) {
                const volume = list[self.selected].volume;
                const now = self.level(volume);
                return self.set_level(volume, if (in == .right) now + 1 else now -| 1);
            },
            .enter => if (self.selected < list.len) return self.pick(list[self.selected]),
            .back => {
                if (self.page == .main or self.page == .state) return self.leave();
                self.go(if (self.page == .confirm_save) .save else .main);
            },
            .close => return self.leave(),
        }
        return .none;
    }

    /// A number key on a page of slots picks that slot.
    pub fn digit(self: *GameMenu, n: u8) Choice {
        if (self.page != .save and self.page != .load) return .none;
        if (n == 0 or n > @min(self.offers.slots, SLOTS)) return .none;
        self.selected = n - 1;
        return self.pick(.{ .slot = n - 1 });
    }

    fn leave(self: *GameMenu) Choice {
        self.close();
        return .closed;
    }

    pub fn pick(self: *GameMenu, row: Row) Choice {
        self.status_len = 0;
        switch (row) {
            .entry => |entry| switch (entry) {
                .resume_game => return self.leave(),
                .save => self.go(.save),
                .load => self.go(.load),
                .restart => self.go(.confirm_restart),
                .help => self.go(.help),
                .state => self.go(.state),
                .sound => self.go(.sound),
                .quit => return .quit,
            },
            .slot => |slot| {
                const held = slot < SLOTS and self.occupied[slot];
                if (self.page == .load) return if (held) .{ .load = slot } else .none;
                if (!held) return .{ .save = slot };
                self.pending = slot;
                self.go(.confirm_save);
            },
            .confirm => {
                if (self.page == .confirm_save) return .{ .save = self.pending };
                self.close();
                return .restart;
            },
            .sound_switch => return .sound,
            // Left, right, or a click on its bar sets a volume; Enter has nothing to pick.
            .volume => {},
            .back => self.go(if (self.page == .confirm_save) .save else .main),
        }
        return .none;
    }

    /// The panel, sized to its page. Drawing and hit tests share this and `row_rect`.
    pub fn panel(self: *const GameMenu, screen_w: i32, screen_h: i32) Rect {
        var buf: [MAX_ROWS]Row = undefined;
        const count: i32 = @intCast(self.rows(&buf).len);
        const w = @min(620, screen_w - 40);
        const h = @min(HEAD + count * (row_height(self.page) + GAP) + FOOT + if (self.page == .help) HELP_H else 0, screen_h - 20);
        return .{ .x = @divTrunc(screen_w - w, 2), .y = @divTrunc(screen_h - h, 2), .w = w, .h = h };
    }

    pub fn row_rect(self: *const GameMenu, index: usize, screen_w: i32, screen_h: i32) Rect {
        var buf: [MAX_ROWS]Row = undefined;
        const count: i32 = @intCast(self.rows(&buf).len);
        const box = self.panel(screen_w, screen_h);
        // The help text gives way first in a short window, so Back always has its room.
        const top = box.y + if (self.page == .help) @min(HEAD + HELP_H, box.h - FOOT - row_height(.help) - GAP) else HEAD;
        // A short window squeezes the rows rather than running off the frame.
        const step = @min(row_height(self.page) + GAP, @divTrunc(box.y + box.h - FOOT - top, @max(count, 1)));
        return .{ .x = box.x + 24, .y = top + @as(i32, @intCast(index)) * step, .w = box.w - 48, .h = @max(step - GAP, 1) };
    }

    pub fn row_at(self: *const GameMenu, x: i32, y: i32, screen_w: i32, screen_h: i32) ?usize {
        var buf: [MAX_ROWS]Row = undefined;
        for (0..self.rows(&buf).len) |i| {
            const r = self.row_rect(i, screen_w, screen_h);
            if (x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h) return i;
        }
        return null;
    }

    pub fn hover(self: *GameMenu, x: i32, y: i32, screen_w: i32, screen_h: i32) void {
        if (self.row_at(x, y, screen_w, screen_h)) |i| self.selected = i;
    }

    pub fn click(self: *GameMenu, x: i32, y: i32, screen_w: i32, screen_h: i32) Choice {
        // A click beside the rows does nothing, so a slip never resumes the game.
        const at = self.row_at(x, y, screen_w, screen_h) orelse return .none;
        self.selected = at;
        var buf: [MAX_ROWS]Row = undefined;
        const row = self.rows(&buf)[at];
        if (row != .volume) return self.pick(row);
        const bar = Slider.of(self.row_rect(at, screen_w, screen_h));
        const now = self.level(row.volume);
        if (x < bar.minus.x) return .none;
        if (x < bar.cells.x) return self.set_level(row.volume, now -| 1);
        if (x >= bar.plus.x) return self.set_level(row.volume, now + 1);
        return self.set_level(row.volume, @intCast(1 + @divTrunc((x - bar.cells.x) * audio_mod.VOLUME_STEPS, bar.cells.w)));
    }

    /// The heading of the page.
    pub fn title(self: *const GameMenu) []const u8 {
        return switch (self.page) {
            .main, .state => self.words(.menu_title),
            .save => self.words(.menu_save),
            .load => self.words(.menu_load),
            .help => self.words(.menu_help),
            .sound => self.words(.menu_sound),
            .confirm_restart => self.words(.menu_restart_ask),
            .confirm_save => self.words(.menu_save_over),
        };
    }

    /// How long a saved game had run: minutes and seconds of the world's one-second clock, or
    /// turns when the game counts those.
    pub fn slot_time(self: *const GameMenu, tick: u64, buf: []u8) []const u8 {
        var num: [32]u8 = undefined;
        if (self.turns) {
            const n = std.fmt.bufPrint(&num, "{d}", .{tick}) catch return "";
            return phrase_mod.fill(self.words(.menu_turns), &.{.{ .slot = "turns", .value = n }}, buf) catch "";
        }
        const t = if (tick >= 3600)
            std.fmt.bufPrint(&num, "{d}:{d:0>2}:{d:0>2}", .{ tick / 3600, tick / 60 % 60, tick % 60 }) catch return ""
        else
            std.fmt.bufPrint(&num, "{d}:{d:0>2}", .{ tick / 60, tick % 60 }) catch return "";
        return phrase_mod.fill(self.words(.menu_played), &.{.{ .slot = "time", .value = t }}, buf) catch "";
    }
};

/// A volume row's bar, on the row's right: a minus, one cell for each step, and a plus.
pub const Slider = struct {
    minus: Rect,
    cells: Rect,
    plus: Rect,

    pub fn of(r: Rect) Slider {
        const side: i32 = 48;
        const x = r.x + @divTrunc(r.w * 2, 5);
        const right = r.x + r.w - side;
        return .{
            .minus = .{ .x = x, .y = r.y, .w = side, .h = r.h },
            .cells = .{ .x = x + side, .y = r.y, .w = right - x - side, .h = r.h },
            .plus = .{ .x = right, .y = r.y, .w = side, .h = r.h },
        };
    }

    /// The cell for `step`, 1 to `VOLUME_STEPS`.
    pub fn cell(self: Slider, step: u8) Rect {
        const steps: i32 = audio_mod.VOLUME_STEPS;
        const left = @divTrunc(self.cells.w * (step - 1), steps);
        const right = @divTrunc(self.cells.w * step, steps);
        return .{ .x = self.cells.x + left + 2, .y = self.cells.y + 8, .w = right - left - 4, .h = @max(self.cells.h - 16, 1) };
    }
};

/// Room for the title and the status line, for the help text, and below the rows. On a phone,
/// where a row here is under 20 CSS pixels tall, the page's panel has the same rows (D-387).
const HEAD: i32 = 104;
const FOOT: i32 = 18;
const GAP: i32 = 8;
pub const HELP_H: i32 = 330;

fn row_height(page: Page) i32 {
    return switch (page) {
        .save, .load => 84,
        else => 60,
    };
}

test "P76-02: the menu offers what its host can do and the script leaves in" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var menu = GameMenu{ .world = &world, .offers = .{ .slots = SLOTS, .restart = true, .sound = true, .quit = true } };
    var buf: [MAX_ROWS]Row = undefined;
    const Has = struct {
        fn entry(list: []const Row, want: Entry) bool {
            for (list) |row| if (row == .entry and row.entry == want) return true;
            return false;
        }
    };
    try testing.expectEqual(@as(usize, 7), menu.rows(&buf).len);
    try testing.expect(!Has.entry(menu.rows(&buf), .state));
    // A phrase with no text leaves its entry out; another rewords it.
    try world.set_phrase("MenuHelp", "");
    try world.set_phrase("MenuSave", "Keep");
    try testing.expect(!Has.entry(menu.rows(&buf), .help));
    try testing.expectEqualStrings("Keep", menu.label(.save));
    // An ended game has nothing to save, but may load. A host with no slots offers neither.
    menu.over = true;
    try testing.expect(!Has.entry(menu.rows(&buf), .save) and Has.entry(menu.rows(&buf), .load));
    menu.over = false;
    menu.offers = .{};
    try testing.expectEqual(@as(usize, 1), menu.rows(&buf).len);
}

test "P76-02: saving over a game and restarting ask first, and Back is the first answer" {
    const testing = std.testing;
    var menu = GameMenu{ .offers = .{ .slots = SLOTS, .restart = true } };
    menu.show(.save);
    // An empty slot saves at once; a held one asks.
    try testing.expectEqual(Choice{ .save = 2 }, menu.digit(3));
    menu.occupied[2] = true;
    try testing.expectEqual(Choice.none, menu.digit(3));
    try testing.expectEqual(Page.confirm_save, menu.page);
    try testing.expectEqual(Choice.none, menu.input(.enter));
    try testing.expectEqual(Page.save, menu.page);
    _ = menu.digit(3);
    _ = menu.input(.up);
    try testing.expectEqual(Choice{ .save = 2 }, menu.input(.enter));
    // Only a held slot loads.
    menu.show(.load);
    try testing.expectEqual(Choice.none, menu.digit(1));
    try testing.expectEqual(Choice{ .load = 2 }, menu.digit(3));
    try testing.expectEqual(Choice.none, menu.digit(5));

    menu.show(.main);
    _ = menu.pick(.{ .entry = .restart });
    try testing.expectEqual(Choice.none, menu.input(.enter));
    try testing.expectEqual(Page.main, menu.page);
    _ = menu.pick(.{ .entry = .restart });
    try testing.expectEqual(Choice.restart, menu.pick(.confirm));
    try testing.expect(!menu.open);
    // Escape steps back a page, then closes.
    menu.show(.help);
    try testing.expectEqual(Choice.none, menu.input(.back));
    try testing.expectEqual(Choice.closed, menu.input(.back));
}

test "P76-02: every row of every page is inside the frame and a click lands on it" {
    const testing = std.testing;
    var buf: [MAX_ROWS]Row = undefined;
    for ([_][2]i32{ .{ 1280, 720 }, .{ 640, 360 } }) |size| {
        for (std.enums.values(Page)) |page| {
            var menu = GameMenu{ .page = page, .offers = .{ .slots = SLOTS, .restart = true, .sound = true, .music = true, .state = true, .quit = true } };
            const box = menu.panel(size[0], size[1]);
            try testing.expect(box.x >= 0 and box.y >= 0 and box.y + box.h <= size[1]);
            var bottom = box.y;
            for (0..menu.rows(&buf).len) |i| {
                const r = menu.row_rect(i, size[0], size[1]);
                try testing.expect(r.y >= bottom and r.y + r.h <= box.y + box.h);
                bottom = r.y + r.h;
                try testing.expectEqual(@as(?usize, i), menu.row_at(r.x + 5, r.y + @divTrunc(r.h, 2), size[0], size[1]));
            }
        }
    }
}

test "P76-02: a slot's time reads as a clock or as turns" {
    const testing = std.testing;
    var buf: [48]u8 = undefined;
    var menu = GameMenu{};
    try testing.expectEqualStrings("3:20 played", menu.slot_time(200, &buf));
    try testing.expectEqualStrings("1:00:05 played", menu.slot_time(3605, &buf));
    menu.turns = true;
    try testing.expectEqualStrings("45 turns", menu.slot_time(45, &buf));
}

test "P76-03: the Sound page's rows are the game's, and keys and clicks set each volume" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var buf: [MAX_ROWS]Row = undefined;
    var menu = GameMenu{ .world = &world, .offers = .{ .sound = true, .music = true } };
    menu.show(.main);
    try testing.expectEqual(Choice.none, menu.pick(.{ .entry = .sound }));
    try testing.expectEqual(Page.sound, menu.page);
    try testing.expectEqual(@as(usize, 4), menu.rows(&buf).len);
    try testing.expectEqual(Choice.sound, menu.input(.enter));

    // The keys stop at each end and say when nothing changed.
    _ = menu.input(.down);
    try testing.expectEqual(Choice.none, menu.input(.right));
    try testing.expectEqual(Choice.volume, menu.input(.left));
    try testing.expectEqual(@as(u8, 9), menu.sound.music);
    try testing.expectEqual(audio_mod.VOLUME_STEPS, menu.sound.effects);
    for (0..12) |_| _ = menu.input(.left);
    try testing.expectEqual(@as(u8, 0), menu.sound.music);
    try testing.expectEqual(Choice.none, menu.input(.left));

    // A click on a cell sets that step; the ends step by one; the word alone does nothing.
    for ([_][2]i32{ .{ 1280, 720 }, .{ 640, 360 } }) |size| {
        const r = menu.row_rect(2, size[0], size[1]);
        const bar = Slider.of(r);
        const y = r.y + @divTrunc(r.h, 2);
        for (1..audio_mod.VOLUME_STEPS + 1) |step| {
            const c = bar.cell(@intCast(step));
            menu.sound.effects = 0;
            try testing.expectEqual(Choice.volume, menu.click(c.x + @divTrunc(c.w, 2), y, size[0], size[1]));
            try testing.expectEqual(@as(u8, @intCast(step)), menu.sound.effects);
            try testing.expect(c.x >= bar.cells.x and c.x + c.w <= bar.plus.x);
        }
        try testing.expectEqual(Choice.none, menu.click(bar.plus.x + 5, y, size[0], size[1]));
        try testing.expectEqual(Choice.volume, menu.click(bar.minus.x + 5, y, size[0], size[1]));
        try testing.expectEqual(@as(u8, 9), menu.sound.effects);
        try testing.expectEqual(Choice.none, menu.click(r.x + 5, y, size[0], size[1]));
    }

    // A game with no music has no row for it, and a script leaves a row out as it does an entry.
    menu.offers.music = false;
    try testing.expectEqual(@as(usize, 3), menu.rows(&buf).len);
    try world.set_phrase("MenuEffects", "");
    try testing.expectEqual(@as(usize, 2), menu.rows(&buf).len);
    try world.set_phrase("MenuSound", "");
    try testing.expect(!menu.shows(.sound));
}
