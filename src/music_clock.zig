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

/// A music fade's state (P63-06, D-305), one property of `Music` per field and per thing faded:
/// `#Fade<What><Field>`. Values are thousandths of the script's unit (percent or semitones),
/// stored as their two's complement. Nothing is written while a thing sits at its default.
pub const FadeField = enum { at, to, step, script, line, order };
const FADE_WHAT = [_][]const u8{ "Lead", "Bass", "Chords", "Drums", "Tempo", "Transpose" };
const FADE_FIELD = [_][]const u8{ "", "To", "Step", "Script", "Line", "Order" };

pub fn fade_relation_name(comptime param: mml.FadeParam, comptime field: FadeField) []const u8 {
    return "#Fade" ++ FADE_WHAT[@intFromEnum(param)] ++ FADE_FIELD[@intFromEnum(field)];
}

fn fade_name(param: mml.FadeParam, field: FadeField) []const u8 {
    switch (param) {
        inline else => |p| switch (field) {
            inline else => |f| return fade_relation_name(p, f),
        },
    }
}

pub fn fade_relation(world: *World, param: mml.FadeParam, field: FadeField) !world_mod.RelationKind {
    return world.intern_relation_kind(fade_name(param, field), .property, .number);
}

/// A `fade music` statement's order, as the compiler writes it into `#Fade<What>Order`: the
/// target plus `ORDER_BIAS` in the low 16 bits and the beats above.
pub const ORDER_BIAS: i32 = 1024;
pub fn pack_order(target: i32, beats: u8) u32 {
    return @as(u32, @intCast(target + ORDER_BIAS)) | @as(u32, beats) << 16;
}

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
    _ = run(clock, pos, fired, armed & within_mask(clock), &steps, false, &taken, PERMILLE);
}

/// Plays `steps` of music from `pos`, spending them as it goes. It stops at a jump into another
/// score, and, when `leave`, at the first mark it passes.
pub fn run(clock: *const mml.ScoreClock, pos: *Position, fired: *Firings, armed: u32, steps: *u64, leave: bool, taken: *usize, permille: u32) Outcome {
    while (!pos.ended(clock)) {
        const events = if (pos.looping) clock.again else clock.first;
        const len: u32 = if (pos.looping) clock.loop_len else clock.first_len;
        // The next stop: the next event after this tick, or the pass's end.
        var next = len;
        for (events) |e| if (e.at > pos.tick) {
            next = @min(next, e.at);
            break;
        };
        const rate = clock_rate(pos.tempo, permille);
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

/// The tempo as a fade leaves it, in thousandths of the written tempo (D-305).
pub const PERMILLE: u32 = 1000;

/// Score units a step moves at `tempo` scaled by `permille`; exactly `tempo * 48` unscaled.
pub fn clock_rate(tempo: u16, permille: u32) u64 {
    const base: u64 = @as(u64, @max(tempo, 1)) * 48;
    if (permille == PERMILLE) return base;
    return @max(1, base * permille / PERMILLE);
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

/// One faded thing's state (D-305), in thousandths of the script's unit: where it is, where it
/// is going, how far it moves a beat, the target the last `fade music` set, and the fade line
/// steering it (its index plus one), if any.
pub const Fade = struct {
    at: i32,
    to: i32,
    step: u32 = 0,
    script: i32,
    line: u8 = 0,
};
pub const Fades = [mml.FadeParam.COUNT]Fade;

pub fn default_fades() Fades {
    var f: Fades = undefined;
    for (&f, 0..) |*x, i| {
        const d = @as(mml.FadeParam, @enumFromInt(i)).default() * 1000;
        x.* = .{ .at = d, .to = d, .script = d };
    }
    return f;
}

fn clamp_fade(param: mml.FadeParam, v: i32) i32 {
    const r = param.range();
    return std.math.clamp(v, r.min * 1000, r.max * 1000);
}

fn get_i32(world: *const World, music: EntityId, name: []const u8) ?i32 {
    const rel = world.lookup_relation(name) orelse return null;
    const v = world.get_property(music, rel) orelse return null;
    return @bitCast(v);
}

/// The fades the world holds; a value out of range (a hand-edited save) is clamped.
pub fn read_fades(world: *const World, music: EntityId) Fades {
    var f = default_fades();
    for (&f, 0..) |*x, i| {
        const p: mml.FadeParam = @enumFromInt(i);
        const at = get_i32(world, music, fade_name(p, .at)) orelse continue;
        x.at = clamp_fade(p, at);
        x.to = clamp_fade(p, get_i32(world, music, fade_name(p, .to)) orelse x.at);
        x.script = clamp_fade(p, get_i32(world, music, fade_name(p, .script)) orelse x.script);
        x.step = @bitCast(get_i32(world, music, fade_name(p, .step)) orelse 0);
        x.line = @intCast(std.math.clamp(get_i32(world, music, fade_name(p, .line)) orelse 0, 0, mml.MAX_FADE_LINES));
    }
    return f;
}

fn write_fades(world: *World, music: EntityId, f: *const Fades) !void {
    for (f, 0..) |x, i| {
        const p: mml.FadeParam = @enumFromInt(i);
        const d = p.default() * 1000;
        if (x.at == d and x.to == d and x.script == d and x.line == 0) {
            inline for (.{ FadeField.at, FadeField.to, FadeField.step, FadeField.script, FadeField.line }) |field| {
                if (world.lookup_relation(fade_name(p, field))) |rel| _ = world.forget(music, rel, null);
            }
            continue;
        }
        try world.remember(music, try fade_relation(world, p, .at), @bitCast(x.at), 0);
        try world.remember(music, try fade_relation(world, p, .to), @bitCast(x.to), 0);
        try world.remember(music, try fade_relation(world, p, .step), x.step, 0);
        try world.remember(music, try fade_relation(world, p, .script), @bitCast(x.script), 0);
        try world.remember(music, try fade_relation(world, p, .line), x.line, 0);
    }
}

/// Sends `x` to `to` over `beats` beats from where it is; 0 beats is at once.
fn set_target(x: *Fade, to: i32, beats: u8) void {
    x.to = to;
    if (beats == 0) {
        x.at = to;
        x.step = 0;
        return;
    }
    x.step = @max(1, @abs(to - x.at) / beats);
}

/// Takes the `fade music` orders written since the last step: each sets its thing's script
/// target, which a fade line steering the thing holds off until it lets go.
fn take_orders(world: *World, music: EntityId, f: *Fades) void {
    for (f, 0..) |*x, i| {
        const p: mml.FadeParam = @enumFromInt(i);
        const rel = world.lookup_relation(fade_name(p, .order)) orelse continue;
        const v = world.get_property(music, rel) orelse continue;
        _ = world.forget(music, rel, null);
        const target = clamp_fade(p, (@as(i32, @intCast(v & 0xFFFF)) - ORDER_BIAS) * 1000);
        const beats: u8 = @intCast(@min((v >> 16) & 0xFF, mml.MAX_LAYER_FADE));
        x.script = target;
        if (x.line == 0) set_target(x, target, beats);
    }
}

/// Moves each value toward its target by the beats a second holds at `tempo`, as faded.
fn step_fades(f: *Fades, tempo: u16) void {
    const eff: u64 = @as(u64, tempo) * @as(u64, @intCast(@max(f[@intFromEnum(mml.FadeParam.tempo)].at, 1))) / 100_000;
    const beats_milli: u64 = eff * 1000 / 60;
    for (f) |*x| {
        if (x.at == x.to) continue;
        const move: i64 = @intCast(@min(@as(u64, x.step) * beats_milli / 1000, std.math.maxInt(i32)));
        const gap: i64 = @as(i64, x.to) - x.at;
        if (@abs(gap) <= move) x.at = x.to else x.at += @intCast(if (gap > 0) move else -move);
    }
}

/// At a mark, the first fade line of each thing whose fact holds steers it; a thing no line
/// steers any longer goes back to its script target over the beats of the line that let go.
/// `snap` (a score's top) puts each value at its target at once.
fn apply_lines(world: *const World, clock: *const mml.ScoreClock, f: *Fades, snap: bool) void {
    for (f, 0..) |*x, i| {
        const p: mml.FadeParam = @enumFromInt(i);
        var found: ?usize = null;
        for (clock.fades, 0..) |l, k| {
            if (l.param != p) continue;
            if (fact_holds(world, l.subject, l.relation, l.object) != l.negated) {
                found = k;
                break;
            }
        }
        if (found) |k| {
            const l = clock.fades[k];
            const target = clamp_fade(p, l.target * 1000);
            if (x.line == k + 1 and x.to == target) continue;
            x.line = @intCast(k + 1);
            set_target(x, target, if (snap) 0 else l.beats);
        } else if (x.line != 0) {
            const beats = if (x.line <= clock.fades.len) clock.fades[x.line - 1].beats else 1;
            x.line = 0;
            set_target(x, x.script, if (snap) 0 else beats);
        }
    }
}

/// One bit per fade line of `clock` whose fact holds now, or, negated, does not (D-305).
pub fn fade_line_mask(world: *const World, clock: *const mml.ScoreClock) u16 {
    var mask: u16 = 0;
    for (clock.fades, 0..) |l, k| {
        if (k >= 16) break;
        if (fact_holds(world, l.subject, l.relation, l.object) != l.negated) mask |= @as(u16, 1) << @intCast(k);
    }
    return mask;
}

/// Bits of the fade lines holding, written each tick for a turn game's synthesizer (D-305).
pub const FADE_LINES_RELATION = "#ClockFadeLines";

/// The fades the world holds for the score `playing`, or null when it sounds another.
pub fn fades_of(world: *const World, playing: EntityId) ?Fades {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return null;
    const score_rel = world.lookup_relation(SCORE_RELATION) orelse return null;
    if (world.get_property(music, score_rel) != playing.to_int()) return null;
    return read_fades(world, music);
}

/// The fade lines holding for the score `playing`, as the world last wrote them.
pub fn fade_lines(world: *const World, playing: EntityId) u16 {
    const music = world.lookup_entity(mml.MUSIC_ENTITY) orelse return 0;
    const score_rel = world.lookup_relation(SCORE_RELATION) orelse return 0;
    if (world.get_property(music, score_rel) != playing.to_int()) return 0;
    const rel = world.lookup_relation(FADE_LINES_RELATION) orelse return 0;
    return @truncate(world.get_property(music, rel) orelse 0);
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
        // The synthesizer steps the fades and reads the fade lines at its own marks; the world
        // keeps the script's targets, from the top of each score (D-305).
        var fades = if (world.get_property(music, rels[0]) == playing.?.to_int()) read_fades(world, music) else default_fades();
        take_orders(world, music, &fades);
        try write_fades(world, music, &fades);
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
    var fades = if (cur != null) read_fades(world, music.?) else default_fades();
    if (cur == null) {
        cur = wanted_index;
        fresh = true;
        heard = null;
        if (cur) |c| {
            fired.score = @intCast(c);
            pos = start(&scores[c].clock, fired, armed_mask(world, &scores[c].clock));
            // A score starts at its written volume, tempo, and key, with its fade lines that
            // hold already in place (D-305).
            fades = default_fades();
            apply_lines(world, &scores[c].clock, &fades, true);
        }
    }
    if (cur == null) {
        try clear(world);
        return null;
    }
    const leave_rel = try world.intern_relation_kind(LEAVING_RELATION, .property, .number);
    const music_id = try world.intern_entity(mml.MUSIC_ENTITY);
    var stop = waiting and world.get_property(music_id, leave_rel) != null;
    var changed = fresh;
    var marked = false;
    if (!fresh) {
        var steps: u64 = STEPS_PER_SECOND;
        var taken: usize = 0;
        while (cur) |c| {
            const clock = &scores[c].clock;
            fired.score = @intCast(c);
            const before = fired.len;
            const permille: u32 = @intCast(@divTrunc(fades[@intFromEnum(mml.FadeParam.tempo)].at, 100));
            const outcome = run(clock, &pos, fired, armed_mask(world, clock), &steps, stop, &taken, permille);
            // A mark passed brings the wanted layers in and takes the others out (D-303).
            if (fired.len > before) {
                heard = null;
                marked = true;
            }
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
                    changed = true;
                    marked = false;
                    fades = default_fades();
                    apply_lines(world, &scores[into].clock, &fades, true);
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
            changed = true;
            marked = false;
            cur = wanted_index;
            fades = default_fades();
            if (cur) |n| {
                fired.score = @intCast(n);
                pos = start(&scores[n].clock, fired, armed_mask(world, &scores[n].clock));
                apply_lines(world, &scores[n].clock, &fades, true);
            }
        }
    }
    const index = cur orelse {
        try clear(world);
        return null;
    };
    const rels = try relations(world);
    try write_guards(world, music_id, &scores[index].clock, heard);
    // The fades move by the beats of the second, and a mark passed lets the fade lines steer.
    if (!changed) step_fades(&fades, pos.tempo);
    if (marked) apply_lines(world, &scores[index].clock, &fades, false);
    take_orders(world, music_id, &fades);
    try write_fades(world, music_id, &fades);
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
    if (clock.fades.len > 0) {
        try world.remember(music, try world.intern_relation_kind(FADE_LINES_RELATION, .property, .number), fade_line_mask(world, clock), 0);
    } else if (world.lookup_relation(FADE_LINES_RELATION)) |rel| _ = world.forget(music, rel, null);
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
    // No marked score sounds, so nothing is faded, and an order has nothing to fade: fades
    // belong to the score they are made on (D-305).
    const none = default_fades();
    try write_fades(world, music, &none);
    inline for (0..mml.FadeParam.COUNT) |i| {
        if (world.lookup_relation(fade_relation_name(@enumFromInt(i), .order))) |rel| _ = world.forget(music, rel, null);
    }
    if (world.lookup_relation(FADE_LINES_RELATION)) |rel| _ = world.forget(music, rel, null);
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
