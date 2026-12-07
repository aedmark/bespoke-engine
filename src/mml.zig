//! Music Macro Language scores (P28-01, D-060): one track's MML text parsed into a flat list of
//! integer-timed events. The module imports only `std`, so the audio thread can read its event
//! type (P28-02) without pulling in the compiler, and the compiler can parse `score` strings
//! (P28-03) without pulling in audio.
//!
//! Score text comes from scripts, so it is untrusted: every count, range, nesting depth, event
//! total, and the work spent expanding repeats is bounded, and every rejection names the
//! offending column.

const std = @import("std");

/// Note lengths are integer ticks. 192 per whole note gives exact sixteenths, sixty-fourths,
/// triplets (3, 6, 12, 24, 48), and one dot on anything down to a thirty-second.
pub const TICKS_PER_WHOLE: u32 = 192;
pub const MAX_EVENTS: usize = 4096;
pub const MAX_LOOP_DEPTH: usize = 4;
pub const MAX_REPEAT: u32 = 99;
/// Characters read, counting every pass through a repeat body. Bounds a score such as nested
/// empty repeats, which emits no events but would otherwise spin for millions of passes.
pub const MAX_WORK: usize = 1 << 18;
pub const MIN_TEMPO: u32 = 32;
pub const MAX_TEMPO: u32 = 255;
pub const MAX_VOLUME: u32 = 15;
/// `@n` selects one of the envelope presets P28-02 defines.
pub const MAX_ENVELOPE: u32 = 7;
/// `@fn` selects one of the built-in FM presets P53-02 defines.
pub const MAX_FM_PRESET: u32 = 7;
/// Maximum number of script-declared custom FM instruments per script (P53-04, D-257).
pub const MAX_CUSTOM_FM: usize = 32;
pub const MAX_INSTRUMENT_NAME: usize = 64;
/// `@sn` selects one of the built-in SID presets P54-02 defines.
pub const MAX_SID_PRESET: u32 = 7;
/// Maximum number of script-declared custom SID instruments per script (P54-04, D-258).
pub const MAX_CUSTOM_SID: usize = 32;
pub const MAX_ARP_OFFSET: i32 = 24;
/// Distinct `!Name` marks a score may hold across its parts (P63-02, D-300), and a mark name's
/// longest spelling.
pub const MAX_MARKS: usize = 64;
pub const MAX_MARK_NAME: usize = 64;
/// `jump` lines a score may hold (P63-03, D-302); the world reports which are armed as one
/// 32-bit fact.
pub const MAX_JUMPS: usize = 32;
pub const MAX_OCTAVE: u8 = 8;

pub const DEFAULT_TEMPO: u16 = 120;
pub const DEFAULT_OCTAVE: u8 = 4;
pub const DEFAULT_LENGTH: u32 = TICKS_PER_WHOLE / 4;

pub const TrackKind = enum { melodic, percussion };

/// The engine's three drum voices; the values match `BgmPattern.drum_pattern` codes.
pub const Drum = enum(u8) { kick = 1, snare = 2, hat = 3 };

pub const Note = struct { midi: u8, ticks: u32 };
pub const Hit = struct { drum: Drum, ticks: u32 };
pub const Arp = struct { offsets: [3]i8, len: u8 };

/// The four OPL2-style waveforms derived from the sine lookup table.
pub const FmWave = enum(u8) { sine, half_sine, abs_sine, quarter_sine };

/// 2-operator routing: serial phase modulation (`fm`) or parallel sum (`additive`).
pub const FmAlgorithm = enum(u8) { fm, additive };

/// Data-only configuration for one FM operator.
pub const FmOp = struct {
    /// Frequency ratio in half-steps: 1 = 0.5x, 2 = 1.0x, 3 = 1.5x, 4 = 2.0x, etc.
    mult: u8 = 2,
    /// Signed fine detune in 32-bit phase-increment units.
    detune: i32 = 0,
    wave: FmWave = .sine,
    /// Output level (0..255).
    level: u8 = 255,
    /// Q15 per-sample attack step; 0 jumps straight to peak.
    attack: u16 = 0,
    /// Q15 per-sample decay step; 0 jumps straight to sustain.
    decay: u16 = 0,
    /// Sustain floor in 256ths of peak (0..256).
    sustain: u16 = 256,
    /// Q15 per-sample release step; 0 silences immediately on note-off.
    release: u16 = 40,
};

/// Data-only 2-operator FM instrument patch.
pub const FmPatch = struct {
    modulator: FmOp = .{},
    carrier: FmOp = .{},
    /// Modulator self-feedback depth (0 = off, 1..7 = increasing 2-sample averaged feedback).
    feedback: u3 = 0,
    algorithm: FmAlgorithm = .fm,
};

/// Script-declared custom FM instrument stored on compiled programs and loaded packages (P53-04, D-257).
pub const FmPatchDecl = struct {
    name: []const u8,
    patch: FmPatch = .{},
    line: u32 = 0,
    end_line: u32 = 0,

    pub fn deinit_owned(self: *FmPatchDecl, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
    }

    pub fn dupe(allocator: std.mem.Allocator, src: FmPatchDecl) !FmPatchDecl {
        return .{
            .name = try allocator.dupe(u8, src.name),
            .patch = src.patch,
            .line = src.line,
            .end_line = src.end_line,
        };
    }
};

/// Combined waveform switches (MOS 6581/8580 style ANDed output).
pub const SidWave = struct {
    triangle: bool = false,
    saw: bool = false,
    pulse: bool = true,
    noise: bool = false,
};

pub const SidFilterMode = enum(u8) { off, low_pass, band_pass, high_pass };

/// Data-only SID-style instrument patch.
pub const SidPatch = struct {
    wave: SidWave = .{},
    /// Initial pulse duty (0x0800..0xF800; 0x8000 = 50% square).
    duty: u16 = 0x8000,
    /// 32-bit LFO phase increment per sample for PWM sweep.
    pwm_rate: u32 = 0,
    /// PWM sweep depth around `duty`.
    pwm_depth: u16 = 0,
    /// Secondary oscillator wrap resets primary phase.
    hard_sync: bool = false,
    /// Secondary oscillator MSB XORs triangle MSB.
    ring_mod: bool = false,
    /// Secondary oscillator pitch offset in semitones.
    sync_semitones: i8 = 0,
    /// Secondary oscillator fine phase-increment offset.
    sync_detune: i32 = 0,
    filter_mode: SidFilterMode = .off,
    /// State-variable filter cutoff in Q15 (clamped to 128..16384).
    cutoff: u16 = 12000,
    /// Per-sample cutoff delta.
    cutoff_sweep: i16 = 0,
    /// Filter resonance (0 = damped, 255 = high resonance).
    resonance: u8 = 0,
    /// Q15 per-sample attack step; 0 jumps straight to peak.
    attack: u16 = 0,
    /// Q15 per-sample decay step; 0 jumps straight to sustain.
    decay: u16 = 0,
    /// Sustain floor in 256ths of peak (0..256).
    sustain: u16 = 256,
    /// Q15 per-sample release step; 0 silences immediately on note-off.
    release: u16 = 40,
    /// Semitone offsets for fast frame-rate arpeggio.
    arp_offsets: [3]i8 = .{ 0, 0, 0 },
    /// Active arpeggio step count (1..3; 1 disables arpeggio).
    arp_len: u8 = 1,
    /// Samples per arpeggio step (882 ~ 50 Hz PAL, 735 ~ 60 Hz NTSC).
    arp_samples: u16 = 882,
};

/// Script-declared custom SID instrument stored on compiled programs and loaded packages (P54-04, D-258).
pub const SidPatchDecl = struct {
    name: []const u8,
    patch: SidPatch = .{},
    line: u32 = 0,
    end_line: u32 = 0,

    pub fn deinit_owned(self: *SidPatchDecl, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
    }

    pub fn dupe(allocator: std.mem.Allocator, src: SidPatchDecl) !SidPatchDecl {
        return .{
            .name = try allocator.dupe(u8, src.name),
            .patch = src.patch,
            .line = src.line,
            .end_line = src.end_line,
        };
    }
};

/// Compile-time table of declared custom instrument names used to resolve `@(Name)` in MML (P53-04, P54-04).
pub const InstrumentResolver = struct {
    fm_names: []const []const u8 = &.{},
    sid_names: []const []const u8 = &.{},
    /// Accept any `@(Name)` as the first FM instrument. Only timing reads such a parse (the
    /// score clock, D-300), and a custom instrument takes no time.
    any: bool = false,

    pub fn find_fm(self: InstrumentResolver, name: []const u8) ?u8 {
        if (self.any) return 0;
        for (self.fm_names, 0..) |candidate, i| {
            if (std.mem.eql(u8, candidate, name)) return @intCast(i);
        }
        return null;
    }

    pub fn find_sid(self: InstrumentResolver, name: []const u8) ?u8 {
        for (self.sid_names, 0..) |candidate, i| {
            if (std.mem.eql(u8, candidate, name)) return @intCast(i);
        }
        return null;
    }
};

/// A `!Name` mark (P63-02, D-300): where its name lies in the part's MML text. The mark takes
/// no time; the world's music clock fires `MusicAt(Score, Name)` as the playing score passes it.
pub const Mark = struct {
    start: u32,
    len: u8,
    /// The mark's index in its score's clock, which a host fills in once the score's parts are
    /// all parsed (P63-03, D-302); a part alone cannot know it.
    index: u8 = 0,

    pub fn name(self: Mark, text: []const u8) []const u8 {
        return text[self.start..][0..self.len];
    }
};

pub const Event = union(enum) {
    note: Note,
    rest: u32,
    hit: Hit,
    /// Beats per minute from this event on.
    tempo: u16,
    /// 0 (silent) to 15 (full).
    volume: u8,
    /// Envelope preset index, 0 to `MAX_ENVELOPE`.
    envelope: u8,
    /// Built-in FM preset index, 0 to `MAX_FM_PRESET` (P53-02, D-253).
    fm_preset: u8,
    /// Script-declared custom FM instrument index (0..MAX_CUSTOM_FM - 1) from `@(Name)` (P53-04, D-257).
    fm_custom: u8,
    /// Built-in SID preset index, 0 to `MAX_SID_PRESET` (P54-02, D-254).
    sid_preset: u8,
    /// Script-declared custom SID instrument index (0..MAX_CUSTOM_SID - 1) from `@(Name)` (P54-04, D-258).
    sid_custom: u8,
    /// 3-step semitone arpeggio override for SID voices (P54-02, D-254).
    arp: Arp,
    /// A mark the score clock reads (P63-02, D-300); the synthesizer resynchronizes there.
    mark: Mark,

    /// How long the event holds its track; state changes take no time.
    pub fn ticks(self: Event) u32 {
        return switch (self) {
            .note => |n| n.ticks,
            .rest => |r| r,
            .hit => |h| h.ticks,
            else => 0,
        };
    }
};

pub const Score = struct {
    kind: TrackKind,
    events: []Event,
    /// Index of the first event replayed after the last one (`L`); null plays once.
    loop_start: ?usize,
    total_ticks: u64,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *Score) void {
        self.allocator.free(self.events);
        self.events = &.{};
    }
};

/// Where and why a score was rejected. `message` is static text.
pub const Diagnostic = struct {
    offset: usize = 0,
    line: u32 = 1,
    column: u32 = 1,
    message: []const u8 = "",
};

pub const ParseError = error{ InvalidScore, OutOfMemory };

/// Parses one track. Octave changes, lengths, and other state inside `[ ]n` apply on every pass,
/// as in an MML player, so `[c >]2` plays two different octaves.
pub fn parse(allocator: std.mem.Allocator, text: []const u8, kind: TrackKind, diag: *Diagnostic) ParseError!Score {
    return parse_with(allocator, text, kind, .{}, diag);
}

/// Parses one track with an explicit table of script-declared custom instruments (P53-04, D-257).
pub fn parse_with(
    allocator: std.mem.Allocator,
    text: []const u8,
    kind: TrackKind,
    resolver: InstrumentResolver,
    diag: *Diagnostic,
) ParseError!Score {
    var p = Parser{
        .text = text,
        .kind = kind,
        .resolver = resolver,
        .diag = diag,
        .events = std.array_list.Managed(Event).init(allocator),
    };
    errdefer p.events.deinit();
    try p.run();
    var total: u64 = 0;
    for (p.events.items) |e| total += e.ticks();
    return .{
        .kind = kind,
        .events = try p.events.toOwnedSlice(),
        .loop_start = p.loop_start,
        .total_ticks = total,
        .allocator = allocator,
    };
}

/// The longest part, in ticks, the music clock times: about three hours at the slowest tempo.
pub const MAX_CLOCK_TICKS: u64 = 1 << 30;

/// A tempo change or a mark on a score's timeline, at a tick of its pass.
pub const ClockEvent = struct {
    at: u32,
    what: union(enum) { tempo: u16, mark: u8 },

    fn before(_: void, a: ClockEvent, b: ClockEvent) bool {
        return a.at < b.at;
    }
};

/// A score's timeline as the world's music clock steps it (P63-02, D-300). The first pass
/// runs from tick 0 to `first_len`, when every part has ended; a score with an `L` then plays
/// loop passes of `loop_len`, each part from its own `L`, as the synthesizer loops it. A score
/// without marks has an empty clock and keeps synthesizer-led music.
pub const ScoreClock = struct {
    /// Mark names, owned, in the order first met (lead, bass, chords, drums).
    marks: []const []const u8 = &.{},
    /// Each mark's tick in the first pass, where a jump to it lands.
    mark_ticks: []const u32 = &.{},
    /// The score's `jump` lines in source order, resolved to world ids (P63-03, D-302).
    jumps: []const ClockJump = &.{},
    /// Each part's layer guard, resolved, or null for a part always heard (P63-04, D-303).
    layers: [PART_COUNT]?ClockLayer = @splat(null),
    /// `leave at mark` (P63-05, D-304): a change away from this score waits for its next mark.
    leave_at_mark: bool = false,
    /// The score's `fade` lines in source order, resolved (P63-06, D-305).
    fades: []const ClockFade = &.{},
    /// Tempo changes and marks of the first pass and of a loop pass, ordered by tick.
    first: []const ClockEvent = &.{},
    again: []const ClockEvent = &.{},
    first_len: u32 = 0,
    /// 0 when the score plays once.
    loop_len: u32 = 0,

    pub fn deinit(self: *ScoreClock, allocator: std.mem.Allocator) void {
        for (self.marks) |n| allocator.free(n);
        allocator.free(self.marks);
        allocator.free(self.mark_ticks);
        allocator.free(self.jumps);
        allocator.free(self.fades);
        allocator.free(self.first);
        allocator.free(self.again);
        self.* = .{};
    }

    pub fn has_marks(self: *const ScoreClock) bool {
        return self.marks.len > 0;
    }

    pub fn mark_index(self: *const ScoreClock, name: []const u8) ?usize {
        for (self.marks, 0..) |n, i| if (std.mem.eql(u8, n, name)) return i;
        return null;
    }
};

/// A `jump <From> to <To> while [!]<Fact>` line of a score (P63-03, D-302), as written. When
/// the playing score reaches `From` and the fact holds (or, negated, does not), the music goes
/// on from `To` in the same score. Borrowed from the source; only the compiler reads it.
pub const JumpDecl = struct {
    from: []const u8,
    to: []const u8,
    /// The score `to` belongs to, for a jump into another score (P63-05, D-304); null for this one.
    score: ?[]const u8 = null,
    negated: bool = false,
    relation: []const u8,
    /// The fact's things: a subject, and an object or value for a two-place fact.
    args: []const []const u8,
    line: u32 = 0,
    column: u32 = 0,
};

/// A jump as the world and the synthesizer read it: mark indexes and the guarding fact in
/// world ids. `object` is null for a one-place fact.
pub const ClockJump = struct {
    from: u8,
    /// A mark of this score, or of `score` for a jump into another (P63-05, D-304).
    to: u8,
    /// The index of the score jumped into, among the program's scores; null for this one.
    score: ?u16 = null,
    negated: bool = false,
    subject: u32,
    relation: u16,
    object: ?u32 = null,
};

/// A part line's `while [!]<Fact> [fade <beats>]` (P63-04, D-303), as written: the part plays
/// in time and is heard only while the fact holds (or, negated, does not), coming in and going
/// out at the next mark and fading over `fade` beats.
pub const LayerDecl = struct {
    negated: bool = false,
    relation: []const u8,
    args: []const []const u8,
    fade: u8 = DEFAULT_LAYER_FADE,
    line: u32 = 0,
    column: u32 = 0,
};

/// What a music fade moves (P63-06, D-305): a part's volume, the tempo, or the transposition.
/// The first four are the parts in `PART_NAMES` order.
pub const FadeParam = enum(u8) {
    lead,
    bass,
    chords,
    drums,
    tempo,
    transpose,

    pub const COUNT = 6;

    pub fn from_word(word: []const u8) ?FadeParam {
        return std.meta.stringToEnum(FadeParam, word);
    }

    /// The value a score starts at, in the script's units: 100 (percent) for a volume or the
    /// tempo, 0 semitones for the transposition.
    pub fn default(self: FadeParam) i32 {
        return if (self == .transpose) 0 else 100;
    }

    /// The range a target may take, in the script's units.
    pub fn range(self: FadeParam) struct { min: i32, max: i32 } {
        return switch (self) {
            .tempo => .{ .min = 25, .max = 400 },
            .transpose => .{ .min = -24, .max = 24 },
            else => .{ .min = 0, .max = 100 },
        };
    }

    pub fn unit(self: FadeParam) []const u8 {
        return if (self == .transpose) "semitones" else "percent";
    }
};

/// A score's `fade <what> to <N> [over <beats>] while [!]<Fact>` line (P63-06, D-305), as
/// written: while the fact holds, the value moves to `target`, starting at the next mark.
pub const FadeLineDecl = struct {
    param: FadeParam,
    target: i32,
    beats: u8 = DEFAULT_LAYER_FADE,
    negated: bool = false,
    relation: []const u8,
    args: []const []const u8,
    line: u32 = 0,
    column: u32 = 0,
};

/// A fade line as the world and the synthesizer read it, in world ids.
pub const ClockFade = struct {
    param: FadeParam,
    target: i32,
    beats: u8 = DEFAULT_LAYER_FADE,
    negated: bool = false,
    subject: u32,
    relation: u16,
    object: ?u32 = null,
};

pub const MAX_FADE_LINES: usize = 16;

/// A layer's fade when its line names none: one beat.
pub const DEFAULT_LAYER_FADE: u8 = 1;
pub const MAX_LAYER_FADE: u32 = 64;

/// A layer as the world and the synthesizer read it, in world ids.
pub const ClockLayer = struct {
    negated: bool = false,
    subject: u32,
    relation: u16,
    object: ?u32 = null,
    fade: u8 = DEFAULT_LAYER_FADE,
};

fn has_mark(events: []const ClockEvent, at: u64, index: usize) bool {
    for (events) |e| switch (e.what) {
        .mark => |m| if (m == index and e.at == at) return true,
        else => {},
    };
    return false;
}

fn fail_at(diag: *Diagnostic, text: []const u8, at: usize, message: []const u8) ParseError {
    var line: u32 = 1;
    var column: u32 = 1;
    for (text[0..@min(at, text.len)]) |ch| {
        if (ch == '\n') {
            line += 1;
            column = 1;
        } else column += 1;
    }
    diag.* = .{ .offset = at, .line = line, .column = column, .message = message };
    return error.InvalidScore;
}

/// The four parts of a script score, in `MmlScore` order, with their directive words.
pub const PART_COUNT: usize = 4;
pub const PART_NAMES = [PART_COUNT][]const u8{ "lead", "bass", "chords", "drums" };
pub const MAX_SCORE_SCENES: usize = 16;
/// Relations the engine reads to choose script music (P28-03, D-062). `PlayingScore` is a
/// property of the `Music` entity set by `play score` and cleared by `stop score`;
/// `SceneScore(Scene, Score)` is seeded from each score's `scene` lines.
pub const PLAYING_RELATION = "#PlayingScore";
pub const SCENE_RELATION = "#SceneScore";
pub const MUSIC_ENTITY = "Music";

pub fn part_kind(index: usize) TrackKind {
    return if (index == PART_COUNT - 1) .percussion else .melodic;
}

/// A script `score` declaration (P28-03, D-062): MML text per part (empty for a silent part)
/// and the scenes it is the default for. Program data, owned by a `CompiledProgram`; the text
/// is kept rather than events so a package stores what the author wrote and re-validates it
/// on load.
pub const ScoreDecl = struct {
    name: []const u8,
    scenes: []const []const u8 = &.{},
    parts: [PART_COUNT][]const u8 = .{ "", "", "", "" },
    line: u32 = 0,
    end_line: u32 = 0,
    /// The score's `jump` lines, as parsed (P63-03, D-302). Only the parser's declaration has
    /// them; the compiler resolves them into `clock.jumps`.
    jumps: []const JumpDecl = &.{},
    /// Each part line's layer guard, as parsed (P63-04, D-303); resolved into `clock.layers`.
    layers: [PART_COUNT]?LayerDecl = @splat(null),
    /// The score's `fade` lines, as parsed (P63-06, D-305); resolved into `clock.fades`.
    fades: []const FadeLineDecl = &.{},
    /// The `leave at mark` line's position, if the score has one (P63-05, D-304).
    leave_at_mark: ?struct { line: u32, column: u32 } = null,
    /// The score's timeline for the world's music clock (P63-02, D-300), built by
    /// `build_clock` when the program is compiled or loaded; empty when it has no marks.
    clock: ScoreClock = .{},

    /// Checks every part; on failure `diag` holds the first error and `part` its index.
    pub fn validate(self: *const ScoreDecl, allocator: std.mem.Allocator, diag: *Diagnostic, part: *usize) ParseError!void {
        return self.validate_with(allocator, .{}, diag, part);
    }

    /// Checks every part against script-declared custom instruments (P53-04, D-257).
    pub fn validate_with(
        self: *const ScoreDecl,
        allocator: std.mem.Allocator,
        resolver: InstrumentResolver,
        diag: *Diagnostic,
        part: *usize,
    ) ParseError!void {
        for (self.parts, 0..) |text, i| {
            part.* = i;
            var score = try parse_with(allocator, text, part_kind(i), resolver, diag);
            score.deinit();
        }
        var clock = try self.build_clock(allocator, diag, part);
        clock.deinit(allocator);
    }

    /// The score's tempo changes and marks on its timeline (P63-02, D-300). Fails when one mark
    /// falls at different times in two parts, or the score holds more than `MAX_MARKS` marks;
    /// `diag` then points into the part `part` names.
    pub fn build_clock(self: *const ScoreDecl, allocator: std.mem.Allocator, diag: *Diagnostic, part: *usize) ParseError!ScoreClock {
        var names = std.array_list.Managed([]const u8).init(allocator);
        defer names.deinit();
        var times = std.array_list.Managed(u32).init(allocator);
        defer times.deinit();
        var first = std.array_list.Managed(ClockEvent).init(allocator);
        defer first.deinit();
        var again = std.array_list.Managed(ClockEvent).init(allocator);
        defer again.deinit();
        var first_len: u64 = 0;
        var loop_len: u64 = 0;
        for (self.parts, 0..) |text, i| {
            part.* = i;
            // Instruments take no time, so any `@(Name)` parses here.
            var score = try parse_with(allocator, text, part_kind(i), .{ .any = true }, diag);
            defer score.deinit();
            var loop_at: u64 = 0;
            var t: u64 = 0;
            for (score.events, 0..) |e, k| {
                if (score.loop_start == k) loop_at = t;
                const looped = if (score.loop_start) |ls| k >= ls else false;
                switch (e) {
                    .tempo => |bpm| {
                        try first.append(.{ .at = @intCast(t), .what = .{ .tempo = bpm } });
                        if (looped) try again.append(.{ .at = @intCast(t - loop_at), .what = .{ .tempo = bpm } });
                    },
                    .mark => |m| {
                        const name = m.name(text);
                        const index = for (names.items, 0..) |known, n| {
                            if (std.mem.eql(u8, known, name)) break n;
                        } else blk: {
                            if (names.items.len == MAX_MARKS) return fail_at(diag, text, m.start - 1, "a score holds at most 64 marks");
                            try names.append(name);
                            try times.append(@intCast(t));
                            break :blk names.items.len - 1;
                        };
                        // Two parts name one mark for one moment; it fires once there.
                        if (times.items[index] != t) return fail_at(diag, text, m.start - 1, "a mark falls at one time in every part");
                        if (!has_mark(first.items, t, index)) try first.append(.{ .at = @intCast(t), .what = .{ .mark = @intCast(index) } });
                        if (looped and !has_mark(again.items, t - loop_at, index)) try again.append(.{ .at = @intCast(t - loop_at), .what = .{ .mark = @intCast(index) } });
                    },
                    else => {},
                }
                t += e.ticks();
                if (t > MAX_CLOCK_TICKS) return fail_at(diag, text, 0, "score is too long for the music clock");
            }
            first_len = @max(first_len, t);
            if (score.loop_start != null) loop_len = @max(loop_len, t - loop_at);
        }
        if (names.items.len == 0) return .{};
        // Stable, so tempo changes at one time keep part order and the last part's wins, as
        // the synthesizer reads them.
        std.sort.block(ClockEvent, first.items, {}, ClockEvent.before);
        std.sort.block(ClockEvent, again.items, {}, ClockEvent.before);
        const owned = try allocator.alloc([]const u8, names.items.len);
        var made: usize = 0;
        errdefer {
            for (owned[0..made]) |n| allocator.free(n);
            allocator.free(owned);
        }
        for (names.items, 0..) |n, k| {
            owned[k] = try allocator.dupe(u8, n);
            made += 1;
        }
        const ticks_owned = try allocator.dupe(u32, times.items);
        errdefer allocator.free(ticks_owned);
        const first_owned = try first.toOwnedSlice();
        errdefer allocator.free(first_owned);
        return .{
            .marks = owned,
            .mark_ticks = ticks_owned,
            .first = first_owned,
            .again = try again.toOwnedSlice(),
            .first_len = @intCast(first_len),
            .loop_len = @intCast(loop_len),
            .leave_at_mark = self.leave_at_mark != null,
        };
    }

    pub fn deinit_owned(self: *ScoreDecl, allocator: std.mem.Allocator) void {
        self.clock.deinit(allocator);
        allocator.free(self.name);
        for (self.scenes) |scene| allocator.free(scene);
        allocator.free(self.scenes);
        for (self.parts) |text| allocator.free(text);
    }

    /// Copies a declaration whose strings are borrowed (from the parser) into owned memory.
    pub fn dupe(allocator: std.mem.Allocator, src: ScoreDecl) !ScoreDecl {
        var out = ScoreDecl{
            .name = try allocator.dupe(u8, src.name),
            .line = src.line,
            .end_line = src.end_line,
            // Borrows nothing, so it is copied as is (D-304).
            .leave_at_mark = src.leave_at_mark,
        };
        errdefer allocator.free(out.name);
        const scenes = try allocator.alloc([]const u8, src.scenes.len);
        var made: usize = 0;
        errdefer {
            for (scenes[0..made]) |scene| allocator.free(scene);
            allocator.free(scenes);
        }
        for (src.scenes, 0..) |scene, i| {
            scenes[i] = try allocator.dupe(u8, scene);
            made += 1;
        }
        var parts_made: usize = 0;
        errdefer for (out.parts[0..parts_made]) |text| allocator.free(text);
        for (src.parts, 0..) |text, i| {
            out.parts[i] = try allocator.dupe(u8, text);
            parts_made += 1;
        }
        out.scenes = scenes;
        return out;
    }
};

const Repeat = struct {
    /// Offset of the `[`, for an unclosed-repeat error.
    open: usize,
    /// Offset just after the `[`, where each pass restarts.
    body: usize,
    /// Passes still to run; null until the first `]` reads the count.
    remaining: ?u32 = null,
};

const Parser = struct {
    text: []const u8,
    kind: TrackKind,
    resolver: InstrumentResolver = .{},
    diag: *Diagnostic,
    events: std.array_list.Managed(Event),
    pos: usize = 0,
    work: usize = 0,
    octave: u8 = DEFAULT_OCTAVE,
    length: u32 = DEFAULT_LENGTH,
    repeats: [MAX_LOOP_DEPTH]Repeat = undefined,
    depth: usize = 0,
    loop_start: ?usize = null,
    /// The previous command was a note, rest, or hit, so `&` may extend it.
    tieable: bool = false,

    fn fail(self: *Parser, at: usize, message: []const u8) ParseError {
        var line: u32 = 1;
        var column: u32 = 1;
        for (self.text[0..@min(at, self.text.len)]) |ch| {
            if (ch == '\n') {
                line += 1;
                column = 1;
            } else column += 1;
        }
        self.diag.* = .{ .offset = at, .line = line, .column = column, .message = message };
        return error.InvalidScore;
    }

    fn peek(self: *const Parser) ?u8 {
        return if (self.pos < self.text.len) self.text[self.pos] else null;
    }

    fn emit(self: *Parser, at: usize, event: Event) ParseError!void {
        if (self.events.items.len == MAX_EVENTS) return self.fail(at, "score has more than 4096 events");
        try self.events.append(event);
    }

    /// Up to three digits; null when no digit follows.
    fn number(self: *Parser) ?u32 {
        var value: u32 = 0;
        var digits: usize = 0;
        while (self.peek()) |ch| {
            if (ch < '0' or ch > '9' or digits == 3) break;
            value = value * 10 + (ch - '0');
            digits += 1;
            self.pos += 1;
        }
        return if (digits == 0) null else value;
    }

    fn required(self: *Parser, at: usize, min: u32, max: u32, message: []const u8) ParseError!u32 {
        const value = self.number() orelse return self.fail(at, message);
        if (value < min or value > max) return self.fail(at, message);
        return value;
    }

    fn signed_number(self: *Parser) ?i32 {
        var neg = false;
        if (self.peek()) |ch| {
            if (ch == '-') {
                neg = true;
                self.pos += 1;
            } else if (ch == '+') {
                self.pos += 1;
            }
        }
        const mag = self.number() orelse return null;
        const val: i32 = @intCast(mag);
        return if (neg) -val else val;
    }

    /// A length (`4`, `8.`, `16..`) in ticks, or `fallback` and its dots when no digits follow.
    fn length_spec(self: *Parser, at: usize, fallback: ?u32) ParseError!u32 {
        var ticks: u32 = undefined;
        if (self.number()) |n| {
            if (n == 0 or n > 64 or TICKS_PER_WHOLE % n != 0) return self.fail(at, "length must divide a whole note: 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, or 64");
            ticks = TICKS_PER_WHOLE / n;
        } else {
            ticks = fallback orelse return self.fail(at, "l needs a length");
        }
        var add = ticks;
        while (self.peek() == '.') {
            self.pos += 1;
            if (add % 2 != 0) return self.fail(at, "dotted length is finer than 1/192 of a whole note");
            add /= 2;
            ticks += add;
        }
        return ticks;
    }

    /// A note letter and its accidental at the current octave, as a MIDI pitch.
    fn pitch(self: *Parser, at: usize) ParseError!u8 {
        const letter = self.text[self.pos];
        self.pos += 1;
        const semitones = [_]i32{ 9, 11, 0, 2, 4, 5, 7 }; // a b c d e f g
        var semi = semitones[letter - 'a'];
        if (self.peek()) |ch| {
            if (ch == '+' or ch == '#') {
                semi += 1;
                self.pos += 1;
            } else if (ch == '-') {
                semi -= 1;
                self.pos += 1;
            }
        }
        // o0 c- is 11 and o8 b+ is 120, so every written pitch fits MIDI 1..127; 0 stays free
        // to mean silence in the grid sequencer.
        const midi = (@as(i32, self.octave) + 1) * 12 + semi;
        if (midi < 1 or midi > 127) return self.fail(at, "pitch outside MIDI 1..127");
        return @intCast(midi);
    }

    fn drum(letter: u8) ?Drum {
        return switch (letter) {
            'k' => .kick,
            's' => .snare,
            'h' => .hat,
            else => null,
        };
    }

    fn tie(self: *Parser, at: usize) ParseError!void {
        if (!self.tieable) return self.fail(at, "& must follow a note, rest, or drum hit");
        self.pos += 1;
        while (self.peek()) |ch| {
            if (ch != ' ' and ch != '\t') break;
            self.pos += 1;
        }
        const last = &self.events.items[self.events.items.len - 1];
        const sym_at = self.pos;
        if (self.peek()) |ch| {
            // A symbol after `&` must repeat the tied one; any other note, rest, or hit would
            // otherwise be read as a bare tie of the default length followed by a new event.
            const is_symbol = (ch >= 'a' and ch <= 'g') or ch == 'r' or drum(ch) != null;
            switch (last.*) {
                .note => |n| if (ch >= 'a' and ch <= 'g') {
                    if (try self.pitch(sym_at) != n.midi) return self.fail(sym_at, "a tie joins notes of the same pitch");
                } else if (is_symbol) return self.fail(sym_at, "a tie joins notes of the same pitch"),
                .rest => if (ch == 'r') {
                    self.pos += 1;
                } else if (is_symbol) return self.fail(sym_at, "a tie joins a rest to a rest"),
                .hit => |h| if (drum(ch)) |d| {
                    if (d != h.drum) return self.fail(sym_at, "a tie joins hits of the same drum");
                    self.pos += 1;
                } else if (is_symbol) return self.fail(sym_at, "a tie joins hits of the same drum"),
                else => unreachable,
            }
        }
        const extra = try self.length_spec(sym_at, self.length);
        switch (last.*) {
            .note => |*n| n.ticks += extra,
            .rest => |*r| r.* += extra,
            .hit => |*h| h.ticks += extra,
            else => unreachable,
        }
    }

    fn close_repeat(self: *Parser, at: usize) ParseError!void {
        if (self.depth == 0) return self.fail(at, "] without a matching [");
        self.pos += 1;
        const count = self.number() orelse 2;
        if (count < 1 or count > MAX_REPEAT) return self.fail(at, "repeat count must be 1 to 99");
        const top = &self.repeats[self.depth - 1];
        if (top.remaining == null) top.remaining = count - 1;
        if (top.remaining.? > 0) {
            top.remaining.? -= 1;
            self.pos = top.body;
        } else {
            self.depth -= 1;
        }
    }

    fn run(self: *Parser) ParseError!void {
        while (self.peek()) |ch| {
            self.work += 1;
            if (self.work > MAX_WORK) return self.fail(self.pos, "score expands too far; shorten its repeats");
            const at = self.pos;
            const was_tieable = self.tieable;
            self.tieable = false;
            switch (ch) {
                ' ', '\t', '\n', '\r' => {
                    self.pos += 1;
                    self.tieable = was_tieable;
                },
                'a'...'g' => {
                    if (self.kind == .percussion) return self.fail(at, "a percussion track plays k, s, and h, not notes");
                    const midi = try self.pitch(at);
                    const ticks = try self.length_spec(at, self.length);
                    try self.emit(at, .{ .note = .{ .midi = midi, .ticks = ticks } });
                    self.tieable = true;
                },
                'k', 's', 'h' => {
                    if (self.kind == .melodic) return self.fail(at, "drum letters k, s, and h belong on a percussion track");
                    self.pos += 1;
                    const ticks = try self.length_spec(at, self.length);
                    try self.emit(at, .{ .hit = .{ .drum = drum(ch).?, .ticks = ticks } });
                    self.tieable = true;
                },
                'r' => {
                    self.pos += 1;
                    const ticks = try self.length_spec(at, self.length);
                    try self.emit(at, .{ .rest = ticks });
                    self.tieable = true;
                },
                '&' => {
                    self.tieable = was_tieable;
                    try self.tie(at);
                    self.tieable = true;
                },
                't' => {
                    self.pos += 1;
                    const bpm = try self.required(at, MIN_TEMPO, MAX_TEMPO, "tempo must be t32 to t255");
                    try self.emit(at, .{ .tempo = @intCast(bpm) });
                },
                'v' => {
                    self.pos += 1;
                    const level = try self.required(at, 0, MAX_VOLUME, "volume must be v0 to v15");
                    try self.emit(at, .{ .volume = @intCast(level) });
                },
                '@' => {
                    self.pos += 1;
                    if (self.peek() == 'f') {
                        if (self.kind == .percussion) return self.fail(at, "FM presets belong on melodic tracks");
                        self.pos += 1;
                        const preset = try self.required(at, 0, MAX_FM_PRESET, "FM preset must be @f0 to @f7");
                        try self.emit(at, .{ .fm_preset = @intCast(preset) });
                    } else if (self.peek() == 's') {
                        if (self.kind == .percussion) return self.fail(at, "SID presets belong on melodic tracks");
                        self.pos += 1;
                        const preset = try self.required(at, 0, MAX_SID_PRESET, "SID preset must be @s0 to @s7");
                        try self.emit(at, .{ .sid_preset = @intCast(preset) });
                    } else if (self.peek() == '(') {
                        if (self.kind == .percussion) return self.fail(at, "custom instruments belong on melodic tracks");
                        self.pos += 1;
                        const name_start = self.pos;
                        while (self.peek()) |ic| {
                            const ok = (ic >= 'a' and ic <= 'z') or (ic >= 'A' and ic <= 'Z') or (ic >= '0' and ic <= '9') or ic == '_';
                            if (!ok) break;
                            self.pos += 1;
                        }
                        const name = self.text[name_start..self.pos];
                        if (name.len > MAX_INSTRUMENT_NAME) return self.fail(at, "instrument name is too long (max 64 characters)");
                        if (name.len == 0 or self.peek() != ')') return self.fail(at, "custom instrument must be @(Name)");
                        self.pos += 1;
                        if (self.resolver.find_fm(name)) |idx| {
                            try self.emit(at, .{ .fm_custom = idx });
                        } else if (self.resolver.find_sid(name)) |idx| {
                            try self.emit(at, .{ .sid_custom = idx });
                        } else {
                            return self.fail(at, "unknown custom instrument");
                        }
                    } else {
                        const preset = try self.required(at, 0, MAX_ENVELOPE, "envelope must be @0 to @7");
                        try self.emit(at, .{ .envelope = @intCast(preset) });
                    }
                },
                'A' => {
                    if (self.kind == .percussion) return self.fail(at, "arpeggio belongs on melodic tracks");
                    self.pos += 1;
                    const msg = "arpeggio must be A0 or A<o1>,<o2> (-24 to 24)";
                    const o1 = self.signed_number() orelse return self.fail(at, msg);
                    if (self.peek() != ',') {
                        if (o1 == 0) {
                            try self.emit(at, .{ .arp = .{ .offsets = .{ 0, 0, 0 }, .len = 1 } });
                        } else {
                            return self.fail(at, msg);
                        }
                    } else {
                        self.pos += 1;
                        const o2 = self.signed_number() orelse return self.fail(at, msg);
                        if (o1 < -MAX_ARP_OFFSET or o1 > MAX_ARP_OFFSET or o2 < -MAX_ARP_OFFSET or o2 > MAX_ARP_OFFSET) {
                            return self.fail(at, msg);
                        }
                        try self.emit(at, .{ .arp = .{ .offsets = .{ 0, @intCast(o1), @intCast(o2) }, .len = 3 } });
                    }
                },
                'l' => {
                    self.pos += 1;
                    self.length = try self.length_spec(at, null);
                },
                'o', '<', '>' => {
                    if (self.kind == .percussion) return self.fail(at, "a percussion track has no octave");
                    self.pos += 1;
                    if (ch == 'o') {
                        self.octave = @intCast(try self.required(at, 0, MAX_OCTAVE, "octave must be o0 to o8"));
                    } else if (ch == '>') {
                        if (self.octave == MAX_OCTAVE) return self.fail(at, "> above octave 8");
                        self.octave += 1;
                    } else {
                        if (self.octave == 0) return self.fail(at, "< below octave 0");
                        self.octave -= 1;
                    }
                },
                '[' => {
                    if (self.depth == MAX_LOOP_DEPTH) return self.fail(at, "repeats nest at most 4 deep");
                    self.pos += 1;
                    self.repeats[self.depth] = .{ .open = at, .body = self.pos };
                    self.depth += 1;
                },
                ']' => try self.close_repeat(at),
                '!' => {
                    // A mark names one score time, so it may not repeat, and a part names it once.
                    if (self.depth > 0) return self.fail(at, "a mark cannot sit inside a repeat");
                    self.pos += 1;
                    const start = self.pos;
                    while (self.peek()) |ic| {
                        const ok = (ic >= 'a' and ic <= 'z') or (ic >= 'A' and ic <= 'Z') or (ic >= '0' and ic <= '9') or ic == '_';
                        if (!ok) break;
                        self.pos += 1;
                    }
                    const name = self.text[start..self.pos];
                    if (name.len == 0 or name[0] < 'A' or name[0] > 'Z') return self.fail(at, "a mark is ! and a capitalized name");
                    if (name.len > MAX_MARK_NAME) return self.fail(at, "mark name is too long (max 64 characters)");
                    if (start > std.math.maxInt(u32)) return self.fail(at, "score text is too long");
                    for (self.events.items) |e| switch (e) {
                        .mark => |m| if (std.mem.eql(u8, m.name(self.text), name)) return self.fail(at, "a part names a mark once"),
                        else => {},
                    };
                    try self.emit(at, .{ .mark = .{ .start = @intCast(start), .len = @intCast(name.len) } });
                },
                'L' => {
                    if (self.depth > 0) return self.fail(at, "L cannot sit inside a repeat");
                    if (self.loop_start != null) return self.fail(at, "a track has one L");
                    self.pos += 1;
                    self.loop_start = self.events.items.len;
                },
                else => return self.fail(at, "unknown MML command"),
            }
        }
        if (self.depth > 0) return self.fail(self.repeats[self.depth - 1].open, "[ without a matching ]");
        if (self.loop_start) |start| {
            // A loop with no duration would replay forever without advancing the clock.
            var ticks: u64 = 0;
            for (self.events.items[start..]) |e| ticks += e.ticks();
            if (ticks == 0) return self.fail(self.text.len, "L needs a note, rest, or hit after it");
        }
    }
};

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;

fn parse_ok(text: []const u8, kind: TrackKind) !Score {
    var diag = Diagnostic{};
    return parse(testing.allocator, text, kind, &diag) catch |err| {
        std.debug.print("unexpected MML error at {d}:{d}: {s}\n", .{ diag.line, diag.column, diag.message });
        return err;
    };
}

fn expect_error(text: []const u8, kind: TrackKind, column: u32, message: []const u8) !void {
    var diag = Diagnostic{};
    try testing.expectError(error.InvalidScore, parse(testing.allocator, text, kind, &diag));
    try testing.expectEqualStrings(message, diag.message);
    try testing.expectEqual(column, diag.column);
}

fn expect_notes(score: Score, expected: []const [2]u32) !void {
    var i: usize = 0;
    for (score.events) |e| switch (e) {
        .note => |n| {
            try testing.expect(i < expected.len);
            try testing.expectEqual(expected[i][0], n.midi);
            try testing.expectEqual(expected[i][1], n.ticks);
            i += 1;
        },
        else => {},
    };
    try testing.expectEqual(expected.len, i);
}

test "P28-01: the roadmap example parses to tempo and five timed notes" {
    var score = try parse_ok("t120 o4 l8 cdef e2", .melodic);
    defer score.deinit();
    try testing.expectEqual(Event{ .tempo = 120 }, score.events[0]);
    try expect_notes(score, &.{ .{ 60, 24 }, .{ 62, 24 }, .{ 64, 24 }, .{ 65, 24 }, .{ 64, 96 } });
    try testing.expectEqual(@as(u64, 4 * 24 + 96), score.total_ticks);
    try testing.expectEqual(@as(?usize, null), score.loop_start);
}

test "P28-01: accidentals, octave shifts, dots, triplets, and default length" {
    var score = try parse_ok("o4 c+4. d-8 > c16 < < b c#3 l16. e", .melodic);
    defer score.deinit();
    try expect_notes(score, &.{ .{ 61, 72 }, .{ 61, 24 }, .{ 72, 12 }, .{ 59, 48 }, .{ 49, 64 }, .{ 52, 18 } });
}

test "P28-01: ties extend the previous note, rest, or hit" {
    var score = try parse_ok("c4&8 c4 & c8 r2&4 r4&r4", .melodic);
    defer score.deinit();
    try testing.expectEqual(@as(usize, 4), score.events.len);
    try testing.expectEqual(@as(u32, 72), score.events[0].ticks());
    try testing.expectEqual(@as(u32, 72), score.events[1].ticks());
    try testing.expectEqual(@as(u32, 144), score.events[2].ticks());
    try testing.expectEqual(@as(u32, 96), score.events[3].ticks());
    var drums = try parse_ok("k8&k8 h", .percussion);
    defer drums.deinit();
    try testing.expectEqual(@as(u32, 48), drums.events[0].ticks());
    try expect_error("c4&d8", .melodic, 4, "a tie joins notes of the same pitch");
    try expect_error("c4&r8", .melodic, 4, "a tie joins notes of the same pitch");
    try expect_error("r4&c4", .melodic, 4, "a tie joins a rest to a rest");
    try expect_error("k4&r4", .percussion, 4, "a tie joins hits of the same drum");
    try expect_error("k4&s4", .percussion, 4, "a tie joins hits of the same drum");
    try expect_error("c4 v8 &8", .melodic, 7, "& must follow a note, rest, or drum hit");
    try expect_error("&4", .melodic, 1, "& must follow a note, rest, or drum hit");
}

test "P28-01: repeats re-read their body, so relative state changes on every pass" {
    var climb = try parse_ok("o4 [c >]3 c", .melodic);
    defer climb.deinit();
    try expect_notes(climb, &.{ .{ 60, 48 }, .{ 72, 48 }, .{ 84, 48 }, .{ 96, 48 } });
    var nested = try parse_ok("l8 [[c]3 d]2 e", .melodic);
    defer nested.deinit();
    try expect_notes(nested, &.{ .{ 60, 24 }, .{ 60, 24 }, .{ 60, 24 }, .{ 62, 24 }, .{ 60, 24 }, .{ 60, 24 }, .{ 60, 24 }, .{ 62, 24 }, .{ 64, 24 } });
    var once = try parse_ok("[c d]1 [e] f", .melodic);
    defer once.deinit();
    try expect_notes(once, &.{ .{ 60, 48 }, .{ 62, 48 }, .{ 64, 48 }, .{ 64, 48 }, .{ 65, 48 } });
    try expect_error("c [d e", .melodic, 3, "[ without a matching ]");
    try expect_error("c ]2", .melodic, 3, "] without a matching [");
    try expect_error("[c]0", .melodic, 3, "repeat count must be 1 to 99");
}

test "P28-01: L marks where the track loops and must be followed by time" {
    var score = try parse_ok("t100 c L d e", .melodic);
    defer score.deinit();
    try testing.expectEqual(@as(?usize, 2), score.loop_start);
    try testing.expectEqual(Event{ .note = .{ .midi = 62, .ticks = 48 } }, score.events[score.loop_start.?]);
    try expect_error("c L v8", .melodic, 7, "L needs a note, rest, or hit after it");
    try expect_error("[c L]2", .melodic, 4, "L cannot sit inside a repeat");
    try expect_error("L c L d", .melodic, 5, "a track has one L");
}

test "P28-01: percussion tracks use drum letters and melodic tracks refuse them" {
    var score = try parse_ok("t96 l8 v12 @1 [k h s h]2 L k4 r4", .percussion);
    defer score.deinit();
    try testing.expectEqual(Event{ .hit = .{ .drum = .kick, .ticks = 24 } }, score.events[3]);
    try testing.expectEqual(Event{ .hit = .{ .drum = .snare, .ticks = 24 } }, score.events[5]);
    try testing.expectEqual(Event{ .volume = 12 }, score.events[1]);
    try testing.expectEqual(Event{ .envelope = 1 }, score.events[2]);
    try testing.expectEqual(@as(?usize, 11), score.loop_start);
    try testing.expectEqual(@as(u64, 8 * 24 + 48 + 48), score.total_ticks);
    try expect_error("l8 k c", .percussion, 6, "a percussion track plays k, s, and h, not notes");
    try expect_error("o3 k", .percussion, 1, "a percussion track has no octave");
    try expect_error("c k", .melodic, 3, "drum letters k, s, and h belong on a percussion track");
}

test "P28-01: out-of-range values are refused with their line and column" {
    try expect_error("t20 c", .melodic, 1, "tempo must be t32 to t255");
    try expect_error("t c", .melodic, 1, "tempo must be t32 to t255");
    try expect_error("c v16", .melodic, 3, "volume must be v0 to v15");
    try expect_error("@8", .melodic, 1, "envelope must be @0 to @7");
    try expect_error("o9", .melodic, 1, "octave must be o0 to o8");
    try expect_error("o8 >", .melodic, 4, "> above octave 8");
    try expect_error("o0 <", .melodic, 4, "< below octave 0");
    try expect_error("c5", .melodic, 1, "length must divide a whole note: 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, or 64");
    try expect_error("c64.", .melodic, 1, "dotted length is finer than 1/192 of a whole note");
    try expect_error("l c", .melodic, 1, "l needs a length");
    try expect_error("C", .melodic, 1, "unknown MML command");
    var diag = Diagnostic{};
    try testing.expectError(error.InvalidScore, parse(testing.allocator, "c d\n  e x", .melodic, &diag));
    try testing.expectEqual(@as(u32, 2), diag.line);
    try testing.expectEqual(@as(u32, 5), diag.column);
    try testing.expectEqual(@as(usize, 8), diag.offset);
}

test "P28-01: nesting, event count, and repeat work are bounded" {
    try expect_error("[[[[[c]2]2]2]2]2", .melodic, 5, "repeats nest at most 4 deep");
    try expect_error("[[[c]99]99]2", .melodic, 4, "score has more than 4096 events");
    var diag = Diagnostic{};
    try testing.expectError(error.InvalidScore, parse(testing.allocator, "[[[[ ]99]99]99]99", .melodic, &diag));
    try testing.expectEqualStrings("score expands too far; shorten its repeats", diag.message);
    var empty = try parse_ok("", .melodic);
    defer empty.deinit();
    try testing.expectEqual(@as(usize, 0), empty.events.len);
}

test "P53-02: FM preset selector @f0..@f7 parses on melodic tracks and rejects invalid forms" {
    var score = try parse_ok("@f0 c4 @f7 d4 @1 e4", .melodic);
    defer score.deinit();
    try testing.expectEqual(Event{ .fm_preset = 0 }, score.events[0]);
    try testing.expectEqual(Event{ .fm_preset = 7 }, score.events[2]);
    try testing.expectEqual(Event{ .envelope = 1 }, score.events[4]);

    try expect_error("@f8 c", .melodic, 1, "FM preset must be @f0 to @f7");
    try expect_error("@f c", .melodic, 1, "FM preset must be @f0 to @f7");
    try expect_error("@f0 k4", .percussion, 1, "FM presets belong on melodic tracks");
    try expect_error("@8 c", .melodic, 1, "envelope must be @0 to @7");
}

test "P54-02: SID preset selector @s0..@s7 and A arpeggio parse on melodic tracks" {
    var score = try parse_ok("@s0 A4,7 c4 @s7 A-12,12 a4 A0 @f2 d4 @1 e4", .melodic);
    defer score.deinit();
    try testing.expectEqual(Event{ .sid_preset = 0 }, score.events[0]);
    try testing.expectEqual(Event{ .arp = .{ .offsets = .{ 0, 4, 7 }, .len = 3 } }, score.events[1]);
    try testing.expectEqual(Event{ .sid_preset = 7 }, score.events[3]);
    try testing.expectEqual(Event{ .arp = .{ .offsets = .{ 0, -12, 12 }, .len = 3 } }, score.events[4]);
    try testing.expectEqual(Event{ .note = .{ .midi = 69, .ticks = 48 } }, score.events[5]);
    try testing.expectEqual(Event{ .arp = .{ .offsets = .{ 0, 0, 0 }, .len = 1 } }, score.events[6]);
    try testing.expectEqual(Event{ .fm_preset = 2 }, score.events[7]);
    try testing.expectEqual(Event{ .envelope = 1 }, score.events[9]);

    try expect_error("@s8 c", .melodic, 1, "SID preset must be @s0 to @s7");
    try expect_error("@s c", .melodic, 1, "SID preset must be @s0 to @s7");
    try expect_error("@s0 k4", .percussion, 1, "SID presets belong on melodic tracks");
    try expect_error("A4 c", .melodic, 1, "arpeggio must be A0 or A<o1>,<o2> (-24 to 24)");
    try expect_error("A25,7 c", .melodic, 1, "arpeggio must be A0 or A<o1>,<o2> (-24 to 24)");
    try expect_error("A4,7 k4", .percussion, 1, "arpeggio belongs on melodic tracks");
}

test "P53-04: custom FM selector @(Name) resolves against declared instruments and rejects invalid forms" {
    const names = [_][]const u8{ "WarmBrass", "Bell_2" };
    const resolver = InstrumentResolver{ .fm_names = &names };
    var diag = Diagnostic{};
    var score = try parse_with(testing.allocator, "@(WarmBrass) c4 @(Bell_2) d4 @f1 e4", .melodic, resolver, &diag);
    defer score.deinit();
    try testing.expectEqual(Event{ .fm_custom = 0 }, score.events[0]);
    try testing.expectEqual(Event{ .fm_custom = 1 }, score.events[2]);
    try testing.expectEqual(Event{ .fm_preset = 1 }, score.events[4]);

    try testing.expectError(error.InvalidScore, parse_with(testing.allocator, "@(Unknown) c4", .melodic, resolver, &diag));
    try testing.expectEqualStrings("unknown custom instrument", diag.message);

    try testing.expectError(error.InvalidScore, parse_with(testing.allocator, "@() c4", .melodic, resolver, &diag));
    try testing.expectEqualStrings("custom instrument must be @(Name)", diag.message);

    try testing.expectError(error.InvalidScore, parse_with(testing.allocator, "@(WarmBrass c4", .melodic, resolver, &diag));
    try testing.expectEqualStrings("custom instrument must be @(Name)", diag.message);

    try testing.expectError(error.InvalidScore, parse_with(testing.allocator, "@(WarmBrass) k4", .percussion, resolver, &diag));
    try testing.expectEqualStrings("custom instruments belong on melodic tracks", diag.message);
}

test "P54-04: custom SID selector @(Name) resolves alongside custom FM and supports A arpeggios" {
    const fm_names = [_][]const u8{"WarmBrass"};
    const sid_names = [_][]const u8{ "GlassLead", "ChipSub" };
    const resolver = InstrumentResolver{ .fm_names = &fm_names, .sid_names = &sid_names };
    var diag = Diagnostic{};
    var score = try parse_with(testing.allocator, "@(WarmBrass) c4 @(GlassLead) A3,7 d4 @(ChipSub) e4 @s2 f4", .melodic, resolver, &diag);
    defer score.deinit();
    try testing.expectEqual(Event{ .fm_custom = 0 }, score.events[0]);
    try testing.expectEqual(Event{ .sid_custom = 0 }, score.events[2]);
    try testing.expectEqual(Event{ .arp = .{ .offsets = .{ 0, 3, 7 }, .len = 3 } }, score.events[3]);
    try testing.expectEqual(Event{ .sid_custom = 1 }, score.events[5]);
    try testing.expectEqual(Event{ .sid_preset = 2 }, score.events[7]);
}

test "P63-02: a !Name mark takes no time, and is refused in a repeat, lower case, or twice" {
    var score = try parse_ok("c4 !Bridge d4", .melodic);
    defer score.deinit();
    try testing.expectEqual(@as(usize, 3), score.events.len);
    try testing.expectEqualStrings("Bridge", score.events[1].mark.name("c4 !Bridge d4"));
    try testing.expectEqual(@as(u32, 0), score.events[1].ticks());
    var drums = try parse_ok("k !Hit s", .percussion);
    drums.deinit();
    try expect_error("[c !A]2", .melodic, 4, "a mark cannot sit inside a repeat");
    try expect_error("c !bridge", .melodic, 3, "a mark is ! and a capitalized name");
    try expect_error("c ! d", .melodic, 3, "a mark is ! and a capitalized name");
    try expect_error("!A c !A", .melodic, 6, "a part names a mark once");
    try expect_error("c4 !A &c4", .melodic, 7, "& must follow a note, rest, or drum hit");
}
