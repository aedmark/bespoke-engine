//! Typed free text: the run's one open `ask` (P74-10, D-362).
//!
//! An open ask is World facts, as an open choice set is (D-046), so saves, rewinds, and UNDO
//! carry it without host bookkeeping:
//!
//!   #AskPrompt(#Ask, text)    the prompt's text entity; present exactly while an ask is open
//!   #AskFiber(#Ask, id)       the fiber suspended on it
//!   #AskSubject(#Ask, entity) the subject the answer is stored on
//!   #AskInto(#Ask, relation)  the property the answer is stored in
//!
//! The VM opens an ask; a host hands it the next typed line, ahead of SAVE and every other
//! command. An answer is stored as an entity named `#text:<answer>`, so a save, a rewind, and
//! a profile carry it by name with no format change; players read it without the prefix. The
//! module names no game.
const std = @import("std");
const world_mod = @import("world.zig");

pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const RelationKind = world_mod.RelationKind;

/// The longest answer, in characters (Q-043): printable ASCII, so one byte each.
pub const MAX_ANSWER: usize = 24;
/// The name prefix of an answer's entity. A script's names cannot start with `#`, so no
/// answer can be taken for a thing the script declares.
pub const TEXT_PREFIX = "#text:";

const SUBJECT = "#Ask";
const Names = struct {
    prompt: []const u8 = "#AskPrompt",
    fiber: []const u8 = "#AskFiber",
    subject: []const u8 = "#AskSubject",
    into: []const u8 = "#AskInto",
};
const NAMES = Names{};

const Relations = struct {
    prompt: RelationKind,
    fiber: RelationKind,
    subject: RelationKind,
    into: RelationKind,
};

fn relations(world: *World) !Relations {
    return .{
        .prompt = try world.intern_relation_kind(NAMES.prompt, .property, .transient),
        .fiber = try world.intern_relation_kind(NAMES.fiber, .property, .transient),
        .subject = try world.intern_relation_kind(NAMES.subject, .property, .transient),
        .into = try world.intern_relation_kind(NAMES.into, .property, .transient),
    };
}

fn lookup_relations(world: *const World) ?Relations {
    return .{
        .prompt = world.lookup_relation(NAMES.prompt) orelse return null,
        .fiber = world.lookup_relation(NAMES.fiber) orelse return null,
        .subject = world.lookup_relation(NAMES.subject) orelse return null,
        .into = world.lookup_relation(NAMES.into) orelse return null,
    };
}

/// The open ask, as its facts describe it.
pub const Ask = struct {
    prompt: []const u8,
    fiber: u32,
    subject: EntityId,
    relation: RelationKind,
};

/// Opens the run's ask. The caller has checked that none is open.
pub fn open(world: *World, fiber: u32, subject: EntityId, relation: RelationKind, prompt: EntityId) !void {
    const r = try relations(world);
    const holder = try world.intern_entity(SUBJECT);
    try world.remember(holder, r.fiber, fiber, 0);
    try world.remember(holder, r.subject, subject.to_int(), 0);
    try world.remember(holder, r.into, relation.to_int(), 0);
    // Last, so a failure above leaves no prompt fact and so no half-open ask.
    try world.remember(holder, r.prompt, prompt.to_int(), 0);
}

/// The open ask, or null. Read-only; safe during frame capture.
pub fn view(world: *const World) ?Ask {
    const r = lookup_relations(world) orelse return null;
    const holder = world.lookup_entity(SUBJECT) orelse return null;
    const prompt = world.get_property(holder, r.prompt) orelse return null;
    return .{
        .prompt = world.get_entity_name(EntityId.from_int(prompt)) orelse "",
        .fiber = world.get_property(holder, r.fiber) orelse 0,
        .subject = EntityId.from_int(world.get_property(holder, r.subject) orelse 0),
        .relation = RelationKind.from_int(@truncate(world.get_property(holder, r.into) orelse 0)),
    };
}

pub fn is_open(world: *const World) bool {
    return view(world) != null;
}

/// What a typed line is as an answer.
pub const Check = enum { ok, empty, too_long, not_plain };

/// A typed line with its leading and trailing spaces trimmed; inner spaces and letter case
/// stay as typed (Q-046 for P74-10).
pub fn trimmed(line: []const u8) []const u8 {
    return std.mem.trim(u8, line, " \t\r\n");
}

/// Checks a trimmed answer: printable ASCII (32 to 126), 1 to `MAX_ANSWER` characters.
pub fn check(answer_text: []const u8) Check {
    if (answer_text.len == 0) return .empty;
    for (answer_text) |ch| if (ch < 32 or ch > 126) return .not_plain;
    if (answer_text.len > MAX_ANSWER) return .too_long;
    return .ok;
}

/// Whether a typed character may go into an answer, for a command bar that filters as the
/// player types.
pub fn plain_char(ch: u8) bool {
    return ch >= 32 and ch <= 126;
}

/// Stores `answer_text` (already checked `.ok`) as the open ask's answer and closes the ask.
/// Returns the fiber to resume, or null when no ask is open.
pub fn answer(world: *World, answer_text: []const u8) !?u32 {
    std.debug.assert(check(answer_text) == .ok);
    const open_ask = view(world) orelse return null;
    if (world.get_relation_meta(open_ask.relation) == null) return error.InvalidAskRelation;
    var buf: [TEXT_PREFIX.len + MAX_ANSWER]u8 = undefined;
    @memcpy(buf[0..TEXT_PREFIX.len], TEXT_PREFIX);
    @memcpy(buf[TEXT_PREFIX.len..][0..answer_text.len], answer_text);
    const text = try world.intern_entity(buf[0 .. TEXT_PREFIX.len + answer_text.len]);
    try world.remember(open_ask.subject, open_ask.relation, text.to_int(), 0);
    clear(world);
    return open_ask.fiber;
}

/// Closes the open ask, if any, without an answer.
pub fn clear(world: *World) void {
    const r = lookup_relations(world) orelse return;
    const holder = world.lookup_entity(SUBJECT) orelse return;
    _ = world.forget(holder, r.prompt, null);
    _ = world.forget(holder, r.fiber, null);
    _ = world.forget(holder, r.subject, null);
    _ = world.forget(holder, r.into, null);
}

/// The answer an entity name holds, without its prefix, or null for any other name.
pub fn text_of(name: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, name, TEXT_PREFIX)) return null;
    return name[TEXT_PREFIX.len..];
}

test "P74-10: an ask opens as facts, takes a checked answer as a #text: entity, and closes" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const name_rel = try world.intern_relation("Name", .property);
    const prompt = try world.intern_entity("What is your name?");

    try testing.expect(view(&world) == null);
    try open(&world, 7, hero, name_rel, prompt);
    const v = view(&world).?;
    try testing.expectEqualStrings("What is your name?", v.prompt);
    try testing.expectEqual(@as(u32, 7), v.fiber);
    try testing.expectEqual(hero, v.subject);

    try testing.expectEqual(Check.empty, check(trimmed("   ")));
    try testing.expectEqual(Check.not_plain, check("Zo\xc3\xab"));
    try testing.expectEqual(Check.not_plain, check("a\tb"));
    try testing.expectEqual(Check.too_long, check("abcdefghijklmnopqrstuvwxy"));
    try testing.expectEqual(Check.ok, check("abcdefghijklmnopqrstuvwx"));
    try testing.expectEqualStrings("Mc Donald  Jr.", trimmed("  Mc Donald  Jr. \n"));

    try testing.expectEqual(@as(?u32, 7), try answer(&world, "McDonald"));
    try testing.expect(view(&world) == null);
    const stored = world.get_property(hero, name_rel).?;
    const stored_name = world.get_entity_name(EntityId.from_int(stored)).?;
    try testing.expectEqualStrings("#text:McDonald", stored_name);
    try testing.expectEqualStrings("McDonald", text_of(stored_name).?);
    try testing.expect(text_of("Hero") == null);
    try testing.expectEqual(@as(?u32, null), try answer(&world, "Again"));
}
