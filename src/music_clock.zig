//! The world's music clock (P63-02, D-300). While a score with `!Name` marks plays, the world
//! keeps its position: each tick steps one second of music at the score's tempo, in whole
//! numbers, and fires `MusicAt(Score, Mark)` for each mark it passes, whose handler runs on
//! the next tick like any engine cue. The position is four `#` facts of `Music`, so a save, a
//! rewind, and a branch world carry it, and a replay steps it the same. The synthesizer plays
//! on its own clock and resynchronizes to this one at marks (Q-037).
//!
//! A score without marks has no clock, and a `clock: turns` game steps none: its music stays
//! synthesizer-led.

const std = @import("std");
const mml = @import("mml.zig");
const world_mod = @import("world.zig");
const World = world_mod.World;
const EntityId = world_mod.EntityId;

pub const MUSIC_AT_CUE = "MusicAt";
/// The score the position belongs to; a change of score starts the new one from its top.
pub const SCORE_RELATION = "#ClockScore";
/// The tick within the pass, with `LOOP_BIT` set in a loop pass.
pub const AT_RELATION = "#ClockAt";
/// Time left over from the last whole tick, in `UNITS_PER_TICK`ths of a tick.
pub const CARRY_RELATION = "#ClockCarry";
pub const TEMPO_RELATION = "#ClockTempo";
pub const RELATIONS = [_][]const u8{ SCORE_RELATION, AT_RELATION, CARRY_RELATION, TEMPO_RELATION };
pub const LOOP_BIT: u32 = 1 << 31;

/// A second is cut into this many steps; at tempo T each step moves the score T * 48 units,
/// and a score tick costs `UNITS_PER_TICK`. So a second holds T * 48 / 60 ticks exactly (a
/// quarter note is 48 ticks), as the synthesizer counts them per sample.
pub const STEPS_PER_SECOND: u64 = 1000;
pub const UNITS_PER_TICK: u64 = 60 * STEPS_PER_SECOND;

/// Marks passed in one second past this many are not fired.
pub const MAX_FIRINGS: usize = 16;

pub const Position = struct {
    looping: bool = false,
    tick: u32 = 0,
    carry: u32 = 0,
    tempo: u16 = mml.DEFAULT_TEMPO,

    /// Whether the score played once and ended.
    pub fn ended(self: Position, clock: *const mml.ScoreClock) bool {
        return !self.looping and clock.loop_len == 0 and self.tick >= clock.first_len;
    }
};

pub const Firings = struct {
    marks: [MAX_FIRINGS]u8 = undefined,
    len: usize = 0,

    fn add(self: *Firings, mark: u8) void {
        if (self.len == MAX_FIRINGS) return;
        self.marks[self.len] = mark;
        self.len += 1;
    }

    pub fn slice(self: *const Firings) []const u8 {
        return self.marks[0..self.len];
    }
};

/// The top of a score: the first pass at tick 0, with what lies at tick 0 applied.
pub fn start(clock: *const mml.ScoreClock, fired: *Firings) Position {
    var pos = Position{};
    apply(clock.first, 0, &pos, fired);
    return pos;
}

/// Steps one second of music from `pos`, firing each mark it reaches.
pub fn advance(clock: *const mml.ScoreClock, pos: *Position, fired: *Firings) void {
    var steps: u64 = STEPS_PER_SECOND;
    while (!pos.ended(clock)) {
        const events = if (pos.looping) clock.again else clock.first;
        const len: u32 = if (pos.looping) clock.loop_len else clock.first_len;
        // The next stop: the next event after this tick, or the pass's end.
        var next = len;
        for (events) |e| if (e.at > pos.tick) {
            next = @min(next, e.at);
            break;
        };
        const rate: u64 = @as(u64, @max(pos.tempo, 1)) * 48;
        const span: u64 = next - pos.tick;
        // Carry is below one tick and span at least one, so `need` is positive.
        const need = span * UNITS_PER_TICK - pos.carry;
        const n = (need + rate - 1) / rate;
        if (n > steps) {
            const total = pos.carry + steps * rate;
            pos.tick += @intCast(total / UNITS_PER_TICK);
            pos.carry = @intCast(total % UNITS_PER_TICK);
            return;
        }
        steps -= n;
        pos.carry = @intCast(pos.carry + n * rate - span * UNITS_PER_TICK);
        pos.tick = next;
        apply(events, next, pos, fired);
        if (next == len) {
            if (clock.loop_len == 0) return;
            pos.looping = true;
            pos.tick = 0;
            apply(clock.again, 0, pos, fired);
        }
    }
}

/// Applies the tempo changes and fires the marks at `tick`.
fn apply(events: []const mml.ClockEvent, tick: u32, pos: *Position, fired: *Firings) void {
    for (events) |e| {
        if (e.at < tick) continue;
        if (e.at > tick) break;
        switch (e.what) {
            .tempo => |bpm| pos.tempo = bpm,
            .mark => |m| fired.add(m),
        }
    }
}

/// The world's step: reads the position of the score playing, steps it one second (or starts
/// it), writes it back, and returns the score and the marks passed. A score without marks, or
/// none, clears the position.
pub fn step(world: *World, scores: []const mml.ScoreDecl, playing: ?EntityId, fired: *Firings) !?usize {
    const index = score_index(world, scores, playing) orelse {
        try clear(world);
        return null;
    };
    const clock = &scores[index].clock;
    const music = try world.intern_entity(mml.MUSIC_ENTITY);
    const rels = try relations(world);
    var pos: Position = undefined;
    if (world.get_property(music, rels[0]) == playing.?.to_int()) {
        const at = world.get_property(music, rels[1]) orelse 0;
        pos = .{
            .looping = at & LOOP_BIT != 0,
            .tick = at & ~LOOP_BIT,
            .carry = @intCast(@min(world.get_property(music, rels[2]) orelse 0, UNITS_PER_TICK - 1)),
            .tempo = @intCast(std.math.clamp(world.get_property(music, rels[3]) orelse mml.DEFAULT_TEMPO, mml.MIN_TEMPO, mml.MAX_TEMPO)),
        };
        // A position from another build of the score starts it over.
        const len = if (pos.looping) clock.loop_len else clock.first_len;
        if (pos.tick > len or (pos.looping and clock.loop_len == 0)) pos = start(clock, fired) else advance(clock, &pos, fired);
    } else {
        pos = start(clock, fired);
    }
    try world.remember(music, rels[0], playing.?.to_int(), 0);
    try world.remember(music, rels[1], pos.tick | (if (pos.looping) LOOP_BIT else 0), 0);
    try world.remember(music, rels[2], pos.carry, 0);
    try world.remember(music, rels[3], pos.tempo, 0);
    return index;
}

/// The position the world holds for the score `playing`, if any.
pub fn position(world: *const World, playing: EntityId) ?Position {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return null;
    var rels: [RELATIONS.len]world_mod.RelationKind = undefined;
    for (RELATIONS, 0..) |name, i| rels[i] = world.lookup_relation(name) orelse return null;
    if (world.get_property(music, rels[0]) != playing.to_int()) return null;
    const at = world.get_property(music, rels[1]) orelse return null;
    return .{
        .looping = at & LOOP_BIT != 0,
        .tick = at & ~LOOP_BIT,
        .carry = @intCast(@min(world.get_property(music, rels[2]) orelse 0, UNITS_PER_TICK - 1)),
        .tempo = @intCast(std.math.clamp(world.get_property(music, rels[3]) orelse mml.DEFAULT_TEMPO, mml.MIN_TEMPO, mml.MAX_TEMPO)),
    };
}

fn score_index(world: *const World, scores: []const mml.ScoreDecl, playing: ?EntityId) ?usize {
    const id = playing orelse return null;
    const name = world.get_entity_name(id) orelse return null;
    for (scores, 0..) |s, i| if (std.mem.eql(u8, s.name, name)) {
        return if (s.clock.has_marks()) i else null;
    };
    return null;
}

/// The clock's relations, interned as number-valued properties.
pub fn relations(world: *World) ![RELATIONS.len]world_mod.RelationKind {
    var out: [RELATIONS.len]world_mod.RelationKind = undefined;
    for (RELATIONS, 0..) |name, i| {
        out[i] = try world.intern_relation_kind(name, .property, if (i == 0) .entity else .number);
    }
    return out;
}

fn clear(world: *World) !void {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return;
    for (RELATIONS) |name| if (world.lookup_relation(name)) |rel| {
        _ = world.forget(music, rel, null);
    };
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;

fn clock_of(parts: [mml.PART_COUNT][]const u8) !mml.ScoreClock {
    const decl = mml.ScoreDecl{ .name = "S", .parts = parts };
    var diag = mml.Diagnostic{};
    var part: usize = 0;
    return decl.build_clock(testing.allocator, &diag, &part) catch |err| {
        std.debug.print("clock error in part {d} at {d}:{d}: {s}\n", .{ part, diag.line, diag.column, diag.message });
        return err;
    };
}

test "D-300: a second holds tempo * 48 / 60 ticks in whole numbers, carrying the rest" {
    // t100: 80 ticks a second. A mark at tick 192 (one whole note) fires in the third second.
    var clock = try clock_of(.{ "t100 c1 !Bridge c1", "", "", "" });
    defer clock.deinit(testing.allocator);
    var fired = Firings{};
    var pos = start(&clock, &fired);
    try testing.expectEqual(@as(usize, 0), fired.len);
    advance(&clock, &pos, &fired);
    try testing.expectEqual(@as(u32, 80), pos.tick);
    try testing.expectEqual(@as(usize, 0), fired.len);
    advance(&clock, &pos, &fired);
    try testing.expectEqual(@as(u32, 160), pos.tick);
    advance(&clock, &pos, &fired);
    try testing.expectEqual(@as(u32, 240), pos.tick);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    var odd = try clock_of(.{ "t33 !A c1 c1", "", "", "" });
    defer odd.deinit(testing.allocator);
    var p2 = start(&odd, &fired);
    // 33 * 48 / 60 = 26.4 ticks a second: 26, 52, 79, 105, 132 over five seconds.
    const want = [_]u32{ 26, 52, 79, 105, 132 };
    for (want) |w| {
        advance(&odd, &p2, &fired);
        try testing.expectEqual(w, p2.tick);
    }
}

test "D-300: a loop pass starts each part at its own L, and a score without L ends" {
    // Lead: 96 ticks, then L and 96 more; bass: 288 ticks, no L. First pass 288; loop 96.
    var clock = try clock_of(.{ "t120 c2 L !Top c2", "c1 c2", "", "" });
    defer clock.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 288), clock.first_len);
    try testing.expectEqual(@as(u32, 96), clock.loop_len);
    var fired = Firings{};
    var pos = start(&clock, &fired);
    // t120: 96 ticks a second. Top at 96 in the first pass, then at 0 of each loop pass.
    advance(&clock, &pos, &fired);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    fired = .{};
    advance(&clock, &pos, &fired);
    advance(&clock, &pos, &fired);
    try testing.expect(pos.looping);
    try testing.expectEqual(@as(u32, 0), pos.tick);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    advance(&clock, &pos, &fired);
    try testing.expectEqual(@as(u32, 0), pos.tick);
    try testing.expectEqual(@as(usize, 2), fired.len);

    var once = try clock_of(.{ "!Go c1", "", "", "" });
    defer once.deinit(testing.allocator);
    fired = .{};
    pos = start(&once, &fired);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    advance(&once, &pos, &fired);
    advance(&once, &pos, &fired);
    advance(&once, &pos, &fired);
    try testing.expect(pos.ended(&once));
    try testing.expectEqual(@as(u32, 192), pos.tick);
}

test "D-300: a tempo change mid-second takes effect at its tick" {
    // 96 ticks at t120 take exactly one second; then t240 runs 192 ticks a second.
    var clock = try clock_of(.{ "t120 c2 t240 c1 c1 !End c1", "", "", "" });
    defer clock.deinit(testing.allocator);
    var fired = Firings{};
    var pos = start(&clock, &fired);
    advance(&clock, &pos, &fired);
    try testing.expectEqual(@as(u32, 96), pos.tick);
    try testing.expectEqual(@as(u16, 240), pos.tempo);
    advance(&clock, &pos, &fired);
    try testing.expectEqual(@as(u32, 288), pos.tick);
    try testing.expectEqual(@as(usize, 0), fired.len);
    advance(&clock, &pos, &fired);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
}

test "D-300: one mark in two parts fires once; at two times, or in a repeat, it is refused" {
    var clock = try clock_of(.{ "c2 !Turn c2", "r2 !Turn c2", "", "k2 !Hit k2" });
    defer clock.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 2), clock.marks.len);
    try testing.expectEqual(@as(usize, 2), clock.first.len);
    const decl = mml.ScoreDecl{ .name = "S", .parts = .{ "c2 !Turn c2", "c4 !Turn c2", "", "" } };
    var diag = mml.Diagnostic{};
    var part: usize = 0;
    try testing.expectError(error.InvalidScore, decl.build_clock(testing.allocator, &diag, &part));
    try testing.expectEqualStrings("a mark falls at one time in every part", diag.message);
    try testing.expectEqual(@as(usize, 1), part);
    try testing.expectEqual(@as(u32, 4), diag.column);
    var none = try clock_of(.{ "c2 c2", "", "", "" });
    defer none.deinit(testing.allocator);
    try testing.expect(!none.has_marks());
}
