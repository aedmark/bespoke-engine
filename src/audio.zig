//! BeSpoke Engine: Peripheral Audio Subsystem & Procedural Sound Synthesizer (Phase 16, D-001, D-019)
//!
//! A pure Zig procedural audio engine providing chiptune synthesis, action sound effects,
//! and scene background musical accompaniment with zero external audio assets or codec dependencies.
//! Audio cues from the discrete simulation spine are consumed asynchronously through the decoupled AudioBridge.

const std = @import("std");
const testing = std.testing;
const mml = @import("mml.zig");

pub const SAMPLE_RATE: u32 = 44100;
pub const MAX_SFX_VOICES: usize = 8;
pub const MAX_AUDIO_EVENTS: usize = 64;

// ---------------------------------------------------------------------------
// 1. Precomputed MIDI Note to 32-bit Phase Increment Table (44.1 kHz)
// ---------------------------------------------------------------------------
// Borrowed from Whimsy Machine (D-019):
// phase_inc = (frequency * 2^32) / 44100
// A4 (note 69) = 440 Hz -> phase_inc = 42,852,281
pub const MIDI_PHASE_INC: [128]u32 = [_]u32{
    796254,     843601,     893765,     946911,     1003217,    1062871,    1126073,    1193033,
    1263974,    1339134,    1418763,    1503127,    1592507,    1687203,    1787529,    1893821,
    2006434,    2125742,    2252146,    2386065,    2527948,    2678268,    2837526,    3006254,
    3185015,    3374406,    3575058,    3787642,    4012867,    4251485,    4504291,    4772130,
    5055896,    5356535,    5675051,    6012507,    6370030,    6748811,    7150117,    7575285,
    8025735,    8502970,    9008582,    9544261,    10111792,   10713070,   11350103,   12025015,
    12740059,   13497623,   14300233,   15150569,   16051469,   17005939,   18017165,   19088521,
    20223584,   21426141,   22700205,   24050030,   25480119,   26995246,   28600467,   30301139,
    32102938,   34011878,   36034330,   38177043,   40447168,   42852281,   45400411,   48100060,
    50960238,   53990491,   57200933,   60602278,   64205876,   68023757,   72068660,   76354085,
    80894335,   85704563,   90800821,   96200119,   101920476,  107980983,  114401866,  121204555,
    128411753,  136047513,  144137319,  152708170,  161788671,  171409126,  181601643,  192400238,
    203840952,  215961966,  228803732,  242409110,  256823506,  272095026,  288274639,  305416341,
    323577341,  342818251,  363203285,  384800477,  407681904,  431923931,  457607465,  484818220,
    513647012,  544190053,  576549277,  610832681,  647154683,  685636503,  726406571,  769600953,
    815363807,  863847862,  915214929,  969636441,  1027294024, 1088380105, 1153098554, 1221665363,
};

pub inline fn midi_to_phase_inc(note: u8) u32 {
    const n = @min(note, 127);
    return MIDI_PHASE_INC[n];
}

// ---------------------------------------------------------------------------
// 2. Pure Integer Waveform Generators
// ---------------------------------------------------------------------------

/// Generates a pulse wave with configurable duty cycle threshold.
/// duty_threshold = 0x80000000 for 50% square, 0x40000000 for 25% pulse, 0x20000000 for 12.5% pulse.
pub inline fn eval_pulse(phase: u32, duty_threshold: u32) i16 {
    return if (phase < duty_threshold) 24000 else -24000;
}

/// Generates a linear symmetric triangle wave (-32768 to +32767).
pub inline fn eval_triangle(phase: u32) i16 {
    if (phase < 0x80000000) {
        const val: i32 = @intCast(phase >> 15);
        return @intCast(val - 32768);
    } else {
        const val: i32 = @intCast((phase - 0x80000000) >> 15);
        return @intCast(32767 - val);
    }
}

/// Generates a linear ascending sawtooth wave (-32768 to +32767).
pub inline fn eval_sawtooth(phase: u32) i16 {
    const val: i32 = @intCast(phase >> 16);
    return @intCast(val - 32768);
}

/// Evaluates one oscillator through a wave shape (pulse uses `duty`), widened for mixing.
pub inline fn eval_wave(shape: Wave, phase: u32, duty: u32) i32 {
    return switch (shape) {
        .pulse => eval_pulse(phase, duty),
        .triangle => eval_triangle(phase),
        .saw => eval_sawtooth(phase),
    };
}

/// Generates pseudo-random uniform white noise via 32-bit Linear Congruential Generator.
pub inline fn eval_noise(rng: *u32) i16 {
    rng.* = rng.* *% 1664525 +% 1013904223;
    const val: i32 = @intCast(rng.* >> 16);
    return @intCast(val - 32768);
}

// ---------------------------------------------------------------------------
// 3. Audio Kinds & Enums
// ---------------------------------------------------------------------------

/// The engine's own sounds: interface feedback and the distaff (P16-02, P22-02). A game adds
/// its own effects as `SfxPatch` data in its `Soundtrack` (P32-02d, D-040).
pub const SoundEffectKind = enum(u8) {
    footstep,
    pickup,
    combine,
    alert,
    dialogue_blip,
    click,
    distaff_note,
    weave_success,
    weave_fizzle,
};

/// MIDI pitches for the eight distaff notes, indexed by `draft.Note` value (C4 to C5).
/// Audio takes the raw degree (0 to 7) so the synthesizer stays free of simulation imports.
pub const DISTAFF_MIDI = [8]u8{ 60, 62, 64, 65, 67, 69, 71, 72 };
pub const DISTAFF_NOTE_COUNT: u8 = DISTAFF_MIDI.len;
/// Samples between consecutive notes of an echoed 4-note world motif (0.25s at 44.1 kHz, D-328).
pub const MOTIF_STEP_SAMPLES: u32 = SAMPLE_RATE / 4;

/// A sound to play: one of the engine's, or an index into the host soundtrack's `sfx`.
pub const Sound = union(enum) {
    stock: SoundEffectKind,
    host: u8,
};

pub const Wave = enum { pulse, triangle, saw };

/// One addend of a voice's sample. `osc1` and `osc2` read that oscillator through `shape`
/// (pulse uses the voice's duty); `noise` is the shared noise generator, read once per sample
/// however many terms use it; `ring` multiplies `osc1` through `shape` by `osc2` through
/// `shape2` and scales by 2^-15.
pub const Term = struct {
    source: enum { osc1, osc2, noise, ring },
    shape: Wave = .triangle,
    shape2: Wave = .triangle,
    weight: i32 = 1,
};

/// How the summed terms are scaled: an arithmetic shift (floors) or a truncating divide.
pub const Mix = union(enum) {
    shift: u5,
    div: i32,
};

/// A note change during a sound: oscillator 1 jumps to `note` (and the duty, if set) when the
/// previous note's samples run out.
pub const NoteStep = struct {
    note: u8,
    duty: ?u32 = null,
    samples: u32 = 0,
};

/// A sound effect as data (P32-02d, D-040). Two oscillators start at `note1` and `note2`
/// (MIDI; no `note2` leaves oscillator 2 still). Oscillator 1 glides by `sweep` phase units a
/// sample. The envelope starts at `env` (0..32767) and falls by `decay` a sample for at most
/// `samples` samples. After `step_samples` samples, `steps` are applied in order, each lasting
/// its own `samples`; `loop` repeats them for as long as the sound lasts.
pub const SfxPatch = struct {
    note1: u8,
    note2: ?u8 = null,
    terms: []const Term,
    mix: Mix = .{ .shift = 0 },
    duty: u32 = 0x80000000,
    sweep: i32 = 0,
    env: i32,
    decay: i32,
    samples: u32,
    step_samples: u32 = 0,
    steps: []const NoteStep = &.{},
    loop: bool = false,
};

/// A named music track for a soundtrack: a grid pattern, an arranged set of grid sections
/// (P34-08, D-089), or an MML score (P28-02, D-061). When `score` is set it plays and the grid
/// fields are ignored; otherwise a non-empty `arrangement` plays and `pattern` is ignored.
pub const Music = struct {
    name: []const u8,
    pattern: BgmPattern = SILENT_PATTERN,
    score: ?*const MmlScore = null,
    /// The track's grid sections, referred to by index from `arrangement`.
    sections: []const BgmPattern = &.{},
    /// The order the sections play in, one pass each; after the last entry it starts over.
    arrangement: []const SectionPlay = &.{},
};

/// The grid parts an arrangement pass can silence.
pub const PartMask = struct {
    bass: bool = false,
    lead: bool = false,
    chords: bool = false,
    drums: bool = false,
};

/// One pass of a section in an arrangement (P34-08, D-089). A few written sections replayed
/// in a new key or with parts dropped give a track minutes of material before it repeats.
pub const SectionPlay = struct {
    section: u8,
    /// Semitones added to every bass, lead, and chord note; drums are unpitched.
    transpose: i8 = 0,
    mute: PartMask = .{},
};

/// The pattern one arrangement pass plays: the section with its notes transposed and its
/// muted parts emptied. An index past `sections` plays silence rather than reading out of
/// bounds; a note shifted outside MIDI 1 to 127 rests, since 0 already means rest.
pub fn arranged_pattern(music: *const Music, pass: SectionPlay) BgmPattern {
    if (pass.section >= music.sections.len) return SILENT_PATTERN;
    var p = music.sections[pass.section];
    for (0..BGM_STEPS) |i| {
        p.bass_notes[i] = if (pass.mute.bass) 0 else shift_note(p.bass_notes[i], pass.transpose);
        p.lead_notes[i] = if (pass.mute.lead) 0 else shift_note(p.lead_notes[i], pass.transpose);
        p.chord_notes[i] = if (pass.mute.chords) 0 else shift_note(p.chord_notes[i], pass.transpose);
        if (pass.mute.drums) p.drum_pattern[i] = 0;
    }
    return p;
}

fn shift_note(note: u8, semitones: i8) u8 {
    if (note == 0) return 0;
    const shifted = @as(i16, note) + semitones;
    return if (shifted < 1 or shifted > 127) 0 else @intCast(shifted);
}

/// A game's sounds, registered with `AudioBridge.set_soundtrack` (or a display `Theme`).
/// Tracks and effects are referred to by index. Borrowed: the soundtrack must outlive the
/// bridge, and the audio thread reads it, so it must not change once registered.
pub const Soundtrack = struct {
    tracks: []const Music = &.{},
    sfx: []const SfxPatch = &.{},
    /// The track to play in a scene, or null for silence. Called on the host thread.
    track_for_scene: ?*const fn (scene_name: []const u8) ?u8 = null,
};

fn osc_term(source: @TypeOf(@as(Term, undefined).source), shape: Wave, weight: i32) Term {
    return .{ .source = source, .shape = shape, .weight = weight };
}

/// The engine's own effects, indexed by `SoundEffectKind`.
pub const STOCK_SFX = blk: {
    var t: [std.meta.tags(SoundEffectKind).len]SfxPatch = undefined;
    // Quick crisp noise burst with subtle bass tap
    t[@intFromEnum(SoundEffectKind.footstep)] = .{ .note1 = 36, .sweep = -120, .env = 26000, .decay = 26, .samples = 1000, .terms = &.{ .{ .source = .noise, .weight = 3 }, osc_term(.osc1, .triangle, 1) }, .mix = .{ .shift = 2 } };
    // Rising two-tone chime (note 64, then 71 at 50% duty)
    t[@intFromEnum(SoundEffectKind.pickup)] = .{ .note1 = 64, .duty = 0x40000000, .env = 28000, .decay = 8, .samples = 5000, .step_samples = 1800, .steps = &.{.{ .note = 71, .duty = 0x80000000 }}, .terms = &.{osc_term(.osc1, .pulse, 1)} };
    // Four-step arpeggio 60, 64, 67, 72
    t[@intFromEnum(SoundEffectKind.combine)] = .{ .note1 = 60, .duty = 0x40000000, .env = 30000, .decay = 6, .samples = 9000, .step_samples = 1500, .steps = &.{ .{ .note = 64, .samples = 1500 }, .{ .note = 67, .samples = 1500 }, .{ .note = 72, .samples = 1500 } }, .terms = &.{ osc_term(.osc1, .pulse, 1), osc_term(.osc1, .triangle, 1) }, .mix = .{ .shift = 1 } };
    // Dual detuned saw alarm
    t[@intFromEnum(SoundEffectKind.alert)] = .{ .note1 = 50, .note2 = 56, .env = 31000, .decay = 4, .samples = 7500, .terms = &.{ osc_term(.osc1, .saw, 1), osc_term(.osc2, .saw, 1) }, .mix = .{ .shift = 1 } };
    // Short falling square blip
    t[@intFromEnum(SoundEffectKind.dialogue_blip)] = .{ .note1 = 62, .sweep = -1200, .env = 20000, .decay = 25, .samples = 800, .terms = &.{osc_term(.osc1, .pulse, 1)} };
    // Tiny triangle tick
    t[@intFromEnum(SoundEffectKind.click)] = .{ .note1 = 76, .env = 18000, .decay = 50, .samples = 360, .terms = &.{osc_term(.osc1, .triangle, 1)} };
    // Sustained plucked-string tone; trigger_note sets the pitch (P22-02, D-029)
    t[@intFromEnum(SoundEffectKind.distaff_note)] = .{ .note1 = DISTAFF_MIDI[0], .note2 = DISTAFF_MIDI[0] + 12, .duty = 0x40000000, .env = 26000, .decay = 2, .samples = 13000, .terms = &.{ osc_term(.osc1, .triangle, 3), osc_term(.osc2, .pulse, 1) }, .mix = .{ .shift = 2 } };
    // Rising open fifth shimmer (C5 + G5) as a draft takes hold
    t[@intFromEnum(SoundEffectKind.weave_success)] = .{ .note1 = 72, .note2 = 79, .sweep = 40, .env = 28000, .decay = 2, .samples = 14000, .terms = &.{ osc_term(.osc1, .triangle, 1), osc_term(.osc2, .triangle, 1) }, .mix = .{ .shift = 1 } };
    // Falling detuned buzz as an unmatched draft unravels
    t[@intFromEnum(SoundEffectKind.weave_fizzle)] = .{ .note1 = 55, .note2 = 56, .sweep = -900, .env = 24000, .decay = 4, .samples = 6000, .terms = &.{ osc_term(.osc1, .saw, 1), osc_term(.osc2, .saw, 1), .{ .source = .noise } }, .mix = .{ .shift = 2 } };
    break :blk t;
};

/// Decoupled audio event queued by simulation or GUI and consumed by audio thread.
pub const AudioEvent = union(enum) {
    play_sfx: SoundEffectKind,
    play_host_sfx: u8,
    /// A distaff note by diatonic degree (0 = C .. 7 = C5). Out-of-range degrees are dropped.
    play_note: u8,
    /// A 4-note draft motif echoed sequentially through time (P69-02, D-328).
    play_motif: [4]u8,
    set_bgm: ?u8,
    set_soundtrack: ?*const Soundtrack,
    stop_bgm: void,
    set_master_volume: u8,
    set_sfx_volume: u8,
    set_bgm_volume: u8,
    /// The world's music position for the track playing, or null (P63-02, D-300).
    world_clock: ?ClockReport,
};

/// Where the world's music clock stands (P63-02, D-300): a tick of the first pass or of a loop
/// pass, and the tempo there, for the track `track`. The synthesizer plays on its own clock
/// and moves to this one at its marks.
pub const ClockReport = struct {
    track: ?u8,
    /// False in a turn game, which keeps no position: only `armed` is reported.
    positioned: bool = true,
    looping: bool = false,
    tick: u32 = 0,
    tempo: u16 = mml.DEFAULT_TEMPO,
    /// One bit per jump of the score whose fact holds (P63-03, D-302).
    armed: u32 = 0,
    /// The score's layers (P63-04, D-303): guarded parts heard in the low four bits, guarded
    /// parts whose fact holds in the next four; null for a score without layers.
    layers: ?u8 = null,
    /// The score's fades (P63-06, D-305); null while nothing is faded and no fade line holds.
    fades: ?FadeReport = null,
};

/// The world's fades for the score sounding (D-305): per thing faded (`mml.FadeParam` order)
/// where it is, where it is going, and how far it moves a beat, in thousandths of the script's
/// unit; and one bit per fade line whose fact holds, for a turn game's marks.
pub const FadeReport = struct {
    at: [mml.FadeParam.COUNT]i32,
    to: [mml.FadeParam.COUNT]i32,
    step: [mml.FadeParam.COUNT]u32,
    lines: u16 = 0,
};

/// Where the world's music clock stands, as a host passes it to the bridge.
pub const ClockPosition = struct { looping: bool, tick: u32, tempo: u16 };

/// The most score ticks a seek reads: about an hour and a half at the fastest tempo.
pub const MAX_SEEK_TICKS: u32 = 1 << 20;

// ---------------------------------------------------------------------------
// 4. Procedural SFX Voice
// ---------------------------------------------------------------------------

pub const SfxVoice = struct {
    patch: *const SfxPatch = &STOCK_SFX[@intFromEnum(SoundEffectKind.click)],
    active: bool = false,
    phase1: u32 = 0,
    phase_inc1: u32 = 0,
    phase2: u32 = 0,
    phase_inc2: u32 = 0,
    duty: u32 = 0x80000000,
    pitch_sweep: i32 = 0,
    env_level: i32 = 0, // Q15: 0..32767
    env_decay: i32 = 0, // Decay subtracted per sample
    samples_left: u32 = 0,
    /// Index of the next `patch.steps` entry.
    step: u8 = 0,
    step_samples_left: u32 = 0,
    volume: u8 = 100, // 0..100
    from_host: bool = false,
};

// ---------------------------------------------------------------------------
// 5. Procedural BGM Step Sequencer
// ---------------------------------------------------------------------------

pub const BGM_STEPS: usize = 32;

pub const BgmPattern = struct {
    bpm: u16,
    step_count: u8,
    bass_notes: [BGM_STEPS]u8,
    lead_notes: [BGM_STEPS]u8,
    chord_notes: [BGM_STEPS]u8,
    drum_pattern: [BGM_STEPS]u8, // 0 = rest, 1 = kick, 2 = snare, 3 = hat
};

/// A pattern that triggers nothing: an unknown track, no track, or an MML-only `Music`.
pub const SILENT_PATTERN = BgmPattern{
    .bpm = 120,
    .step_count = 32,
    .bass_notes = @as([BGM_STEPS]u8, @splat(0)),
    .lead_notes = @as([BGM_STEPS]u8, @splat(0)),
    .chord_notes = @as([BGM_STEPS]u8, @splat(0)),
    .drum_pattern = @as([BGM_STEPS]u8, @splat(0)),
};

// ---------------------------------------------------------------------------
// 5b. MML Score Playback (P28-02, D-061)
// ---------------------------------------------------------------------------

/// The four parts of an MML score, in the order they are processed each tick. Lead, bass, and
/// chords play the grid sequencer's lead, bass, and chord voices; percussion plays its drums.
pub const MmlPart = enum(u8) { lead, bass, chords, percussion };
pub const MML_PART_COUNT: usize = 4;

/// One part's events, borrowed from an `mml.Score` or static data.
pub const MmlTrack = struct {
    events: []const mml.Event = &.{},
    loop_start: ?usize = null,

    pub fn of(score: *const mml.Score) MmlTrack {
        return .{ .events = score.events, .loop_start = score.loop_start };
    }
};

/// A four-part MML score. Borrowed like a `Soundtrack`: the audio thread reads it, so it must
/// outlive the bridge and must not change once registered.
pub const MmlScore = struct {
    parts: [MML_PART_COUNT]MmlTrack = @as([MML_PART_COUNT]MmlTrack, @splat(.{})),
    /// Script-declared custom FM instruments referenced by `.fm_custom` events (P53-04, D-257).
    fm_patches: []const FmPatch = &.{},
    /// Script-declared custom SID instruments referenced by `.sid_custom` events (P54-04, D-258).
    sid_patches: []const SidPatch = &.{},
    /// The score's jumps and each mark's first-pass tick, from its clock (P63-03, D-302). The
    /// synthesizer takes an armed jump as it reads the jump's mark.
    jumps: []const mml.ClockJump = &.{},
    mark_ticks: []const u32 = &.{},
    /// Each part's layer guard from the clock, or null for a part always heard (P63-04, D-303).
    /// Only `fade` is read here; which guarded parts are heard comes from the world's report.
    layers: [MML_PART_COUNT]?mml.ClockLayer = @splat(null),
    /// `leave at mark` (P63-05, D-304): a change of track waits for this score's next mark.
    leave_at_mark: bool = false,
    /// The score's fade lines (P63-06, D-305), which a turn game's synthesizer applies at its
    /// own marks from the report's bits.
    fades: []const mml.ClockFade = &.{},

    pub fn part(self: *const MmlScore, which: MmlPart) MmlTrack {
        return self.parts[@intFromEnum(which)];
    }
};

/// An `@n` envelope (D-061). Levels are in the voice's envelope units; `sustain` is in 256ths
/// of the note's peak. `decay = null` uses the grid voice's own decay, and `release = 0` lets
/// the note ring past its written length, as grid notes do.
pub const Envelope = struct {
    attack: i32 = 0,
    decay: ?i32 = null,
    sustain: i32 = 0,
    release: i32 = 0,
    tremolo: bool = false,
};

pub const ENVELOPES = [mml.MAX_ENVELOPE + 1]Envelope{
    .{}, // @0 grid: the voice's own fixed decay, no note-off
    .{ .decay = 0, .sustain = 256, .release = 40 }, // @1 organ: hold, release at note end
    .{ .decay = 12, .release = 40 }, // @2 pluck
    .{ .decay = 1, .release = 2 }, // @3 long fade
    .{ .attack = 3, .decay = 0, .sustain = 256, .release = 6 }, // @4 swell
    .{ .decay = 30, .release = 120 }, // @5 staccato
    .{ .decay = 0, .sustain = 256, .release = 40, .tremolo = true }, // @6 tremolo
    .{ .attack = 1, .decay = 2, .sustain = 180, .release = 3 }, // @7 soft pad
};

/// Peak envelope and grid decay of the lead, bass, and chord voices, as the grid sequencer
/// sets them, so `@0` sounds like a grid note.
const MML_VOICE_PEAK = [3]i32{ 28000, 30000, 22000 };
const MML_VOICE_DECAY = [3]i32{ 4, 6, 3 };
/// About 6 Hz at 44.1 kHz.
const MML_TREMOLO_INC: u32 = 584337;

const EnvStage = enum { off, attack, decay, sustain, release };

pub const MmlPartState = struct {
    /// Next event to read.
    index: usize = 0,
    /// Ticks left in the current note, rest, or hit.
    wait: u32 = 0,
    /// Read past the last event; waits for the whole-score loop.
    finished: bool = true,
    /// Currently held MIDI note envelope state per melodic part (`@0..@7`).
    volume: u8 = @intCast(mml.MAX_VOLUME),
    envelope: u8 = 0,
    fm_preset: ?u8 = null,
    fm_custom: ?u8 = null,
    sid_preset: ?u8 = null,
    sid_custom: ?u8 = null,
    arp_override: ?mml.Arp = null,
    stage: EnvStage = .off,
    level: i32 = 0,
    peak: i32 = 0,
    notes_started: u32 = 0,
};

/// Playback state of the current MML track. Time is integer: the clock gains `tempo * 48`
/// each sample and spends `sample_rate * 60` per tick, so a tick lasts exactly
/// `60 / (tempo * 48)` seconds on average and four parts can never drift apart.
pub const MmlState = struct {
    score: ?*const MmlScore = null,
    parts: [MML_PART_COUNT]MmlPartState = @as([MML_PART_COUNT]MmlPartState, @splat(.{})),
    /// One tempo for every part (D-061): a `t` in any part sets it for all.
    tempo: u16 = mml.DEFAULT_TEMPO,
    clock: u32 = 0,
    ticks: u64 = 0,
    lfo_phase: u32 = 0,
    /// The tick within the pass and whether a loop pass plays, as the world counts them.
    pass_tick: u32 = 0,
    looping: bool = false,
    /// A mark was read this tick; the synthesizer checks the world's clock after it.
    mark_reached: bool = false,
    /// The world's clock has been checked since this score started.
    followed: bool = false,
    /// One bit per mark index read since the last sample (P63-03, D-302).
    marks_hit: u64 = 0,
    /// The layers' gains have been set from the world's report since this score started.
    layers_set: bool = false,
};

const FADE_DEFAULTS: [mml.FadeParam.COUNT]i32 = .{ 100_000, 100_000, 100_000, 100_000, 100_000, 0 };
const FADE_DEFAULTS_Q8: [mml.FadeParam.COUNT]i64 = .{ 100_000 << 8, 100_000 << 8, 100_000 << 8, 100_000 << 8, 100_000 << 8, 0 };

/// A layer's full gain, in Q24 so a fade of many beats still steps each sample (D-303).
pub const LAYER_ONE: u32 = 1 << 24;

// ---------------------------------------------------------------------------
// 5c. Two-Operator FM Voice (P53-01)
// ---------------------------------------------------------------------------

pub const FM_SINE_BITS: u5 = 10;
pub const FM_SINE_LEN: usize = 1 << FM_SINE_BITS;
const FM_SINE_SHIFT: u5 = @intCast(32 - @as(u6, FM_SINE_BITS));

/// Quarter-degree-resolution integer sine table (Q15: -32767..32767), built at comptime
/// so runtime FM synthesis uses zero floating-point arithmetic.
pub const FM_SINE_TABLE: [FM_SINE_LEN]i16 = blk: {
    @setEvalBranchQuota(10000);
    var table: [FM_SINE_LEN]i16 = undefined;
    for (0..FM_SINE_LEN) |i| {
        const angle = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, FM_SINE_LEN);
        table[i] = @intFromFloat(@round(@sin(angle) * 32767.0));
    }
    break :blk table;
};

pub const FmWave = mml.FmWave;
pub const FmAlgorithm = mml.FmAlgorithm;
pub const FmOp = mml.FmOp;
pub const FmPatch = mml.FmPatch;

pub inline fn eval_fm_wave(wave: FmWave, phase: u32) i16 {
    const idx: usize = @intCast(phase >> FM_SINE_SHIFT);
    return switch (wave) {
        .sine => FM_SINE_TABLE[idx],
        .half_sine => if (idx < FM_SINE_LEN / 2) FM_SINE_TABLE[idx] else 0,
        .abs_sine => FM_SINE_TABLE[idx & (FM_SINE_LEN / 2 - 1)],
        .quarter_sine => if ((idx & (FM_SINE_LEN / 4)) == 0) FM_SINE_TABLE[idx & (FM_SINE_LEN / 4 - 1)] else 0,
    };
}

/// Runtime phase and ADSR envelope state for one FM operator.
pub const FmOpState = struct {
    phase: u32 = 0,
    phase_inc: u32 = 0,
    stage: EnvStage = .off,
    env: i32 = 0,
    peak: i32 = 0,

    fn step_env(self: *FmOpState, op: FmOp) void {
        switch (self.stage) {
            .off => self.env = 0,
            .attack => {
                self.env += op.attack;
                if (self.env >= self.peak) {
                    self.env = self.peak;
                    self.stage = .decay;
                }
            },
            .decay => {
                const floor = @divTrunc(self.peak * @min(@as(i32, op.sustain), 256), 256);
                if (op.decay == 0) {
                    self.env = floor;
                    self.stage = if (floor > 0) .sustain else .off;
                } else {
                    self.env -= op.decay;
                    if (self.env <= floor) {
                        self.env = floor;
                        self.stage = if (floor > 0) .sustain else .off;
                    }
                }
            },
            .sustain => {},
            .release => {
                if (op.release == 0) {
                    self.env = 0;
                    self.stage = .off;
                } else {
                    self.env -= op.release;
                    if (self.env <= 0) {
                        self.env = 0;
                        self.stage = .off;
                    }
                }
            },
        }
    }
};

/// Pure-integer 2-operator FM voice with carrier/modulator phase accumulators,
/// modulator self-feedback, and per-operator ADSR envelopes.
pub const FmVoice = struct {
    patch: FmPatch = .{},
    mod: FmOpState = .{},
    car: FmOpState = .{},
    fb_prev1: i16 = 0,
    fb_prev2: i16 = 0,

    fn op_phase_inc(base_inc: u32, op: FmOp) u32 {
        const mult: u64 = @max(op.mult, 1);
        const scaled: i64 = @intCast((@as(u64, base_inc) * mult) >> 1);
        return @intCast(std.math.clamp(scaled + @as(i64, op.detune), 0, std.math.maxInt(u32)));
    }

    fn init_op_state(op: FmOp, phase_inc: u32, peak: i32) FmOpState {
        if (peak <= 0) {
            return .{ .phase_inc = phase_inc, .stage = .off, .env = 0, .peak = 0 };
        }
        if (op.attack > 0) {
            return .{ .phase_inc = phase_inc, .stage = .attack, .env = 0, .peak = peak };
        }
        return .{ .phase_inc = phase_inc, .stage = .decay, .env = peak, .peak = peak };
    }

    /// Starts a note with `patch` at MIDI pitch `midi` and `volume` (0..255).
    pub fn note_on(self: *FmVoice, patch: FmPatch, midi: u8, volume: u8) void {
        self.patch = patch;
        self.fb_prev1 = 0;
        self.fb_prev2 = 0;

        const base_inc = midi_to_phase_inc(midi);
        const mod_inc = op_phase_inc(base_inc, patch.modulator);
        const car_inc = op_phase_inc(base_inc, patch.carrier);

        const car_peak: i32 = @intCast(@divTrunc(@as(i64, patch.carrier.level) * @as(i64, volume) * 32767, 255 * 255));
        const mod_peak: i32 = switch (patch.algorithm) {
            .fm => @intCast(@divTrunc(@as(i64, patch.modulator.level) * 32767, 255)),
            .additive => @intCast(@divTrunc(@as(i64, patch.modulator.level) * @as(i64, volume) * 32767, 255 * 255)),
        };

        self.mod = init_op_state(patch.modulator, mod_inc, mod_peak);
        self.car = init_op_state(patch.carrier, car_inc, car_peak);
    }

    /// Transitions active operators into their release stage.
    pub fn note_off(self: *FmVoice) void {
        if (self.mod.stage != .off) {
            if (self.patch.modulator.release == 0) {
                self.mod.env = 0;
                self.mod.stage = .off;
            } else {
                self.mod.stage = .release;
            }
        }
        if (self.car.stage != .off) {
            if (self.patch.carrier.release == 0) {
                self.car.env = 0;
                self.car.stage = .off;
            } else {
                self.car.stage = .release;
            }
        }
    }

    pub fn is_active(self: *const FmVoice) bool {
        return switch (self.patch.algorithm) {
            .fm => self.car.stage != .off,
            .additive => self.car.stage != .off or self.mod.stage != .off,
        };
    }

    /// Synthesizes one 16-bit PCM sample and advances phases and envelopes.
    pub fn next_sample(self: *FmVoice) i16 {
        if (!self.is_active()) return 0;

        self.mod.step_env(self.patch.modulator);
        self.car.step_env(self.patch.carrier);

        const fb_phase: u32 = if (self.patch.feedback > 0) blk: {
            const fb_avg: i32 = (@as(i32, self.fb_prev1) + @as(i32, self.fb_prev2)) >> 1;
            const shift: u6 = @as(u6, self.patch.feedback) + 10;
            break :blk @bitCast(@as(i32, @truncate(@as(i64, fb_avg) << shift)));
        } else 0;

        const mod_raw = eval_fm_wave(self.patch.modulator.wave, self.mod.phase +% fb_phase);
        const mod_out: i16 = @intCast((@as(i32, mod_raw) * self.mod.env) >> 15);
        self.fb_prev2 = self.fb_prev1;
        self.fb_prev1 = mod_out;

        const out: i32 = switch (self.patch.algorithm) {
            .fm => blk: {
                const mod_phase: u32 = @bitCast(@as(i32, @truncate(@as(i64, mod_out) << 18)));
                const car_raw = eval_fm_wave(self.patch.carrier.wave, self.car.phase +% mod_phase);
                break :blk (@as(i32, car_raw) * self.car.env) >> 15;
            },
            .additive => blk: {
                const car_raw = eval_fm_wave(self.patch.carrier.wave, self.car.phase);
                const car_out = (@as(i32, car_raw) * self.car.env) >> 15;
                break :blk (@as(i32, mod_out) + car_out) >> 1;
            },
        };

        self.mod.phase +%= self.mod.phase_inc;
        self.car.phase +%= self.car.phase_inc;

        return @intCast(std.math.clamp(out, -32768, 32767));
    }

    pub fn render(self: *FmVoice, buffer: []i16) void {
        for (buffer) |*sample| sample.* = self.next_sample();
    }
};

/// Built-in OPL2-style FM preset bank selected via `@f0`..`@f7` (P53-02, D-253):
/// 0 Brass, 1 Organ, 2 Harpsichord, 3 Bell, 4 FM Bass, 5 Strings, 6 Flute, 7 Clav.
pub const FM_PRESETS = [mml.MAX_FM_PRESET + 1]FmPatch{
    .{ // @f0 Brass
        .modulator = .{ .mult = 2, .wave = .sine, .level = 140, .attack = 22, .decay = 6, .sustain = 150, .release = 40 },
        .carrier = .{ .mult = 2, .wave = .sine, .level = 255, .attack = 30, .decay = 4, .sustain = 220, .release = 35 },
        .feedback = 5,
        .algorithm = .fm,
    },
    .{ // @f1 Organ
        .modulator = .{ .mult = 4, .wave = .sine, .level = 110, .attack = 0, .decay = 0, .sustain = 256, .release = 60 },
        .carrier = .{ .mult = 2, .wave = .half_sine, .level = 240, .attack = 0, .decay = 0, .sustain = 256, .release = 60 },
        .feedback = 2,
        .algorithm = .additive,
    },
    .{ // @f2 Harpsichord
        .modulator = .{ .mult = 6, .wave = .abs_sine, .level = 165, .attack = 0, .decay = 9, .sustain = 20, .release = 45 },
        .carrier = .{ .mult = 2, .wave = .half_sine, .level = 245, .attack = 0, .decay = 4, .sustain = 0, .release = 45 },
        .feedback = 4,
        .algorithm = .fm,
    },
    .{ // @f3 Bell
        .modulator = .{ .mult = 7, .wave = .sine, .level = 190, .attack = 0, .decay = 2, .sustain = 12, .release = 4 },
        .carrier = .{ .mult = 2, .wave = .sine, .level = 240, .attack = 0, .decay = 1, .sustain = 0, .release = 3 },
        .feedback = 0,
        .algorithm = .fm,
    },
    .{ // @f4 FM Bass
        .modulator = .{ .mult = 2, .wave = .sine, .level = 185, .attack = 0, .decay = 14, .sustain = 45, .release = 50 },
        .carrier = .{ .mult = 2, .wave = .sine, .level = 255, .attack = 0, .decay = 3, .sustain = 160, .release = 45 },
        .feedback = 4,
        .algorithm = .fm,
    },
    .{ // @f5 Strings
        .modulator = .{ .mult = 2, .detune = 18000, .wave = .sine, .level = 75, .attack = 2, .decay = 1, .sustain = 220, .release = 6 },
        .carrier = .{ .mult = 2, .wave = .sine, .level = 220, .attack = 2, .decay = 1, .sustain = 230, .release = 6 },
        .feedback = 3,
        .algorithm = .fm,
    },
    .{ // @f6 Flute
        .modulator = .{ .mult = 4, .wave = .sine, .level = 45, .attack = 8, .decay = 4, .sustain = 160, .release = 20 },
        .carrier = .{ .mult = 2, .wave = .sine, .level = 225, .attack = 6, .decay = 2, .sustain = 240, .release = 20 },
        .feedback = 1,
        .algorithm = .fm,
    },
    .{ // @f7 Clav
        .modulator = .{ .mult = 4, .wave = .quarter_sine, .level = 170, .attack = 0, .decay = 16, .sustain = 15, .release = 80 },
        .carrier = .{ .mult = 2, .wave = .abs_sine, .level = 245, .attack = 0, .decay = 8, .sustain = 0, .release = 80 },
        .feedback = 3,
        .algorithm = .fm,
    },
};

/// Mix gains (out of 256) for lead, bass, and chord FM voices, matching chiptune balance.
const FM_PART_GAIN = [3]i32{ 110, 118, 72 };

// ---------------------------------------------------------------------------
// 5d. SID-Style Subtractive Voice (P54-01)
// ---------------------------------------------------------------------------

pub const SidWave = mml.SidWave;
pub const SidFilterMode = mml.SidFilterMode;
pub const SidPatch = mml.SidPatch;

/// Evaluates combined SID waveforms using bitwise AND across enabled oscillators.
pub inline fn eval_sid_wave(
    wave: SidWave,
    phase: u32,
    sync_phase: u32,
    duty: u32,
    ring_mod: bool,
    rng: *u32,
) i16 {
    var acc: u16 = 0xFFFF;
    var any = false;
    if (wave.triangle) {
        const tri_phase = if (ring_mod) phase ^ (sync_phase & 0x80000000) else phase;
        acc &= @intCast(@as(i32, eval_triangle(tri_phase)) + 32768);
        any = true;
    }
    if (wave.saw) {
        acc &= @intCast(phase >> 16);
        any = true;
    }
    if (wave.pulse) {
        acc &= if (phase < duty) @as(u16, 65535) else @as(u16, 0);
        any = true;
    }
    if (wave.noise) {
        acc &= @intCast(@as(i32, eval_noise(rng)) + 32768);
        any = true;
    }
    if (!any) return 0;
    return @intCast(@as(i32, acc) - 32768);
}

const SID_CUTOFF_MIN: i32 = 128;
const SID_CUTOFF_MAX: i32 = 16384;

/// Pure-integer Chamberlin state-variable filter with unconditional stability clamping.
pub const SidFilter = struct {
    low: i32 = 0,
    band: i32 = 0,

    pub fn step(self: *SidFilter, input: i32, mode: SidFilterMode, cutoff: i32, resonance: u8) i32 {
        if (mode == .off) return input;
        const f: i32 = std.math.clamp(cutoff, SID_CUTOFF_MIN, SID_CUTOFF_MAX);
        const q_base: i32 = 32767 - @divTrunc(@as(i32, resonance) * 28671, 255);
        // Keep |z|^2 = 1 - f*(q - f) < 1 across all cutoff/resonance combinations.
        const q: i32 = @max(q_base, f + 512);
        const high: i32 = input - self.low - ((q * self.band) >> 15);
        self.band = std.math.clamp(self.band + ((f * high) >> 15), -65536, 65535);
        self.low = std.math.clamp(self.low + ((f * self.band) >> 15), -65536, 65535);
        return switch (mode) {
            .off => input,
            .low_pass => self.low,
            .band_pass => self.band,
            .high_pass => high,
        };
    }
};

/// Pure-integer SID-style subtractive voice with PWM, combined waveforms, hard sync,
/// ring modulation, resonant multi-mode SVF, ADSR envelope, and frame-rate arpeggiator.
pub const SidVoice = struct {
    patch: SidPatch = .{},
    base_midi: u8 = 60,
    phase: u32 = 0,
    phase_inc: u32 = 0,
    sync_phase: u32 = 0,
    sync_phase_inc: u32 = 0,
    pwm_phase: u32 = 0,
    filter: SidFilter = .{},
    filter_cutoff: i32 = 12000,
    stage: EnvStage = .off,
    env: i32 = 0,
    peak: i32 = 0,
    arp_step: u8 = 0,
    arp_counter: u16 = 0,
    rng_state: u32 = 0x811c9dc5,

    fn update_pitch(self: *SidVoice) void {
        const note_i32 = std.math.clamp(@as(i32, self.base_midi) + @as(i32, self.patch.arp_offsets[self.arp_step]), 0, 127);
        self.phase_inc = midi_to_phase_inc(@intCast(note_i32));
        const sync_note = std.math.clamp(note_i32 + @as(i32, self.patch.sync_semitones), 0, 127);
        const base_sync = midi_to_phase_inc(@intCast(sync_note));
        self.sync_phase_inc = @intCast(std.math.clamp(@as(i64, base_sync) + @as(i64, self.patch.sync_detune), 0, std.math.maxInt(u32)));
    }

    pub fn note_on(self: *SidVoice, patch: SidPatch, midi: u8, volume: u8) void {
        self.patch = patch;
        self.base_midi = @min(midi, 127);
        self.phase = 0;
        self.sync_phase = 0;
        self.pwm_phase = 0;
        self.filter = .{};
        self.filter_cutoff = std.math.clamp(@as(i32, patch.cutoff), SID_CUTOFF_MIN, SID_CUTOFF_MAX);
        self.arp_step = 0;
        self.arp_counter = 0;
        self.rng_state = 0x811c9dc5;
        self.update_pitch();

        self.peak = @intCast(@divTrunc(@as(i64, volume) * 32767, 255));
        if (self.peak <= 0) {
            self.stage = .off;
            self.env = 0;
        } else if (patch.attack > 0) {
            self.stage = .attack;
            self.env = 0;
        } else {
            self.stage = .decay;
            self.env = self.peak;
        }
    }

    pub fn note_off(self: *SidVoice) void {
        if (self.stage == .off) return;
        if (self.patch.release == 0) {
            self.env = 0;
            self.stage = .off;
        } else {
            self.stage = .release;
        }
    }

    pub fn is_active(self: *const SidVoice) bool {
        return self.stage != .off;
    }

    fn step_env(self: *SidVoice) void {
        switch (self.stage) {
            .off => self.env = 0,
            .attack => {
                self.env += self.patch.attack;
                if (self.env >= self.peak) {
                    self.env = self.peak;
                    self.stage = .decay;
                }
            },
            .decay => {
                const floor = @divTrunc(self.peak * @min(@as(i32, self.patch.sustain), 256), 256);
                if (self.patch.decay == 0) {
                    self.env = floor;
                    self.stage = if (floor > 0) .sustain else .off;
                } else {
                    self.env -= self.patch.decay;
                    if (self.env <= floor) {
                        self.env = floor;
                        self.stage = if (floor > 0) .sustain else .off;
                    }
                }
            },
            .sustain => {},
            .release => {
                if (self.patch.release == 0) {
                    self.env = 0;
                    self.stage = .off;
                } else {
                    self.env -= self.patch.release;
                    if (self.env <= 0) {
                        self.env = 0;
                        self.stage = .off;
                    }
                }
            },
        }
    }

    pub fn next_sample(self: *SidVoice) i16 {
        if (!self.is_active()) return 0;

        self.step_env();
        if (!self.is_active()) return 0;

        const arp_len = @min(self.patch.arp_len, 3);
        if (arp_len > 1 and self.patch.arp_samples > 0) {
            self.arp_counter += 1;
            if (self.arp_counter >= self.patch.arp_samples) {
                self.arp_counter = 0;
                self.arp_step = (self.arp_step + 1) % arp_len;
                self.update_pitch();
            }
        }

        const lfo: i32 = eval_triangle(self.pwm_phase);
        const eff_duty_16 = std.math.clamp(@as(i32, self.patch.duty) + ((lfo * @as(i32, self.patch.pwm_depth)) >> 15), 0x0800, 0xF800);
        const duty_u32 = @as(u32, @intCast(eff_duty_16)) << 16;

        const raw: i32 = eval_sid_wave(
            self.patch.wave,
            self.phase,
            self.sync_phase,
            duty_u32,
            self.patch.ring_mod,
            &self.rng_state,
        );
        const filtered = self.filter.step(raw, self.patch.filter_mode, self.filter_cutoff, self.patch.resonance);
        const out: i64 = (@as(i64, filtered) * @as(i64, self.env)) >> 15;

        self.filter_cutoff = std.math.clamp(self.filter_cutoff + @as(i32, self.patch.cutoff_sweep), SID_CUTOFF_MIN, SID_CUTOFF_MAX);
        self.pwm_phase +%= self.patch.pwm_rate;

        const next_sync = self.sync_phase +% self.sync_phase_inc;
        const wrapped = self.patch.hard_sync and next_sync < self.sync_phase;
        self.sync_phase = next_sync;
        self.phase = if (wrapped) 0 else self.phase +% self.phase_inc;

        return @intCast(std.math.clamp(out, -32768, 32767));
    }

    pub fn render(self: *SidVoice, buffer: []i16) void {
        for (buffer) |*sample| sample.* = self.next_sample();
    }
};

/// Built-in 6581/8580-style SID preset bank selected via `@s0`..`@s7` (P54-02, D-254):
/// 0 PWM Lead, 1 Resonant Bass, 2 Fast Arp Chord, 3 Sync Lead,
/// 4 Ring Bell, 5 Filtered Pad, 6 Acid Lead, 7 Snappy Synth.
pub const SID_PRESETS = [mml.MAX_SID_PRESET + 1]SidPatch{
    .{ // @s0 PWM Lead
        .wave = .{ .pulse = true },
        .duty = 0x8000,
        .pwm_rate = 120_000,
        .pwm_depth = 0x3000,
        .filter_mode = .low_pass,
        .cutoff = 11000,
        .resonance = 70,
        .attack = 0,
        .decay = 3,
        .sustain = 210,
        .release = 45,
    },
    .{ // @s1 Resonant Bass
        .wave = .{ .saw = true, .pulse = false },
        .filter_mode = .low_pass,
        .cutoff = 8500,
        .cutoff_sweep = -1,
        .resonance = 175,
        .attack = 0,
        .decay = 6,
        .sustain = 140,
        .release = 55,
    },
    .{ // @s2 Fast Arp Chord (50 Hz PAL)
        .wave = .{ .pulse = true },
        .duty = 0x6000,
        .filter_mode = .low_pass,
        .cutoff = 6200,
        .resonance = 25,
        .attack = 0,
        .decay = 2,
        .sustain = 165,
        .release = 50,
        .arp_offsets = .{ 0, 4, 7 },
        .arp_len = 3,
        .arp_samples = 882,
    },
    .{ // @s3 Sync Lead
        .wave = .{ .saw = true, .pulse = false },
        .hard_sync = true,
        .sync_semitones = 7,
        .sync_detune = 22000,
        .filter_mode = .band_pass,
        .cutoff = 7500,
        .resonance = 135,
        .attack = 0,
        .decay = 4,
        .sustain = 195,
        .release = 40,
    },
    .{ // @s4 Ring Bell
        .wave = .{ .triangle = true, .pulse = false },
        .ring_mod = true,
        .sync_semitones = 19,
        .filter_mode = .high_pass,
        .cutoff = 4200,
        .resonance = 90,
        .attack = 0,
        .decay = 2,
        .sustain = 0,
        .release = 6,
    },
    .{ // @s5 Filtered Pad
        .wave = .{ .triangle = true, .pulse = true },
        .duty = 0x7000,
        .pwm_rate = 55_000,
        .pwm_depth = 0x2800,
        .filter_mode = .low_pass,
        .cutoff = 5200,
        .resonance = 110,
        .attack = 4,
        .decay = 1,
        .sustain = 230,
        .release = 8,
    },
    .{ // @s6 Acid Lead
        .wave = .{ .saw = true, .pulse = false },
        .filter_mode = .band_pass,
        .cutoff = 3600,
        .cutoff_sweep = 1,
        .resonance = 225,
        .attack = 0,
        .decay = 5,
        .sustain = 160,
        .release = 50,
    },
    .{ // @s7 Snappy Synth
        .wave = .{ .saw = true, .pulse = true },
        .duty = 0x6000,
        .filter_mode = .low_pass,
        .cutoff = 12000,
        .cutoff_sweep = -2,
        .resonance = 120,
        .attack = 0,
        .decay = 9,
        .sustain = 90,
        .release = 65,
    },
};

/// Mix gains (out of 256) for lead, bass, and chord SID voices, matching chiptune/FM balance.
const SID_PART_GAIN = [3]i32{ 104, 112, 68 };

/// Generates pre-authored 32-step procedural score patterns for narrative locations (P16-03).

// ---------------------------------------------------------------------------
// 6. Complete Procedural Chiptune Synthesizer Engine
// ---------------------------------------------------------------------------

pub const ChiptuneSynth = struct {
    sample_rate: u32 = SAMPLE_RATE,
    rng_state: u32 = 0x811c9dc5,

    // SFX Voice Pool
    sfx_voices: [MAX_SFX_VOICES]SfxVoice = @as([MAX_SFX_VOICES]SfxVoice, @splat(.{})),
    /// Active 4-note world motif echoed step-by-step on top of scene audio (P69-02, D-328).
    motif_notes: [4]u8 = @splat(0),
    motif_pos: u8 = 4,
    motif_wait: u32 = 0,

    // BGM Sequencer State
    /// Read by the audio thread; replaced only through `AudioEvent.set_soundtrack`.
    soundtrack: ?*const Soundtrack = null,
    current_track: ?u8 = null,
    target_track: ?u8 = null,
    /// The world's music position last reported, and samples rendered since (D-300).
    world_clock: ?ClockReport = null,
    world_samples: u64 = 0,
    active_pattern: BgmPattern = std.mem.zeroes(BgmPattern),
    current_step: usize = 0,
    /// The arrangement entry playing, for a track with sections (D-089).
    arrangement_pos: usize = 0,
    samples_per_step: u32 = 5512,
    step_sample_counter: u32 = 0,

    // BGM Channels
    bass_phase: u32 = 0,
    bass_phase_inc: u32 = 0,
    bass_env: i32 = 0,

    lead_phase: u32 = 0,
    lead_phase_inc: u32 = 0,
    lead_env: i32 = 0,
    lead_vibrato_phase: u32 = 0,

    chord_phase: u32 = 0,
    chord_phase_inc: u32 = 0,
    chord_env: i32 = 0,

    kick_phase: u32 = 0,
    kick_phase_inc: u32 = 0,
    kick_env: i32 = 0,

    snare_phase: u32 = 0,
    snare_phase_inc: u32 = 0,
    snare_env: i32 = 0,

    hat_env: i32 = 0,

    /// MML playback (P28-02); `mml.score` is null while a grid pattern or nothing plays.
    mml: MmlState = .{},
    /// Per-part FM voices for `@f0`..`@f7` on melodic parts (lead, bass, chords).
    fm_voices: [3]FmVoice = @as([3]FmVoice, @splat(.{})),
    /// Per-part SID voices for `@s0`..`@s7` on melodic parts (lead, bass, chords).
    sid_voices: [3]SidVoice = @as([3]SidVoice, @splat(.{})),
    /// Live channel mute bitmask (P55-04): bit 0 = lead, 1 = bass, 2 = chords, 3 = drums.
    part_mute_mask: u8 = 0,
    /// Each part's layer gain, its target, and its step a sample, in `LAYER_ONE`ths (P63-04,
    /// D-303). A part that is no layer stays at full gain, which leaves its samples exact.
    layer_gain: [MML_PART_COUNT]u32 = @splat(LAYER_ONE),
    layer_target: [MML_PART_COUNT]u32 = @splat(LAYER_ONE),
    layer_step: [MML_PART_COUNT]u32 = @splat(0),
    /// A change of track waiting for the score playing to reach a mark (P63-05, D-304).
    pending: ?struct { track: ?u8 } = null,
    /// Fades (P63-06, D-305): each thing's value in thousandths of its unit, times 256 so a
    /// slow fade still moves each sample; its target; its move a beat; and, in a turn game, the
    /// fade line steering it (index plus one). Defaults leave every sample exact.
    fade_at: [mml.FadeParam.COUNT]i64 = FADE_DEFAULTS_Q8,
    fade_to: [mml.FadeParam.COUNT]i32 = FADE_DEFAULTS,
    fade_step: [mml.FadeParam.COUNT]u32 = @splat(0),
    fade_line: [mml.FadeParam.COUNT]u8 = @splat(0),

    /// The game is paused (P75-02, D-381): the music stops where it stands and goes on from
    /// there, while sound effects, such as a menu's click, still play.
    held: bool = false,

    // Track Crossfade
    fade_level: i32 = 32767, // 0..32767
    is_fading_out: bool = false,

    pub fn init() ChiptuneSynth {
        var synth = ChiptuneSynth{};
        synth.set_track(null);
        return synth;
    }

    /// Puts the music back where `before` has it. Effects sounding now play on.
    fn go_back_to(self: *ChiptuneSynth, before: *const ChiptuneSynth) void {
        const now = self.*;
        self.* = before.*;
        self.held = now.held;
        self.sfx_voices = now.sfx_voices;
        self.motif_notes = now.motif_notes;
        self.motif_pos = now.motif_pos;
        self.motif_wait = now.motif_wait;
    }

    /// Replaces the active soundtrack and clears any BGM, MML, or host SFX state referencing the prior one.
    pub fn set_soundtrack(self: *ChiptuneSynth, soundtrack: ?*const Soundtrack) void {
        self.soundtrack = soundtrack;
        self.current_track = null;
        self.target_track = null;
        self.is_fading_out = false;
        self.fade_level = 32767;
        self.active_pattern = SILENT_PATTERN;
        self.current_step = 0;
        self.step_sample_counter = 0;
        self.arrangement_pos = 0;
        self.mml = .{};
        self.fm_voices = @as([3]FmVoice, @splat(.{}));
        self.sid_voices = @as([3]SidVoice, @splat(.{}));
        for (&self.sfx_voices) |*v| {
            if (v.from_host) {
                v.active = false;
                v.from_host = false;
                v.patch = &STOCK_SFX[@intFromEnum(SoundEffectKind.click)];
            }
        }
    }

    /// Sets or changes the active background music track (P16-03).
    pub fn set_track(self: *ChiptuneSynth, track: ?u8) void {
        // A score that leaves at a mark holds the change until it reaches one (D-304).
        if (self.leaves_at_mark()) {
            self.pending = if (track == self.current_track) null else .{ .track = track };
            return;
        }
        self.pending = null;
        self.change_track(track);
    }

    /// Whether the score playing holds a change of track for its next mark: it says `leave at
    /// mark`, has marks, has not ended, and no change is already fading.
    fn leaves_at_mark(self: *const ChiptuneSynth) bool {
        if (self.is_fading_out) return false;
        const score = self.mml.score orelse return false;
        return score.leave_at_mark and score.mark_ticks.len > 0 and !self.mml_ended();
    }

    /// Makes a held change at a mark, or at the score's end.
    fn take_pending(self: *ChiptuneSynth) void {
        const p = self.pending orelse return;
        self.pending = null;
        self.change_track(p.track);
    }

    fn change_track(self: *ChiptuneSynth, track: ?u8) void {
        if (self.current_track == track) return;

        if (self.current_track == null) {
            // Immediate start
            self.current_track = track;
            self.target_track = track;
            self.start_track(track);
            self.fade_level = 32767;
            self.is_fading_out = false;
        } else {
            // Begin fast crossfade
            self.target_track = track;
            self.is_fading_out = true;
        }
    }

    /// Starts a track from its first step and, when it is arranged, its first section.
    fn start_track(self: *ChiptuneSynth, track: ?u8) void {
        self.arrangement_pos = 0;
        self.load_pattern(self.pattern_of(track));
        self.start_mml(track);
        self.current_step = 0;
        self.step_sample_counter = 0;
    }

    fn load_pattern(self: *ChiptuneSynth, pattern: BgmPattern) void {
        self.active_pattern = pattern;
        if (pattern.bpm > 0) {
            // 1 step = 1 sixteenth note = (60 / bpm / 4) seconds
            const step_sec = (60.0 / @as(f64, @floatFromInt(pattern.bpm))) / 4.0;
            self.samples_per_step = @intFromFloat(step_sec * @as(f64, @floatFromInt(self.sample_rate)));
        }
    }

    /// The pattern a track plays now: its arrangement entry at `arrangement_pos`, else its one
    /// pattern; an unknown index or null is silence at 120 bpm.
    fn pattern_of(self: *const ChiptuneSynth, track: ?u8) BgmPattern {
        const music = self.music_of(track) orelse return SILENT_PATTERN;
        if (music.arrangement.len == 0) return music.pattern;
        return arranged_pattern(music, music.arrangement[self.arrangement_pos % music.arrangement.len]);
    }

    /// At the end of a section, moves an arranged track to its next entry, wrapping after the
    /// last. A track with one pattern replays it.
    fn next_section(self: *ChiptuneSynth) void {
        const music = self.music_of(self.current_track) orelse return;
        if (music.arrangement.len == 0) return;
        self.arrangement_pos = (self.arrangement_pos + 1) % music.arrangement.len;
        self.load_pattern(self.pattern_of(self.current_track));
    }

    fn music_of(self: *const ChiptuneSynth, track: ?u8) ?*const Music {
        const index = track orelse return null;
        const st = self.soundtrack orelse return null;
        if (index >= st.tracks.len) return null;
        return &st.tracks[index];
    }

    /// Starts the track's MML score from its first event, or stops MML when it has none.
    fn start_mml(self: *ChiptuneSynth, track: ?u8) void {
        self.mml = .{};
        self.fm_voices = @as([3]FmVoice, @splat(.{}));
        self.sid_voices = @as([3]SidVoice, @splat(.{}));
        self.sid_voices = @as([3]SidVoice, @splat(.{}));
        self.layer_gain = @splat(LAYER_ONE);
        self.layer_target = @splat(LAYER_ONE);
        self.layer_step = @splat(0);
        // A score starts at its written volume, tempo, and key (D-305).
        self.fade_at = FADE_DEFAULTS_Q8;
        self.fade_to = FADE_DEFAULTS;
        self.fade_step = @splat(0);
        self.fade_line = @splat(0);
        const music = self.music_of(track) orelse return;
        const score = music.score orelse return;
        self.mml.score = score;
        // A layer is silent but in time until the world's report says it is heard.
        for (score.layers, 0..) |l, i| if (l != null) {
            self.layer_gain[i] = 0;
            self.layer_target[i] = 0;
        };
        for (&self.mml.parts) |*p| p.finished = false;
        self.mml_advance(score);
    }

    /// One tick: count down every part, release notes whose written length ended, read the
    /// next events, and loop the whole score once every part has finished (D-061).
    fn mml_tick(self: *ChiptuneSynth) void {
        const score = self.mml.score orelse return;
        self.mml.ticks += 1;
        self.mml.pass_tick +|= 1;
        for (&self.mml.parts, 0..) |*p, i| {
            if (p.finished or p.wait == 0) continue;
            p.wait -= 1;
            if (p.wait == 0) self.mml_note_off(i);
        }
        self.mml_advance(score);
    }

    fn mml_advance(self: *ChiptuneSynth, score: *const MmlScore) void {
        for (0..MML_PART_COUNT) |i| self.mml_advance_part(score, i);
        for (self.mml.parts) |p| if (!p.finished) return;
        // Every part has ended: looping parts restart at their own L together, so parts of
        // different lengths re-align each pass; parts without L stay silent. A restart happens
        // at most once per tick, so even a hand-built loop with no duration cannot spin here.
        var looped = false;
        for (&self.mml.parts, 0..) |*p, i| {
            const track = score.parts[i];
            const start = track.loop_start orelse continue;
            if (start >= track.events.len) continue;
            p.index = start;
            p.finished = false;
            looped = true;
        }
        if (looped) {
            self.mml.pass_tick = 0;
            self.mml.looping = true;
            for (0..MML_PART_COUNT) |i| self.mml_advance_part(score, i);
        }
    }

    /// Reads a part's zero-time events up to and including its next note, rest, or hit.
    fn mml_advance_part(self: *ChiptuneSynth, score: *const MmlScore, i: usize) void {
        const p = &self.mml.parts[i];
        if (p.finished or p.wait > 0) return;
        const events = score.parts[i].events;
        const percussion = i == @intFromEnum(MmlPart.percussion);
        while (p.index < events.len) {
            const e = events[p.index];
            p.index += 1;
            // Values are clamped, not trusted: a score may be built by hand rather than parsed.
            switch (e) {
                .tempo => |bpm| self.mml.tempo = std.math.clamp(bpm, @as(u16, mml.MIN_TEMPO), @as(u16, mml.MAX_TEMPO)),
                .volume => |v| p.volume = @min(v, @as(u8, mml.MAX_VOLUME)),
                .envelope => |n| {
                    p.envelope = @min(n, @as(u8, ENVELOPES.len - 1));
                    if (!percussion) {
                        if (p.fm_preset != null or p.fm_custom != null) {
                            p.fm_preset = null;
                            p.fm_custom = null;
                            self.fm_voices[i].note_off();
                        }
                        if (p.sid_preset != null or p.sid_custom != null) {
                            p.sid_preset = null;
                            p.sid_custom = null;
                            self.sid_voices[i].note_off();
                        }
                    }
                },
                .fm_preset => |n| {
                    if (!percussion) {
                        if (p.sid_preset != null or p.sid_custom != null) {
                            p.sid_preset = null;
                            p.sid_custom = null;
                            self.sid_voices[i].note_off();
                        }
                        p.fm_custom = null;
                        p.fm_preset = @min(n, @as(u8, FM_PRESETS.len - 1));
                        p.stage = .off;
                        p.level = 0;
                        switch (i) {
                            0 => self.lead_env = 0,
                            1 => self.bass_env = 0,
                            else => self.chord_env = 0,
                        }
                    }
                },
                .fm_custom => |n| {
                    if (!percussion) {
                        if (p.sid_preset != null or p.sid_custom != null) {
                            p.sid_preset = null;
                            p.sid_custom = null;
                            self.sid_voices[i].note_off();
                        }
                        p.fm_preset = null;
                        if (score.fm_patches.len > 0) {
                            p.fm_custom = @min(n, @as(u8, @intCast(score.fm_patches.len - 1)));
                        } else {
                            p.fm_custom = null;
                            self.fm_voices[i].note_off();
                        }
                        p.stage = .off;
                        p.level = 0;
                        switch (i) {
                            0 => self.lead_env = 0,
                            1 => self.bass_env = 0,
                            else => self.chord_env = 0,
                        }
                    }
                },
                .sid_preset => |n| {
                    if (!percussion) {
                        if (p.fm_preset != null or p.fm_custom != null) {
                            p.fm_preset = null;
                            p.fm_custom = null;
                            self.fm_voices[i].note_off();
                        }
                        p.sid_custom = null;
                        p.sid_preset = @min(n, @as(u8, SID_PRESETS.len - 1));
                        p.stage = .off;
                        p.level = 0;
                        switch (i) {
                            0 => self.lead_env = 0,
                            1 => self.bass_env = 0,
                            else => self.chord_env = 0,
                        }
                    }
                },
                .sid_custom => |n| {
                    if (!percussion) {
                        if (p.fm_preset != null or p.fm_custom != null) {
                            p.fm_preset = null;
                            p.fm_custom = null;
                            self.fm_voices[i].note_off();
                        }
                        p.sid_preset = null;
                        if (score.sid_patches.len > 0) {
                            p.sid_custom = @min(n, @as(u8, @intCast(score.sid_patches.len - 1)));
                        } else {
                            p.sid_custom = null;
                            self.sid_voices[i].note_off();
                        }
                        p.stage = .off;
                        p.level = 0;
                        switch (i) {
                            0 => self.lead_env = 0,
                            1 => self.bass_env = 0,
                            else => self.chord_env = 0,
                        }
                    }
                },
                .arp => |a| {
                    if (!percussion) {
                        const clamped_len: u8 = std.math.clamp(a.len, 1, 3);
                        p.arp_override = .{
                            .offsets = .{
                                std.math.clamp(a.offsets[0], -@as(i8, mml.MAX_ARP_OFFSET), @as(i8, mml.MAX_ARP_OFFSET)),
                                std.math.clamp(a.offsets[1], -@as(i8, mml.MAX_ARP_OFFSET), @as(i8, mml.MAX_ARP_OFFSET)),
                                std.math.clamp(a.offsets[2], -@as(i8, mml.MAX_ARP_OFFSET), @as(i8, mml.MAX_ARP_OFFSET)),
                            },
                            .len = clamped_len,
                        };
                    }
                },
                .note => |n| {
                    if (!percussion) self.mml_note_on(i, self.transposed(n.midi));
                    p.wait = n.ticks;
                },
                .rest => |t| p.wait = t,
                .hit => |h| {
                    if (percussion) self.mml_hit(h.drum, p.volume);
                    p.wait = h.ticks;
                },
                .mark => |m| {
                    self.mml.mark_reached = true;
                    if (m.index < 64) self.mml.marks_hit |= @as(u64, 1) << @intCast(m.index);
                },
            }
            if (p.wait > 0) return;
        }
        p.finished = true;
    }

    fn mml_note_on(self: *ChiptuneSynth, i: usize, midi: u8) void {
        const p = &self.mml.parts[i];
        if (p.fm_preset) |preset| {
            const vol: u8 = @intCast(@divTrunc(@as(u32, p.volume) * 255, mml.MAX_VOLUME));
            self.fm_voices[i].note_on(FM_PRESETS[preset], midi, vol);
            p.notes_started += 1;
            return;
        }
        if (p.fm_custom) |custom| {
            if (self.mml.score) |score| {
                if (custom < score.fm_patches.len) {
                    const vol: u8 = @intCast(@divTrunc(@as(u32, p.volume) * 255, mml.MAX_VOLUME));
                    self.fm_voices[i].note_on(score.fm_patches[custom], midi, vol);
                    p.notes_started += 1;
                    return;
                }
            }
        }
        if (p.sid_preset) |preset| {
            var patch = SID_PRESETS[preset];
            if (p.arp_override) |arp| {
                patch.arp_offsets = arp.offsets;
                patch.arp_len = arp.len;
            }
            const vol: u8 = @intCast(@divTrunc(@as(u32, p.volume) * 255, mml.MAX_VOLUME));
            self.sid_voices[i].note_on(patch, midi, vol);
            p.notes_started += 1;
            return;
        }
        if (p.sid_custom) |custom| {
            if (self.mml.score) |score| {
                if (custom < score.sid_patches.len) {
                    var patch = score.sid_patches[custom];
                    if (p.arp_override) |arp| {
                        patch.arp_offsets = arp.offsets;
                        patch.arp_len = arp.len;
                    }
                    const vol: u8 = @intCast(@divTrunc(@as(u32, p.volume) * 255, mml.MAX_VOLUME));
                    self.sid_voices[i].note_on(patch, midi, vol);
                    p.notes_started += 1;
                    return;
                }
            }
        }
        const inc = midi_to_phase_inc(@min(midi, 127));
        switch (i) {
            0 => self.lead_phase_inc = inc,
            1 => self.bass_phase_inc = inc,
            else => self.chord_phase_inc = inc,
        }
        const env = ENVELOPES[p.envelope];
        p.peak = @divTrunc(MML_VOICE_PEAK[i] * @as(i32, p.volume), @as(i32, mml.MAX_VOLUME));
        if (env.attack > 0) {
            p.level = 0;
            p.stage = .attack;
        } else {
            p.level = p.peak;
            p.stage = .decay;
        }
        p.notes_started += 1;
    }

    fn mml_note_off(self: *ChiptuneSynth, i: usize) void {
        const p = &self.mml.parts[i];
        if (i < 3 and (p.fm_preset != null or p.fm_custom != null)) {
            self.fm_voices[i].note_off();
            return;
        }
        if (i < 3 and (p.sid_preset != null or p.sid_custom != null)) {
            self.sid_voices[i].note_off();
            return;
        }
        if (p.stage == .off) return;
        if (ENVELOPES[p.envelope].release > 0) p.stage = .release;
    }

    /// The grid sequencer's drums at the part's volume; envelopes do not apply to drums.
    fn mml_hit(self: *ChiptuneSynth, drum: mml.Drum, volume: u8) void {
        const v: i32 = volume;
        const full: i32 = mml.MAX_VOLUME;
        switch (drum) {
            .kick => {
                self.kick_phase_inc = midi_to_phase_inc(36) * 2;
                self.kick_env = @divTrunc(32000 * v, full);
            },
            .snare => {
                self.snare_phase_inc = midi_to_phase_inc(48);
                self.snare_env = @divTrunc(30000 * v, full);
            },
            .hat => self.hat_env = @divTrunc(24000 * v, full),
        }
        self.mml.parts[@intFromEnum(MmlPart.percussion)].notes_started += 1;
    }

    /// Advances the MML clock by one sample, running every tick that falls due.
    fn mml_clock_step(self: *ChiptuneSynth) void {
        self.mml.clock += self.mml_rate();
        const per_tick = self.sample_rate * 60;
        while (self.mml.clock >= per_tick) {
            self.mml.clock -= per_tick;
            self.mml_tick();
        }
        self.world_samples +|= 1;
        // An armed jump is the world's decision at this mark; the clock check waits for the
        // next mark, since the world's report may not show the jump yet.
        if (!self.mml.layers_set) self.snap_layers();
        if (self.mml.marks_hit != 0 and self.take_jump()) return;
        // A change held for a mark is made here, with the usual quick fade (D-304).
        if (self.pending != null and (self.mml.mark_reached or self.mml_ended())) {
            self.mml.mark_reached = false;
            self.take_pending();
            return;
        }
        if (self.mml.mark_reached) {
            self.retarget_layers();
            self.apply_fade_lines(false);
        }
        if (self.mml.mark_reached or (!self.mml.followed and self.world_clock != null)) self.follow_world();
    }

    /// The world's report for the track playing, if it reports layers.
    fn layer_report(self: *const ChiptuneSynth) ?u8 {
        const report = self.world_clock orelse return null;
        if (report.track != self.current_track) return null;
        const bits = report.layers orelse return null;
        // A turn game keeps no position, so the parts heard are those wanted.
        return if (report.positioned) bits else (bits & 0xF0) | (bits >> 4);
    }

    /// Sets the layers' gains at once to the parts the world hears (P63-04, D-303).
    fn snap_layers(self: *ChiptuneSynth) void {
        const score = self.mml.score orelse return;
        if (self.world_clock) |r| if (r.track == self.current_track and r.fades != null) {
            self.mml.layers_set = true;
            self.apply_fade_lines(true);
        };
        const bits = self.layer_report() orelse return;
        self.mml.layers_set = true;
        for (score.layers, 0..) |l, i| if (l != null) {
            const g: u32 = if (bits & (@as(u8, 1) << @intCast(i)) != 0) LAYER_ONE else 0;
            self.layer_gain[i] = g;
            self.layer_target[i] = g;
            self.layer_step[i] = 0;
        };
    }

    /// At a mark, brings in the layers whose fact holds and takes out the others, each over
    /// its fade in beats at the tempo now (D-303).
    fn retarget_layers(self: *ChiptuneSynth) void {
        if (!self.mml.layers_set) return;
        const score = self.mml.score orelse return;
        const bits = self.layer_report() orelse return;
        for (score.layers, 0..) |maybe, i| if (maybe) |l| {
            const target: u32 = if ((bits >> 4) & (@as(u8, 1) << @intCast(i)) != 0) LAYER_ONE else 0;
            self.layer_target[i] = target;
            if (l.fade == 0) {
                self.layer_gain[i] = target;
                self.layer_step[i] = 0;
            } else {
                const samples = @as(u64, l.fade) * self.sample_rate * 60 / @max(self.mml.tempo, 1);
                self.layer_step[i] = @intCast(@max(1, LAYER_ONE / @max(samples, 1)));
            }
        };
    }

    /// Moves each layer's gain one sample toward its target.
    fn step_layers(self: *ChiptuneSynth) void {
        for (&self.layer_gain, self.layer_target, self.layer_step) |*g, target, step| {
            if (g.* < target) g.* = @min(target, g.* + step) else if (g.* > target) g.* = target + (g.* - target) -| step;
        }
    }

    /// A part's sample at its layer gain; exact at full gain.
    inline fn layered(self: *const ChiptuneSynth, part: usize, sample: i32) i32 {
        const s = (sample * @as(i32, @intCast(self.layer_gain[part] >> 16))) >> 8;
        // A part's faded volume (D-305); exact at its written volume.
        const vol = self.fade_at[part];
        if (vol == FADE_DEFAULTS_Q8[part]) return s;
        return @intCast(@divTrunc(@as(i64, s) * (vol >> 8), 100_000));
    }

    /// Score units a sample adds at the tempo playing, as faded (D-305): exactly the written
    /// tempo's when unfaded, so every score without a fade keeps its samples.
    fn mml_rate(self: *const ChiptuneSynth) u32 {
        const base = @as(u32, self.mml.tempo) * (mml.TICKS_PER_WHOLE / 4);
        const permille = self.tempo_permille();
        if (permille == 1000) return base;
        return @max(1, @as(u32, @intCast(@as(u64, base) * permille / 1000)));
    }

    /// The tempo as faded, in thousandths of the written tempo.
    fn tempo_permille(self: *const ChiptuneSynth) u32 {
        return @intCast(@max(1, @divTrunc(self.fade_at[@intFromEnum(mml.FadeParam.tempo)] >> 8, 100)));
    }

    /// A note moved by the faded transposition, in whole semitones (D-305).
    fn transposed(self: *const ChiptuneSynth, midi: u8) u8 {
        const at = self.fade_at[@intFromEnum(mml.FadeParam.transpose)] >> 8;
        if (at == 0) return midi;
        const semis: i64 = @divFloor(at + 500, 1000);
        return @intCast(std.math.clamp(@as(i64, midi) + semis, 0, 127));
    }

    /// Moves each faded value one sample toward its target at the tempo playing.
    fn step_fades(self: *ChiptuneSynth) void {
        // Samples a beat holds: sample_rate * 60 / bpm, with the bpm faded in thousandths.
        const per_beat_samples: u64 = @as(u64, self.sample_rate) * 60 * 1000 / @max(1, @as(u64, self.mml.tempo) * self.tempo_permille());
        for (&self.fade_at, self.fade_to, self.fade_step) |*at, to, step| {
            const target: i64 = @as(i64, to) << 8;
            if (at.* == target) continue;
            const move: i64 = @intCast(@max(1, (@as(u64, step) << 8) / @max(per_beat_samples, 1)));
            if (@abs(target - at.*) <= move) at.* = target else at.* += if (target > at.*) move else -move;
        }
    }

    /// Takes the world's fades (D-305). With a position the world's values are adopted and
    /// each moves on toward its target; in a turn game the targets are the script's, and the
    /// fade lines act at this synthesizer's marks.
    fn follow_fades(self: *ChiptuneSynth, report: ClockReport) void {
        if (report.track != self.current_track) return;
        const f = report.fades orelse {
            if (!report.positioned) return;
            self.fade_at = FADE_DEFAULTS_Q8;
            self.fade_to = FADE_DEFAULTS;
            self.fade_step = @splat(0);
            return;
        };
        for (0..mml.FadeParam.COUNT) |i| {
            if (report.positioned) {
                self.fade_at[i] = @as(i64, f.at[i]) << 8;
                self.fade_to[i] = f.to[i];
                self.fade_step[i] = f.step[i];
            } else if (self.fade_line[i] == 0) {
                self.fade_to[i] = f.to[i];
                self.fade_step[i] = f.step[i];
            }
        }
    }

    /// At a mark in a turn game, the first fade line of each thing whose bit the report holds
    /// steers it, as the world does at its marks in a realtime game (D-305); `snap` at a top.
    fn apply_fade_lines(self: *ChiptuneSynth, snap: bool) void {
        const report = self.world_clock orelse return;
        if (report.positioned or report.track != self.current_track) return;
        const f = report.fades orelse return;
        const score = self.mml.score orelse return;
        for (0..mml.FadeParam.COUNT) |i| {
            var found: ?usize = null;
            for (score.fades, 0..) |l, k| {
                if (@intFromEnum(l.param) != i or k >= 16) continue;
                if (f.lines & (@as(u16, 1) << @intCast(k)) != 0) {
                    found = k;
                    break;
                }
            }
            var target: i32 = undefined;
            var beats: u8 = undefined;
            if (found) |k| {
                const l = score.fades[k];
                target = l.target * 1000;
                if (self.fade_line[i] == k + 1 and self.fade_to[i] == target) continue;
                self.fade_line[i] = @intCast(k + 1);
                beats = l.beats;
            } else if (self.fade_line[i] != 0) {
                beats = if (self.fade_line[i] <= score.fades.len) score.fades[self.fade_line[i] - 1].beats else 1;
                self.fade_line[i] = 0;
                target = f.to[i];
            } else continue;
            self.fade_to[i] = target;
            if (snap or beats == 0) {
                self.fade_at[i] = @as(i64, target) << 8;
                self.fade_step[i] = 0;
            } else {
                self.fade_step[i] = @intCast(@max(1, @abs(@as(i64, target) - (self.fade_at[i] >> 8)) / beats));
            }
        }
    }

    /// At a mark, takes the first armed jump from a mark just read, cutting the notes sounding
    /// and starting those sounding at the destination (P63-03, D-302).
    fn take_jump(self: *ChiptuneSynth) bool {
        const hit = self.mml.marks_hit;
        self.mml.marks_hit = 0;
        const report = self.world_clock orelse return false;
        if (report.track != self.current_track or report.armed == 0) return false;
        const score = self.mml.score orelse return false;
        for (score.jumps, 0..) |j, k| {
            if (k >= 32 or report.armed & (@as(u32, 1) << @intCast(k)) == 0) continue;
            if (j.from >= 64 or hit & (@as(u64, 1) << @intCast(j.from)) == 0) continue;
            if (j.score) |into| return self.jump_into(into, j.to);
            if (j.to >= score.mark_ticks.len) return false;
            const gains = .{ self.layer_gain, self.layer_target, self.layer_step, self.mml.layers_set };
            self.seek_mml(false, score.mark_ticks[j.to]);
            self.layer_gain, self.layer_target, self.layer_step, self.mml.layers_set = gains;
            self.retarget_layers();
            return true;
        }
        return false;
    }

    /// A jump into another score (P63-05, D-304): that score's track, whose index is the
    /// score's among the program's, plays from mark `to`, with the notes cut as at any jump.
    fn jump_into(self: *ChiptuneSynth, into: u16, to: u8) bool {
        if (into > std.math.maxInt(u8)) return false;
        const track: u8 = @intCast(into);
        const music = self.music_of(track) orelse return false;
        const score = music.score orelse return false;
        if (to >= score.mark_ticks.len) return false;
        self.pending = null;
        self.current_track = track;
        self.target_track = track;
        self.is_fading_out = false;
        self.fade_level = 32767;
        self.arrangement_pos = 0;
        self.load_pattern(self.pattern_of(track));
        self.seek_mml(false, score.mark_ticks[to]);
        return true;
    }

    /// Takes the world's music position (P63-02, D-300); time since is counted from here.
    pub fn follow_clock(self: *ChiptuneSynth, report: ?ClockReport) void {
        if (report) |r| self.follow_fades(r);
        self.world_clock = report;
        self.world_samples = 0;
    }

    /// At a mark, or once when a score starts, moves the score to where the world's clock is
    /// now: its last reported tick plus the time since, at its tempo. Within a beat it stays,
    /// so at the default clock speed the music plays on unbroken; at a faster or slower clock
    /// the world leads and the music jumps to it at marks (Q-037).
    fn follow_world(self: *ChiptuneSynth) void {
        self.mml.mark_reached = false;
        const report = self.world_clock orelse return;
        if (report.track != self.current_track or self.mml.score == null or !report.positioned) return;
        self.mml.followed = true;
        const ahead = self.world_samples * report.tempo * (mml.TICKS_PER_WHOLE / 4) / (@as(u64, self.sample_rate) * 60);
        const length = PassLength.of(self.mml.score.?);
        const target = length.place(report.looping, @as(u64, report.tick) + ahead);
        const here = length.place(self.mml.looping, self.mml.pass_tick);
        if (length.apart(here, target) <= mml.TICKS_PER_WHOLE / 4) return;
        self.seek_mml(target.looping, target.tick);
    }

    /// How long a score's first pass and its loop pass are, to compare places across the loop
    /// point: the last tick of a pass and the first of the next are neighbours. A mark at the
    /// top of a loop is read there while the world's clock, a moment behind, is still in the
    /// pass before, or while the time since its report runs past the end.
    const PassLength = struct {
        first: u64 = 0,
        /// 0 when the score plays once.
        loop: u64 = 0,

        const Place = struct { looping: bool, tick: u32 };

        fn of(score: *const MmlScore) PassLength {
            var out = PassLength{};
            for (score.parts) |part| {
                var all: u64 = 0;
                var again: u64 = 0;
                for (part.events, 0..) |e, i| {
                    all += e.ticks();
                    if (part.loop_start) |l| if (i >= l) {
                        again += e.ticks();
                    };
                }
                out.first = @max(out.first, all);
                out.loop = @max(out.loop, again);
            }
            return out;
        }

        /// A tick past a pass's end, carried into the loop pass it falls in.
        fn place(self: PassLength, looping: bool, tick: u64) Place {
            if (self.loop > 0 and (looping or tick >= self.first)) {
                const into = if (looping) tick else tick - self.first;
                return .{ .looping = true, .tick = @intCast(@min(into % self.loop, std.math.maxInt(u32))) };
            }
            return .{ .looping = looping, .tick = @intCast(@min(tick, std.math.maxInt(u32))) };
        }

        /// Ticks between two places, the short way round the loop.
        fn apart(self: PassLength, a: Place, b: Place) u64 {
            if (a.looping != b.looping) {
                const intro = if (a.looping) b else a;
                const loop = if (a.looping) a else b;
                return (self.first -| intro.tick) + loop.tick;
            }
            const d: u64 = if (a.tick > b.tick) a.tick - b.tick else b.tick - a.tick;
            return if (a.looping and self.loop > d) @min(d, self.loop - d) else d;
        }
    };

    /// Plays the score from its top, silently reading every tick up to the pass and tick asked
    /// for; the notes sounding there then sound from their start.
    fn seek_mml(self: *ChiptuneSynth, looping: bool, tick: u32) void {
        for (0..3) |i| self.mml_note_off(i);
        self.start_mml(self.current_track);
        var read: u32 = 0;
        while (read < MAX_SEEK_TICKS) : (read += 1) {
            if (self.mml.looping == looping and self.mml.pass_tick >= tick) break;
            // A loop pass asked of a score that plays once, or a first pass already left.
            if (self.mml.looping and !looping) break;
            if (self.mml_ended()) break;
            self.mml_tick();
        }
        self.mml.mark_reached = false;
        self.mml.marks_hit = 0;
        self.mml.followed = true;
    }

    fn mml_ended(self: *const ChiptuneSynth) bool {
        for (self.mml.parts) |p| if (!p.finished) return false;
        return true;
    }

    /// Steps each melodic part's envelope one sample and hands the level to its grid voice,
    /// which then synthesizes exactly as for a grid note. The voice's own per-sample decay is
    /// overwritten here every sample, so it never acts on an MML note.
    fn mml_apply_envelopes(self: *ChiptuneSynth) void {
        self.mml.lfo_phase +%= MML_TREMOLO_INC;
        const lfo: i32 = eval_triangle(self.mml.lfo_phase);
        for (0..3) |i| {
            const p = &self.mml.parts[i];
            if (p.fm_preset != null or p.fm_custom != null or p.sid_preset != null or p.sid_custom != null) {
                switch (i) {
                    0 => self.lead_env = 0,
                    1 => self.bass_env = 0,
                    else => self.chord_env = 0,
                }
                continue;
            }
            const env = ENVELOPES[p.envelope];
            switch (p.stage) {
                .off => p.level = 0,
                .attack => {
                    p.level += env.attack;
                    if (p.level >= p.peak) {
                        p.level = p.peak;
                        p.stage = .decay;
                    }
                },
                .decay => {
                    const floor = @divTrunc(p.peak * env.sustain, 256);
                    p.level -= env.decay orelse MML_VOICE_DECAY[i];
                    if (p.level <= floor) {
                        p.level = floor;
                        p.stage = if (floor > 0) .sustain else .off;
                    }
                },
                .sustain => {},
                .release => {
                    p.level -= env.release;
                    if (p.level <= 0) {
                        p.level = 0;
                        p.stage = .off;
                    }
                },
            }
            // Tremolo swings between half and full level.
            const out = if (env.tremolo) (p.level * (24576 + (lfo >> 2))) >> 15 else p.level;
            switch (i) {
                0 => self.lead_env = out,
                1 => self.bass_env = out,
                else => self.chord_env = out,
            }
        }
    }

    /// Plays one distaff note (P22-02, P69-01). Degrees outside 0..7 come from an untrusted caller
    /// (host input or a wasm export) and are ignored rather than clamped to a wrong pitch.
    pub fn trigger_note(self: *ChiptuneSynth, degree: u8) void {
        if (degree >= DISTAFF_NOTE_COUNT) return;
        const v = self.trigger_sfx_voice(.distaff_note);
        const midi = DISTAFF_MIDI[degree];
        v.phase_inc1 = midi_to_phase_inc(midi);
        v.phase_inc2 = midi_to_phase_inc(midi + 12);
    }

    /// Starts a 4-note world motif (P69-02, D-328), playing note 0 immediately and queuing
    /// notes 1..3 at `MOTIF_STEP_SAMPLES` intervals. Replaces any unfinished prior motif.
    /// Rejects the whole motif if any degree is outside 0..7.
    pub fn trigger_motif(self: *ChiptuneSynth, notes: [4]u8) void {
        for (notes) |d| {
            if (d >= DISTAFF_NOTE_COUNT) return;
        }
        self.motif_notes = notes;
        self.motif_pos = 1;
        self.motif_wait = MOTIF_STEP_SAMPLES;
        self.trigger_note(notes[0]);
    }

    /// Triggers one of the engine's sound effects in an available voice slot (P16-02).
    pub fn trigger_sfx(self: *ChiptuneSynth, kind: SoundEffectKind) void {
        _ = self.trigger_sfx_voice(kind);
    }

    /// Triggers effect `index` of the registered soundtrack; an unknown index is ignored.
    pub fn trigger_host_sfx(self: *ChiptuneSynth, index: u8) void {
        const st = self.soundtrack orelse return;
        if (index >= st.sfx.len) return;
        const v = self.trigger_patch(&st.sfx[index]);
        v.from_host = true;
    }

    fn trigger_sfx_voice(self: *ChiptuneSynth, kind: SoundEffectKind) *SfxVoice {
        return self.trigger_patch(&STOCK_SFX[@intFromEnum(kind)]);
    }

    /// Starts `patch` in a free voice, or steals the quietest one (P32-02d, D-040).
    pub fn trigger_patch(self: *ChiptuneSynth, patch: *const SfxPatch) *SfxVoice {
        var slot: usize = 0;
        var lowest_env: i32 = 32768;
        for (self.sfx_voices, 0..) |voice, i| {
            if (!voice.active) {
                slot = i;
                break;
            }
            if (voice.env_level < lowest_env) {
                lowest_env = voice.env_level;
                slot = i;
            }
        }

        const v = &self.sfx_voices[slot];
        v.* = SfxVoice{
            .patch = patch,
            .active = true,
            .phase_inc1 = midi_to_phase_inc(patch.note1),
            .phase_inc2 = if (patch.note2) |n| midi_to_phase_inc(n) else 0,
            .duty = patch.duty,
            .pitch_sweep = patch.sweep,
            .env_level = patch.env,
            .env_decay = patch.decay,
            .samples_left = patch.samples,
            .step_samples_left = patch.step_samples,
            .volume = 100,
        };
        return v;
    }

    /// One sample of a voice before its envelope: note steps first, then the patch's terms.
    fn voice_sample(self: *ChiptuneSynth, v: *SfxVoice) i32 {
        const p = v.patch;
        if (p.steps.len > 0) {
            if (v.step_samples_left == 0 and (v.step < p.steps.len or p.loop)) {
                const st = p.steps[v.step];
                v.phase_inc1 = midi_to_phase_inc(st.note);
                if (st.duty) |d| v.duty = d;
                v.step_samples_left = st.samples;
                v.step = if (p.loop) @intCast((v.step + 1) % p.steps.len) else v.step + 1;
            } else if (v.step_samples_left > 0) {
                v.step_samples_left -= 1;
            }
        }

        // Noise advances the shared generator, so it is drawn at most once per voice sample.
        var noise: ?i32 = null;
        var sum: i32 = 0;
        for (p.terms) |t| {
            const value: i32 = switch (t.source) {
                .osc1 => eval_wave(t.shape, v.phase1, v.duty),
                .osc2 => eval_wave(t.shape, v.phase2, v.duty),
                .noise => noise orelse blk: {
                    const n: i32 = eval_noise(&self.rng_state);
                    noise = n;
                    break :blk n;
                },
                .ring => (eval_wave(t.shape, v.phase1, v.duty) * eval_wave(t.shape2, v.phase2, v.duty)) >> 15,
            };
            sum += value * t.weight;
        }
        return switch (p.mix) {
            .shift => |n| sum >> n,
            .div => |d| if (d == 0) 0 else @divTrunc(sum, d),
        };
    }

    /// Renders stereo 16-bit PCM samples into output buffer (interleaved L, R, L, R...).
    pub fn render_stereo(
        self: *ChiptuneSynth,
        buffer: []i16,
        master_vol: u8,
        sfx_vol: u8,
        bgm_vol: u8,
    ) void {
        const frame_count = buffer.len / 2;

        for (0..frame_count) |f| {
            // 0. Step any active 4-note echoed motif (P69-02, D-328).
            if (self.motif_pos < self.motif_notes.len) {
                if (self.motif_wait == 0) {
                    self.trigger_note(self.motif_notes[self.motif_pos]);
                    self.motif_pos += 1;
                    self.motif_wait = MOTIF_STEP_SAMPLES;
                }
                if (self.motif_pos < self.motif_notes.len and self.motif_wait > 0) {
                    self.motif_wait -= 1;
                }
            }

            // 1. Advance BGM Step Sequencer (an MML track runs its own clock instead)
            if (!self.held and self.current_track != null and self.mml.score == null) {
                const step_count = @min(@as(usize, self.active_pattern.step_count), BGM_STEPS);
                if (step_count > 0) {
                    self.step_sample_counter += 1;
                    if (self.step_sample_counter >= self.samples_per_step) {
                        self.step_sample_counter = 0;
                        self.current_step = (self.current_step + 1) % step_count;
                        if (self.current_step == 0) self.next_section();

                    // Trigger new step notes
                    const step = self.current_step;
                    const b_note = self.active_pattern.bass_notes[step];
                    if (b_note > 0) {
                        self.bass_phase_inc = midi_to_phase_inc(b_note);
                        self.bass_env = 30000;
                    }

                    const l_note = self.active_pattern.lead_notes[step];
                    if (l_note > 0) {
                        self.lead_phase_inc = midi_to_phase_inc(l_note);
                        self.lead_env = 28000;
                    }

                    const c_note = self.active_pattern.chord_notes[step];
                    if (c_note > 0) {
                        self.chord_phase_inc = midi_to_phase_inc(c_note);
                        self.chord_env = 22000;
                    }

                    const d_hit = self.active_pattern.drum_pattern[step];
                    if (d_hit == 1) {
                        // Kick
                        self.kick_phase_inc = midi_to_phase_inc(36) * 2;
                        self.kick_env = 32000;
                    } else if (d_hit == 2) {
                        // Snare
                        self.snare_phase_inc = midi_to_phase_inc(48);
                        self.snare_env = 30000;
                    } else if (d_hit == 3) {
                        // Hat
                        self.hat_env = 24000;
                    }
                }
            }
            }

            // Track crossfade handling
            if (self.held) {} else if (self.is_fading_out) {
                self.fade_level -= 32;
                if (self.fade_level <= 0) {
                    self.fade_level = 0;
                    self.is_fading_out = false;
                    self.current_track = self.target_track;
                    self.start_track(self.target_track);
                }
            } else if (self.fade_level < 32767) {
                self.fade_level += 32;
                if (self.fade_level > 32767) self.fade_level = 32767;
            }

            if (!self.held and self.mml.score != null) {
                self.mml_clock_step();
                self.mml_apply_envelopes();
                self.step_layers();
                self.step_fades();
            }

            // 2. Synthesize BGM Channels
            var bgm_sample: i32 = 0;

            if (!self.held and self.current_track != null and self.fade_level > 0) {
                // Bass (Triangle)
                if (self.bass_env > 0) {
                    const raw = eval_triangle(self.bass_phase);
                    if ((self.part_mute_mask & 2) == 0) bgm_sample += self.layered(1, (@as(i32, raw) * (self.bass_env >> 8)) >> 8);
                    self.bass_phase +%= self.bass_phase_inc;
                    self.bass_env -= 6;
                    if (self.bass_env < 0) self.bass_env = 0;
                }

                // Lead (Pulse 25% with vibrato LFO)
                if (self.lead_env > 0) {
                    self.lead_vibrato_phase +%= 12000000; // ~5.5 Hz vibrato
                    const vib = eval_triangle(self.lead_vibrato_phase);
                    const delta: i32 = @divTrunc(@as(i32, vib), 80);
                    const mod_inc: u32 = @intCast(std.math.clamp(@as(i64, self.lead_phase_inc) + @as(i64, delta), 0, std.math.maxInt(u32)));
                    const raw = eval_pulse(self.lead_phase, 0x40000000);
                    if ((self.part_mute_mask & 1) == 0) bgm_sample += self.layered(0, (@as(i32, raw) * (self.lead_env >> 8)) >> 8);
                    self.lead_phase +%= mod_inc;
                    self.lead_env -= 4;
                    if (self.lead_env < 0) self.lead_env = 0;
                }

                // Chord (Warm dual saw/triangle pad)
                if (self.chord_env > 0) {
                    const raw_tri = eval_triangle(self.chord_phase);
                    const raw_saw = eval_sawtooth(self.chord_phase);
                    const raw = (@as(i32, raw_tri) + @as(i32, raw_saw)) >> 1;
                    if ((self.part_mute_mask & 4) == 0) bgm_sample += self.layered(2, (raw * (self.chord_env >> 8)) >> 9);
                    self.chord_phase +%= self.chord_phase_inc;
                    self.chord_env -= 3;
                    if (self.chord_env < 0) self.chord_env = 0;
                }

                // Percussion - Kick
                if (self.kick_env > 0) {
                    const raw = eval_triangle(self.kick_phase);
                    if ((self.part_mute_mask & 8) == 0) bgm_sample += self.layered(3, (@as(i32, raw) * (self.kick_env >> 8)) >> 7);
                    self.kick_phase +%= self.kick_phase_inc;
                    if (self.kick_phase_inc > 150000) {
                        self.kick_phase_inc -= (self.kick_phase_inc >> 6);
                    }
                    self.kick_env -= 35;
                    if (self.kick_env < 0) self.kick_env = 0;
                }

                // Percussion - Snare
                if (self.snare_env > 0) {
                    const noise = eval_noise(&self.rng_state);
                    const tone = eval_triangle(self.snare_phase);
                    const raw = (@as(i32, noise) * 3 + @as(i32, tone)) >> 2;
                    if ((self.part_mute_mask & 8) == 0) bgm_sample += self.layered(3, (raw * (self.snare_env >> 8)) >> 7);
                    self.snare_phase +%= self.snare_phase_inc;
                    self.snare_env -= 40;
                    if (self.snare_env < 0) self.snare_env = 0;
                }

                // Percussion - Hat
                if (self.hat_env > 0) {
                    const noise = eval_noise(&self.rng_state);
                    if ((self.part_mute_mask & 8) == 0) bgm_sample += self.layered(3, (@as(i32, noise) * (self.hat_env >> 8)) >> 8);
                    self.hat_env -= 70;
                    if (self.hat_env < 0) self.hat_env = 0;
                }

                // MML FM Voices (lead, bass, chords)
                for (&self.fm_voices, 0..) |*fv, i| {
                    if (fv.is_active()) {
                        const s = fv.next_sample();
                        if ((self.part_mute_mask & (@as(u8, 1) << @intCast(i))) == 0) {
                            bgm_sample += self.layered(i, (@as(i32, s) * FM_PART_GAIN[i]) >> 8);
                        }
                    }
                }

                // MML SID Voices (lead, bass, chords)
                for (&self.sid_voices, 0..) |*sv, i| {
                    if (sv.is_active()) {
                        const s = sv.next_sample();
                        if ((self.part_mute_mask & (@as(u8, 1) << @intCast(i))) == 0) {
                            bgm_sample += self.layered(i, (@as(i32, s) * SID_PART_GAIN[i]) >> 8);
                        }
                    }
                }

                // Apply crossfade level
                bgm_sample = (bgm_sample * self.fade_level) >> 15;
            }

            // 3. Synthesize Active SFX Voices
            var sfx_sample: i32 = 0;

            for (&self.sfx_voices) |*v| {
                if (!v.active or v.env_level <= 0 or v.samples_left == 0) {
                    v.active = false;
                    continue;
                }

                const voice_out = self.voice_sample(v);

                // Envelope and volume scaling
                const amp = @divTrunc((v.env_level >> 8) * @as(i32, v.volume), 100);
                sfx_sample += (voice_out * amp) >> 8;

                // Step voice parameters
                v.phase1 +%= v.phase_inc1;
                v.phase2 +%= v.phase_inc2;
                if (v.pitch_sweep != 0) {
                    const new_inc = @as(i64, v.phase_inc1) + @as(i64, v.pitch_sweep);
                    v.phase_inc1 = @intCast(std.math.clamp(new_inc, 0, std.math.maxInt(u32)));
                }
                v.env_level -= v.env_decay;
                v.samples_left -= 1;
            }

            // 4. Mix SFX and BGM with master volumes
            const mixed_bgm = @divTrunc(bgm_sample * @as(i32, bgm_vol), 100);
            const mixed_sfx = @divTrunc(sfx_sample * @as(i32, sfx_vol), 100);
            var mix = @divTrunc((mixed_bgm + mixed_sfx) * @as(i32, master_vol), 100);

            // Soft saturation curve to prevent harsh digital clipping
            if (mix > 26000) {
                mix = 26000 + @divTrunc(mix - 26000, 2);
            } else if (mix < -26000) {
                mix = -26000 + @divTrunc(mix + 26000, 2);
            }
            mix = std.math.clamp(mix, -32768, 32767);

            // Output stereo (interleaved L, R)
            buffer[f * 2] = @intCast(mix);
            buffer[f * 2 + 1] = @intCast(mix);
        }
    }
};

// ---------------------------------------------------------------------------
// 7. Decoupled Audio Bridge (P16-01, D-001, D-019)
// ---------------------------------------------------------------------------

/// Guards the bridge between the host thread and SDL's audio callback thread. Zig 0.16+ has no
/// blocking thread mutex outside `std.Io`, and the callback runs on a thread SDL owns, with no
/// `Io` to lock through; the critical sections are a few queue writes, so a short spin on the
/// lock-free `std.atomic.Mutex` is enough, and it never sleeps inside the audio callback.
const SpinLock = struct {
    state: std.atomic.Mutex = .unlocked,

    fn lock(self: *SpinLock) void {
        while (!self.state.tryLock()) std.atomic.spinLoopHint();
    }

    fn unlock(self: *SpinLock) void {
        self.state.unlock();
    }
};

/// The steps of a player's volume: 0 is silent, `VOLUME_STEPS` the game's own mix.
pub const VOLUME_STEPS: u8 = 10;

/// The sound a player chose (P76-03, D-385): on or off, and a volume each for the music and the
/// effects. It scales the mix a game set and never replaces it. A setting of the player's, not
/// of the run: no save, rewind, or restart touches it.
pub const PlayerSound = struct {
    on: bool = true,
    music: u8 = VOLUME_STEPS,
    effects: u8 = VOLUME_STEPS,

    /// The desktop's file, beside the game's saves; a page keeps the same three in its storage.
    pub const FILE = "sound.txt";
    const MAX_TEXT = 256;

    /// Reads `sound on`, `music 7`, `effects 10`, one to a line. A player can edit the file, so
    /// a line that is not one of these is passed over and its setting stays as it was.
    pub fn parse(text: []const u8) PlayerSound {
        var self = PlayerSound{};
        var lines = std.mem.tokenizeAny(u8, text, "\r\n");
        while (lines.next()) |line| {
            var words = std.mem.tokenizeScalar(u8, line, ' ');
            const name = words.next() orelse continue;
            const value = words.next() orelse continue;
            if (std.mem.eql(u8, name, "sound")) {
                if (std.mem.eql(u8, value, "on")) self.on = true;
                if (std.mem.eql(u8, value, "off")) self.on = false;
                continue;
            }
            const level = std.fmt.parseInt(u8, value, 10) catch continue;
            if (level > VOLUME_STEPS) continue;
            if (std.mem.eql(u8, name, "music")) self.music = level;
            if (std.mem.eql(u8, name, "effects")) self.effects = level;
        }
        return self;
    }

    pub fn format(self: PlayerSound, buf: []u8) ![]const u8 {
        return std.fmt.bufPrint(buf, "sound {s}\nmusic {d}\neffects {d}\n", .{ if (self.on) "on" else "off", self.music, self.effects });
    }

    /// The settings kept in `dir`; the defaults when there are none to read.
    pub fn read(io: std.Io, dir: []const u8) PlayerSound {
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buf, "{s}/" ++ FILE, .{dir}) catch return .{};
        var buf: [MAX_TEXT]u8 = undefined;
        return parse(std.Io.Dir.cwd().readFile(io, path, &buf) catch return .{});
    }

    /// Writes them through a temporary file, so a stop halfway leaves the old ones whole.
    pub fn write(self: PlayerSound, io: std.Io, dir: []const u8) !void {
        const cwd = std.Io.Dir.cwd();
        try cwd.createDirPath(io, dir);
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
        const path = try std.fmt.bufPrint(&path_buf, "{s}/" ++ FILE, .{dir});
        const tmp = try std.fmt.bufPrint(&tmp_buf, "{s}/" ++ FILE ++ ".tmp", .{dir});
        var text: [MAX_TEXT]u8 = undefined;
        try cwd.writeFile(io, .{ .sub_path = tmp, .data = try self.format(&text) });
        errdefer cwd.deleteFile(io, tmp) catch {};
        try cwd.rename(tmp, cwd, path, io);
    }

    fn scale(volume: u8, level: u8) u8 {
        return @intCast(@as(u32, volume) * @min(level, VOLUME_STEPS) / VOLUME_STEPS);
    }
};

pub const AudioBridge = struct {
    mutex: SpinLock = .{},
    event_queue: [MAX_AUDIO_EVENTS]AudioEvent = undefined,
    queue_head: usize = 0,
    queue_tail: usize = 0,
    synth: ChiptuneSynth = ChiptuneSynth.init(),

    master_volume: u8 = 80,
    sfx_volume: u8 = 85,
    bgm_volume: u8 = 75,

    /// What the player chose, over the game's own volumes above (P76-03, D-385).
    player: PlayerSound = .{},

    /// Whether the music is held for a pause; the audio thread copies it to the synthesizer.
    music_held: bool = false,
    /// Held music plays anyway, so a player hears the volume they are setting. The synthesizer as
    /// it stood is kept, and put back when this ends, so the game's music goes on from its pause.
    music_preview: bool = false,
    before_preview: ?ChiptuneSynth = null,

    audio_enabled: bool = false,
    last_scene_hash: u32 = 0,
    /// The track the last scene and score chose, and the world clock last sent (D-300).
    last_track: ?u8 = null,
    last_clock: ?ClockReport = null,
    /// The host's sounds, as last registered.
    soundtrack: ?*const Soundtrack = null,
    /// Dedicated synchronized soundtrack switch slot so a full event queue never drops a switch.
    pending_soundtrack_dirty: bool = false,
    pending_soundtrack: ?*const Soundtrack = null,

    pub fn init() AudioBridge {
        return AudioBridge{};
    }

    /// Enqueues an action SFX trigger to be played asynchronously by the audio thread.
    pub fn enqueue_sfx(self: *AudioBridge, kind: SoundEffectKind) void {
        self.push(.{ .play_sfx = kind });
    }

    /// Enqueues a distaff note by degree (0 = C .. 7 = C5) for the audio thread (P22-02, D-019).
    /// Shares the ring buffer and drop-when-full policy with SFX: input never blocks a tick.
    pub fn enqueue_note(self: *AudioBridge, degree: u8) void {
        self.push(.{ .play_note = degree });
    }

    /// Enqueues a 4-note world motif for sequential playback in the audio thread (P69-02, D-328).
    pub fn enqueue_motif(self: *AudioBridge, notes: [4]u8) void {
        self.push(.{ .play_motif = notes });
    }

    /// Enqueues a background music change: a soundtrack track index, or null for silence.
    pub fn set_track(self: *AudioBridge, track: ?u8) void {
        self.push(.{ .set_bgm = track });
    }

    /// Plays an engine or soundtrack effect.
    pub fn enqueue_sound(self: *AudioBridge, sound: Sound) void {
        switch (sound) {
            .stock => |kind| self.enqueue_sfx(kind),
            .host => |index| self.push(.{ .play_host_sfx = index }),
        }
    }

    /// Registers a game's tracks, effects, and scene-to-track rule (P32-02d, D-040). Uses a
    /// dedicated lock-protected slot so a full event queue never drops a switch, and clears
    /// stale BGM/MML/host-SFX references to the prior soundtrack on the next audio buffer.
    /// Callers must still keep a registered `Soundtrack` alive until playback stops or
    /// synchronizes after `set_soundtrack(null)`.
    pub fn set_soundtrack(self: *AudioBridge, soundtrack: ?*const Soundtrack) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        self.soundtrack = soundtrack;
        self.last_scene_hash = 0;
        self.pending_soundtrack = soundtrack;
        self.pending_soundtrack_dirty = true;

        // Compact the ring buffer in place, dropping queued events tied to the old soundtrack.
        var kept: [MAX_AUDIO_EVENTS]AudioEvent = undefined;
        var kept_count: usize = 0;
        var idx = self.queue_tail;
        while (idx != self.queue_head) {
            const ev = self.event_queue[idx];
            idx = (idx + 1) % MAX_AUDIO_EVENTS;
            switch (ev) {
                .set_bgm, .stop_bgm, .play_host_sfx, .set_soundtrack => {},
                else => {
                    kept[kept_count] = ev;
                    kept_count += 1;
                },
            }
        }
        for (kept[0..kept_count], 0..) |ev, i| self.event_queue[i] = ev;
        self.queue_tail = 0;
        self.queue_head = kept_count;
    }

    /// Queues an event, dropping it when the queue is full so the caller never blocks (D-001).
    fn push(self: *AudioBridge, event: AudioEvent) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const next = (self.queue_head + 1) % MAX_AUDIO_EVENTS;
        if (next == self.queue_tail) return;
        self.event_queue[self.queue_head] = event;
        self.queue_head = next;
    }

    /// Stops background music.
    pub fn stop_bgm(self: *AudioBridge) void {
        self.push(.stop_bgm);
    }

    /// Stops the music where it stands, or lets it go on (P75-02, D-381). Hosts call it every
    /// frame, so it is a flag rather than an event that a full queue could drop.
    pub fn hold_music(self: *AudioBridge, held: bool) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.music_held = held;
    }

    /// Lets held music sound while the player sets its volume (P76-03, D-385).
    pub fn preview_music(self: *AudioBridge, on: bool) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.music_preview = on;
    }

    pub fn set_player_sound(self: *AudioBridge, player: PlayerSound) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.player = player;
    }

    /// Sets master output volume (0..100).
    pub fn set_master_volume(self: *AudioBridge, volume: u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.master_volume = @min(volume, 100);
    }

    /// The registered track for a scene, or null (no music) when there is no soundtrack or it
    /// has no rule for the scene (P32-02d, D-040).
    pub fn track_for_scene(self: *const AudioBridge, scene_name: []const u8) ?u8 {
        const st = self.soundtrack orelse return null;
        const pick = st.track_for_scene orelse return null;
        return pick(scene_name);
    }

    /// The track to play: the soundtrack track named `score_name` when there is one (script
    /// music, P28-03, D-062), else the soundtrack's rule for the scene.
    pub fn track_for(self: *const AudioBridge, scene_name: []const u8, score_name: []const u8) ?u8 {
        if (score_name.len > 0) {
            if (self.soundtrack) |st| {
                for (st.tracks, 0..) |music, i| {
                    if (i > std.math.maxInt(u8)) break;
                    if (std.mem.eql(u8, music.name, score_name)) return @intCast(i);
                }
            }
        }
        return self.track_for_scene(scene_name);
    }

    /// Examines the current frame's scene and chosen score, changing music when either changes.
    pub fn process_scene_and_cues(self: *AudioBridge, scene_name: []const u8, score_name: []const u8) void {
        if (scene_name.len == 0 and score_name.len == 0) return;

        // Hash scene and score names to detect transitions; the separator keeps "ab"+"c" and
        // "a"+"bc" apart.
        var h: u32 = 2166136261;
        for (scene_name) |b| {
            h ^= b;
            h *%= 16777619;
        }
        h ^= 0xFF;
        h *%= 16777619;
        for (score_name) |b| {
            h ^= b;
            h *%= 16777619;
        }

        if (h != self.last_scene_hash) {
            self.last_scene_hash = h;
            self.last_track = self.track_for(scene_name, score_name);
            self.set_track(self.last_track);
        }
    }

    /// Passes the world's music position for the score playing to the synthesizer, when it
    /// changes (P63-02, D-300); null for a score without marks or a turn game. Call after
    /// `process_scene_and_cues`, which picks the track it belongs to.
    pub fn follow_music_clock(self: *AudioBridge, score_name: []const u8, position: ?ClockPosition, armed: u32, layers: ?u8, fades: ?FadeReport) void {
        if (position == null and armed == 0 and layers == null and fades == null) return self.drop_music_clock();
        // The report names the track of the score sounding, which the synthesizer may still be
        // playing while a change waits for a mark (D-304).
        const track = if (score_name.len > 0) self.track_for("", score_name) else self.last_track;
        var report = ClockReport{ .track = track, .positioned = position != null, .armed = armed, .layers = layers, .fades = fades };
        if (position) |p| {
            report.looping = p.looping;
            report.tick = p.tick;
            report.tempo = p.tempo;
        }
        if (self.last_clock) |last| if (std.meta.eql(last, report)) return;
        self.last_clock = report;
        self.push(.{ .world_clock = report });
    }

    pub fn drop_music_clock(self: *AudioBridge) void {
        if (self.last_clock == null) return;
        self.last_clock = null;
        self.push(.{ .world_clock = null });
    }

    /// Renders audio into PCM buffer. Called by SDL audio callback or offline test suite.
    pub fn render_samples(self: *AudioBridge, buffer: []i16) void {
        // 1. Drain pending events, soundtrack switch, and volumes under brief mutex lock
        var pending_events: [MAX_AUDIO_EVENTS]AudioEvent = undefined;
        var pending_count: usize = 0;
        var master_vol: u8 = 0;
        var sfx_vol: u8 = 0;
        var bgm_vol: u8 = 0;
        var soundtrack_changed = false;
        var next_soundtrack: ?*const Soundtrack = null;
        var player = PlayerSound{};
        var preview = false;

        {
            self.mutex.lock();
            defer self.mutex.unlock();

            soundtrack_changed = self.pending_soundtrack_dirty;
            next_soundtrack = self.pending_soundtrack;
            self.pending_soundtrack_dirty = false;

            while (self.queue_tail != self.queue_head) {
                pending_events[pending_count] = self.event_queue[self.queue_tail];
                self.queue_tail = (self.queue_tail + 1) % MAX_AUDIO_EVENTS;
                pending_count += 1;
            }

            master_vol = self.master_volume;
            sfx_vol = self.sfx_volume;
            bgm_vol = self.bgm_volume;
            player = self.player;
            preview = self.music_preview;
            self.synth.held = self.music_held and !preview;
        }

        // 2. Dispatch soundtrack switch and events to synthesis engine outside lock
        if (soundtrack_changed) self.before_preview = null;
        if (!preview) if (self.before_preview) |*before| {
            self.synth.go_back_to(before);
            self.before_preview = null;
        };
        if (soundtrack_changed) {
            self.synth.set_soundtrack(next_soundtrack);
        }

        for (pending_events[0..pending_count]) |ev| {
            switch (ev) {
                .play_sfx => |kind| self.synth.trigger_sfx(kind),
                .play_host_sfx => |index| self.synth.trigger_host_sfx(index),
                .set_soundtrack => |st| self.synth.set_soundtrack(st),
                .play_note => |degree| self.synth.trigger_note(degree),
                .play_motif => |notes| self.synth.trigger_motif(notes),
                .set_bgm => |track| self.synth.set_track(track),
                .world_clock => |report| self.synth.follow_clock(report),
                .stop_bgm => self.synth.set_track(null),
                .set_master_volume => |v| {
                    master_vol = @min(v, 100);
                    self.mutex.lock();
                    self.master_volume = master_vol;
                    self.mutex.unlock();
                },
                .set_sfx_volume => |v| {
                    sfx_vol = @min(v, 100);
                    self.mutex.lock();
                    self.sfx_volume = sfx_vol;
                    self.mutex.unlock();
                },
                .set_bgm_volume => |v| {
                    bgm_vol = @min(v, 100);
                    self.mutex.lock();
                    self.bgm_volume = bgm_vol;
                    self.mutex.unlock();
                },
            }
        }

        // After the events, so the state put back later has them.
        if (preview and self.before_preview == null) self.before_preview = self.synth;

        // 3. Render audio synthesis into PCM buffer using synchronized volume snapshots
        self.synth.render_stereo(
            buffer,
            if (player.on) master_vol else 0,
            PlayerSound.scale(sfx_vol, player.effects),
            PlayerSound.scale(bgm_vol, player.music),
        );
    }
};

// ---------------------------------------------------------------------------
// 8. Unit Tests & Offline Synthesis Verification
// ---------------------------------------------------------------------------

test "P16-01: AudioBridge event queueing and decoupled drainage" {
    var bridge = AudioBridge.init();
    try testing.expectEqual(@as(usize, 0), bridge.queue_head);
    try testing.expectEqual(@as(usize, 0), bridge.queue_tail);

    bridge.enqueue_sfx(.footstep);
    bridge.enqueue_sfx(.pickup);
    bridge.set_soundtrack(&TEST_SOUNDTRACK);
    bridge.set_track(0);

    try testing.expectEqual(@as(usize, 3), bridge.queue_head);
    try testing.expectEqual(@as(usize, 0), bridge.queue_tail);
    try testing.expect(bridge.pending_soundtrack_dirty);

    // Render into mock PCM buffer
    var pcm: [256]i16 = undefined;
    bridge.render_samples(&pcm);

    // Events and soundtrack switch were consumed
    try testing.expectEqual(bridge.queue_head, bridge.queue_tail);
    try testing.expect(!bridge.pending_soundtrack_dirty);
    try testing.expectEqual(@as(?u8, 0), bridge.synth.current_track);
}

test "P16-02: Waveform generators produce bounded non-zero signals" {
    var rng: u32 = 0x12345678;

    const pulse50 = eval_pulse(0x40000000, 0x80000000);
    try testing.expectEqual(@as(i16, 24000), pulse50);
    const pulse50_low = eval_pulse(0xC0000000, 0x80000000);
    try testing.expectEqual(@as(i16, -24000), pulse50_low);

    const tri_mid = eval_triangle(0x80000000);
    try testing.expect(tri_mid >= 32760);

    const saw_mid = eval_sawtooth(0x80000000);
    try testing.expectEqual(@as(i16, 0), saw_mid);

    const noise1 = eval_noise(&rng);
    const noise2 = eval_noise(&rng);
    try testing.expect(noise1 != noise2);
}

test "P16-02: Procedural SFX triggers generate active voices and decay to silence" {
    var synth = ChiptuneSynth.init();

    // Trigger every engine effect and the test soundtrack's effect
    const all_sfx = std.meta.tags(SoundEffectKind);

    synth.soundtrack = &TEST_SOUNDTRACK;
    for (all_sfx) |kind| {
        synth.trigger_sfx(kind);
    }
    synth.trigger_host_sfx(0);

    // Verify voices are active
    var active_count: usize = 0;
    for (synth.sfx_voices) |v| {
        if (v.active) active_count += 1;
    }
    try testing.expect(active_count > 0);

    // Render audio frames until short SFX decay
    var buffer: [1024]i16 = undefined;
    var non_zero_samples: usize = 0;
    for (0..20) |_| {
        synth.render_stereo(&buffer, 100, 100, 0);
        for (buffer) |s| {
            if (s != 0) non_zero_samples += 1;
        }
    }
    try testing.expect(non_zero_samples > 0);
}


test "P16-03: BGM step sequencer advances steps and renders non-clipping audio" {
    var synth = ChiptuneSynth.init();
    synth.soundtrack = &TEST_SOUNDTRACK;
    synth.set_track(0);
    try testing.expectEqual(@as(?u8, 0), synth.current_track);

    var buf: [2048]i16 = undefined;
    for (0..10) |_| {
        synth.render_stereo(&buf, 80, 0, 80);
        for (buf) |s| {
            try testing.expect(s <= 32767 and s >= -32768);
        }
    }

    try testing.expect(synth.current_step > 0 or synth.step_sample_counter > 0);
}

test "P16-01: AudioBridge queue overflow drops events gracefully without blocking" {
    var bridge = AudioBridge.init();

    // Fill queue beyond capacity (64 events)
    for (0..MAX_AUDIO_EVENTS + 10) |_| {
        bridge.enqueue_sfx(.click);
    }

    // Queue must not have crashed or deadlocked
    var buf: [512]i16 = undefined;
    bridge.render_samples(&buf);
    try testing.expectEqual(bridge.queue_head, bridge.queue_tail);
}

test "P16-02: Individual SFX synthesis renders distinct non-zero waveforms" {
    const sfx_list = comptime std.meta.tags(SoundEffectKind);

    inline for (sfx_list) |sfx| {
        var synth = ChiptuneSynth.init();
        synth.trigger_sfx(sfx);

        var buf: [512]i16 = undefined;
        synth.render_stereo(&buf, 100, 100, 0);

        var has_signal = false;
        for (buf) |sample| {
            if (sample != 0) {
                has_signal = true;
                break;
            }
        }
        try testing.expect(has_signal);
    }
}

test "P16-02: SFX voice stealing re-uses lowest envelope when pool exhausted" {
    var synth = ChiptuneSynth.init();

    // Trigger more SFX than MAX_SFX_VOICES (8)
    for (0..MAX_SFX_VOICES * 2) |_| {
        synth.trigger_sfx(.footstep);
    }

    // Exactly MAX_SFX_VOICES should be active
    var active_count: usize = 0;
    for (synth.sfx_voices) |v| {
        if (v.active) active_count += 1;
    }
    try testing.expectEqual(MAX_SFX_VOICES, active_count);
}

test "P16-03: All scene background music tracks synthesize cleanly without clipping" {
    const tracks = [_]u8{ 0, 1 };

    var buf: [1024]i16 = undefined;
    for (tracks) |t| {
        var synth = ChiptuneSynth.init();
        synth.soundtrack = &TEST_SOUNDTRACK;
        synth.set_track(t);

        // Render multiple blocks
        for (0..4) |_| {
            synth.render_stereo(&buf, 90, 0, 90);
            for (buf) |s| {
                try testing.expect(s <= 32767 and s >= -32768);
            }
        }
    }
}

test "P16-03: Music track crossfade transitions between tracks smoothly" {
    var synth = ChiptuneSynth.init();
    synth.soundtrack = &TEST_SOUNDTRACK;
    synth.set_track(0);
    try testing.expectEqual(@as(?u8, 0), synth.current_track);

    // Switch track while running
    synth.set_track(1);
    try testing.expect(synth.is_fading_out);
    try testing.expectEqual(@as(?u8, 1), synth.target_track);

    // Render through crossfade
    var buf: [2048]i16 = undefined;
    for (0..30) |_| {
        synth.render_stereo(&buf, 80, 0, 80);
    }

    // Now current_track should have transitioned to the second track
    try testing.expectEqual(@as(?u8, 1), synth.current_track);
}

test "P22-02: distaff notes render at distinct pitches through the bridge" {
    // Count zero crossings over a fixed window: higher pitch, more crossings.
    var crossings: [DISTAFF_NOTE_COUNT]usize = undefined;
    for (0..DISTAFF_NOTE_COUNT) |deg| {
        var bridge = AudioBridge.init();
        bridge.enqueue_note(@intCast(deg));
        var buf: [4096]i16 = undefined;
        bridge.render_samples(&buf);
        try testing.expect(bridge.synth.sfx_voices[0].active);
        try testing.expectEqual(&STOCK_SFX[@intFromEnum(SoundEffectKind.distaff_note)], bridge.synth.sfx_voices[0].patch);

        var count: usize = 0;
        var prev: i16 = buf[0];
        var peak: i32 = 0;
        var i: usize = 2;
        while (i < buf.len) : (i += 2) {
            if ((prev < 0) != (buf[i] < 0)) count += 1;
            prev = buf[i];
            peak = @max(peak, @as(i32, @intCast(@abs(buf[i]))));
        }
        try testing.expect(peak > 1000);
        crossings[deg] = count;
    }
    for (1..DISTAFF_NOTE_COUNT) |deg| {
        try testing.expect(crossings[deg] >= crossings[deg - 1]);
    }
    try testing.expect(crossings[DISTAFF_NOTE_COUNT - 1] > crossings[0]);
}

test "P22-02: out-of-range note degrees are dropped and weave stingers synthesize" {
    var bridge = AudioBridge.init();
    bridge.enqueue_note(8);
    bridge.enqueue_note(255);
    var buf: [1024]i16 = undefined;
    bridge.render_samples(&buf);
    for (bridge.synth.sfx_voices) |v| try testing.expect(!v.active);

    for ([_]SoundEffectKind{ .weave_success, .weave_fizzle }) |kind| {
        var b = AudioBridge.init();
        b.enqueue_sfx(kind);
        var out: [2048]i16 = undefined;
        b.render_samples(&out);
        var peak: i32 = 0;
        for (out) |smp| peak = @max(peak, @as(i32, @intCast(@abs(smp))));
        try testing.expect(peak > 500);
    }
}

test "P69-02: play_motif steps all four notes on MOTIF_STEP_SAMPLES boundaries and replaces prior motifs" {
    var bridge = AudioBridge.init();
    bridge.enqueue_motif(.{ 0, 2, 4, 7 }); // C, E, G, C5

    var chunk: [256 * 2]i16 = undefined;
    // Note 0 fires right when events drain at the start of chunk 0.
    bridge.render_samples(&chunk);
    try testing.expectEqual(midi_to_phase_inc(DISTAFF_MIDI[0]), bridge.synth.sfx_voices[0].phase_inc1);
    try testing.expectEqual(@as(u8, 1), bridge.synth.motif_pos);

    // Advance chunk-by-chunk across MOTIF_STEP_SAMPLES per note and verify pitch steps in order.
    const expected_notes = [_]u8{ 0, 2, 4, 7 };
    var step_samples: usize = 256;
    while (step_samples < MOTIF_STEP_SAMPLES * 4) {
        bridge.render_samples(&chunk);
        const note_idx = @min((step_samples + 255) / MOTIF_STEP_SAMPLES, 3);
        const latest_voice = blk: {
            var best: usize = 0;
            var best_left: u32 = 0;
            for (bridge.synth.sfx_voices, 0..) |v, vi| {
                if (v.active and v.samples_left >= best_left) {
                    best_left = v.samples_left;
                    best = vi;
                }
            }
            break :blk bridge.synth.sfx_voices[best];
        };
        try testing.expectEqual(midi_to_phase_inc(DISTAFF_MIDI[expected_notes[note_idx]]), latest_voice.phase_inc1);
        step_samples += 256;
    }
    try testing.expectEqual(@as(u8, 4), bridge.synth.motif_pos);

    // A new motif interrupts and replaces an unfinished prior motif, and invalid notes are ignored.
    bridge.enqueue_motif(.{ 1, 3, 5, 6 });
    var half_step: [MOTIF_STEP_SAMPLES]i16 = undefined;
    bridge.render_samples(&half_step);
    bridge.enqueue_motif(.{ 6, 4, 2, 0 });
    bridge.render_samples(&chunk);
    try testing.expectEqual(@as(u8, 1), bridge.synth.motif_pos);
    try testing.expectEqual([4]u8{ 6, 4, 2, 0 }, bridge.synth.motif_notes);

    bridge.enqueue_motif(.{ 0, 1, 8, 2 });
    bridge.render_samples(&chunk);
    // Out-of-range motif does not overwrite active motif state.
    try testing.expectEqual([4]u8{ 6, 4, 2, 0 }, bridge.synth.motif_notes);
}


/// A soundtrack for these tests, unrelated to any proof: two short tracks, one effect, and a
/// rule that plays the first track in scenes whose name starts with "Upper".
fn test_pattern(bpm: u16, root: u8) BgmPattern {
    var p = BgmPattern{
        .bpm = bpm,
        .step_count = 8,
        .bass_notes = @as([BGM_STEPS]u8, @splat(0)),
        .lead_notes = @as([BGM_STEPS]u8, @splat(0)),
        .chord_notes = @as([BGM_STEPS]u8, @splat(0)),
        .drum_pattern = @as([BGM_STEPS]u8, @splat(0)),
    };
    for (0..8) |i| {
        p.bass_notes[i] = if (i % 2 == 0) root else 0;
        p.lead_notes[i] = root + 24 + @as(u8, @intCast(i));
        p.drum_pattern[i] = @intCast(i % 4);
    }
    return p;
}

fn test_scene_rule(scene: []const u8) ?u8 {
    return if (std.mem.startsWith(u8, scene, "Upper")) 0 else null;
}

const TEST_SOUNDTRACK = Soundtrack{
    .tracks = &.{
        .{ .name = "alpha", .pattern = test_pattern(140, 40) },
        .{ .name = "beta", .pattern = test_pattern(90, 45) },
    },
    .sfx = &.{.{ .note1 = 48, .note2 = 55, .sweep = -300, .env = 30000, .decay = 5, .samples = 4000, .step_samples = 500, .steps = &.{ .{ .note = 50, .samples = 500 }, .{ .note = 48, .samples = 500 } }, .loop = true, .terms = &.{ .{ .source = .ring, .shape = .saw, .shape2 = .triangle }, .{ .source = .noise, .weight = 2 } }, .mix = .{ .div = 3 } }},
    .track_for_scene = test_scene_rule,
};

test "P32-02d: a registered soundtrack chooses scene music; without one there is none" {
    var bridge = AudioBridge.init();
    try testing.expectEqual(@as(?u8, null), bridge.track_for_scene("Upper Hall"));

    bridge.set_soundtrack(&TEST_SOUNDTRACK);
    try testing.expectEqual(@as(?u8, 0), bridge.track_for_scene("Upper Hall"));
    try testing.expectEqual(@as(?u8, null), bridge.track_for_scene("Lower Hall"));

    bridge.process_scene_and_cues("Upper Hall", "");
    var buf: [256]i16 = undefined;
    bridge.render_samples(&buf);
    try testing.expectEqual(@as(?*const Soundtrack, &TEST_SOUNDTRACK), bridge.synth.soundtrack);
    try testing.expectEqual(@as(?u8, 0), bridge.synth.current_track);
    try testing.expectEqual(@as(u16, 140), bridge.synth.active_pattern.bpm);

    // Unregistering fades the music out and forgets the effects.
    bridge.set_soundtrack(null);
    bridge.enqueue_sound(.{ .host = 0 });
    var fade: [4096]i16 = undefined;
    bridge.render_samples(&fade);
    try testing.expectEqual(@as(?u8, null), bridge.synth.current_track);
    for (bridge.synth.sfx_voices) |v| try testing.expect(!v.active);
}

test "P32-02d: patches step, loop, ring-modulate, and divide as declared" {
    var synth = ChiptuneSynth.init();
    synth.soundtrack = &TEST_SOUNDTRACK;
    synth.trigger_host_sfx(0);
    synth.trigger_host_sfx(9); // no such effect: ignored
    var active: usize = 0;
    for (synth.sfx_voices) |v| active += @intFromBool(v.active);
    try testing.expectEqual(@as(usize, 1), active);

    const v = &synth.sfx_voices[0];
    var buf: [2]i16 = undefined;
    var notes_seen = @as([2]bool, @splat(false));
    var peak: i32 = 0;
    for (0..2500) |_| {
        synth.render_stereo(&buf, 100, 100, 0);
        peak = @max(peak, @as(i32, @intCast(@abs(buf[0]))));
        // The looping steps alternate oscillator 1 between notes 50 and 48 (the sweep then
        // bends each), so its increment keeps returning near both notes.
        if (v.phase_inc1 >= midi_to_phase_inc(50) - 600 and v.phase_inc1 <= midi_to_phase_inc(50)) notes_seen[0] = true;
        if (v.phase_inc1 >= midi_to_phase_inc(48) - 600 and v.phase_inc1 <= midi_to_phase_inc(48)) notes_seen[1] = true;
    }
    try testing.expect(notes_seen[0] and notes_seen[1]);
    try testing.expect(v.step < 2);
    try testing.expect(peak > 500);
}

// ---------------------------------------------------------------------------
// MML playback tests (P28-02, D-061)
// ---------------------------------------------------------------------------

/// Parses four parts into an `MmlScore`; the parsed scores own the events and must outlive it.
const MmlFixture = struct {
    parsed: [MML_PART_COUNT]mml.Score = undefined,
    count: usize = 0,
    score: MmlScore = .{},
    music: [1]Music = undefined,
    soundtrack: Soundtrack = .{},

    fn init(self: *MmlFixture, texts: [MML_PART_COUNT][]const u8) !void {
        for (texts, 0..) |text, i| {
            var diag = mml.Diagnostic{};
            const kind: mml.TrackKind = if (i == @intFromEnum(MmlPart.percussion)) .percussion else .melodic;
            self.parsed[i] = try mml.parse(testing.allocator, text, kind, &diag);
            self.count += 1;
            self.score.parts[i] = MmlTrack.of(&self.parsed[i]);
        }
        self.music = .{.{ .name = "mml", .score = &self.score }};
        self.soundtrack = .{ .tracks = &self.music };
    }

    fn deinit(self: *MmlFixture) void {
        for (self.parsed[0..self.count]) |*p| p.deinit();
    }

    fn synth(self: *const MmlFixture) ChiptuneSynth {
        var s = ChiptuneSynth.init();
        s.soundtrack = &self.soundtrack;
        s.set_track(0);
        return s;
    }
};

fn render_frames(synth: *ChiptuneSynth, frames: usize) void {
    var buf: [1024]i16 = undefined;
    var left = frames;
    while (left > 0) {
        const n: usize = @min(left, buf.len / 2);
        synth.render_stereo(buf[0 .. n * 2], 100, 100, 100);
        left -= n;
    }
}

fn run_to_tick(synth: *ChiptuneSynth, tick: u64) void {
    var buf: [2]i16 = undefined;
    while (synth.mml.ticks < tick) synth.render_stereo(&buf, 100, 100, 100);
}

fn part_of(synth: *const ChiptuneSynth, which: MmlPart) MmlPartState {
    return synth.mml.parts[@intFromEnum(which)];
}

test "P28-02: the MML clock counts exact integer ticks at any tempo" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{ "c1 c1", "", "", "" });
    var s = f.synth();
    // A quarter note at 120 bpm is 22,050 samples and 48 ticks, with no rounding drift.
    render_frames(&s, 22_050 * 3);
    try testing.expectEqual(@as(u64, 144), s.mml.ticks);

    var g = MmlFixture{};
    defer g.deinit();
    try g.init(.{ "t100 c1", "", "", "" });
    var t = g.synth();
    render_frames(&t, 26_459);
    try testing.expectEqual(@as(u64, 47), t.mml.ticks);
    render_frames(&t, 1);
    try testing.expectEqual(@as(u64, 48), t.mml.ticks);
}

test "P28-02: a tempo in any part sets the one clock for every part" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{ "c4 d4", "t240 c2", "", "" });
    var s = f.synth();
    // At 240 bpm the lead's first quarter ends after 11,025 samples, not 22,050.
    render_frames(&s, 11_024);
    try testing.expectEqual(@as(u32, 1), part_of(&s, .lead).notes_started);
    render_frames(&s, 1);
    try testing.expectEqual(@as(u32, 2), part_of(&s, .lead).notes_started);
    try testing.expectEqual(midi_to_phase_inc(62), s.lead_phase_inc);
}

test "P28-02: looping parts restart together at their own L once every part has ended" {
    var f = MmlFixture{};
    defer f.deinit();
    // Lead: an intro note, then a looped quarter. Bass: a looped half. Chords play once.
    try f.init(.{ "c4 L d4", "L e2", "g1", "" });
    var s = f.synth();
    run_to_tick(&s, 96);
    try testing.expectEqual(@as(u32, 2), part_of(&s, .lead).notes_started);
    try testing.expect(part_of(&s, .lead).finished);
    try testing.expect(part_of(&s, .bass).finished);
    // The chord's whole note holds the score until tick 192; nothing restarts before it.
    run_to_tick(&s, 191);
    try testing.expectEqual(@as(u32, 2), part_of(&s, .lead).notes_started);
    try testing.expectEqual(@as(u32, 1), part_of(&s, .bass).notes_started);
    run_to_tick(&s, 192);
    try testing.expectEqual(@as(u32, 3), part_of(&s, .lead).notes_started);
    try testing.expectEqual(@as(u32, 2), part_of(&s, .bass).notes_started);
    try testing.expectEqual(midi_to_phase_inc(62), s.lead_phase_inc);
    try testing.expect(part_of(&s, .chords).finished);
    // Second pass: the bass's half outlasts the lead's quarter, so both restart at 288.
    run_to_tick(&s, 287);
    try testing.expectEqual(@as(u32, 3), part_of(&s, .lead).notes_started);
    run_to_tick(&s, 288);
    try testing.expectEqual(@as(u32, 4), part_of(&s, .lead).notes_started);
    try testing.expectEqual(@as(u32, 3), part_of(&s, .bass).notes_started);
    try testing.expectEqual(@as(u32, 1), part_of(&s, .chords).notes_started);
}

test "P28-02: a score without L plays once and falls silent" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{ "@1 c4", "", "", "" });
    var s = f.synth();
    run_to_tick(&s, 60);
    for (s.mml.parts) |p| try testing.expect(p.finished);
    try testing.expectEqual(@as(i32, 0), s.lead_env);
    var buf: [512]i16 = undefined;
    s.render_stereo(&buf, 100, 100, 100);
    for (buf) |x| try testing.expectEqual(@as(i16, 0), x);
}

test "P28-02: envelopes hold, release at the written length, swell, and tremble" {
    var organ = MmlFixture{};
    defer organ.deinit();
    try organ.init(.{ "@1 c4 r4", "@0 c4 r4", "@4 c1", "" });
    var s = organ.synth();
    // Part levels, not voice envelopes: a voice subtracts its grid decay once after each sample
    // before the next sample's level overwrites it.
    run_to_tick(&s, 1);
    // A swell starts near silence.
    try testing.expect(part_of(&s, .chords).level < 2_000);
    try testing.expectEqual(EnvStage.attack, part_of(&s, .chords).stage);
    run_to_tick(&s, 5);
    // The organ holds its peak; the grid preset decays like a grid note, 6 a sample
    // (five ticks are about 2,297 samples).
    try testing.expectEqual(@as(i32, 28_000), part_of(&s, .lead).level);
    try testing.expect(part_of(&s, .bass).level < 30_000 - 6 * 2_000);
    try testing.expect(part_of(&s, .bass).level > 0);
    run_to_tick(&s, 40);
    try testing.expectEqual(@as(i32, 22_000), part_of(&s, .chords).level);
    run_to_tick(&s, 50);
    // At the written length the organ releases; the grid preset has no note-off and simply
    // runs out, as a grid note does.
    try testing.expectEqual(@as(i32, 0), part_of(&s, .lead).level);
    try testing.expectEqual(EnvStage.off, part_of(&s, .lead).stage);
    try testing.expectEqual(@as(i32, 0), s.lead_env);

    var trem = MmlFixture{};
    defer trem.deinit();
    try trem.init(.{ "@6 c1", "", "", "" });
    var t = trem.synth();
    var lo: i32 = std.math.maxInt(i32);
    var hi: i32 = 0;
    var buf: [2]i16 = undefined;
    for (0..20_000) |_| {
        t.render_stereo(&buf, 100, 100, 100);
        lo = @min(lo, t.lead_env);
        hi = @max(hi, t.lead_env);
    }
    try testing.expectEqual(@as(i32, 28_000), part_of(&t, .lead).level);
    try testing.expect(hi - lo > 10_000);
}

test "P28-02: volume scales notes and drums, and v0 is silent" {
    var quiet = MmlFixture{};
    defer quiet.deinit();
    try quiet.init(.{ "v0 c1", "v0 c1", "v0 c1", "v0 k1" });
    var s = quiet.synth();
    var buf: [4096]i16 = undefined;
    s.render_stereo(&buf, 100, 100, 100);
    for (buf) |x| try testing.expectEqual(@as(i16, 0), x);

    var mid = MmlFixture{};
    defer mid.deinit();
    try mid.init(.{ "v8 @1 c1", "", "", "v5 k4 s4 h4" });
    var m = mid.synth();
    try testing.expectEqual(@as(i32, 32_000 * 5 / 15), m.kick_env);
    run_to_tick(&m, 2);
    try testing.expectEqual(@as(i32, 28_000 * 8 / 15), part_of(&m, .lead).level);
    run_to_tick(&m, 48);
    // The snare voice has already decayed one sample (40) since the hit.
    try testing.expectEqual(@as(i32, 30_000 * 5 / 15 - 40), m.snare_env);
    try testing.expectEqual(@as(u32, 2), part_of(&m, .percussion).notes_started);
}

test "P28-02: hand-built scores are clamped and cannot stall the audio thread" {
    // Events no parser would produce: a drum hit on the lead, a note on percussion, an
    // out-of-range tempo and envelope, and a loop whose body takes no time.
    const lead = [_]mml.Event{ .{ .tempo = 1000 }, .{ .envelope = 200 }, .{ .hit = .{ .drum = .kick, .ticks = 4 } } };
    const drums = [_]mml.Event{ .{ .note = .{ .midi = 60, .ticks = 4 } }, .{ .volume = 99 } };
    const score = MmlScore{ .parts = .{
        .{ .events = &lead, .loop_start = 0 },
        .{},
        .{},
        .{ .events = &drums, .loop_start = 1 },
    } };
    const music = [_]Music{.{ .name = "raw", .score = &score }};
    const st = Soundtrack{ .tracks = &music };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);
    try testing.expectEqual(@as(u16, 255), s.mml.tempo);
    try testing.expectEqual(@as(i32, 0), s.kick_env);
    render_frames(&s, 5_000);
    try testing.expect(s.mml.ticks > 0);
    try testing.expectEqual(@as(u8, 15), part_of(&s, .percussion).volume);
    try testing.expectEqual(@as(u8, ENVELOPES.len - 1), part_of(&s, .lead).envelope);
}

test "P28-02: grid and MML tracks crossfade into each other" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{ "L c4 e4", "", "", "" });
    const tracks = [_]Music{
        .{ .name = "grid", .pattern = test_pattern(140, 40) },
        .{ .name = "mml", .score = &f.score },
    };
    const st = Soundtrack{ .tracks = &tracks };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);
    try testing.expectEqual(@as(?*const MmlScore, null), s.mml.score);
    render_frames(&s, 4_000);
    s.set_track(1);
    render_frames(&s, 4_000);
    try testing.expectEqual(@as(?u8, 1), s.current_track);
    try testing.expectEqual(@as(?*const MmlScore, &f.score), s.mml.score);
    try testing.expectEqual(@as(u32, 1), part_of(&s, .lead).notes_started);
    s.set_track(0);
    render_frames(&s, 4_000);
    try testing.expectEqual(@as(?*const MmlScore, null), s.mml.score);
    try testing.expectEqual(@as(u16, 140), s.active_pattern.bpm);
}

test "P34-08: an arranged track plays its sections in order, transposed and muted per pass, then starts over" {
    const sections = [_]BgmPattern{ test_pattern(140, 40), test_pattern(140, 45) };
    const order = [_]SectionPlay{
        .{ .section = 0 },
        .{ .section = 1, .transpose = 2, .mute = .{ .drums = true } },
        .{ .section = 0, .mute = .{ .lead = true } },
    };
    const tracks = [_]Music{.{ .name = "arranged", .sections = &sections, .arrangement = &order }};
    const st = Soundtrack{ .tracks = &tracks };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);
    try testing.expectEqual(@as(usize, 0), s.arrangement_pos);
    try testing.expectEqual(@as(u8, 40), s.active_pattern.bass_notes[0]);

    // One pass of an 8-step section, and the next entry plays: section 1, two semitones up,
    // drums silent.
    const pass = @as(usize, s.samples_per_step) * 8;
    render_frames(&s, pass);
    try testing.expectEqual(@as(usize, 1), s.arrangement_pos);
    try testing.expectEqual(@as(u8, 47), s.active_pattern.bass_notes[0]);
    try testing.expectEqual(@as(u8, 45 + 24 + 2), s.active_pattern.lead_notes[0]);
    for (s.active_pattern.drum_pattern) |d| try testing.expectEqual(@as(u8, 0), d);

    render_frames(&s, pass);
    try testing.expectEqual(@as(usize, 2), s.arrangement_pos);
    for (s.active_pattern.lead_notes) |n| try testing.expectEqual(@as(u8, 0), n);
    try testing.expectEqual(@as(u8, 40), s.active_pattern.bass_notes[0]);

    // After the last entry the arrangement starts over, and a new track starts at its top.
    render_frames(&s, pass);
    try testing.expectEqual(@as(usize, 0), s.arrangement_pos);
    try testing.expectEqual(@as(u8, 40 + 24), s.active_pattern.lead_notes[0]);
}

test "P34-08: an arrangement pass never reads past its sections or out of MIDI range" {
    var high = test_pattern(120, 40);
    high.lead_notes[0] = 127;
    const sections = [_]BgmPattern{high};
    const music = Music{ .name = "edge", .sections = &sections };
    const missing = arranged_pattern(&music, .{ .section = 3 });
    try testing.expectEqualSlices(u8, &SILENT_PATTERN.lead_notes, &missing.lead_notes);
    const up = arranged_pattern(&music, .{ .section = 0, .transpose = 1 });
    try testing.expectEqual(@as(u8, 0), up.lead_notes[0]);
    try testing.expectEqual(@as(u8, 41), up.bass_notes[0]);
    const down = arranged_pattern(&music, .{ .section = 0, .transpose = -40 });
    try testing.expectEqual(@as(u8, 0), down.bass_notes[0]);
}

test "set_soundtrack applies when queue is full, drops stale BGM/host SFX, and clears active MML and host voices" {
    var d1: mml.Diagnostic = .{};
    const lead = try mml.parse(testing.allocator, "l4 cdef", .melodic, &d1);
    defer testing.allocator.free(lead.events);
    var score = MmlScore{};
    score.parts[@intFromEnum(MmlPart.lead)] = MmlTrack.of(&lead);
    const tracks_a = [_]Music{.{ .name = "mml", .score = &score }};
    const sfx_a = [_]SfxPatch{STOCK_SFX[@intFromEnum(SoundEffectKind.alert)]};
    const st_a = Soundtrack{ .tracks = &tracks_a, .sfx = &sfx_a };
    const st_b = TEST_SOUNDTRACK;

    var bridge = AudioBridge.init();
    bridge.set_soundtrack(&st_a);
    bridge.set_track(0);
    bridge.enqueue_sound(.{ .host = 0 });
    bridge.enqueue_sfx(.click);
    var pcm: [64]i16 = undefined;
    bridge.render_samples(&pcm);
    try testing.expect(bridge.synth.mml.score != null);
    try testing.expect(bridge.synth.sfx_voices[0].active and bridge.synth.sfx_voices[0].from_host);
    try testing.expect(bridge.synth.sfx_voices[1].active and !bridge.synth.sfx_voices[1].from_host);

    // Queue a stale track and host SFX, fill the rest of the queue with stock SFX, then switch.
    bridge.set_track(0);
    bridge.enqueue_sound(.{ .host = 0 });
    for (0..MAX_AUDIO_EVENTS) |_| bridge.enqueue_sfx(.footstep);
    bridge.set_soundtrack(&st_b);
    bridge.set_track(0);
    bridge.render_samples(&pcm);

    try testing.expectEqual(@as(?*const Soundtrack, &st_b), bridge.synth.soundtrack);
    try testing.expect(bridge.synth.mml.score == null);
    try testing.expect(!bridge.synth.is_fading_out);
    try testing.expectEqual(@as(?u8, 0), bridge.synth.current_track);
    for (bridge.synth.sfx_voices) |voice| try testing.expect(!voice.from_host);

    // Clearing to null hard-stops track, MML, and host SFX while keeping stock SFX alive.
    bridge.enqueue_sound(.{ .host = 0 });
    bridge.enqueue_sfx(.click);
    bridge.render_samples(&pcm);
    var host_slot: usize = 0;
    var stock_slot: usize = 0;
    for (bridge.synth.sfx_voices, 0..) |voice, idx| {
        if (voice.active and voice.from_host) host_slot = idx;
        if (voice.active and !voice.from_host) stock_slot = idx;
    }
    try testing.expect(bridge.synth.sfx_voices[host_slot].from_host);
    bridge.set_soundtrack(null);
    bridge.render_samples(&pcm);
    try testing.expect(bridge.synth.soundtrack == null);
    try testing.expect(bridge.synth.current_track == null);
    try testing.expect(!bridge.synth.is_fading_out);
    try testing.expect(!bridge.synth.sfx_voices[host_slot].active);
    try testing.expect(bridge.synth.sfx_voices[stock_slot].active);
}

test "synth guards zero or oversized step_count, u32 phase_inc overflow, and zero mix divisor" {
    var synth = ChiptuneSynth.init();
    var p0 = SILENT_PATTERN;
    p0.step_count = 0;
    synth.active_pattern = p0;
    synth.current_track = 0;
    synth.lead_phase_inc = 0x90000000;
    synth.lead_env = 28000;

    const div_zero_patch = SfxPatch{
        .note1 = 60,
        .terms = &.{osc_term(.osc1, .triangle, 1)},
        .mix = .{ .div = 0 },
        .sweep = 0x20000000,
        .env = 20000,
        .decay = 1,
        .samples = 16,
    };
    const v = synth.trigger_patch(&div_zero_patch);
    v.phase_inc1 = 0xF0000000;

    var buf: [64]i16 = undefined;
    synth.render_stereo(&buf, 100, 100, 100);

    var p64 = SILENT_PATTERN;
    p64.step_count = 64;
    synth.active_pattern = p64;
    synth.step_sample_counter = synth.samples_per_step;
    synth.current_step = 31;
    synth.render_stereo(&buf, 100, 100, 100);
    try testing.expectEqual(@as(usize, 0), synth.current_step);
}

// ---------------------------------------------------------------------------
// Two-operator FM voice tests (P53-01)
// ---------------------------------------------------------------------------

test "P53-01: OPL2 sine lookup waveforms honor quarter-wave bounds and periodicity" {
    try testing.expectEqual(@as(i16, 0), eval_fm_wave(.sine, 0));
    try testing.expectEqual(@as(i16, 32767), eval_fm_wave(.sine, 0x40000000));
    try testing.expectEqual(@as(i16, 0), eval_fm_wave(.sine, 0x80000000));
    try testing.expectEqual(@as(i16, -32767), eval_fm_wave(.sine, 0xC0000000));

    // half_sine zeroes negative half
    try testing.expectEqual(@as(i16, 32767), eval_fm_wave(.half_sine, 0x40000000));
    try testing.expectEqual(@as(i16, 0), eval_fm_wave(.half_sine, 0x80000000));
    try testing.expectEqual(@as(i16, 0), eval_fm_wave(.half_sine, 0xC0000000));

    // abs_sine rectifies negative half
    try testing.expectEqual(@as(i16, 32767), eval_fm_wave(.abs_sine, 0x40000000));
    try testing.expectEqual(@as(i16, 32767), eval_fm_wave(.abs_sine, 0xC0000000));

    // quarter_sine keeps first and third quarters positive and zeroes second and fourth
    try testing.expect(eval_fm_wave(.quarter_sine, 0x20000000) > 20000);
    try testing.expectEqual(@as(i16, 0), eval_fm_wave(.quarter_sine, 0x40000000));
    try testing.expect(eval_fm_wave(.quarter_sine, 0xA0000000) > 20000);
    try testing.expectEqual(@as(i16, 0), eval_fm_wave(.quarter_sine, 0xC0000000));
}

test "P53-01: FM voice produces deterministic PCM affected by modulation, feedback, and algorithm" {
    const base_patch = FmPatch{
        .modulator = .{ .mult = 4, .level = 0 },
        .carrier = .{ .mult = 2, .level = 255 },
        .feedback = 0,
        .algorithm = .fm,
    };
    const mod_patch = FmPatch{
        .modulator = .{ .mult = 4, .level = 160 },
        .carrier = .{ .mult = 2, .level = 255 },
        .feedback = 0,
        .algorithm = .fm,
    };
    const fb_patch = FmPatch{
        .modulator = .{ .mult = 4, .level = 160 },
        .carrier = .{ .mult = 2, .level = 255 },
        .feedback = 5,
        .algorithm = .fm,
    };
    const add_patch = FmPatch{
        .modulator = .{ .mult = 4, .level = 160 },
        .carrier = .{ .mult = 2, .level = 255 },
        .feedback = 0,
        .algorithm = .additive,
    };

    var v1 = FmVoice{};
    var v2 = FmVoice{};
    v1.note_on(mod_patch, 69, 255);
    v2.note_on(mod_patch, 69, 255);

    var buf1: [512]i16 = undefined;
    var buf2: [512]i16 = undefined;
    v1.render(&buf1);
    v2.render(&buf2);
    try testing.expectEqualSlices(i16, &buf1, &buf2);

    var v_base = FmVoice{};
    v_base.note_on(base_patch, 69, 255);
    var buf_base: [512]i16 = undefined;
    v_base.render(&buf_base);
    try testing.expect(!std.mem.eql(i16, &buf1, &buf_base));

    var v_fb = FmVoice{};
    v_fb.note_on(fb_patch, 69, 255);
    var buf_fb: [512]i16 = undefined;
    v_fb.render(&buf_fb);
    try testing.expect(!std.mem.eql(i16, &buf1, &buf_fb));

    var v_add = FmVoice{};
    v_add.note_on(add_patch, 69, 255);
    var buf_add: [512]i16 = undefined;
    v_add.render(&buf_add);
    try testing.expect(!std.mem.eql(i16, &buf1, &buf_add));
}

test "P53-01: per-operator ADSR attacks, sustains independently, and releases to exact silence" {
    const patch = FmPatch{
        .modulator = .{ .mult = 2, .level = 200, .attack = 0, .decay = 200, .sustain = 0, .release = 100 },
        .carrier = .{ .mult = 2, .level = 255, .attack = 500, .decay = 100, .sustain = 128, .release = 150 },
        .algorithm = .fm,
    };

    var v = FmVoice{};
    v.note_on(patch, 60, 255);
    try testing.expect(v.is_active());
    try testing.expectEqual(EnvStage.attack, v.car.stage);
    try testing.expectEqual(EnvStage.decay, v.mod.stage);

    // Attack ramps carrier up to peak, then enters decay.
    var prev_env: i32 = 0;
    for (0..66) |_| {
        _ = v.next_sample();
        if (v.car.stage == .attack) {
            try testing.expect(v.car.env >= prev_env);
        }
        prev_env = v.car.env;
    }
    try testing.expect(v.car.stage == .decay or v.car.stage == .sustain);

    // Run until modulator reaches off (sustain = 0) while carrier holds sustain.
    for (0..400) |_| _ = v.next_sample();
    try testing.expectEqual(EnvStage.off, v.mod.stage);
    try testing.expectEqual(@as(i32, 0), v.mod.env);
    try testing.expectEqual(EnvStage.sustain, v.car.stage);
    try testing.expect(v.car.env > 15000);
    try testing.expect(v.is_active());

    // Note off releases carrier to exact silence.
    v.note_off();
    try testing.expectEqual(EnvStage.release, v.car.stage);
    for (0..300) |_| _ = v.next_sample();
    try testing.expect(!v.is_active());
    try testing.expectEqual(EnvStage.off, v.car.stage);

    var silence: [128]i16 = undefined;
    v.render(&silence);
    for (silence) |s| try testing.expectEqual(@as(i16, 0), s);
}

test "P53-01: FM voice guards extreme parameters without clipping or overflow" {
    const extreme_waves = [_]FmWave{ .sine, .half_sine, .abs_sine, .quarter_sine };
    const extreme_algos = [_]FmAlgorithm{ .fm, .additive };
    const extreme_midis = [_]u8{ 0, 60, 127, 255 };
    const extreme_mults = [_]u8{ 0, 1, 255 };
    const extreme_detunes = [_]i32{ -1_000_000, 0, 1_000_000 };
    const extreme_vols = [_]u8{ 0, 255 };

    for (extreme_algos) |algo| {
        for (extreme_waves) |wave| {
            for (extreme_midis) |midi| {
                for (extreme_mults) |mult| {
                    for (extreme_detunes) |detune| {
                        for (extreme_vols) |vol| {
                            const patch = FmPatch{
                                .modulator = .{ .mult = mult, .detune = detune, .wave = wave, .level = 255, .sustain = 500 },
                                .carrier = .{ .mult = mult, .detune = detune, .wave = wave, .level = 255, .sustain = 500 },
                                .feedback = 7,
                                .algorithm = algo,
                            };
                            var v = FmVoice{};
                            v.note_on(patch, midi, vol);
                            var buf: [64]i16 = undefined;
                            v.render(&buf);
                            for (buf) |s| {
                                try testing.expect(s >= -32768 and s <= 32767);
                                if (vol == 0) try testing.expectEqual(@as(i16, 0), s);
                            }
                        }
                    }
                }
            }
        }
    }
}

test "P53-02: all eight built-in FM presets render distinct non-clipping PCM through MML" {
    var hashes: [FM_PRESETS.len]u64 = undefined;
    for (0..FM_PRESETS.len) |preset| {
        var line_buf: [32]u8 = undefined;
        const line = try std.fmt.bufPrint(&line_buf, "o4 l4 @f{d} c e g", .{preset});
        var f = MmlFixture{};
        defer f.deinit();
        try f.init(.{ line, "", "", "" });
        var s = f.synth();

        var pcm: [4096]i16 = undefined;
        s.render_stereo(&pcm, 100, 100, 100);
        var peak: i32 = 0;
        for (pcm) |sample| {
            try testing.expect(sample >= -32768 and sample <= 32767);
            peak = @max(peak, @as(i32, @intCast(@abs(sample))));
        }
        try testing.expect(peak > 200);
        hashes[preset] = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(&pcm));
    }

    for (0..FM_PRESETS.len) |i| {
        for (i + 1..FM_PRESETS.len) |j| {
            try testing.expect(hashes[i] != hashes[j]);
        }
    }
}

test "P53-02: mixed FM and chiptune parts share the integer clock, loop, and switch cleanly" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{
        "t140 o4 l8 @f0 c d @1 e f L @f2 g4",
        "o3 l4 @f4 c g L a f",
        "o4 l2 @7 e g L f e",
        "l8 v10 k h s h L k h",
    });
    var s = f.synth();

    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).fm_preset);
    try testing.expectEqual(@as(?u8, 4), part_of(&s, .bass).fm_preset);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .chords).fm_preset);
    try testing.expect(s.fm_voices[0].is_active());
    try testing.expect(s.fm_voices[1].is_active());
    try testing.expect(!s.fm_voices[2].is_active());

    // After two 8th notes (48 ticks), lead switches to @1 chiptune and releases FM voice 0.
    run_to_tick(&s, 48);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).fm_preset);
    try testing.expect(s.lead_env > 0);

    // Run past whole-score loop (tick 384+) and verify non-clipping, synced loop restarts.
    run_to_tick(&s, 400);
    try testing.expect(part_of(&s, .lead).notes_started >= 6);
    try testing.expect(part_of(&s, .bass).notes_started >= 5);
    try testing.expect(part_of(&s, .chords).notes_started >= 5);
    try testing.expect(part_of(&s, .percussion).notes_started >= 5);

    var quiet = MmlFixture{};
    defer quiet.deinit();
    try quiet.init(.{ "v0 @f0 c2", "", "", "" });
    var qs = quiet.synth();
    var qbuf: [1024]i16 = undefined;
    qs.render_stereo(&qbuf, 100, 100, 100);
    for (qbuf) |x| try testing.expectEqual(@as(i16, 0), x);
}

test "P53-02: hand-built out-of-range FM preset events clamp on melodic parts and ignore percussion" {
    const lead = [_]mml.Event{ .{ .fm_preset = 99 }, .{ .note = .{ .midi = 60, .ticks = 8 } } };
    const drums = [_]mml.Event{ .{ .fm_preset = 3 }, .{ .hit = .{ .drum = .kick, .ticks = 8 } } };
    const score = MmlScore{ .parts = .{
        .{ .events = &lead },
        .{},
        .{},
        .{ .events = &drums },
    } };
    const music = [_]Music{.{ .name = "raw-fm", .score = &score }};
    const st = Soundtrack{ .tracks = &music };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);

    try testing.expectEqual(@as(?u8, FM_PRESETS.len - 1), part_of(&s, .lead).fm_preset);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .percussion).fm_preset);
    try testing.expect(s.fm_voices[0].is_active());
    var buf: [64]i16 = undefined;
    s.render_stereo(&buf, 100, 100, 100);
}

// ---------------------------------------------------------------------------
// SID-style subtractive voice tests (P54-01)
// ---------------------------------------------------------------------------

test "P54-01: SID voice produces deterministic PCM for PWM, combined waves, sync, ring mod, and arp" {
    const base_patch = SidPatch{ .wave = .{ .pulse = true }, .duty = 0x8000 };
    const pwm_patch = SidPatch{ .wave = .{ .pulse = true }, .duty = 0x8000, .pwm_rate = 1_500_000, .pwm_depth = 0x4000 };
    const combo_patch = SidPatch{ .wave = .{ .triangle = true, .pulse = true }, .duty = 0x8000 };
    const sync_patch = SidPatch{ .wave = .{ .saw = true, .pulse = false }, .hard_sync = true, .sync_semitones = 7 };
    const ring_patch = SidPatch{ .wave = .{ .triangle = true, .pulse = false }, .ring_mod = true, .sync_semitones = 7 };
    const arp_patch = SidPatch{
        .wave = .{ .pulse = true },
        .arp_offsets = .{ 0, 4, 7 },
        .arp_len = 3,
        .arp_samples = 200,
    };

    var v1 = SidVoice{};
    var v2 = SidVoice{};
    v1.note_on(pwm_patch, 60, 255);
    v2.note_on(pwm_patch, 60, 255);
    var b1: [1024]i16 = undefined;
    var b2: [1024]i16 = undefined;
    v1.render(&b1);
    v2.render(&b2);
    try testing.expectEqualSlices(i16, &b1, &b2);

    var vb = SidVoice{};
    vb.note_on(base_patch, 60, 255);
    var bb: [1024]i16 = undefined;
    vb.render(&bb);
    try testing.expect(!std.mem.eql(i16, &b1, &bb));

    for ([_]SidPatch{ combo_patch, sync_patch, ring_patch, arp_patch }) |p| {
        var vx = SidVoice{};
        vx.note_on(p, 60, 255);
        var bx: [1024]i16 = undefined;
        vx.render(&bx);
        try testing.expect(!std.mem.eql(i16, &bx, &bb));
        var peak: i32 = 0;
        for (bx) |s| peak = @max(peak, @as(i32, @intCast(@abs(s))));
        try testing.expect(peak > 1000);
    }

    // Verify arpeggiator cycles through steps 0 -> 1 -> 2 -> 0.
    var va = SidVoice{};
    va.note_on(arp_patch, 60, 255);
    try testing.expectEqual(@as(u8, 0), va.arp_step);
    var tmp: [200]i16 = undefined;
    va.render(&tmp);
    try testing.expectEqual(@as(u8, 1), va.arp_step);
    va.render(&tmp);
    try testing.expectEqual(@as(u8, 2), va.arp_step);
    va.render(&tmp);
    try testing.expectEqual(@as(u8, 0), va.arp_step);
}

test "P54-01: SID state-variable filter is stable across cutoff and resonance bounds" {
    const cutoffs = [_]u16{ 0, 128, 4096, 12000, 16384, 65535 };
    const resonances = [_]u8{ 0, 128, 255 };
    const modes = [_]SidFilterMode{ .low_pass, .band_pass, .high_pass };

    var mode_outs: [3][512]i16 = undefined;
    for (modes, 0..) |mode, mi| {
        var v = SidVoice{};
        v.note_on(.{
            .wave = .{ .saw = true, .pulse = false },
            .filter_mode = mode,
            .cutoff = 4096,
            .resonance = 200,
        }, 57, 255);
        v.render(&mode_outs[mi]);
    }
    try testing.expect(!std.mem.eql(i16, &mode_outs[0], &mode_outs[1]));
    try testing.expect(!std.mem.eql(i16, &mode_outs[1], &mode_outs[2]));
    try testing.expect(!std.mem.eql(i16, &mode_outs[0], &mode_outs[2]));

    for (modes) |mode| {
        for (cutoffs) |c| {
            for (resonances) |r| {
                var v = SidVoice{};
                v.note_on(.{
                    .wave = .{ .saw = true, .pulse = true },
                    .filter_mode = mode,
                    .cutoff = c,
                    .cutoff_sweep = 4,
                    .resonance = r,
                }, 48, 255);
                var buf: [512]i16 = undefined;
                v.render(&buf);
                for (buf) |s| {
                    try testing.expect(s >= -32768 and s <= 32767);
                }
            }
        }
    }
}

test "P54-01: SID voice ADSR attacks, sustains, and releases to exact silence" {
    const patch = SidPatch{
        .wave = .{ .pulse = true },
        .filter_mode = .low_pass,
        .cutoff = 6000,
        .resonance = 160,
        .attack = 400,
        .decay = 150,
        .sustain = 128,
        .release = 200,
    };

    var v = SidVoice{};
    v.note_on(patch, 60, 255);
    try testing.expect(v.is_active());
    try testing.expectEqual(EnvStage.attack, v.stage);

    var prev: i32 = 0;
    for (0..82) |_| {
        _ = v.next_sample();
        if (v.stage == .attack) try testing.expect(v.env >= prev);
        prev = v.env;
    }
    try testing.expect(v.stage == .decay or v.stage == .sustain);

    for (0..300) |_| _ = v.next_sample();
    try testing.expectEqual(EnvStage.sustain, v.stage);
    try testing.expect(v.env > 15000);

    v.note_off();
    try testing.expectEqual(EnvStage.release, v.stage);
    for (0..200) |_| _ = v.next_sample();
    try testing.expect(!v.is_active());
    try testing.expectEqual(EnvStage.off, v.stage);

    var silence: [128]i16 = undefined;
    v.render(&silence);
    for (silence) |s| try testing.expectEqual(@as(i16, 0), s);
}

test "P54-01: SID voice guards extreme parameters without clipping or overflow" {
    const midis = [_]u8{ 0, 60, 127, 255 };
    const vols = [_]u8{ 0, 255 };
    const arp_lens = [_]u8{ 0, 1, 3, 99 };
    const sync_semis = [_]i8{ -128, 0, 127 };

    for (midis) |midi| {
        for (vols) |vol| {
            for (arp_lens) |alen| {
                for (sync_semis) |ssemi| {
                    var v = SidVoice{};
                    v.note_on(.{
                        .wave = .{ .triangle = true, .saw = true, .pulse = true, .noise = true },
                        .hard_sync = true,
                        .ring_mod = true,
                        .sync_semitones = ssemi,
                        .filter_mode = .band_pass,
                        .cutoff = 16384,
                        .resonance = 255,
                        .arp_offsets = .{ -12, 0, 12 },
                        .arp_len = alen,
                        .arp_samples = 1,
                    }, midi, vol);
                    var buf: [32]i16 = undefined;
                    v.render(&buf);
                    for (buf) |s| {
                        try testing.expect(s >= -32768 and s <= 32767);
                        if (vol == 0) try testing.expectEqual(@as(i16, 0), s);
                    }
                }
            }
        }
    }
}

test "P54-02: all eight built-in SID presets render distinct non-clipping PCM through MML" {
    var hashes: [SID_PRESETS.len]u64 = undefined;
    for (0..SID_PRESETS.len) |preset| {
        var line_buf: [32]u8 = undefined;
        const line = try std.fmt.bufPrint(&line_buf, "o4 l4 @s{d} c e g", .{preset});
        var f = MmlFixture{};
        defer f.deinit();
        try f.init(.{ line, "", "", "" });
        var s = f.synth();

        var pcm: [4096]i16 = undefined;
        s.render_stereo(&pcm, 100, 100, 100);
        var peak: i32 = 0;
        for (pcm) |sample| {
            try testing.expect(sample >= -32768 and sample <= 32767);
            peak = @max(peak, @as(i32, @intCast(@abs(sample))));
        }
        try testing.expect(peak > 200);
        hashes[preset] = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(&pcm));
    }

    for (0..SID_PRESETS.len) |i| {
        for (i + 1..SID_PRESETS.len) |j| {
            try testing.expect(hashes[i] != hashes[j]);
        }
    }
}

test "P54-02: mixed chiptune, FM, and SID parts share clock, loop, and apply A arpeggio overrides" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{
        "t136 o4 l8 @s0 A3,7 c d @f0 e f L A0 @1 g4",
        "o3 l4 @s1 c g L a f",
        "o4 l2 @7 e g L f e",
        "l8 v10 k h s h L k h",
    });
    var s = f.synth();

    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).sid_preset);
    try testing.expectEqual(@as(?u8, 1), part_of(&s, .bass).sid_preset);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .chords).sid_preset);
    try testing.expect(s.sid_voices[0].is_active());
    try testing.expectEqual(@as(u8, 3), s.sid_voices[0].patch.arp_len);
    try testing.expectEqual(@as(i8, 3), s.sid_voices[0].patch.arp_offsets[1]);
    try testing.expect(s.sid_voices[1].is_active());

    // After two 8th notes (48 ticks), lead switches to @f0 FM.
    run_to_tick(&s, 48);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).sid_preset);
    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).fm_preset);
    try testing.expect(s.fm_voices[0].is_active());

    // After two more 8th notes (96 ticks), lead clears arp (A0) and switches to @1 chiptune.
    run_to_tick(&s, 96);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).fm_preset);
    try testing.expect(s.lead_env > 0);

    // Run past whole-score loop (tick 400).
    run_to_tick(&s, 400);
    try testing.expect(part_of(&s, .lead).notes_started >= 6);
    try testing.expect(part_of(&s, .bass).notes_started >= 5);
    try testing.expect(part_of(&s, .chords).notes_started >= 5);
    try testing.expect(part_of(&s, .percussion).notes_started >= 5);

    var quiet = MmlFixture{};
    defer quiet.deinit();
    try quiet.init(.{ "v0 @s0 c2", "", "", "" });
    var qs = quiet.synth();
    var qbuf: [1024]i16 = undefined;
    qs.render_stereo(&qbuf, 100, 100, 100);
    for (qbuf) |x| try testing.expectEqual(@as(i16, 0), x);
}

test "P54-02: hand-built out-of-range SID preset and arp events clamp on melodic parts and ignore percussion" {
    const lead = [_]mml.Event{
        .{ .sid_preset = 99 },
        .{ .arp = .{ .offsets = .{ 0, 99, -99 }, .len = 99 } },
        .{ .note = .{ .midi = 60, .ticks = 8 } },
    };
    const drums = [_]mml.Event{
        .{ .sid_preset = 3 },
        .{ .arp = .{ .offsets = .{ 0, 4, 7 }, .len = 3 } },
        .{ .hit = .{ .drum = .kick, .ticks = 8 } },
    };
    const score = MmlScore{ .parts = .{
        .{ .events = &lead },
        .{},
        .{},
        .{ .events = &drums },
    } };
    const music = [_]Music{.{ .name = "raw-sid", .score = &score }};
    const st = Soundtrack{ .tracks = &music };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);

    try testing.expectEqual(@as(?u8, SID_PRESETS.len - 1), part_of(&s, .lead).sid_preset);
    try testing.expectEqual(@as(u8, 3), s.sid_voices[0].patch.arp_len);
    try testing.expectEqual(@as(i8, 24), s.sid_voices[0].patch.arp_offsets[1]);
    try testing.expectEqual(@as(i8, -24), s.sid_voices[0].patch.arp_offsets[2]);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .percussion).sid_preset);
    try testing.expect(s.sid_voices[0].is_active());
    var buf: [64]i16 = undefined;
    s.render_stereo(&buf, 100, 100, 100);
}

test "P53-04: custom FM patch @(Name) drives fm_voices, switches cleanly, and clamps safely" {
    const patches = [_]FmPatch{.{
        .algorithm = .additive,
        .feedback = 5,
        .modulator = .{ .mult = 4, .wave = .half_sine, .level = 180, .attack = 200 },
        .carrier = .{ .mult = 2, .wave = .abs_sine, .level = 220, .attack = 120, .sustain = 180, .release = 30 },
    }};
    const lead = [_]mml.Event{
        .{ .fm_custom = 99 },
        .{ .note = .{ .midi = 60, .ticks = 48 } },
        .{ .fm_preset = 0 },
        .{ .note = .{ .midi = 64, .ticks = 48 } },
        .{ .envelope = 1 },
        .{ .note = .{ .midi = 67, .ticks = 48 } },
    };
    const score = MmlScore{
        .parts = .{ .{ .events = &lead }, .{}, .{}, .{} },
        .fm_patches = &patches,
    };
    const music = [_]Music{.{ .name = "custom-fm", .score = &score }};
    const st = Soundtrack{ .tracks = &music };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);

    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).fm_custom);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).fm_preset);
    try testing.expect(s.fm_voices[0].is_active());
    try testing.expectEqual(FmAlgorithm.additive, s.fm_voices[0].patch.algorithm);
    var buf: [256]i16 = undefined;
    s.render_stereo(&buf, 100, 100, 100);
    var nonzero = false;
    for (buf) |x| if (x != 0) {
        nonzero = true;
        break;
    };
    try testing.expect(nonzero);

    // Next note switches to built-in @f0.
    run_to_tick(&s, 48);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).fm_custom);
    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).fm_preset);
    try testing.expectEqual(FmAlgorithm.fm, s.fm_voices[0].patch.algorithm);

    // Next note switches to @1 chiptune envelope.
    run_to_tick(&s, 96);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).fm_custom);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).fm_preset);
    try testing.expect(s.lead_env > 0);
}

test "P54-04: custom SID patch @(Name) drives sid_voices, respects arp override, and switches cleanly" {
    const patches = [_]SidPatch{.{
        .wave = .{ .saw = true, .pulse = true },
        .duty = 0x5000,
        .pwm_rate = 120000,
        .pwm_depth = 0x2000,
        .hard_sync = true,
        .sync_semitones = 7,
        .filter_mode = .low_pass,
        .cutoff = 4200,
        .cutoff_sweep = 4,
        .resonance = 150,
        .attack = 120,
        .sustain = 180,
        .release = 40,
        .arp_offsets = .{ 0, 4, 7 },
        .arp_len = 3,
        .arp_samples = 735,
    }};
    const lead = [_]mml.Event{
        .{ .sid_custom = 99 },
        .{ .note = .{ .midi = 60, .ticks = 48 } },
        .{ .arp = .{ .offsets = .{ 0, 3, 7 }, .len = 3 } },
        .{ .note = .{ .midi = 60, .ticks = 48 } },
        .{ .sid_preset = 0 },
        .{ .note = .{ .midi = 64, .ticks = 48 } },
        .{ .envelope = 1 },
        .{ .note = .{ .midi = 67, .ticks = 48 } },
    };
    const score = MmlScore{
        .parts = .{ .{ .events = &lead }, .{}, .{}, .{} },
        .sid_patches = &patches,
    };
    const music = [_]Music{.{ .name = "custom-sid", .score = &score }};
    const st = Soundtrack{ .tracks = &music };
    var s = ChiptuneSynth.init();
    s.soundtrack = &st;
    s.set_track(0);

    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).sid_custom);
    try testing.expect(s.sid_voices[0].is_active());
    try testing.expectEqual(SidFilterMode.low_pass, s.sid_voices[0].patch.filter_mode);
    try testing.expectEqual(@as(i8, 4), s.sid_voices[0].patch.arp_offsets[1]);
    var buf: [256]i16 = undefined;
    s.render_stereo(&buf, 100, 100, 100);
    var nonzero = false;
    for (buf) |x| if (x != 0) {
        nonzero = true;
        break;
    };
    try testing.expect(nonzero);

    run_to_tick(&s, 48);
    try testing.expectEqual(@as(i8, 3), s.sid_voices[0].patch.arp_offsets[1]);

    run_to_tick(&s, 96);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).sid_custom);
    try testing.expectEqual(@as(?u8, 0), part_of(&s, .lead).sid_preset);

    run_to_tick(&s, 144);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).sid_custom);
    try testing.expectEqual(@as(?u8, null), part_of(&s, .lead).sid_preset);
    try testing.expect(s.lead_env > 0);
}

test "D-300: the synthesizer stays within a beat of the world's clock and jumps to it at a mark" {
    var f = MmlFixture{};
    defer f.deinit();
    // Quarters of 48 ticks; A at 48, B at 144; the first pass ends at 384.
    try f.init(.{ "t120 c4 !A c4 c4 !B c4 c4 c4 c4 c4", "", "", "" });
    var s = f.synth();
    // No report: the score plays on its own, past both marks.
    run_to_tick(&s, 150);
    try testing.expectEqual(@as(u32, 150), s.mml.pass_tick);

    var t = f.synth();
    t.follow_clock(.{ .track = 0, .looping = false, .tick = 0, .tempo = 120 });
    // The world keeps pace (the default clock speed): A passes with no jump.
    run_to_tick(&t, 100);
    try testing.expectEqual(@as(u32, 100), t.mml.pass_tick);
    try testing.expectEqual(@as(u64, 100), t.mml.ticks);
    // A faster clock runs the world ahead; at B the music moves to it, with the time since.
    t.follow_clock(.{ .track = 0, .looping = false, .tick = 250, .tempo = 120 });
    run_to_tick(&t, 144);
    // 44 ticks have passed since the report, less a part of one: the time since rounds down.
    try testing.expectEqual(@as(u32, 250 + 43), t.mml.pass_tick);
    // A report for another track moves nothing.
    var u = f.synth();
    u.follow_clock(.{ .track = 3, .looping = false, .tick = 300, .tempo = 120 });
    run_to_tick(&u, 60);
    try testing.expectEqual(@as(u32, 60), u.mml.pass_tick);
}

test "D-300: a score with a mark at its loop point loops without a cut while the world keeps pace" {
    var f = MmlFixture{};
    defer f.deinit();
    // Signal 47's StationHum in outline: four bars at t96 are ten seconds, looped from the top.
    try f.init(.{ "t96 l4 L !A a r e r a r e r !B g r d r g r d r", "l8 L [a r e a r e r e]4", "l1 L a g f e", "" });
    const second = 44_100;
    // The world reports once a second, on time or late by up to a third of one.
    for ([_]usize{ 0, 400, 14_700 }) |late| {
        var alone = f.synth();
        var led = f.synth();
        led.follow_clock(.{ .track = 0, .looping = false, .tick = 0, .tempo = 96 });
        var a: [2]i16 = undefined;
        var b: [2]i16 = undefined;
        for (0..second * 32) |i| {
            if (i > second and i % second == late) {
                // t96 is 76.8 ticks a second, and a pass is 768.
                const at: u32 = @intCast(i / second * 768 / 10);
                led.follow_clock(.{ .track = 0, .looping = at >= 768, .tick = at % 768, .tempo = 96 });
            }
            alone.render_stereo(&a, 100, 100, 100);
            led.render_stereo(&b, 100, 100, 100);
            try testing.expectEqual(a, b);
        }
        try testing.expect(led.mml.looping);
    }
}

test "D-302: at a mark the synthesizer takes the jump the world armed, with or without a position" {
    var f = MmlFixture{};
    defer f.deinit();
    // Quarters of 48 ticks: A at 48, B at 144. A jump from B back to A.
    try f.init(.{ "t120 c4 !A c4 c4 !B c4 c4", "", "", "" });
    var k: u8 = 0;
    for (f.parsed[0].events) |*e| switch (e.*) {
        .mark => |*m| {
            m.index = k;
            k += 1;
        },
        else => {},
    };
    const jumps = [_]mml.ClockJump{.{ .from = 1, .to = 0, .subject = 1, .relation = 1 }};
    f.score.jumps = &jumps;
    f.score.mark_ticks = &.{ 48, 144 };
    // A turn game reports no position, only the armed jump: at B the score goes back to A.
    var t = f.synth();
    t.follow_clock(.{ .track = 0, .positioned = false, .armed = 1 });
    render_frames(&t, 22_050 * 3 + 100);
    try testing.expectEqual(@as(u32, 48), t.mml.pass_tick);
    try testing.expect(!t.mml.looping);
    // Unarmed, B passes.
    var u = f.synth();
    u.follow_clock(.{ .track = 0, .positioned = false, .armed = 0 });
    render_frames(&u, 22_050 * 3 + 100);
    try testing.expectEqual(@as(u32, 144), u.mml.pass_tick);
    // With a position the world keeps pace with, the jump is taken and no seek follows it.
    var w = f.synth();
    w.follow_clock(.{ .track = 0, .looping = false, .tick = 0, .tempo = 120, .armed = 1 });
    render_frames(&w, 22_050 * 3 + 100);
    try testing.expectEqual(@as(u32, 48), w.mml.pass_tick);
}

test "D-303: a layer is silent until the world hears it, and comes in at a mark over its fade" {
    var f = MmlFixture{};
    defer f.deinit();
    // Quarters of 48 ticks: A at 48, B at 144. The bass is a layer fading over one beat.
    try f.init(.{ "t120 c4 !A c4 c4 !B c4 c4 c4 c4", "c1 c1", "", "" });
    f.score.layers[1] = .{ .subject = 1, .relation = 1, .fade = 1 };
    // No report: the layer plays in time but is not heard; other parts are at full gain.
    var s = f.synth();
    run_to_tick(&s, 10);
    try testing.expectEqual(@as(u32, 0), s.layer_gain[1]);
    try testing.expectEqual(LAYER_ONE, s.layer_gain[0]);
    try testing.expect(part_of(&s, .bass).wait > 0);
    // The world hears none and wants the bass: it stays out until A, then comes in over a beat.
    var t = f.synth();
    t.follow_clock(.{ .track = 0, .looping = false, .tick = 0, .tempo = 120, .layers = 0x20 });
    run_to_tick(&t, 47);
    try testing.expectEqual(@as(u32, 0), t.layer_gain[1]);
    run_to_tick(&t, 72);
    try testing.expect(t.layer_gain[1] > LAYER_ONE / 4 and t.layer_gain[1] < LAYER_ONE * 3 / 4);
    run_to_tick(&t, 97);
    try testing.expectEqual(LAYER_ONE, t.layer_gain[1]);
    // Wanted no longer: at B it goes out.
    t.follow_clock(.{ .track = 0, .looping = false, .tick = 97, .tempo = 120, .layers = 0x02 });
    run_to_tick(&t, 140);
    try testing.expectEqual(LAYER_ONE, t.layer_gain[1]);
    run_to_tick(&t, 200);
    try testing.expectEqual(@as(u32, 0), t.layer_gain[1]);
    // A turn game reports no position: the parts wanted are heard at once.
    var u = f.synth();
    u.follow_clock(.{ .track = 0, .positioned = false, .layers = 0x20 });
    run_to_tick(&u, 2);
    try testing.expectEqual(LAYER_ONE, u.layer_gain[1]);
}

test "D-304: a score that leaves at a mark holds a change of track until its next mark" {
    var f = MmlFixture{};
    defer f.deinit();
    var g = MmlFixture{};
    defer g.deinit();
    // A at 48 in the first score; B at 96 in the second.
    try f.init(.{ "t120 c4 !A c4 c4 c4", "", "", "" });
    try g.init(.{ "t120 c2 !B c2", "", "", "" });
    for ([_]*MmlFixture{ &f, &g }) |fx| {
        var k: u8 = 0;
        for (fx.parsed[0].events) |*e| switch (e.*) {
            .mark => |*m| {
                m.index = k;
                k += 1;
            },
            else => {},
        };
    }
    f.score.mark_ticks = &.{48};
    g.score.mark_ticks = &.{96};
    const music = [_]Music{ .{ .name = "one", .score = &f.score }, .{ .name = "two", .score = &g.score } };
    const st = Soundtrack{ .tracks = &music };
    for ([_]bool{ true, false }) |leave| {
        f.score.leave_at_mark = leave;
        var s = ChiptuneSynth.init();
        s.soundtrack = &st;
        s.set_track(0);
        run_to_tick(&s, 10);
        s.set_track(1);
        if (!leave) {
            try testing.expect(s.is_fading_out);
            continue;
        }
        try testing.expect(!s.is_fading_out);
        run_to_tick(&s, 47);
        try testing.expect(!s.is_fading_out);
        try testing.expectEqual(@as(?u8, 0), s.current_track);
        run_to_tick(&s, 49);
        try testing.expect(s.is_fading_out);
        render_frames(&s, 4096);
        try testing.expectEqual(@as(?u8, 1), s.current_track);
    }
    f.score.leave_at_mark = false;
    // A jump into the second score, armed by the world: at A the second plays from B.
    const jumps = [_]mml.ClockJump{.{ .from = 0, .to = 0, .score = 1, .subject = 1, .relation = 1 }};
    f.score.jumps = &jumps;
    var t = ChiptuneSynth.init();
    t.soundtrack = &st;
    t.set_track(0);
    t.follow_clock(.{ .track = 0, .positioned = false, .armed = 1 });
    run_to_tick(&t, 49);
    try testing.expectEqual(@as(?u8, 1), t.current_track);
    try testing.expectEqual(@as(u32, 96), t.mml.pass_tick);
    try testing.expect(!t.is_fading_out);
}

test "D-305: the world's fades scale a part's volume, the tempo, and the key, and a turn game's lines act at the synthesizer's marks" {
    var f = MmlFixture{};
    defer f.deinit();
    try f.init(.{ "t120 c4 !A c4 c4 c4 c4 c4", "", "", "" });
    var s = f.synth();
    // Unfaded, every sample and note is as written.
    try testing.expectEqual(@as(i32, 1000), s.layered(3, 1000));
    try testing.expectEqual(@as(u8, 60), s.transposed(60));
    const base = s.mml_rate();
    var report = FadeReport{ .at = .{ 100_000, 100_000, 100_000, 50_000, 200_000, 3000 }, .to = .{ 100_000, 100_000, 100_000, 50_000, 200_000, 3000 }, .step = @splat(0) };
    s.follow_clock(.{ .track = 0, .looping = false, .tick = 0, .tempo = 120, .fades = report });
    try testing.expectEqual(@as(i32, 500), s.layered(3, 1000));
    try testing.expectEqual(@as(u8, 63), s.transposed(60));
    try testing.expectEqual(base * 2, s.mml_rate());
    // Mid-fade, a note takes the nearest whole semitone.
    s.fade_at[5] = 2600 << 8;
    try testing.expectEqual(@as(u8, 63), s.transposed(60));
    s.fade_at[5] = -2600 << 8;
    try testing.expectEqual(@as(u8, 57), s.transposed(60));
    // A value moves toward its target at its step a beat: 50 points a beat at t120.
    report.at[4] = 100_000;
    report.step[3] = 50_000;
    report.to[3] = 100_000;
    var t = f.synth();
    t.follow_clock(.{ .track = 0, .looping = false, .tick = 0, .tempo = 120, .fades = report });
    run_to_tick(&t, 24);
    try testing.expect(t.fade_at[3] >> 8 > 70_000 and t.fade_at[3] >> 8 < 80_000);
    run_to_tick(&t, 60);
    try testing.expectEqual(@as(i64, 100_000) << 8, t.fade_at[3]);
    // A turn game's fade line acts at the synthesizer's mark, from the report's bit.
    const lines = [_]mml.ClockFade{.{ .param = .chords, .target = 10, .beats = 0, .subject = 1, .relation = 1 }};
    f.score.fades = &lines;
    var u = f.synth();
    const plain = FadeReport{ .at = FADE_DEFAULTS, .to = FADE_DEFAULTS, .step = @splat(0), .lines = 1 };
    u.follow_clock(.{ .track = 0, .positioned = false, .fades = plain });
    // The line holds from the top, as a layer heard is.
    run_to_tick(&u, 2);
    try testing.expectEqual(@as(i64, 10_000) << 8, u.fade_at[2]);
    var v = f.synth();
    v.follow_clock(.{ .track = 0, .positioned = false, .fades = .{ .at = FADE_DEFAULTS, .to = FADE_DEFAULTS, .step = @splat(0) } });
    run_to_tick(&v, 10);
    v.follow_clock(.{ .track = 0, .positioned = false, .fades = plain });
    run_to_tick(&v, 47);
    try testing.expectEqual(@as(i64, 100_000) << 8, v.fade_at[2]);
    run_to_tick(&v, 49);
    try testing.expectEqual(@as(i64, 10_000) << 8, v.fade_at[2]);
}

test "P75-02: held music stops where it stands and goes on from there" {
    var played = ChiptuneSynth.init();
    var paused = ChiptuneSynth.init();
    const music = [_]Music{.{ .name = "Quay", .pattern = test_pattern(120, 60) }};
    const st = Soundtrack{ .tracks = &music };
    for ([_]*ChiptuneSynth{ &played, &paused }) |s| {
        s.set_soundtrack(&st);
        s.set_track(0);
    }
    var a: [4096]i16 = undefined;
    var b: [4096]i16 = undefined;
    for (0..20) |_| {
        played.render_stereo(&a, 100, 100, 100);
        paused.render_stereo(&b, 100, 100, 100);
    }
    try testing.expectEqualSlices(i16, &a, &b);
    paused.held = true;
    for (0..3) |_| paused.render_stereo(&b, 100, 100, 100);
    for (b) |s| try testing.expectEqual(@as(i16, 0), s);
    paused.held = false;
    played.render_stereo(&a, 100, 100, 100);
    paused.render_stereo(&b, 100, 100, 100);
    try testing.expect(std.mem.indexOfNone(i16, &a, &.{0}) != null);
    try testing.expectEqualSlices(i16, &a, &b);
}

test "P76-03: a player's volumes scale the game's own mix, each its own part" {
    const music = [_]Music{.{ .name = "Quay", .pattern = test_pattern(120, 60) }};
    const st = Soundtrack{ .tracks = &music };
    const Heard = struct {
        /// The loudest sample of the music alone, or of a click alone.
        fn peak(soundtrack: ?*const Soundtrack, click: bool, player: PlayerSound) u32 {
            var bridge = AudioBridge.init();
            bridge.set_soundtrack(soundtrack);
            if (soundtrack != null) bridge.set_track(0);
            if (click) bridge.enqueue_sfx(.click);
            bridge.set_player_sound(player);
            var pcm: [8192]i16 = undefined;
            var top: u32 = 0;
            for (0..4) |_| {
                bridge.render_samples(&pcm);
                for (pcm) |x| top = @max(top, @abs(x));
            }
            return top;
        }
    };
    const full = Heard.peak(&st, false, .{});
    const click = Heard.peak(null, true, .{});
    try testing.expect(full > 100 and click > 100);
    // Half is about half; none is silence; and neither touches the other.
    const half = Heard.peak(&st, false, .{ .music = 5 });
    try testing.expect(half > full * 4 / 10 and half < full * 6 / 10);
    try testing.expectEqual(@as(u32, 0), Heard.peak(&st, false, .{ .music = 0 }));
    try testing.expectEqual(full, Heard.peak(&st, false, .{ .effects = 0 }));
    try testing.expectEqual(@as(u32, 0), Heard.peak(null, true, .{ .effects = 0 }));
    try testing.expectEqual(click, Heard.peak(null, true, .{ .music = 0 }));
    try testing.expectEqual(@as(u32, 0), Heard.peak(&st, true, .{ .on = false }));
}

test "P76-03: held music sounds while its volume is set, then goes on from where it was held" {
    const music = [_]Music{.{ .name = "Quay", .pattern = test_pattern(120, 60) }};
    const st = Soundtrack{ .tracks = &music };
    var plain = AudioBridge.init();
    var tried = AudioBridge.init();
    var a: [4096]i16 = undefined;
    var b: [4096]i16 = undefined;
    for ([_]*AudioBridge{ &plain, &tried }) |bridge| {
        bridge.set_soundtrack(&st);
        bridge.set_track(0);
    }
    for (0..20) |_| {
        plain.render_samples(&a);
        tried.render_samples(&b);
    }
    tried.hold_music(true);
    tried.render_samples(&b);
    try testing.expect(std.mem.indexOfNone(i16, &b, &.{0}) == null);
    tried.preview_music(true);
    var heard = false;
    for (0..7) |_| {
        tried.render_samples(&b);
        if (std.mem.indexOfNone(i16, &b, &.{0}) != null) heard = true;
    }
    try testing.expect(heard);
    tried.preview_music(false);
    tried.render_samples(&b);
    try testing.expect(std.mem.indexOfNone(i16, &b, &.{0}) == null);
    tried.hold_music(false);
    plain.render_samples(&a);
    tried.render_samples(&b);
    try testing.expectEqualSlices(i16, &a, &b);
}

test "P76-03: the sound file reads back, and a line that is damaged changes nothing" {
    var buf: [PlayerSound.MAX_TEXT]u8 = undefined;
    const chosen = PlayerSound{ .on = false, .music = 0, .effects = 7 };
    try testing.expectEqual(chosen, PlayerSound.parse(try chosen.format(&buf)));
    try testing.expectEqual(PlayerSound{ .music = 3 }, PlayerSound.parse("music 3\r\neffects 11\nsound maybe\nmusic\neffects -1\n\xff\x00"));
}
