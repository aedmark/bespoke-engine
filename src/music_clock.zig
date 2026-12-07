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
/// One bit per `jump` line of the score playing whose fact holds (P63-03, D-302): written each
/// tick, in a turn game too, so the synthesizer takes at its marks the jumps the world would.
pub const ARMED_RELATION = "#ClockArmed";
/// The score's layers (P63-04, D-303): in the low four bits, one per part, the guarded parts
/// heard now, as decided at the last mark; in the next four, the guarded parts whose fact holds
/// now, which the next mark brings in. An unguarded part is always heard and has no bit.
pub const LAYERS_RELATION = "#ClockLayers";
/// Set while the score sounding waits for its next mark to give way to the score the facts
/// want (P63-05, D-304). Written on the tick the change is first seen, so the wait counts marks
/// from that tick's position, where the synthesizer is when it learns of the change.
pub const LEAVING_RELATION = "#ClockLeaving";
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
    /// The score each mark belongs to, by index: a second may pass marks of two (D-304).
    scores: [MAX_FIRINGS]u16 = undefined,
    len: usize = 0,
    /// The score whose marks `add` records now.
    score: u16 = 0,

    fn add(self: *Firings, mark: u8) void {
        if (self.len == MAX_FIRINGS) return;
        self.marks[self.len] = mark;
        self.scores[self.len] = self.score;
        self.len += 1;
    }

    pub fn score_of(self: *const Firings, k: usize) u16 {
        return self.scores[k];
    }

    pub fn slice(self: *const Firings) []const u8 {
        return self.marks[0..self.len];
    }
};

/// The top of a score: the first pass at tick 0, with what lies at tick 0 applied, and a jump
/// within the score from a mark there taken. A jump into another score from its top is not.
pub fn start(clock: *const mml.ScoreClock, fired: *Firings, armed: u32) Position {
    var pos = Position{};
    const before = fired.len;
    _ = apply(clock.first, 0, &pos, fired);
    var taken: usize = 0;
    _ = take_jump(clock, &pos, fired.slice()[before..], armed & within_mask(clock), &taken);
    return pos;
}

/// The most jumps taken in one second, so jumps between marks at one moment cannot spin.
pub const MAX_JUMPS_A_SECOND: usize = 16;

/// How a stretch of music ended: its time spent (or the score ended), at a mark the score was
/// leaving at (P63-05), or at a jump into another score.
pub const Outcome = union(enum) {
    spent,
    left,
    out: mml.ClockJump,
};

/// Steps one second of music from `pos`, firing each mark it reaches and taking the first jump
/// within the score from those marks that `armed` holds (P63-03, D-302).
pub fn advance(clock: *const mml.ScoreClock, pos: *Position, fired: *Firings, armed: u32) void {
    var steps: u64 = STEPS_PER_SECOND;
    var taken: usize = 0;
    _ = run(clock, pos, fired, armed & within_mask(clock), &steps, false, &taken);
}

/// Plays `steps` of music from `pos`, spending them as it goes. It stops at a jump into another
/// score, and, when `leave`, at the first mark it passes.
pub fn run(clock: *const mml.ScoreClock, pos: *Position, fired: *Firings, armed: u32, steps: *u64, leave: bool, taken: *usize) Outcome {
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
        if (n > steps.*) {
            const total = pos.carry + steps.* * rate;
            pos.tick += @intCast(total / UNITS_PER_TICK);
            pos.carry = @intCast(total % UNITS_PER_TICK);
            steps.* = 0;
            return .spent;
        }
        steps.* -= n;
        pos.carry = @intCast(pos.carry + n * rate - span * UNITS_PER_TICK);
        pos.tick = next;
        const before = fired.len;
        const marked = apply(events, next, pos, fired);
        if (take_jump(clock, pos, fired.slice()[before..], armed, taken)) |j| {
            if (j.score != null) return .{ .out = j };
            continue;
        }
        if (leave and marked) return .left;
        if (next == len) {
            if (clock.loop_len == 0) return .spent;
            pos.looping = true;
            pos.tick = 0;
            const at_top = fired.len;
            const top_marked = apply(clock.again, 0, pos, fired);
            if (take_jump(clock, pos, fired.slice()[at_top..], armed, taken)) |j| {
                if (j.score != null) return .{ .out = j };
                continue;
            }
            if (leave and top_marked) return .left;
        }
    }
    return .spent;
}

/// Takes the first jump, in source order, from one of the marks just passed whose bit `armed`
/// holds, up to `MAX_JUMPS_A_SECOND`. Within the score it goes on from the jump's mark in the
/// first pass, at the tempo in force there; a jump into another score is returned for the
/// caller to land. The mark landed on does not fire; it was not passed.
fn take_jump(clock: *const mml.ScoreClock, pos: *Position, passed: []const u8, armed: u32, taken: *usize) ?mml.ClockJump {
    if (armed == 0 or passed.len == 0 or taken.* >= MAX_JUMPS_A_SECOND) return null;
    const j = first_jump(clock.jumps, passed, armed) orelse return null;
    taken.* += 1;
    if (j.score != null) return j;
    land(clock, pos, j.to);
    return j;
}

/// Puts `pos` at mark `to` of `clock`'s first pass, at the tempo there.
fn land(clock: *const mml.ScoreClock, pos: *Position, to: u8) void {
    const at = clock.mark_ticks[to];
    pos.* = .{ .tick = at, .tempo = tempo_at(clock, at) };
}

/// The bits of `clock`'s jumps that stay within the score.
fn within_mask(clock: *const mml.ScoreClock) u32 {
    var mask: u32 = 0;
    for (clock.jumps, 0..) |j, k| {
        if (k >= 32) break;
        if (j.score == null) mask |= @as(u32, 1) << @intCast(k);
    }
    return mask;
}

/// The first jump, in source order, armed and leaving from one of `passed`.
pub fn first_jump(jumps: []const mml.ClockJump, passed: []const u8, armed: u32) ?mml.ClockJump {
    for (jumps, 0..) |j, k| {
        if (k >= 32 or armed & (@as(u32, 1) << @intCast(k)) == 0) continue;
        if (std.mem.indexOfScalar(u8, passed, j.from) != null) return j;
    }
    return null;
}

/// The tempo in force at `tick` of the first pass.
fn tempo_at(clock: *const mml.ScoreClock, tick: u32) u16 {
    var tempo: u16 = mml.DEFAULT_TEMPO;
    for (clock.first) |e| {
        if (e.at > tick) break;
        switch (e.what) {
            .tempo => |bpm| tempo = bpm,
            .mark => {},
        }
    }
    return tempo;
}

/// Applies the tempo changes and fires the marks at `tick`; true when a mark lies there.
fn apply(events: []const mml.ClockEvent, tick: u32, pos: *Position, fired: *Firings) bool {
    var marked = false;
    for (events) |e| {
        if (e.at < tick) continue;
        if (e.at > tick) break;
        switch (e.what) {
            .tempo => |bpm| pos.tempo = bpm,
            .mark => |m| {
                fired.add(m);
                marked = true;
            },
        }
    }
    return marked;
}

/// One bit per jump of `clock` whose fact holds now, or, negated, does not (D-302).
pub fn armed_mask(world: *const World, clock: *const mml.ScoreClock) u32 {
    var mask: u32 = 0;
    for (clock.jumps, 0..) |j, k| {
        if (k >= 32) break;
        if (fact_holds(world, j.subject, j.relation, j.object) != j.negated) mask |= @as(u32, 1) << @intCast(k);
    }
    return mask;
}

/// One bit per guarded part of `clock` whose fact holds now, or, negated, does not (D-303).
pub fn layer_mask(world: *const World, clock: *const mml.ScoreClock) u8 {
    var mask: u8 = 0;
    for (clock.layers, 0..) |maybe, i| if (maybe) |l| {
        if (fact_holds(world, l.subject, l.relation, l.object) != l.negated) mask |= @as(u8, 1) << @intCast(i);
    };
    return mask;
}

/// Whether any part of `clock` is a layer.
pub fn has_layers(clock: *const mml.ScoreClock) bool {
    for (clock.layers) |l| if (l != null) return true;
    return false;
}

fn fact_holds(world: *const World, subject: u32, relation: u16, object: ?u32) bool {
    return world.has_fact(EntityId.from_int(subject), world_mod.RelationKind.from_int(relation), object);
}

/// The world's step. `playing` is the score the facts want. The score sounding, `#ClockScore`,
/// steps one second (or starts) and returns with the marks passed, each with its score. A
/// score sounding that says `leave at mark` gives way to the score wanted at its next mark,
/// counted from the tick after the change is seen (P63-05, D-304); otherwise the change is at
/// once. A jump into another score lands there and makes it the score playing. A score without
/// marks, or none, clears the position. In a turn game (`turns`) no position is kept: only the
/// jumps armed and the layers wanted, for the synthesizer to read at its own marks (Q-037).
pub fn step(world: *World, scores: []const mml.ScoreDecl, playing: ?EntityId, fired: *Firings, turns: bool) !?usize {
    const wanted_index = score_index(world, scores, playing);
    if (turns) {
        const index = wanted_index orelse {
            try clear(world);
            return null;
        };
        const music = try world.intern_entity(mml.MUSIC_ENTITY);
        const rels = try relations(world);
        try write_guards(world, music, &scores[index].clock, null);
        try world.remember(music, rels[0], playing.?.to_int(), 0);
        return null;
    }
    const music = world.lookup_entity(mml.MUSIC_ENTITY);
    var cur: ?usize = null;
    var pos = Position{};
    var heard: ?u8 = null;
    if (music) |m| if (stored(world, scores, m)) |s| {
        cur = s.index;
        pos = s.pos;
        if (world.lookup_relation(LAYERS_RELATION)) |rel| if (world.get_property(m, rel)) |bits| {
            heard = @intCast(bits & 0xF);
        };
    };
    // The score sounding gives way at once unless it leaves at a mark it has yet to reach.
    var waiting = false;
    if (cur) |c| if (!is_score(world, scores[c].name, playing)) {
        if (scores[c].clock.leave_at_mark and !pos.ended(&scores[c].clock)) waiting = true else cur = null;
    };
    var fresh = false;
    if (cur == null) {
        cur = wanted_index;
        fresh = true;
        heard = null;
        if (cur) |c| {
            fired.score = @intCast(c);
            pos = start(&scores[c].clock, fired, armed_mask(world, &scores[c].clock));
        }
    }
    if (cur == null) {
        try clear(world);
        return null;
    }
    const leave_rel = try world.intern_relation_kind(LEAVING_RELATION, .property, .number);
    const music_id = try world.intern_entity(mml.MUSIC_ENTITY);
    var stop = waiting and world.get_property(music_id, leave_rel) != null;
    if (!fresh) {
        var steps: u64 = STEPS_PER_SECOND;
        var taken: usize = 0;
        while (cur) |c| {
            const clock = &scores[c].clock;
            fired.score = @intCast(c);
            const before = fired.len;
            const outcome = run(clock, &pos, fired, armed_mask(world, clock), &steps, stop, &taken);
            // A mark passed brings the wanted layers in and takes the others out (D-303).
            if (fired.len > before) heard = null;
            const ended_waiting = stop and pos.ended(clock);
            switch (outcome) {
                .spent => if (!ended_waiting) break,
                .left => {},
                .out => |j| {
                    // A jump into another score makes it the score playing (D-304).
                    const into: usize = j.score.?;
                    const rel = try world.intern_relation_kind(mml.PLAYING_RELATION, .property, .entity);
                    try world.remember(music_id, rel, (try world.intern_entity(scores[into].name)).to_int(), 0);
                    cur = into;
                    land(&scores[into].clock, &pos, j.to);
                    heard = null;
                    waiting = false;
                    stop = false;
                    if (taken >= MAX_JUMPS_A_SECOND) break;
                    continue;
                },
            }
            // At the mark it was leaving at, or at its end, the score gives way to the one
            // wanted, which starts there and plays the rest of the second.
            waiting = false;
            stop = false;
            heard = null;
            cur = wanted_index;
            if (cur) |n| {
                fired.score = @intCast(n);
                pos = start(&scores[n].clock, fired, armed_mask(world, &scores[n].clock));
            }
        }
    }
    const index = cur orelse {
        try clear(world);
        return null;
    };
    const rels = try relations(world);
    try write_guards(world, music_id, &scores[index].clock, heard);
    if (waiting) try world.remember(music_id, leave_rel, 1, 0) else _ = world.forget(music_id, leave_rel, null);
    try world.remember(music_id, rels[0], (try world.intern_entity(scores[index].name)).to_int(), 0);
    try world.remember(music_id, rels[1], pos.tick | (if (pos.looping) LOOP_BIT else 0), 0);
    try world.remember(music_id, rels[2], pos.carry, 0);
    try world.remember(music_id, rels[3], pos.tempo, 0);
    return index;
}

/// Writes `#ClockArmed` and `#ClockLayers` for the score sounding: the layers heard are `heard`,
/// or, when null, those wanted now.
fn write_guards(world: *World, music: EntityId, clock: *const mml.ScoreClock, heard: ?u8) !void {
    const armed_rel = try world.intern_relation_kind(ARMED_RELATION, .property, .number);
    if (clock.jumps.len > 0) try world.remember(music, armed_rel, armed_mask(world, clock), 0) else _ = world.forget(music, armed_rel, null);
    const layered = has_layers(clock);
    const layers_rel = if (layered) try world.intern_relation_kind(LAYERS_RELATION, .property, .number) else world.lookup_relation(LAYERS_RELATION);
    const rel = layers_rel orelse return;
    if (!layered) {
        _ = world.forget(music, rel, null);
        return;
    }
    const wanted = layer_mask(world, clock);
    try world.remember(music, rel, @as(u32, wanted) << 4 | (heard orelse wanted), 0);
}

fn is_score(world: *const World, name: []const u8, id: ?EntityId) bool {
    const e = id orelse return false;
    const n = world.get_entity_name(e) orelse return false;
    return std.mem.eql(u8, n, name);
}

/// The score sounding and its position, as the world holds them; null when none is held or the
/// position does not fit the score (another build of it), which starts the score wanted afresh.
fn stored(world: *const World, scores: []const mml.ScoreDecl, music: EntityId) ?struct { index: usize, pos: Position } {
    var rels: [RELATIONS.len]world_mod.RelationKind = undefined;
    for (RELATIONS, 0..) |name, i| rels[i] = world.lookup_relation(name) orelse return null;
    const id = world.get_property(music, rels[0]) orelse return null;
    const index = score_index(world, scores, EntityId.from_int(id)) orelse return null;
    const at = world.get_property(music, rels[1]) orelse return null;
    const pos = Position{
        .looping = at & LOOP_BIT != 0,
        .tick = at & ~LOOP_BIT,
        .carry = @intCast(@min(world.get_property(music, rels[2]) orelse 0, UNITS_PER_TICK - 1)),
        .tempo = @intCast(std.math.clamp(world.get_property(music, rels[3]) orelse mml.DEFAULT_TEMPO, mml.MIN_TEMPO, mml.MAX_TEMPO)),
    };
    const clock = &scores[index].clock;
    const len = if (pos.looping) clock.loop_len else clock.first_len;
    if (pos.tick > len or (pos.looping and clock.loop_len == 0)) return null;
    return .{ .index = index, .pos = pos };
}

/// The score the world's music clock holds as sounding, which may differ from the score the
/// facts want while it waits for a mark (D-304).
pub fn sounding(world: *const World) ?EntityId {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return null;
    const rel = world.lookup_relation(SCORE_RELATION) orelse return null;
    const id = world.get_property(music, rel) orelse return null;
    return EntityId.from_int(id);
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

/// The score's layers as the world last wrote them for the score `playing` (D-303): heard parts
/// in the low four bits and wanted parts in the next four; null when the world holds none.
pub fn layer_bits(world: *const World, playing: EntityId) ?u8 {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return null;
    const score_rel = world.lookup_relation(SCORE_RELATION) orelse return null;
    if (world.get_property(music, score_rel) != playing.to_int()) return null;
    const rel = world.lookup_relation(LAYERS_RELATION) orelse return null;
    const bits = world.get_property(music, rel) orelse return null;
    return @truncate(bits);
}

/// The jumps armed for the score `playing`, as the world last wrote them; 0 when none.
pub fn armed_jumps(world: *const World, playing: EntityId) u32 {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return 0;
    const score_rel = world.lookup_relation(SCORE_RELATION) orelse return 0;
    if (world.get_property(music, score_rel) != playing.to_int()) return 0;
    const rel = world.lookup_relation(ARMED_RELATION) orelse return 0;
    return world.get_property(music, rel) orelse 0;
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
    for (RELATIONS ++ [_][]const u8{ ARMED_RELATION, LAYERS_RELATION, LEAVING_RELATION }) |name| if (world.lookup_relation(name)) |rel| {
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
    var pos = start(&clock, &fired, 0);
    try testing.expectEqual(@as(usize, 0), fired.len);
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 80), pos.tick);
    try testing.expectEqual(@as(usize, 0), fired.len);
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 160), pos.tick);
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 240), pos.tick);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    var odd = try clock_of(.{ "t33 !A c1 c1", "", "", "" });
    defer odd.deinit(testing.allocator);
    var p2 = start(&odd, &fired, 0);
    // 33 * 48 / 60 = 26.4 ticks a second: 26, 52, 79, 105, 132 over five seconds.
    const want = [_]u32{ 26, 52, 79, 105, 132 };
    for (want) |w| {
        advance(&odd, &p2, &fired, 0);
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
    var pos = start(&clock, &fired, 0);
    // t120: 96 ticks a second. Top at 96 in the first pass, then at 0 of each loop pass.
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    fired = .{};
    advance(&clock, &pos, &fired, 0);
    advance(&clock, &pos, &fired, 0);
    try testing.expect(pos.looping);
    try testing.expectEqual(@as(u32, 0), pos.tick);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 0), pos.tick);
    try testing.expectEqual(@as(usize, 2), fired.len);

    var once = try clock_of(.{ "!Go c1", "", "", "" });
    defer once.deinit(testing.allocator);
    fired = .{};
    pos = start(&once, &fired, 0);
    try testing.expectEqualSlices(u8, &.{0}, fired.slice());
    advance(&once, &pos, &fired, 0);
    advance(&once, &pos, &fired, 0);
    advance(&once, &pos, &fired, 0);
    try testing.expect(pos.ended(&once));
    try testing.expectEqual(@as(u32, 192), pos.tick);
}

test "D-300: a tempo change mid-second takes effect at its tick" {
    // 96 ticks at t120 take exactly one second; then t240 runs 192 ticks a second.
    var clock = try clock_of(.{ "t120 c2 t240 c1 c1 !End c1", "", "", "" });
    defer clock.deinit(testing.allocator);
    var fired = Firings{};
    var pos = start(&clock, &fired, 0);
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 96), pos.tick);
    try testing.expectEqual(@as(u16, 240), pos.tempo);
    advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 288), pos.tick);
    try testing.expectEqual(@as(usize, 0), fired.len);
    advance(&clock, &pos, &fired, 0);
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

test "D-302: an armed jump goes on from its mark at the tempo there; unarmed, the score plays through" {
    // t120: 96 ticks a second. A at 192; the tempo doubles at 384; B at 576.
    var clock = try clock_of(.{ "t120 c1 !A c1 t240 c1 !B c1 c1", "", "", "" });
    defer clock.deinit(testing.allocator);
    const jumps = [_]mml.ClockJump{.{ .from = 1, .to = 0, .subject = 1, .relation = 1 }};
    clock.jumps = &jumps;
    defer clock.jumps = &.{};
    try testing.expectEqualSlices(u32, &.{ 192, 576 }, clock.mark_ticks);
    var fired = Firings{};
    var pos = start(&clock, &fired, 1);
    // Four seconds reach 384 at t120; the fifth runs 192 ticks at t240, reaching B at 576.
    for (0..5) |_| advance(&clock, &pos, &fired, 1);
    try testing.expectEqual(@as(u32, 192), pos.tick);
    try testing.expectEqual(@as(u16, 120), pos.tempo);
    try testing.expectEqualSlices(u8, &.{ 0, 1 }, fired.slice());
    // Disarmed, B passes and the score goes on.
    fired = .{};
    pos = start(&clock, &fired, 0);
    for (0..6) |_| advance(&clock, &pos, &fired, 0);
    try testing.expectEqual(@as(u32, 768), pos.tick);
    // The first armed jump in source order wins.
    const two = [_]mml.ClockJump{ .{ .from = 1, .to = 1, .subject = 1, .relation = 1 }, .{ .from = 1, .to = 0, .subject = 1, .relation = 1 } };
    try testing.expectEqual(@as(u8, 0), first_jump(&two, &.{1}, 0b10).?.to);
    try testing.expectEqual(@as(u8, 1), first_jump(&two, &.{1}, 0b11).?.to);
    try testing.expect(first_jump(&two, &.{0}, 0b11) == null);
}
