const std = @import("std");
const world_mod = @import("world.zig");
const reserved = @import("reserved.zig");
const EntityId = world_mod.EntityId;

pub const DISTAFF_MODE_RELATION = "DistaffMode";

/// Distaff staff HUD presentation mode (P69-02, D-328).
/// Default `.practice` (0) preserves zeroed-frame defaults and existing behavior.
pub const DistaffMode = enum(u8) {
    practice = 0,
    standard = 1,
    expert = 2,
};

/// Reads the active `DistaffMode(<Mode>)` fact from `world`, falling back to `.practice`
/// if unset or if the script owns its own `DistaffMode` relation (D-180, D-328).
pub fn distaff_mode_from(world: *const world_mod.World) DistaffMode {
    if (!reserved.engine_may_use(world, DISTAFF_MODE_RELATION)) return .practice;
    const rel = world.lookup_relation(DISTAFF_MODE_RELATION) orelse return .practice;
    if (world.lookup_entity("Expert")) |e| if (world.has_fact(e, rel, null)) return .expert;
    if (world.lookup_entity("Standard")) |e| if (world.has_fact(e, rel, null)) return .standard;
    return .practice;
}

/// Musical draft primitives for pitch-based spellcraft (P22-01, D-029).
///
/// A draft is a fixed ordered sequence of `DRAFT_LEN` diatonic notes. Draft tables are
/// compile-time program data owned by `CompiledProgram`, never world facts: the world arena
/// stays a pure memory copy on save/restore (D-003), and what a caster has *learned* is an
/// ordinary relational fact the script asserts (e.g. `Knows(Player, SomeDraft)`).
pub const DRAFT_LEN: usize = 4;
pub const BASE_NOTES: u8 = 7;
pub const MAX_NOTES: u8 = 8;

/// The diatonic staff pitches (`C` through `B`, plus octave `C5`). Values are stable: they
/// are serialized in `.bspk` packages and travel through `AudioEvent` to the synthesizer (P22-02, P69-01).
pub const Note = enum(u8) {
    C = 0,
    D = 1,
    E = 2,
    F = 3,
    G = 4,
    A = 5,
    B = 6,
    C5 = 7,

    pub fn from_name(name: []const u8) ?Note {
        if (std.mem.eql(u8, name, "C5")) return .C5;
        if (name.len != 1) return null;
        return switch (name[0]) {
            'C' => .C,
            'D' => .D,
            'E' => .E,
            'F' => .F,
            'G' => .G,
            'A' => .A,
            'B' => .B,
            else => null,
        };
    }

    pub fn from_int(val: u8) ?Note {
        if (val >= MAX_NOTES) return null;
        return @enumFromInt(val);
    }
};

pub const Notes = [DRAFT_LEN]Note;

pub fn reversed(notes: Notes) Notes {
    var out: Notes = undefined;
    for (notes, 0..) |n, i| out[DRAFT_LEN - 1 - i] = n;
    return out;
}

pub fn is_palindrome(notes: Notes) bool {
    return std.mem.eql(Note, &notes, &reversed(notes));
}

pub fn notes_eql(a: Notes, b: Notes) bool {
    return std.mem.eql(Note, &a, &b);
}

/// One playable draft in a compiled program. A declared `reverse` produces a second entry
/// whose notes are the reversal and whose `inverse` points back, so lookup by notes needs
/// no direction flag.
pub const CompiledDraft = struct {
    entity: EntityId,
    notes: Notes,
    inverse: ?EntityId = null,
};

/// Finds the draft whose notes exactly match `notes`. The compiler guarantees that no two
/// entries share a sequence (forward or reversed), so the first match is the only match.
pub fn find_by_notes(drafts: []const CompiledDraft, notes: Notes) ?CompiledDraft {
    for (drafts) |d| {
        if (notes_eql(d.notes, notes)) return d;
    }
    return null;
}

pub fn find_by_entity(drafts: []const CompiledDraft, entity: EntityId) ?CompiledDraft {
    for (drafts) |d| {
        if (d.entity == entity) return d;
    }
    return null;
}

/// True when any declared draft uses the octave note `C5` (P69-01). Hosts keep the classic
/// 7-button layout for 7-note scripts and expand to 8 buttons when `C5` is present or reached.
pub fn uses_eighth_note(drafts: []const CompiledDraft) bool {
    for (drafts) |d| {
        for (d.notes) |n| {
            if (n == .C5) return true;
        }
    }
    return false;
}

/// A weave queued by the `weave` opcode for host re-dispatch (D-029). The VM cannot run cue
/// handlers mid-tick because it does not hold the compiled program, so in-script weaves wait
/// here until the host calls `VM.dispatch_pending_weaves` after `step_tick`.
pub const PendingWeave = struct {
    caster: EntityId,
    draft: EntityId,
    target: EntityId,
};

/// Cue name every weave dispatches through (D-009: verbs are cues).
pub const WEAVE_CUE = "Weave";
/// Peripheral cue recorded when a weave resolves to no handler or no draft (P22-02 audio hook).
pub const WEAVE_FIZZLED_CUE = "WeaveFizzled";

/// What the last completed phrase did, for HUD feedback (P22-02).
pub const WeaveOutcome = enum(u8) {
    none = 0,
    woven = 1,
    fizzled = 2,
};

/// Player-side phrase buffer for the distaff (P22-02, D-029). This is peripheral input state,
/// like a half-typed console line: it lives in the host runner, not the world arena, so a
/// snapshot or rewind never captures a half-played phrase.
///
/// `reach` is how many notes of the scale the caster can currently play, counted from C.
/// It models a distaff that gains notes as the story advances; the host sets it from script
/// facts. Notes outside reach are refused so a phrase can only contain playable notes.
pub const DistaffInput = struct {
    played: Notes = undefined,
    len: u8 = 0,
    reach: u8 = BASE_NOTES,
    show_octave: bool = false,
    outcome: WeaveOutcome = .none,
    /// What a completed phrase will be woven on; `.none` until the player picks something.
    target: EntityId = .none,

    pub fn slot_count(self: *const DistaffInput) u8 {
        return if (self.show_octave or self.reach >= MAX_NOTES) MAX_NOTES else BASE_NOTES;
    }

    pub fn can_play(self: *const DistaffInput, note: Note) bool {
        return @intFromEnum(note) < self.reach;
    }

    /// Adds a note. Returns the full phrase when the fourth note lands and resets the buffer,
    /// so the host weaves exactly once per phrase. Returns null while the phrase is incomplete
    /// or the note is out of reach.
    pub fn press(self: *DistaffInput, note: Note) ?Notes {
        if (!self.can_play(note)) return null;
        if (self.len == 0) self.outcome = .none;
        self.played[self.len] = note;
        self.len += 1;
        if (self.len < DRAFT_LEN) return null;
        self.len = 0;
        return self.played;
    }

    pub fn clear(self: *DistaffInput) void {
        self.len = 0;
    }

    pub fn set_reach(self: *DistaffInput, reach: u8) void {
        self.reach = @min(reach, MAX_NOTES);
    }

    /// Sets reach from a numeric property fact, e.g. `DistaffReach(Player, 4)` (P32-16, P69-01). Scripts
    /// grow the distaff by remembering a larger value; `fallback` applies when no fact exists.
    pub fn set_reach_from(self: *DistaffInput, world: *const world_mod.World, subject: EntityId, relation_name: []const u8, fallback: u8) void {
        const rel = world.lookup_relation(relation_name) orelse return self.set_reach(fallback);
        const value = world.get_property(subject, rel) orelse return self.set_reach(fallback);
        self.set_reach(@intCast(@min(value, MAX_NOTES)));
    }

    /// Notes of the phrase in progress.
    pub fn current(self: *const DistaffInput) []const Note {
        return self.played[0..self.len];
    }
};

test "P22-01: note names, reversal, and palindromes" {
    const testing = std.testing;
    try testing.expectEqual(Note.G, Note.from_name("G").?);
    try testing.expectEqual(Note.C5, Note.from_name("C5").?);
    try testing.expect(Note.from_name("H") == null);
    try testing.expect(Note.from_name("CC") == null);
    try testing.expect(Note.from_int(7) == .C5);
    try testing.expect(Note.from_int(8) == null);

    const kindle = Notes{ .C, .E, .G, .E };
    try testing.expect(notes_eql(reversed(kindle), Notes{ .E, .G, .E, .C }));
    try testing.expect(!is_palindrome(kindle));
    try testing.expect(is_palindrome(Notes{ .D, .A, .A, .D }));
}

test "P22-01: lookup by notes resolves forward and declared reverse entries" {
    const testing = std.testing;
    const kindle = EntityId.from_int(10);
    const douse = EntityId.from_int(11);
    const table = [_]CompiledDraft{
        .{ .entity = kindle, .notes = .{ .C, .E, .G, .E }, .inverse = douse },
        .{ .entity = douse, .notes = .{ .E, .G, .E, .C }, .inverse = kindle },
    };
    try testing.expectEqual(kindle, find_by_notes(&table, .{ .C, .E, .G, .E }).?.entity);
    try testing.expectEqual(douse, find_by_notes(&table, .{ .E, .G, .E, .C }).?.entity);
    try testing.expect(find_by_notes(&table, .{ .C, .C, .C, .C }) == null);
    try testing.expectEqual(kindle, find_by_entity(&table, douse).?.inverse.?);
}

test "P22-02: distaff input completes a phrase on the fourth note and honours reach" {
    const testing = std.testing;
    var input = DistaffInput{};
    try testing.expect(input.press(.C) == null);
    try testing.expect(input.press(.E) == null);
    try testing.expect(input.press(.G) == null);
    try testing.expectEqual(@as(usize, 3), input.current().len);
    const phrase = input.press(.E).?;
    try testing.expect(notes_eql(phrase, .{ .C, .E, .G, .E }));
    try testing.expectEqual(@as(usize, 0), input.current().len);

    // An outcome persists until the next phrase starts.
    input.outcome = .fizzled;
    try testing.expect(input.press(.D) == null);
    try testing.expectEqual(WeaveOutcome.none, input.outcome);
    input.clear();
    try testing.expectEqual(@as(usize, 0), input.current().len);

    // Reach 3 allows C, D, E only; refused notes do not enter the phrase.
    input.set_reach(3);
    try testing.expect(input.can_play(.E));
    try testing.expect(!input.can_play(.F));
    try testing.expect(input.press(.F) == null);
    try testing.expectEqual(@as(usize, 0), input.current().len);
    input.set_reach(200);
    try testing.expectEqual(@as(u8, 8), input.reach);
}

test "P32-16: distaff reach follows a property fact, with a fallback" {
    const testing = std.testing;
    var world = try world_mod.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    var input = DistaffInput{};
    input.set_reach_from(&world, hero, "Reach", 3);
    try testing.expectEqual(@as(u8, 3), input.reach);
    const rel = try world.intern_relation("Reach", .property);
    try world.remember(hero, rel, 5, 0);
    input.set_reach_from(&world, hero, "Reach", 3);
    try testing.expectEqual(@as(u8, 5), input.reach);
    try world.remember(hero, rel, 99, 0);
    input.set_reach_from(&world, hero, "Reach", 3);
    try testing.expectEqual(@as(u8, 8), input.reach);
}

test "P69-01: C5 extends the octave to 8 notes while 7-note scripts keep 7 slots" {
    const testing = std.testing;
    const seven_table = [_]CompiledDraft{
        .{ .entity = EntityId.from_int(1), .notes = .{ .C, .D, .E, .C } },
    };
    const eight_table = [_]CompiledDraft{
        .{ .entity = EntityId.from_int(1), .notes = .{ .C, .E, .G, .C5 } },
    };
    try testing.expect(!uses_eighth_note(&seven_table));
    try testing.expect(uses_eighth_note(&eight_table));

    var input = DistaffInput{};
    try testing.expectEqual(@as(u8, 7), input.slot_count());
    try testing.expect(!input.can_play(.C5));
    try testing.expect(input.press(.C5) == null);
    input.set_reach(8);
    try testing.expectEqual(@as(u8, 8), input.slot_count());
    try testing.expect(input.can_play(.C5));
    _ = input.press(.C);
    _ = input.press(.E);
    _ = input.press(.G);
    const phrase = input.press(.C5).?;
    try testing.expect(notes_eql(phrase, .{ .C, .E, .G, .C5 }));
    try testing.expect(notes_eql(reversed(phrase), .{ .C5, .G, .E, .C }));
}

test "P69-02: distaff_mode_from reads DistaffMode facts and honors D-180 ownership" {
    const testing = std.testing;
    var world = try world_mod.World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    try testing.expectEqual(DistaffMode.practice, distaff_mode_from(&world));

    const mode_rel = try world.intern_relation(DISTAFF_MODE_RELATION, .set);
    const std_ent = try world.intern_entity("Standard");
    const exp_ent = try world.intern_entity("Expert");
    try world.remember(std_ent, mode_rel, 0, 0);
    try testing.expectEqual(DistaffMode.standard, distaff_mode_from(&world));

    try world.remember(exp_ent, mode_rel, 0, 0);
    try testing.expectEqual(DistaffMode.expert, distaff_mode_from(&world));

    _ = world.forget(exp_ent, mode_rel, null);
    _ = world.forget(std_ent, mode_rel, null);
    try testing.expectEqual(DistaffMode.practice, distaff_mode_from(&world));

    var owned_world = try world_mod.World.init(testing.allocator, 256 * 1024);
    defer owned_world.deinit();
    const owned_rel = try owned_world.intern_relation(DISTAFF_MODE_RELATION, .set);
    owned_world.claim_relation(owned_rel);
    const owned_exp = try owned_world.intern_entity("Expert");
    try owned_world.remember(owned_exp, owned_rel, 0, 0);
    try testing.expectEqual(DistaffMode.practice, distaff_mode_from(&owned_world));
}
