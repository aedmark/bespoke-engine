const std = @import("std");
const world_mod = @import("world.zig");
const reserved = @import("reserved.zig");
const dice_mod = @import("dice.zig");
const EntityId = world_mod.EntityId;

pub const DISTAFF_MODE_RELATION = "DistaffMode";
pub const DRAFT_NOTES_RELATION = "#DraftNotes";
pub const MAX_RANDOM_DRAFTS: usize = 64;
const SOLVE_STEP_BUDGET: usize = 4096;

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

pub const DraftKind = enum(u8) {
    fixed = 0,
    random = 1,
    random_reverse = 2,
};

pub const RandomRule = struct {
    palindrome: bool = false,
    max_note: Note = .B,
    required_mask: u8 = 0,
};

/// One playable draft in a compiled program. A declared `reverse` produces a second entry
/// whose notes are the reversal and whose `inverse` points back, so lookup by notes needs
/// no direction flag. Random drafts keep their generation constraints (`kind`, `rule`) here
/// and resolve once per run into `#DraftNotes` world facts (P69-03, D-329).
pub const CompiledDraft = struct {
    entity: EntityId,
    notes: Notes,
    inverse: ?EntityId = null,
    kind: DraftKind = .fixed,
    rule: RandomRule = .{},
};

pub fn pack_notes(notes: Notes) u32 {
    var out: u32 = 0x10000;
    for (notes, 0..) |n, i| {
        out |= (@as(u32, @intFromEnum(n)) << @intCast(i * 4));
    }
    return out;
}

pub fn unpack_notes(raw: u32) ?Notes {
    if ((raw & 0x10000) == 0) return null;
    var notes: Notes = undefined;
    for (&notes, 0..) |*n, i| {
        n.* = Note.from_int(@intCast((raw >> @intCast(i * 4)) & 0xF)) orelse return null;
    }
    return notes;
}

fn pack_code(notes: Notes) u12 {
    return (@as(u12, @intFromEnum(notes[0])) << 9) |
        (@as(u12, @intFromEnum(notes[1])) << 6) |
        (@as(u12, @intFromEnum(notes[2])) << 3) |
        @as(u12, @intFromEnum(notes[3]));
}

fn unpack_code(code: u12) Notes {
    return .{
        @enumFromInt((code >> 9) & 7),
        @enumFromInt((code >> 6) & 7),
        @enumFromInt((code >> 3) & 7),
        @enumFromInt(code & 7),
    };
}

/// Evaluates whether `notes` satisfies all structural and progression bounds of `rule` (D-329).
pub fn rule_matches(rule: RandomRule, notes: Notes) bool {
    var present: u8 = 0;
    const max_deg = @intFromEnum(rule.max_note);
    for (notes) |n| {
        const deg = @intFromEnum(n);
        if (deg > max_deg) return false;
        present |= (@as(u8, 1) << @intCast(deg));
    }
    if ((present & rule.required_mask) != rule.required_mask) return false;
    if (@popCount(present) < 2) return false;
    if (rule.palindrome) {
        return notes[0] == notes[3] and notes[1] == notes[2];
    }
    if (is_palindrome(notes)) return false;
    if ((notes[0] == notes[1] and notes[1] == notes[2]) or
        (notes[1] == notes[2] and notes[2] == notes[3]))
    {
        return false;
    }
    return true;
}

fn permute12(x: u12, seed: u64) u12 {
    var v: u32 = x;
    const k1: u32 = @truncate(seed | 1);
    const k2: u32 = @truncate((seed >> 16) ^ 0x5A5);
    v = ((v ^ k2) *% k1) & 0xFFF;
    v ^= v >> 6;
    const k3: u32 = @truncate((seed >> 32) | 1);
    const k4: u32 = @truncate((seed >> 48) ^ 0xA3C);
    v = ((v ^ k4) *% k3) & 0xFFF;
    v ^= v >> 5;
    return @intCast(v & 0xFFF);
}

fn solve_random_step(
    drafts: []const CompiledDraft,
    slots: []const usize,
    assigned: *[MAX_RANDOM_DRAFTS]bool,
    assigned_count: usize,
    used: *std.StaticBitSet(4096),
    run_seed: u64,
    steps_left: *usize,
    out_notes: []Notes,
) bool {
    if (assigned_count == slots.len) return true;
    if (steps_left.* == 0) return false;

    // Select the remaining random draft with the fewest valid candidates (MRV).
    var best_k: ?usize = null;
    var best_count: usize = std.math.maxInt(usize);
    for (slots, 0..) |idx, k| {
        if (assigned[k]) continue;
        const rule = drafts[idx].rule;
        var count: usize = 0;
        var c: u12 = 0;
        while (true) {
            if (!used.isSet(c) and rule_matches(rule, unpack_code(c))) {
                count += 1;
            }
            if (c == 4095) break;
            c += 1;
        }
        if (count == 0) return false;
        if (count < best_count) {
            best_count = count;
            best_k = k;
        }
    }

    const k = best_k orelse return true;
    const idx = slots[k];
    const rule = drafts[idx].rule;
    const slot_seed = dice_mod.branch_seed(run_seed, @intCast(idx + 1));
    assigned[k] = true;
    defer assigned[k] = false;

    var raw_idx: u12 = 0;
    while (true) {
        const code = permute12(raw_idx, slot_seed);
        if (!used.isSet(code)) {
            const cand = unpack_code(code);
            if (rule_matches(rule, cand)) {
                steps_left.* -= 1;
                const rev_code = pack_code(reversed(cand));
                const had_rev = used.isSet(rev_code);
                used.set(code);
                used.set(rev_code);
                out_notes[idx] = cand;
                if (solve_random_step(drafts, slots, assigned, assigned_count + 1, used, run_seed, steps_left, out_notes)) {
                    return true;
                }
                used.unset(code);
                if (!had_rev) used.unset(rev_code);
                if (steps_left.* == 0) return false;
            }
        }
        if (raw_idx == 4095) break;
        raw_idx += 1;
    }
    return false;
}

/// Validates and solves all fixed and random drafts in `drafts` deterministically from `run_seed`.
/// Writes each resolved forward sequence (and inverse sequence, when present) into `out_notes` if non-null.
pub fn solve_drafts(drafts: []const CompiledDraft, run_seed: u64, maybe_out: ?[]Notes) !void {
    var used = std.StaticBitSet(4096).empty;
    var random_slots: [MAX_RANDOM_DRAFTS]usize = undefined;
    var random_count: usize = 0;

    for (drafts, 0..) |d, idx| {
        if (d.kind == .fixed) {
            if (maybe_out) |out| out[idx] = d.notes;
            used.set(pack_code(d.notes));
            used.set(pack_code(reversed(d.notes)));
        } else if (d.kind == .random) {
            if (@intFromEnum(d.rule.max_note) < 1) return error.UnsatisfiableDraftRules;
            if (d.inverse != null and d.rule.palindrome) return error.UnsatisfiableDraftRules;
            const high_mask: u8 = if (@intFromEnum(d.rule.max_note) == 7) 0xFF else (@as(u8, 1) << @intCast(@intFromEnum(d.rule.max_note) + 1)) - 1;
            if ((d.rule.required_mask & ~high_mask) != 0) return error.UnsatisfiableDraftRules;
            if (d.rule.palindrome and @popCount(d.rule.required_mask) > 2) return error.UnsatisfiableDraftRules;
            if (@popCount(d.rule.required_mask) > DRAFT_LEN) return error.UnsatisfiableDraftRules;
            if (random_count >= MAX_RANDOM_DRAFTS) return error.TooManyRandomDrafts;
            random_slots[random_count] = idx;
            random_count += 1;
        }
    }

    if (random_count == 0) return;

    var scratch_buf: [512]Notes = undefined;
    const out: []Notes = if (maybe_out) |given| given else blk: {
        if (drafts.len > scratch_buf.len) return error.TooManyRandomDrafts;
        break :blk scratch_buf[0..drafts.len];
    };

    var assigned: [MAX_RANDOM_DRAFTS]bool = @splat(false);
    var steps_left: usize = SOLVE_STEP_BUDGET;
    if (!solve_random_step(drafts, random_slots[0..random_count], &assigned, 0, &used, run_seed, &steps_left, out)) {
        return error.UnsatisfiableDraftRules;
    }

    if (maybe_out != null) {
        for (drafts, 0..) |d, idx| {
            if (d.kind == .random) if (d.inverse) |inv| {
                for (drafts, 0..) |other, oi| {
                    if (other.entity == inv) out[oi] = reversed(out[idx]);
                }
            };
        }
    }
}

/// Compile-time and package-load feasibility check for `drafts` (D-329).
pub fn validate_pool(drafts: []const CompiledDraft) !void {
    try solve_drafts(drafts, 0, null);
}

/// Resolves randomized drafts once per run into `#DraftNotes` world facts without advancing
/// `VM.dice.prng` (D-168, D-329). Fixed-only scripts leave `world` untouched.
pub fn resolve_world_drafts(world: *world_mod.World, drafts: []const CompiledDraft, run_seed: u64) !void {
    var has_random = false;
    for (drafts) |d| {
        if (d.kind != .fixed) {
            has_random = true;
            break;
        }
    }
    if (!has_random) return;

    var resolved_buf: [512]Notes = undefined;
    if (drafts.len > resolved_buf.len) return error.TooManyRandomDrafts;
    const resolved = resolved_buf[0..drafts.len];
    try solve_drafts(drafts, run_seed, resolved);

    const rel = try world.intern_relation_kind(DRAFT_NOTES_RELATION, .property, .number);
    for (drafts, 0..) |d, idx| {
        if (d.kind != .fixed) {
            try world.remember(d.entity, rel, pack_notes(resolved[idx]), 0);
        }
    }
}

/// Returns the active 4 notes for `entity` in `world` (reading `#DraftNotes` for random
/// drafts, else fixed table notes), or null if `entity` is unknown or unresolved.
pub fn notes_for(world: *const world_mod.World, drafts: []const CompiledDraft, entity: EntityId) ?Notes {
    const d = find_by_entity(drafts, entity) orelse return null;
    if (d.kind == .fixed) return d.notes;
    const rel = world.lookup_relation(DRAFT_NOTES_RELATION) orelse return null;
    const raw = world.get_property(entity, rel) orelse return null;
    return unpack_notes(raw);
}

/// Finds the draft matching `notes` cleanly in `world`, resolving random drafts through
/// `#DraftNotes` and ignoring unresolved random placeholders (D-329).
pub fn find_by_notes_in(world: *const world_mod.World, drafts: []const CompiledDraft, notes: Notes) ?CompiledDraft {
    const rel = world.lookup_relation(DRAFT_NOTES_RELATION);
    for (drafts) |d| {
        if (d.kind == .fixed) {
            if (notes_eql(d.notes, notes)) return d;
        } else if (rel) |r| {
            if (world.get_property(d.entity, r)) |raw| {
                if (unpack_notes(raw)) |n| {
                    if (notes_eql(n, notes)) return d;
                }
            }
        }
    }
    return null;
}

/// Finds the draft whose notes exactly match `notes`. Ignores unresolved random entries so
/// placeholder tuples can never match player input (D-029, D-329).
pub fn find_by_notes(drafts: []const CompiledDraft, notes: Notes) ?CompiledDraft {
    for (drafts) |d| {
        if (d.kind == .fixed and notes_eql(d.notes, notes)) return d;
    }
    return null;
}

pub fn find_by_entity(drafts: []const CompiledDraft, entity: EntityId) ?CompiledDraft {
    for (drafts) |d| {
        if (d.entity == entity) return d;
    }
    return null;
}

/// True when any declared draft uses or allows the octave note `C5` (P69-01, P69-03). Hosts keep
/// the classic 7-button layout for 7-note scripts and expand to 8 buttons when `C5` is present or allowed.
pub fn uses_eighth_note(drafts: []const CompiledDraft) bool {
    for (drafts) |d| {
        if (d.kind == .random) {
            if (d.rule.max_note == .C5 or (d.rule.required_mask & (@as(u8, 1) << @intFromEnum(Note.C5))) != 0) {
                return true;
            }
        } else if (d.kind == .fixed) {
            for (d.notes) |n| {
                if (n == .C5) return true;
            }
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

test "P69-03: random drafts honor palindrome, progression gates, seed determinism, and uniqueness" {
    const testing = std.testing;
    const open = EntityId.from_int(1);
    const invis = EntityId.from_int(2);
    const reveal = EntityId.from_int(3);
    const trans = EntityId.from_int(4);
    const fixed = EntityId.from_int(5);

    const table = [_]CompiledDraft{
        .{ .entity = fixed, .notes = .{ .C, .D, .E, .D }, .kind = .fixed },
        .{ .entity = open, .notes = .{ .C, .C, .C, .C }, .kind = .random, .rule = .{ .palindrome = true, .max_note = .E } },
        .{ .entity = invis, .notes = .{ .C, .C, .C, .C }, .inverse = reveal, .kind = .random, .rule = .{ .palindrome = false, .max_note = .G, .required_mask = @as(u8, 1) << @intFromEnum(Note.G) } },
        .{ .entity = reveal, .notes = .{ .C, .C, .C, .C }, .inverse = invis, .kind = .random_reverse },
        .{ .entity = trans, .notes = .{ .C, .C, .C, .C }, .kind = .random, .rule = .{ .palindrome = true, .max_note = .C5, .required_mask = @as(u8, 1) << @intFromEnum(Note.C5) } },
    };

    try testing.expect(uses_eighth_note(&table));
    try validate_pool(&table);

    var w1 = try world_mod.World.init(testing.allocator, 256 * 1024);
    defer w1.deinit();
    try resolve_world_drafts(&w1, &table, 12345);

    var w2 = try world_mod.World.init(testing.allocator, 256 * 1024);
    defer w2.deinit();
    try resolve_world_drafts(&w2, &table, 12345);

    const open_n = notes_for(&w1, &table, open).?;
    try testing.expectEqual(open_n, notes_for(&w2, &table, open).?);
    try testing.expect(is_palindrome(open_n));
    try testing.expect(open_n[0] != open_n[1]);
    for (open_n) |n| try testing.expect(@intFromEnum(n) <= @intFromEnum(Note.E));

    const inv_n = notes_for(&w1, &table, invis).?;
    const rev_n = notes_for(&w1, &table, reveal).?;
    try testing.expect(!is_palindrome(inv_n));
    try testing.expectEqual(reversed(inv_n), rev_n);
    var has_g = false;
    for (inv_n) |n| {
        try testing.expect(@intFromEnum(n) <= @intFromEnum(Note.G));
        if (n == .G) has_g = true;
    }
    try testing.expect(has_g);
    try testing.expectEqual(invis, find_by_notes_in(&w1, &table, inv_n).?.entity);
    try testing.expectEqual(reveal, find_by_notes_in(&w1, &table, rev_n).?.entity);

    const tr_n = notes_for(&w1, &table, trans).?;
    try testing.expect(is_palindrome(tr_n));
    try testing.expect(tr_n[0] == .C5 or tr_n[1] == .C5);

    // Colliding constrained pool where fixed drafts took both (C, D) palindromes fails validation.
    const fixed2 = EntityId.from_int(6);
    const impossible = [_]CompiledDraft{
        .{ .entity = fixed, .notes = .{ .C, .D, .D, .C }, .kind = .fixed },
        .{ .entity = fixed2, .notes = .{ .D, .C, .C, .D }, .kind = .fixed },
        .{ .entity = open, .notes = .{ .C, .C, .C, .C }, .kind = .random, .rule = .{ .palindrome = true, .max_note = .D } },
    };
    try testing.expectError(error.UnsatisfiableDraftRules, validate_pool(&impossible));
}
