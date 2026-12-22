//! Typed commands: words, frames, and scoped nouns (P26-01, D-057).
//!
//! A typed line such as `> pour the grog into the mug` becomes words (`pour grog into mug`),
//! a frame match (`pour <thing> into <thing>` -> `Pours`), and entity resolution for each
//! `<thing>` against what the actor can see or holds. This module owns the vocabulary and the
//! noun rules; P26-02 matches frames and dispatches cues. It names no game content: the
//! default frames use the engine's conventional cue names, and scripts add their own.

const std = @import("std");
const limits = @import("limits.zig");
const world_mod = @import("world.zig");
const phrase_mod = @import("phrase.zig");
const spatial_mod = @import("spatial.zig");

pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const SpatialSystem = spatial_mod.SpatialSystem;

pub const MAX_INPUT: usize = 256;
pub const MAX_WORDS: usize = 16;
pub const MAX_ELEMENTS: usize = 8;
pub const MAX_SLOTS: usize = 2;
pub const MAX_MULTI: usize = 15;
pub const MAX_SCOPE: usize = 64;
pub const MAX_NAME_WORDS: usize = 8;
pub const MAX_CANDIDATES: usize = 8;
pub const MAX_ALIAS_PHRASES: usize = 8;

pub const ARTICLES = [_][]const u8{ "a", "an", "the" };
pub const PREPOSITIONS = [_][]const u8{
    "with", "using", "on",   "onto",   "to",     "toward",
    "towards", "about", "into", "in",  "inside", "at",     "from",
};

fn word_matches_literal(lit: []const u8, word: []const u8) bool {
    if (std.mem.eql(u8, lit, word)) return true;
    const Synonyms = [_]struct { canon: []const u8, alts: []const []const u8 }{
        .{ .canon = "on", .alts = &.{"onto"} },
        .{ .canon = "in", .alts = &.{ "inside", "into" } },
        .{ .canon = "with", .alts = &.{"using"} },
        .{ .canon = "to", .alts = &.{ "toward", "towards" } },
        .{ .canon = "take", .alts = &.{ "grab", "get" } },
        .{ .canon = "drop", .alts = &.{"discard"} },
        .{ .canon = "put", .alts = &.{ "place", "set", "insert" } },
        .{ .canon = "close", .alts = &.{"shut"} },
        .{ .canon = "examine", .alts = &.{ "inspect", "check" } },
        .{ .canon = "talk", .alts = &.{"speak"} },
        .{ .canon = "wear", .alts = &.{"don"} },
        .{ .canon = "remove", .alts = &.{"doff"} },
    };
    for (Synonyms) |entry| {
        if (!std.mem.eql(u8, lit, entry.canon)) continue;
        for (entry.alts) |alt| if (std.mem.eql(u8, word, alt)) return true;
    }
    return false;
}

pub const Error = error{ InputTooLong, TooManyWords, InvalidFrame, InvalidAlias };

fn contains(list: []const []const u8, word: []const u8) bool {
    for (list) |item| if (std.mem.eql(u8, item, word)) return true;
    return false;
}

pub fn is_preposition(word: []const u8) bool {
    return contains(&PREPOSITIONS, word);
}

/// A typed line split into lowercase words, articles removed. Words are slices of `buf`, so
/// fill it in place with `tokenize` and do not copy it by value afterwards.
pub const Words = struct {
    buf: [MAX_INPUT]u8 = undefined,
    items: [MAX_WORDS][]const u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const Words) []const []const u8 {
        return self.items[0..self.len];
    }
};

/// Splits on anything that is not a letter, digit, or apostrophe; commas between words stay
/// as `","` separators for multi-object lists, while trailing or duplicate commas are dropped.
pub fn tokenize(input: []const u8, out: *Words) !void {
    if (input.len > MAX_INPUT) return Error.InputTooLong;
    out.len = 0;
    for (input, 0..) |ch, i| out.buf[i] = std.ascii.toLower(ch);
    var i: usize = 0;
    while (i < input.len) {
        while (i < input.len and !is_word_char(out.buf[i]) and out.buf[i] != ',') i += 1;
        if (i >= input.len) break;
        if (out.buf[i] == ',') {
            if (out.len > 0 and !std.mem.eql(u8, out.items[out.len - 1], ",")) {
                if (out.len == MAX_WORDS) return Error.TooManyWords;
                out.items[out.len] = out.buf[i .. i + 1];
                out.len += 1;
            }
            i += 1;
            continue;
        }
        const start = i;
        while (i < input.len and is_word_char(out.buf[i])) i += 1;
        if (i == start) break;
        const word = out.buf[start..i];
        if (contains(&ARTICLES, word)) continue;
        if (out.len == MAX_WORDS) return Error.TooManyWords;
        out.items[out.len] = word;
        out.len += 1;
    }
    if (out.len > 0 and std.mem.eql(u8, out.items[out.len - 1], ",")) out.len -= 1;
}

fn is_word_char(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '\'';
}

pub const Element = union(enum) {
    word: []const u8,
    thing,
};

/// A sentence shape mapped to a cue. Elements borrow the frame text.
pub const Frame = struct {
    cue: []const u8,
    elements: [MAX_ELEMENTS]Element = undefined,
    len: usize = 0,

    pub fn slice(self: *const Frame) []const Element {
        return self.elements[0..self.len];
    }

    pub fn slots(self: *const Frame) usize {
        var n: usize = 0;
        for (self.slice()) |e| if (e == .thing) {
            n += 1;
        };
        return n;
    }
};

/// Parses frame text such as `pour <thing> into <thing>`. A frame starts with a literal verb
/// word, has at most two slots, and never puts two slots side by side: with no word between
/// them, the matcher could not tell where the first noun ends.
pub fn parse_frame(cue: []const u8, text: []const u8) !Frame {
    if (cue.len == 0) return Error.InvalidFrame;
    var frame = Frame{ .cue = cue };
    var it = std.mem.tokenizeAny(u8, text, " \t");
    var slots: usize = 0;
    while (it.next()) |part| {
        if (frame.len == MAX_ELEMENTS) return Error.InvalidFrame;
        if (std.mem.eql(u8, part, "<thing>")) {
            if (frame.len == 0) return Error.InvalidFrame;
            if (frame.elements[frame.len - 1] == .thing) return Error.InvalidFrame;
            slots += 1;
            if (slots > MAX_SLOTS) return Error.InvalidFrame;
            frame.elements[frame.len] = .thing;
        } else {
            for (part) |ch| if (!std.ascii.isLower(ch) and !std.ascii.isDigit(ch) and ch != '\'') return Error.InvalidFrame;
            if (contains(&ARTICLES, part)) return Error.InvalidFrame;
            frame.elements[frame.len] = .{ .word = part };
        }
        frame.len += 1;
    }
    if (frame.len == 0) return Error.InvalidFrame;
    return frame;
}

/// The engine's default frames (D-057 point 2). Script frames are tried before these.
pub const DEFAULT_FRAMES = [_]struct { cue: []const u8, text: []const u8 }{
    .{ .cue = "LooksAt", .text = "look at <thing>" },
    .{ .cue = "LooksAt", .text = "look <thing>" },
    .{ .cue = "LooksAt", .text = "l <thing>" },
    .{ .cue = "Surveys", .text = "look" },
    .{ .cue = "Surveys", .text = "l" },
    .{ .cue = "LooksAt", .text = "examine <thing>" },
    .{ .cue = "LooksAt", .text = "x <thing>" },
    .{ .cue = "Inventory", .text = "inventory" },
    .{ .cue = "Inventory", .text = "inv" },
    .{ .cue = "Inventory", .text = "i" },
    .{ .cue = "Drops", .text = "drop <thing>" },
    .{ .cue = "Wears", .text = "wear <thing>" },
    .{ .cue = "Wears", .text = "put on <thing>" },
    .{ .cue = "Removes", .text = "remove <thing>" },
    .{ .cue = "Removes", .text = "take off <thing>" },
    .{ .cue = "SwitchesOn", .text = "turn on <thing>" },
    .{ .cue = "SwitchesOn", .text = "switch on <thing>" },
    .{ .cue = "SwitchesOff", .text = "turn off <thing>" },
    .{ .cue = "SwitchesOff", .text = "switch off <thing>" },
    .{ .cue = "Waits", .text = "wait" },
    .{ .cue = "Waits", .text = "z" },
    .{ .cue = "Listens", .text = "listen to <thing>" },
    .{ .cue = "Listens", .text = "listen <thing>" },
    .{ .cue = "Listens", .text = "listen" },
    .{ .cue = "Smells", .text = "smell <thing>" },
    .{ .cue = "Smells", .text = "smell" },
    .{ .cue = "Sits", .text = "sit on <thing>" },
    .{ .cue = "Sits", .text = "sit in <thing>" },
    .{ .cue = "Sits", .text = "sit down" },
    .{ .cue = "Sits", .text = "sit" },
    .{ .cue = "Stands", .text = "stand up" },
    .{ .cue = "Stands", .text = "get up" },
    .{ .cue = "Stands", .text = "stand" },
    .{ .cue = "Lies", .text = "lie down on <thing>" },
    .{ .cue = "Lies", .text = "lie on <thing>" },
    .{ .cue = "Lies", .text = "lie in <thing>" },
    .{ .cue = "Lies", .text = "lie down" },
    .{ .cue = "Lies", .text = "lie" },
    .{ .cue = "Opens", .text = "open <thing>" },
    .{ .cue = "Closes", .text = "close <thing>" },
    .{ .cue = "TakesFrom", .text = "take <thing> from <thing>" },
    .{ .cue = "TakesFrom", .text = "get <thing> from <thing>" },
    .{ .cue = "Takes", .text = "take <thing>" },
    .{ .cue = "Takes", .text = "get <thing>" },
    .{ .cue = "PutsOn", .text = "put <thing> on <thing>" },
    .{ .cue = "PutsIn", .text = "put <thing> in <thing>" },
    .{ .cue = "PutsIn", .text = "put <thing> into <thing>" },
    .{ .cue = "Uses", .text = "use <thing> with <thing>" },
    .{ .cue = "Uses", .text = "use <thing> on <thing>" },
    .{ .cue = "Uses", .text = "use <thing>" },
    .{ .cue = "TalksTo", .text = "ask <thing> about <thing>" },
    .{ .cue = "TalksTo", .text = "talk to <thing>" },
    .{ .cue = "TalksTo", .text = "talk <thing>" },
    .{ .cue = "Presents", .text = "present <thing> to <thing>" },
    .{ .cue = "Presents", .text = "show <thing> to <thing>" },
    .{ .cue = "Appeals", .text = "appeal to <thing>" },
    .{ .cue = "Appeals", .text = "appeal <thing>" },
    .{ .cue = "WalksTo", .text = "go to <thing>" },
    .{ .cue = "WalksTo", .text = "go <thing>" },
    .{ .cue = "WalksTo", .text = "walk to <thing>" },
};

/// One line of a prop's `respond` table (P59-02, D-272): the words `entity` answers `cue`
/// with when no handler fires. An empty `cue` is the table's `otherwise:` line. Strings are
/// owned by the program.
pub const Response = struct {
    entity: EntityId,
    cue: []const u8,
    text: []const u8,

    pub fn deinit_owned(self: *Response, allocator: std.mem.Allocator) void {
        allocator.free(self.cue);
        allocator.free(self.text);
        self.* = undefined;
    }
};

/// A `respond` line that answers a command, and the prop whose table holds it.
pub const ResponseHit = struct { entity: EntityId, text: []const u8 };

/// What a prop's `respond` table answers `cue` with, trying the command's first object and
/// then its second; a cue line beats the prop's `otherwise:`, and `LooksAt`, `WalksTo`,
/// `Surveys`, and `Inventory` never reach `otherwise:` (LOOK text, walking, and the room and
/// holdings lists own them). Null when no table answers.
pub fn response_hit(responses: []const Response, cue: []const u8, a: ?EntityId, b: ?EntityId) ?ResponseHit {
    if (responses.len == 0) return null;
    const general = !std.mem.eql(u8, cue, "LooksAt") and !std.mem.eql(u8, cue, "WalksTo") and
        !std.mem.eql(u8, cue, "Surveys") and !std.mem.eql(u8, cue, "Inventory");
    for ([_]?EntityId{ a, b }) |maybe| {
        const thing = maybe orelse continue;
        var fallback: ?[]const u8 = null;
        for (responses) |r| {
            if (r.entity != thing) continue;
            if (r.cue.len == 0) {
                if (general) fallback = r.text;
            } else if (std.mem.eql(u8, r.cue, cue)) return .{ .entity = thing, .text = r.text };
        }
        if (fallback) |text| return .{ .entity = thing, .text = text };
    }
    return null;
}

/// The words of `response_hit`, or null.
pub fn response_for(responses: []const Response, cue: []const u8, a: ?EntityId, b: ?EntityId) ?[]const u8 {
    return if (response_hit(responses, cue, a, b)) |hit| hit.text else null;
}

/// The most `button` lines a script may write (P50-24, D-221): a row a page and a phone fit.
pub const MAX_BUTTONS: usize = 8;
/// The longest button label, in bytes.
pub const MAX_BUTTON_LABEL: usize = 24;

/// A script `button <Cue>: "<Label>" [key <K>]` line (P50-24, D-221): a control the page, the
/// Studio's play window, and the desktop show beside the stage. Pressing it closes an open
/// dialogue offer and fires `<Cue>(player)`; the host then takes a tick. Owned by the program.
pub const ButtonDecl = struct {
    cue: []const u8,
    label: []const u8,
    /// An uppercase letter that presses it too, or 0 for none.
    key: u8 = 0,
    /// `waits` (P74-26, D-373): while a choice set is open the button does nothing, so a set a
    /// routine waits on is never closed under it. Without it a press closes the set (D-221).
    waits: bool = false,

    pub fn deinit_owned(self: *ButtonDecl, allocator: std.mem.Allocator) void {
        allocator.free(self.cue);
        allocator.free(self.label);
        self.* = undefined;
    }

    /// The letters the pages and windows keep for themselves: hint, inspector, step, rewind,
    /// and the next solution step. Digits answer dialogue, so no button takes one either.
    pub const RESERVED_KEYS = "HINRS";

    /// True for a key a button may take: one uppercase letter the hosts do not keep.
    pub fn valid_key(key: u8) bool {
        return key >= 'A' and key <= 'Z' and std.mem.indexOfScalar(u8, RESERVED_KEYS, key) == null;
    }
};

/// The unary relation whose fact activates a named `verbset` on the stage verb bar (P68-01, D-319).
pub const VERBS_RELATION = "Verbs";
/// The unary relation whose fact hides the stage HUD chrome while in `<Scene>` (P68-02, D-320).
pub const HUD_HIDDEN_RELATION = "HudHidden";
/// The unary relation whose fact marks a standing character usable as a two-object USE tool (P68-04, D-322).
pub const USABLE_RELATION = "Usable";
/// The most `verbset` blocks a script may declare.
pub const MAX_VERBSETS: usize = 16;
/// The most verbs in one `verbset` (matches the 5-slot width before the inventory tray).
pub const MAX_VERBS_PER_SET: usize = 5;
/// The longest verb button label, in bytes.
pub const MAX_VERB_LABEL: usize = 12;
/// The longest verb action-sentence phrase (`word "..."`), in bytes.
pub const MAX_VERB_WORD: usize = 24;

/// One verb inside a `verbset <Name>:` block (P68-01, D-319).
pub const VerbDecl = struct {
    cue: []const u8,
    label: []const u8,
    /// Action sentence prefix (e.g. "Swim to"); defaults to `label` when `word` is omitted.
    word: []const u8,
    /// When true, clicking a target fires immediately without walking to it first.
    at_range: bool = false,

    pub fn deinit_owned(self: *VerbDecl, allocator: std.mem.Allocator) void {
        allocator.free(self.cue);
        allocator.free(self.label);
        allocator.free(self.word);
        self.* = undefined;
    }
};

/// A script `verbset <Name>:` block (P68-01, D-319), activated by `remember Verbs(<Name>)`.
pub const VerbSetDecl = struct {
    name: []const u8,
    entity: EntityId = .none,
    verbs: []VerbDecl,

    pub fn deinit_owned(self: *VerbSetDecl, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        for (self.verbs) |*v| v.deinit_owned(allocator);
        allocator.free(self.verbs);
        self.* = undefined;
    }
};

/// A script `command <Cue>: <frame>` line, owned by the compiled program.
pub const CommandDecl = struct {
    cue: []const u8,
    text: []const u8,

    pub fn deinit_owned(self: *CommandDecl, allocator: std.mem.Allocator) void {
        allocator.free(self.cue);
        allocator.free(self.text);
        self.* = undefined;
    }

    pub fn frame(self: CommandDecl) !Frame {
        return parse_frame(self.cue, self.text);
    }
};

/// A script `alias <Entity>: phrase, phrase` line, owned by the compiled program. Phrases are
/// stored lowercase.
pub const AliasDecl = struct {
    entity: EntityId,
    phrases: []const []const u8,

    pub fn deinit_owned(self: *AliasDecl, allocator: std.mem.Allocator) void {
        for (self.phrases) |p| allocator.free(p);
        allocator.free(self.phrases);
        self.* = undefined;
    }

    pub fn validate(self: AliasDecl) !void {
        if (self.entity == .none or self.phrases.len == 0 or self.phrases.len > MAX_ALIAS_PHRASES) return Error.InvalidAlias;
        for (self.phrases) |p| {
            if (p.len == 0) return Error.InvalidAlias;
            for (p) |ch| if (!std.ascii.isLower(ch) and !std.ascii.isDigit(ch) and ch != ' ' and ch != '\'') return Error.InvalidAlias;
        }
    }
};

/// The lowercase words of an entity name, split at spaces, underscores, hyphens, and each
/// change from a lowercase letter or digit to an uppercase one. Words are kept as offsets into
/// `buf`, not slices, so the struct stays valid when it is returned or copied by value.
pub const NameWords = struct {
    buf: [64]u8 = undefined,
    starts: [MAX_NAME_WORDS]u8 = undefined,
    ends: [MAX_NAME_WORDS]u8 = undefined,
    len: usize = 0,

    pub fn of(name: []const u8) NameWords {
        var out = NameWords{};
        const n = @min(name.len, out.buf.len);
        var start: ?usize = null;
        for (0..n) |i| {
            const ch = name[i];
            out.buf[i] = std.ascii.toLower(ch);
            const separator = ch == ' ' or ch == '_' or ch == '-';
            const boundary = i > 0 and std.ascii.isUpper(ch) and (std.ascii.isLower(name[i - 1]) or std.ascii.isDigit(name[i - 1]));
            if (separator or boundary) {
                if (start) |st| out.push(st, i);
                start = if (separator) null else i;
            } else if (start == null) start = i;
        }
        if (start) |st| out.push(st, n);
        return out;
    }

    fn push(self: *NameWords, start: usize, end: usize) void {
        if (end <= start or self.len == MAX_NAME_WORDS) return;
        self.starts[self.len] = @intCast(start);
        self.ends[self.len] = @intCast(end);
        self.len += 1;
    }

    pub fn word(self: *const NameWords, i: usize) []const u8 {
        return self.buf[self.starts[i]..self.ends[i]];
    }

    pub fn has(self: *const NameWords, w: []const u8) bool {
        for (0..self.len) |i| if (std.mem.eql(u8, self.word(i), w)) return true;
        return false;
    }
};

fn alias_has_word(aliases: []const AliasDecl, entity: EntityId, word: []const u8) bool {
    for (aliases) |alias| {
        if (alias.entity != entity) continue;
        for (alias.phrases) |phrase| {
            var it = std.mem.tokenizeScalar(u8, phrase, ' ');
            while (it.next()) |w| if (std.mem.eql(u8, w, word)) return true;
        }
    }
    return false;
}

/// True when every word of `phrase` is a word of the entity's name or of one of its aliases.
pub fn matches(world: *const World, aliases: []const AliasDecl, entity: EntityId, phrase: []const []const u8) bool {
    if (phrase.len == 0) return false;
    const name = world.get_entity_name(entity) orelse return false;
    const words = NameWords.of(name);
    for (phrase) |w| {
        if (!words.has(w) and !alias_has_word(aliases, entity, w)) return false;
    }
    return true;
}

/// The entities a typed noun may name (D-057 point 3): agents, hotspots, and marks in the
/// actor's room, things an `At(thing, room)` fact puts there (P49-04, D-209), and what the
/// actor holds. A prop that someone carries, or that `At` facts place only in other rooms, has
/// left the room its scene declared. The actor itself is excluded.
/// The relation a script writes to say where a thing is now: `At(thing, room)` (D-209).
pub const LOCATION_RELATION = "At";
/// The relation a script writes for scenery, doors, or landmarks visible across multiple rooms
/// (`VisibleFrom(thing, room)`, P57-02, D-267).
pub const VISIBLE_FROM_RELATION = "VisibleFrom";
/// The relations that say who holds a thing; a held thing is in its holder's scope.
pub const HOLD_RELATIONS = [_][]const u8{ "Carries", "InInventory" };
/// Fact-backed container and trait relations (D-260, D-262).
pub const CONTAINS_RELATION = "Contains";
pub const CLOSED_RELATION = "Closed";
pub const OPENABLE_RELATION = "Openable";
pub const LOCKED_RELATION = "Locked";
pub const SUPPORTER_RELATION = "Supporter";
pub const SUPPORTS_RELATION = "Supports";
pub const TRANSPARENT_RELATION = "Transparent";
pub const WEARABLE_RELATION = "Wearable";
pub const WORN_RELATION = "Worn";
pub const SWITCHABLE_RELATION = "Switchable";
pub const ON_RELATION = "On";
pub const DARK_RELATION = "Dark";
pub const LIT_RELATION = "Lit";
pub const LIGHT_SOURCE_RELATION = "LightSource";

fn has_trait(world: *const World, entity: EntityId, rel_name: []const u8) bool {
    const rel = world.lookup_relation(rel_name) orelse return false;
    var q = world.query(entity, rel, null);
    return q.next() != null;
}

/// True when `entity` currently carries a `Closed(entity, _)` fact.
pub fn is_closed(world: *const World, entity: EntityId) bool {
    return has_trait(world, entity, CLOSED_RELATION);
}

/// True when `entity` currently carries a `Transparent(entity, _)` fact.
pub fn is_transparent(world: *const World, entity: EntityId) bool {
    return has_trait(world, entity, TRANSPARENT_RELATION);
}

/// True when `entity` currently carries a `Lit(entity, _)` fact.
pub fn is_lit(world: *const World, entity: EntityId) bool {
    return has_trait(world, entity, LIT_RELATION);
}

/// True when `room` currently carries a `Dark(room, _)` fact.
pub fn is_dark(world: *const World, room: EntityId) bool {
    return has_trait(world, room, DARK_RELATION);
}

/// True when `entity` has one or more `At(entity, other)` facts and none matches `room`
/// (`P57-02`, `D-267`): such an entity can be named via `VisibleFrom` from `room` without
/// being reachable to pick up there.
pub fn is_distant_at(world: *const World, entity: EntityId, room: EntityId) bool {
    if (room == .none) return false;
    const at_rel = world.lookup_relation(LOCATION_RELATION) orelse return false;
    var q = world.query(entity, at_rel, null);
    var saw_any = false;
    while (q.next()) |fact| {
        saw_any = true;
        if (fact.object_or_value == room.to_int()) return false;
    }
    return saw_any;
}

/// True when `room` has ambient light, `Lit(room)`, or any reachable visible entity
/// (including items on surfaces or inside open or `Transparent` containers) carries `Lit`.
pub fn is_room_lit(world: *const World, spatial: ?*const SpatialSystem, room: ?EntityId, actor: EntityId) bool {
    const r = room orelse return true;
    if (!is_dark(world, r) or is_lit(world, r) or is_lit(world, actor)) return true;
    const probe = Scope.gather_unfiltered(world, spatial, r, actor);
    for (probe.slice()) |e| {
        if (is_lit(world, e)) return true;
    }
    return false;
}

pub const Scope = struct {
    items: [MAX_SCOPE]EntityId = undefined,
    len: usize = 0,
    actor: EntityId = .none,
    room: EntityId = .none,

    pub fn slice(self: *const Scope) []const EntityId {
        return self.items[0..self.len];
    }

    pub fn contains(self: *const Scope, entity: EntityId) bool {
        for (self.slice()) |e| if (e == entity) return true;
        return false;
    }

    /// Adds something the actor can name that is not a thing in the room, such as a value axis
    /// (P45-05), so `appeal to mercy` and `ask Oswin about mercy` resolve.
    pub fn include(self: *Scope, entity: EntityId, actor: EntityId) void {
        self.add(entity, actor);
    }

    fn add(self: *Scope, entity: EntityId, actor: EntityId) void {
        if (entity == .none or entity == actor or self.len == MAX_SCOPE) return;
        for (self.slice()) |e| if (e == entity) return;
        self.items[self.len] = entity;
        self.len += 1;
    }

    pub fn gather(world: *const World, spatial: ?*const SpatialSystem, room: ?EntityId, actor: EntityId) Scope {
        if (!is_room_lit(world, spatial, room, actor)) {
            var dark_scope = Scope{ .actor = actor, .room = room orelse .none };
            dark_scope.add_holdings(world, actor);
            dark_scope.expand_held(world, actor);
            return dark_scope;
        }
        return gather_unfiltered(world, spatial, room, actor);
    }

    fn gather_unfiltered(world: *const World, spatial: ?*const SpatialSystem, room: ?EntityId, actor: EntityId) Scope {
        var scope = Scope{ .actor = actor, .room = room orelse .none };
        if (spatial) |sp| {
            if (room) |r| {
                var it = sp.agents.iterator();
                while (it.next()) |entry| {
                    const wp = sp.graph.get_waypoint(entry.value_ptr.current_wp) orelse continue;
                    if (wp.room == r) scope.add(entry.key_ptr.*, actor);
                }
                for (sp.hotspots.items) |hs| {
                    if (hs.room == r and !moved_away(world, hs.entity, r)) scope.add(hs.entity, actor);
                }
                for (sp.graph.waypoints.items) |wp| {
                    if (wp.room != r) continue;
                    if (world.lookup_entity(wp.name)) |mark| scope.add(mark, actor);
                }
            }
        }
        // Things put in the room by a fact, wherever their scene declared them: a dropped or
        // moved prop. Scripts write these facts; the engine only reads them (D-209).
        if (room) |r| if (world.lookup_relation(LOCATION_RELATION)) |at| {
            var q = world.query(null, at, r.to_int());
            while (q.next()) |fact| scope.add(fact.subject, actor);
        };
        // Shared scenery, doors, and distant landmarks visible from this room (P57-02, D-267).
        if (room) |r| if (world.lookup_relation(VISIBLE_FROM_RELATION)) |vf| {
            var q = world.query(null, vf, r.to_int());
            while (q.next()) |fact| scope.add(fact.subject, actor);
        };
        scope.add_holdings(world, actor);
        scope.expand_held(world, actor);
        return scope;
    }

    fn add_holdings(self: *Scope, world: *const World, actor: EntityId) void {
        for (HOLD_RELATIONS) |relation_name| {
            const relation = world.lookup_relation(relation_name) orelse continue;
            var q = world.query(actor, relation, null);
            while (q.next()) |fact| self.add(EntityId.from_int(fact.object_or_value), actor);
        }
    }

    /// Items on surfaces (`Supports`) or inside open or `Transparent` containers already in scope
    /// (D-260, D-262). Iterates to a fixed point so nested surfaces and boxes reveal contents too.
    fn expand_held(self: *Scope, world: *const World, actor: EntityId) void {
        const contains_rel = world.lookup_relation(CONTAINS_RELATION);
        const supports_rel = world.lookup_relation(SUPPORTS_RELATION);
        if (contains_rel == null and supports_rel == null) return;
        var pass: usize = 0;
        while (pass < 4) : (pass += 1) {
            const before = self.len;
            var i: usize = 0;
            while (i < before) : (i += 1) {
                const box = self.items[i];
                if (contains_rel) |cr| {
                    if (!is_closed(world, box) or is_transparent(world, box)) {
                        var q = world.query(box, cr, null);
                        while (q.next()) |fact| self.add(EntityId.from_int(fact.object_or_value), actor);
                    }
                }
                if (supports_rel) |sr| {
                    var q = world.query(box, sr, null);
                    while (q.next()) |fact| self.add(EntityId.from_int(fact.object_or_value), actor);
                }
            }
            if (self.len == before) break;
        }
    }

    /// True when a prop is no longer where its scene put it: someone holds it, a container
    /// or surface holds it, or it has `At` facts and none names `room`.
    fn moved_away(world: *const World, entity: EntityId, room: EntityId) bool {
        for (HOLD_RELATIONS) |relation_name| {
            const relation = world.lookup_relation(relation_name) orelse continue;
            var held = world.query(null, relation, entity.to_int());
            if (held.next() != null) return true;
        }
        if (world.lookup_relation(CONTAINS_RELATION)) |contains_rel| {
            var boxed = world.query(null, contains_rel, entity.to_int());
            if (boxed.next() != null) return true;
        }
        if (world.lookup_relation(SUPPORTS_RELATION)) |supports_rel| {
            var rested = world.query(null, supports_rel, entity.to_int());
            if (rested.next() != null) return true;
        }
        const at = world.lookup_relation(LOCATION_RELATION) orelse return false;
        var placed = world.query(entity, at, null);
        var elsewhere = false;
        while (placed.next()) |fact| {
            if (fact.object_or_value == room.to_int()) return false;
            elsewhere = true;
        }
        return elsewhere;
    }
};

pub const Resolution = union(enum) {
    none,
    one: EntityId,
    many: struct { items: [MAX_CANDIDATES]EntityId, len: usize },
};

/// Resolves a noun phrase against a scope: no match, one match, or the candidates to ask
/// about (D-057 point 4). No match is ever preferred over another.
pub fn resolve(world: *const World, aliases: []const AliasDecl, scope: *const Scope, phrase: []const []const u8) Resolution {
    var found: [MAX_CANDIDATES]EntityId = undefined;
    var n: usize = 0;
    for (scope.slice()) |entity| {
        if (!matches(world, aliases, entity, phrase)) continue;
        if (n < found.len) found[n] = entity;
        n += 1;
    }
    if (n == 0) return .none;
    if (n == 1) return .{ .one = found[0] };
    return .{ .many = .{ .items = found, .len = @min(n, found.len) } };
}

/// Words that name whoever types the command, in any slot (P74-25, D-378).
pub fn is_self_word(word: []const u8) bool {
    return contains(&.{ "me", "self", "myself", "yourself" }, word);
}

/// True when the word names something: a frame word, a preposition, or a word of an entity in
/// scope. Used to report the first unknown word.
pub fn known_word(world: *const World, aliases: []const AliasDecl, scope: *const Scope, frames: []const Frame, word: []const u8) bool {
    if (is_preposition(word)) return true;
    if (std.mem.eql(u8, word, "it") or std.mem.eql(u8, word, "again") or std.mem.eql(u8, word, "g")) return true;
    if (is_self_word(word)) return true;
    if (is_multi_word(word)) return true;
    for (frames) |f| for (f.slice()) |e| switch (e) {
        .word => |w| if (word_matches_literal(w, word)) return true,
        .thing => {},
    };
    for (scope.slice()) |entity| {
        const one = [_][]const u8{word};
        if (matches(world, aliases, entity, &one)) return true;
    }
    return false;
}

/// Frames in match order: the script's first, in declaration order, then the engine defaults.
pub const FrameList = struct {
    items: [MAX_FRAMES]Frame = undefined,
    len: usize = 0,

    pub fn build(script: []const CommandDecl) FrameList {
        var list = FrameList{};
        for (script) |decl| {
            // The engine's frames always keep their room at the end.
            if (list.len == limits.cap_of(.commands)) break;
            // Compiled and loaded commands were validated; a frame that still fails is skipped
            // rather than aborting every typed line.
            list.items[list.len] = decl.frame() catch continue;
            list.len += 1;
        }
        for (DEFAULT_FRAMES) |d| {
            if (list.len == MAX_FRAMES) break;
            list.items[list.len] = parse_frame(d.cue, d.text) catch unreachable;
            list.len += 1;
        }
        return list;
    }

    pub fn slice(self: *const FrameList) []const Frame {
        return self.items[0..self.len];
    }
};

/// Room for every phrase a script may declare under `limit commands` and the engine's own
/// frames, so neither is ever dropped (P49-05, D-210). The compiler refuses a script past its
/// limit and the package loader holds the count to the cap, so `build` never runs out.
pub const MAX_FRAMES: usize = limits.cap_of(.commands) + DEFAULT_FRAMES.len;

/// A frame matched against words: the noun phrase each slot captured.
pub const Match = struct {
    frame: *const Frame,
    phrases: [MAX_SLOTS][]const []const u8 = .{ &.{}, &.{} },
    slots: usize = 0,
};

/// Matches words against one frame. A word element must equal the next word; a slot takes
/// every word up to the frame's next literal word (or the end) and must take at least one.
pub fn match_frame(frame: *const Frame, words: []const []const u8) ?Match {
    return match_elements(frame, frame.slice(), words);
}

/// Matches an incomplete trailing-slot frame against `words` (P56-05, D-265), e.g. `"open"` for
/// `"open <thing>"` or `"put key in"` for `"put <thing> in <thing>"`.
fn match_incomplete_frame(frame: *const Frame, words: []const []const u8) ?Match {
    const elements = frame.slice();
    if (elements.len < 2 or elements[elements.len - 1] != .thing) return null;
    return match_elements(frame, elements[0 .. elements.len - 1], words);
}

fn match_elements(frame: *const Frame, elements: []const Element, words: []const []const u8) ?Match {
    var m = Match{ .frame = frame };
    var w: usize = 0;
    for (elements, 0..) |element, e| {
        switch (element) {
            .word => |lit| {
                if (w >= words.len or !word_matches_literal(lit, words[w])) return null;
                w += 1;
            },
            .thing => {
                // The next literal word bounds this slot; a trailing slot runs to the end.
                const stop: ?[]const u8 = if (e + 1 < elements.len) elements[e + 1].word else null;
                const start = w;
                while (w < words.len) : (w += 1) {
                    if (stop) |st| if (word_matches_literal(st, words[w])) break;
                }
                if (w == start) return null;
                if (stop != null and w == words.len) return null;
                m.phrases[m.slots] = words[start..w];
                m.slots += 1;
            },
        }
    }
    if (w != words.len) return null;
    return m;
}

pub const MAX_COMPLETIONS: usize = 96;
pub const MAX_COMPLETION_LEN: usize = 24;

/// Words the command bar may complete (D-057 point 6): every frame word and every name or
/// alias word of an entity in scope. Stored by value, so a window can keep a copy.
pub const WordList = struct {
    buf: [MAX_COMPLETIONS][MAX_COMPLETION_LEN]u8 = undefined,
    lens: [MAX_COMPLETIONS]u8 = undefined,
    len: usize = 0,

    pub fn word(self: *const WordList, i: usize) []const u8 {
        return self.buf[i][0..self.lens[i]];
    }

    pub fn add(self: *WordList, w: []const u8) void {
        if (w.len == 0 or w.len > MAX_COMPLETION_LEN or self.len == MAX_COMPLETIONS) return;
        for (0..self.len) |i| if (std.mem.eql(u8, self.word(i), w)) return;
        @memcpy(self.buf[self.len][0..w.len], w);
        self.lens[self.len] = @intCast(w.len);
        self.len += 1;
    }

    /// Completes the last word of `input` in place: a unique match is finished and followed by
    /// a space; several matches extend to their common prefix. Returns the new length.
    pub fn complete(self: *const WordList, input: []u8, len: usize) usize {
        var start = len;
        while (start > 0 and input[start - 1] != ' ') start -= 1;
        const prefix = input[start..len];
        if (prefix.len == 0) return len;
        var common: ?[]const u8 = null;
        var count: usize = 0;
        for (0..self.len) |i| {
            const w = self.word(i);
            if (w.len < prefix.len or !std.ascii.eqlIgnoreCase(w[0..prefix.len], prefix)) continue;
            count += 1;
            if (common) |c| {
                var n: usize = 0;
                while (n < c.len and n < w.len and c[n] == w[n]) n += 1;
                common = c[0..n];
            } else common = w;
        }
        const fill = common orelse return len;
        var out_len = start;
        for (fill) |ch| {
            if (out_len == input.len) return out_len;
            input[out_len] = ch;
            out_len += 1;
        }
        if (count == 1 and out_len < input.len) {
            input[out_len] = ' ';
            out_len += 1;
        }
        return @max(out_len, len);
    }
};

pub fn completion_words(world: *const World, aliases: []const AliasDecl, frames: []const Frame, scope: *const Scope, out: *WordList) void {
    out.len = 0;
    for (frames) |f| for (f.slice()) |e| switch (e) {
        .word => |w| out.add(w),
        .thing => {},
    };
    for (scope.slice()) |entity| {
        const words = NameWords.of(world.get_entity_name(entity) orelse continue);
        for (0..words.len) |i| out.add(words.word(i));
        for (aliases) |alias| {
            if (alias.entity != entity) continue;
            for (alias.phrases) |phrase| {
                var it = std.mem.tokenizeScalar(u8, phrase, ' ');
                while (it.next()) |w| out.add(w);
            }
        }
    }
}

/// A resolved typed command: a cue and its targets. Multi-object clauses place additional
/// direct objects in `extra[0..extra_len]` while preserving `a` and `b` for single-object callers.
pub const Command = struct {
    cue: []const u8,
    a: ?EntityId = null,
    b: ?EntityId = null,
    extra: [MAX_MULTI]EntityId = undefined,
    extra_len: usize = 0,
    inferred: bool = false,

    pub fn target_count(self: *const Command) usize {
        if (self.a == null) return 0;
        return 1 + self.extra_len;
    }

    pub fn target_at(self: *const Command, idx: usize) ?EntityId {
        if (idx == 0) return self.a;
        const k = idx - 1;
        if (k < self.extra_len) return self.extra[k];
        return null;
    }
};

pub const OrphanPrompt = struct {
    verb_buf: [32]u8 = undefined,
    verb_len: u8 = 0,
    prep_buf: [16]u8 = undefined,
    prep_len: u8 = 0,
    target: ?EntityId = null,
};

/// What a typed line produced (D-057 point 4). `ambiguous` and `orphan` keep open state in
/// `Interpreter` so the next line can answer the question with a bare noun.
pub const Outcome = union(enum) {
    empty,
    unknown_word: []const u8,
    not_understood,
    not_here,
    nothing_to_repeat,
    too_many_objects,
    nothing_to_do,
    orphan: OrphanPrompt,
    ambiguous: struct { items: [MAX_CANDIDATES]EntityId, len: usize },
    command: Command,

    /// The reply a player sees, or null when the command goes on to its cue.
    pub fn message(self: Outcome, world: *const World, buf: []u8) ?[]const u8 {
        // Every reply is a phrase a game may replace (P48-09, D-179); the English defaults are
        // the sentences this function wrote before.
        return switch (self) {
            .empty, .command => null,
            .unknown_word => |word| phrase_mod.render(world, .unknown_word, &.{.{ .slot = "word", .value = word }}, buf) catch null,
            .not_understood => phrase_mod.render(world, .not_understood, &.{}, buf) catch null,
            .not_here => phrase_mod.render(world, .not_here, &.{}, buf) catch null,
            .nothing_to_repeat => "Nothing to repeat.",
            .too_many_objects => "You can't use multiple objects with that verb.",
            .nothing_to_do => "There is nothing to do that with.",
            .orphan => |p| blk: {
                var w: std.Io.Writer = .fixed(buf);
                const verb = p.verb_buf[0..p.verb_len];
                if (p.target) |entity| {
                    var name_buf: [64]u8 = undefined;
                    const name = if (world.display_text(entity)) |text| text else spoken_name(world, entity, &name_buf);
                    const prep = p.prep_buf[0..p.prep_len];
                    w.print("What do you want to {s} the {s} {s}?", .{ verb, name, prep }) catch break :blk null;
                } else {
                    w.print("What do you want to {s}?", .{verb}) catch break :blk null;
                }
                break :blk w.buffered();
            },
            .ambiguous => |amb| blk: {
                // The list is built from the per-item and joining phrases, so a translation
                // controls every word of it.
                var list_buf: [256]u8 = undefined;
                var list: std.Io.Writer = .fixed(&list_buf);
                for (amb.items[0..amb.len], 0..) |entity, i| {
                    if (i > 0) list.writeAll(phrase_mod.text(world, if (i + 1 == amb.len) .choice_join_last else .choice_join)) catch {};
                    var name_buf: [64]u8 = undefined;
                    const name = if (world.display_text(entity)) |text| text else spoken_name(world, entity, &name_buf);
                    var item_buf: [96]u8 = undefined;
                    list.writeAll(phrase_mod.render(world, .choice_item, &.{.{ .slot = "thing", .value = name }}, &item_buf) catch name) catch {};
                }
                break :blk phrase_mod.render(world, .which_do_you_mean, &.{.{ .slot = "choices", .value = list.buffered() }}, buf) catch null;
            },
        };
    }
};

/// An entity's name as the words a player types: `BrassKey` reads "brass key".
fn spoken_name(world: *const World, entity: EntityId, buf: []u8) []const u8 {
    var w: std.Io.Writer = .fixed(buf);
    const words = NameWords.of(world.get_entity_name(entity) orelse "thing");
    for (0..words.len) |k| {
        if (k > 0) w.writeByte(' ') catch {};
        w.writeAll(words.word(k)) catch {};
    }
    return w.buffered();
}

/// Turns typed lines into commands, remembering one open "which do you mean" question,
/// the last pronoun target (`it`), and the last resolved line (`again`/`g`).
pub const Interpreter = struct {
    /// The last line's words; `unknown_word` outcomes point here.
    words: Words = .{},
    answered_cue: [64]u8 = undefined,
    pending: ?Pending = null,
    last_target: ?EntityId = null,
    last_input: [MAX_INPUT]u8 = undefined,
    last_input_len: usize = 0,
    known_holdings: [MAX_SCOPE]EntityId = undefined,
    known_holdings_len: usize = 0,
    holdings_initialized: bool = false,

    pub fn set_pronoun(self: *Interpreter, entity: EntityId) void {
        self.last_target = entity;
    }

    /// Syncs held entities (`Carries` / `InInventory`) and updates `last_target` (`it`)
    /// whenever a scripted event or room action grants a new item to `actor` (`P57-04`, `D-269`).
    pub fn sync_holdings(self: *Interpreter, world: *const World, actor: EntityId) void {
        if (actor == .none) return;
        var current: [MAX_SCOPE]EntityId = undefined;
        var count: usize = 0;
        for (HOLD_RELATIONS) |rel_name| {
            const rel = world.lookup_relation(rel_name) orelse continue;
            var q = world.query(actor, rel, null);
            while (q.next()) |fact| {
                const item = EntityId.from_int(fact.object_or_value);
                if (item == .none) continue;
                var dup = false;
                for (current[0..count]) |prev| if (prev == item) {
                    dup = true;
                    break;
                };
                if (!dup and count < current.len) {
                    current[count] = item;
                    count += 1;
                }
            }
        }
        if (self.holdings_initialized) {
            for (current[0..count]) |item| {
                var existed = false;
                for (self.known_holdings[0..self.known_holdings_len]) |prev| if (prev == item) {
                    existed = true;
                    break;
                };
                if (!existed) self.last_target = item;
            }
        } else {
            self.holdings_initialized = true;
        }
        @memcpy(self.known_holdings[0..count], current[0..count]);
        self.known_holdings_len = count;
    }

    /// An open "which do you mean" question: the command so far and the slot it is missing.
    const Pending = struct {
        cue_buf: [64]u8 = undefined,
        cue_len: usize,
        resolved: [MAX_SLOTS]?EntityId,
        open_slot: usize,
        slots: usize,
        candidates: [MAX_CANDIDATES]EntityId,
        candidate_count: usize,
    };

    /// Interprets one line. A line matching no frame while a question is open is taken as
    /// the answer, a noun naming one of the candidates; any other line drops the question.
    pub fn interpret(self: *Interpreter, world: *const World, aliases: []const AliasDecl, frames: []const Frame, scope: *const Scope, input: []const u8) Outcome {
        return self.interpret_inner(world, aliases, frames, scope, input, true);
    }

    fn interpret_inner(self: *Interpreter, world: *const World, aliases: []const AliasDecl, frames: []const Frame, scope: *const Scope, input: []const u8, allow_replay: bool) Outcome {
        tokenize(input, &self.words) catch return .not_understood;
        const words = self.words.slice();
        if (words.len == 0) return .empty;

        var matched: ?Match = null;
        for (frames) |*f| {
            if (match_frame(f, words)) |m| {
                matched = m;
                break;
            }
        }

        if (matched == null) {
            if (self.pending) |*p| {
                if (p.candidate_count > 0) {
                    // No actor: "me" does not answer which key was meant.
                    var narrowed = Scope{};
                    for (p.candidates[0..p.candidate_count]) |c| narrowed.add(c, .none);
                    switch (self.resolve_phrase(world, aliases, &narrowed, words)) {
                        .one => |entity| {
                            p.resolved[p.open_slot] = entity;
                            const command = Command{ .cue = "", .a = p.resolved[0], .b = if (p.slots > 1) p.resolved[1] else null };
                            const out = self.finish(command);
                            self.record_target(out.command, scope.actor);
                            return out;
                        },
                        else => {},
                    }
                } else {
                    switch (self.resolve_phrase(world, aliases, scope, words)) {
                        .one => |entity| {
                            p.resolved[p.open_slot] = entity;
                            const command = Command{ .cue = "", .a = p.resolved[0], .b = if (p.slots > 1) p.resolved[1] else null };
                            const out = self.finish(command);
                            self.record_target(out.command, scope.actor);
                            return out;
                        },
                        .many => |amb| {
                            p.candidates = amb.items;
                            p.candidate_count = amb.len;
                            return .{ .ambiguous = .{ .items = amb.items, .len = amb.len } };
                        },
                        .none => {},
                    }
                }
            }
            self.pending = null;
            if (allow_replay and words.len == 1 and (std.mem.eql(u8, words[0], "again") or std.mem.eql(u8, words[0], "g"))) {
                if (self.last_input_len == 0) return .nothing_to_repeat;
                var prev: [MAX_INPUT]u8 = undefined;
                const n = self.last_input_len;
                @memcpy(prev[0..n], self.last_input[0..n]);
                return self.interpret_inner(world, aliases, frames, scope, prev[0..n], false);
            }
            if (self.try_incomplete(world, aliases, frames, scope, words, input, allow_replay)) |out| {
                return out;
            }
            for (words) |word| if (!known_word(world, aliases, scope, frames, word)) return .{ .unknown_word = word };
            return .not_understood;
        }

        self.pending = null;
        const m = matched.?;
        if (m.slots > 1) for (1..m.slots) |s| {
            if (has_multi_syntax(m.phrases[s])) return .too_many_objects;
        };
        if (m.slots >= 1 and has_multi_syntax(m.phrases[0])) {
            if (!is_multi_cue(m.frame.cue)) return .too_many_objects;
            var second: ?EntityId = null;
            if (m.slots == 2) {
                switch (self.resolve_phrase(world, aliases, scope, m.phrases[1])) {
                    .one => |entity| second = entity,
                    .none => {
                        for (m.phrases[1]) |word| if (!known_word(world, aliases, scope, frames, word)) return .{ .unknown_word = word };
                        return .not_here;
                    },
                    .many => return .too_many_objects,
                }
            }
            const out = self.resolve_multi_clause(world, aliases, frames, scope, m.frame.cue, m.phrases[0], second);
            switch (out) {
                .command => |cmd| {
                    if (cmd.extra_len == 0) self.record_target(cmd, scope.actor);
                    if (allow_replay and input.len <= MAX_INPUT) {
                        @memcpy(self.last_input[0..input.len], input);
                        self.last_input_len = input.len;
                    }
                },
                else => {},
            }
            return out;
        }
        var resolved: [MAX_SLOTS]?EntityId = .{ null, null };
        for (0..m.slots) |i| {
            switch (self.resolve_phrase(world, aliases, scope, m.phrases[i])) {
                .one => |entity| resolved[i] = entity,
                .none => {
                    // Check whether a trailing preposition (e.g. `look at`, `take fuse from`,
                    // `use key on`) was swallowed by a 1-slot frame and actually prompts an orphan.
                    if (self.try_incomplete(world, aliases, frames, scope, words, input, allow_replay)) |out| {
                        return out;
                    }
                    for (m.phrases[i]) |word| if (!known_word(world, aliases, scope, frames, word)) return .{ .unknown_word = word };
                    return .not_here;
                },
                .many => |amb| {
                    var p = Pending{
                        .cue_len = @min(m.frame.cue.len, 64),
                        .resolved = resolved,
                        .open_slot = i,
                        .slots = m.slots,
                        .candidates = amb.items,
                        .candidate_count = amb.len,
                    };
                    @memcpy(p.cue_buf[0..p.cue_len], m.frame.cue[0..p.cue_len]);
                    // Later slots are resolved now so the answer completes the command.
                    var later = i + 1;
                    while (later < m.slots) : (later += 1) {
                        switch (self.resolve_phrase(world, aliases, scope, m.phrases[later])) {
                            .one => |entity| p.resolved[later] = entity,
                            else => return .not_understood,
                        }
                    }
                    self.pending = p;
                    return .{ .ambiguous = .{ .items = amb.items, .len = amb.len } };
                },
            }
        }
        const cmd = Command{ .cue = m.frame.cue, .a = resolved[0], .b = resolved[1] };
        self.record_target(cmd, scope.actor);
        if (allow_replay and input.len <= MAX_INPUT) {
            @memcpy(self.last_input[0..input.len], input);
            self.last_input_len = input.len;
        }
        return .{ .command = cmd };
    }

    fn resolve_multi_clause(
        self: *const Interpreter,
        world: *const World,
        aliases: []const AliasDecl,
        frames: []const Frame,
        scope: *const Scope,
        cue: []const u8,
        phrase: []const []const u8,
        second: ?EntityId,
    ) Outcome {
        var split_idx: ?usize = null;
        for (phrase, 0..) |w, idx| {
            if (std.mem.eql(u8, w, "but") or std.mem.eql(u8, w, "except")) {
                split_idx = idx;
                break;
            }
        }
        const inc = if (split_idx) |idx| phrase[0..idx] else phrase;
        const exc: ?[]const []const u8 = if (split_idx) |idx| phrase[idx + 1 ..] else null;
        if (inc.len == 0) return .not_understood;
        if (exc) |e| if (e.len == 0) return .not_understood;

        var targets: [MAX_MULTI + 1]EntityId = undefined;
        var count: usize = 0;

        if (inc.len == 1 and (std.mem.eql(u8, inc[0], "all") or std.mem.eql(u8, inc[0], "everything"))) {
            for (scope.slice()) |entity| {
                if (!eligible_for_all(world, scope.actor, scope.room, cue, entity, second)) continue;
                add_unique_entity(&targets, &count, entity);
            }
        } else {
            var pos: usize = 0;
            while (pos < inc.len) {
                var end = pos;
                while (end < inc.len and !is_conjunction(inc[end])) : (end += 1) {}
                const sub = inc[pos..end];
                if (sub.len > 0) {
                    if (sub.len == 1 and (std.mem.eql(u8, sub[0], "all") or std.mem.eql(u8, sub[0], "everything"))) {
                        for (scope.slice()) |entity| {
                            if (!eligible_for_all(world, scope.actor, scope.room, cue, entity, second)) continue;
                            add_unique_entity(&targets, &count, entity);
                        }
                    } else switch (self.resolve_phrase(world, aliases, scope, sub)) {
                        .one => |entity| add_unique_entity(&targets, &count, entity),
                        .none => {
                            for (sub) |w| if (!known_word(world, aliases, scope, frames, w)) return .{ .unknown_word = w };
                            return .not_here;
                        },
                        .many => return .too_many_objects,
                    }
                }
                pos = end + 1;
            }
        }

        if (exc) |excl| {
            var pos: usize = 0;
            var any_excl = false;
            while (pos < excl.len) {
                var end = pos;
                while (end < excl.len and !is_conjunction(excl[end])) : (end += 1) {}
                const sub = excl[pos..end];
                if (sub.len > 0) {
                    any_excl = true;
                    switch (self.resolve_phrase(world, aliases, scope, sub)) {
                        .one => |entity| remove_entity(&targets, &count, entity),
                        .none => {
                            for (sub) |w| if (!known_word(world, aliases, scope, frames, w)) return .{ .unknown_word = w };
                            return .not_here;
                        },
                        .many => return .too_many_objects,
                    }
                }
                pos = end + 1;
            }
            if (!any_excl) return .not_understood;
        }

        if (count == 0) return .nothing_to_do;
        var cmd = Command{ .cue = cue, .a = targets[0], .b = second };
        for (targets[1..count], 0..) |e, k| cmd.extra[k] = e;
        cmd.extra_len = count - 1;
        return .{ .command = cmd };
    }

    fn resolve_phrase(self: *const Interpreter, world: *const World, aliases: []const AliasDecl, scope: *const Scope, phrase: []const []const u8) Resolution {
        if (phrase.len == 1 and std.mem.eql(u8, phrase[0], "it")) {
            if (self.last_target) |target| {
                if (scope.contains(target)) return .{ .one = target };
            }
            return .none;
        }
        const found = resolve(world, aliases, scope, phrase);
        // A thing or an alias in scope that answers to the word wins (D-378).
        if (found == .none and phrase.len == 1 and scope.actor != .none and is_self_word(phrase[0])) return .{ .one = scope.actor };
        return found;
    }

    fn record_target(self: *Interpreter, cmd: Command, actor: EntityId) void {
        const target = cmd.a orelse return;
        // "it" stays the last thing named, never the player (D-378).
        if (target == actor) return;
        if (std.mem.eql(u8, cmd.cue, "WalksTo") or
            std.mem.eql(u8, cmd.cue, "Surveys") or
            std.mem.eql(u8, cmd.cue, "Inventory") or
            std.mem.eql(u8, cmd.cue, "Appeals") or
            std.mem.eql(u8, cmd.cue, "NotHere")) return;
        self.last_target = target;
    }

    /// Completes a command from the open question and closes it. The cue is copied to
    /// `answered_cue`, which the returned command borrows until the next line.
    fn finish(self: *Interpreter, command: Command) Outcome {
        const p = self.pending.?;
        self.pending = null;
        @memcpy(self.answered_cue[0..p.cue_len], p.cue_buf[0..p.cue_len]);
        var c = command;
        c.cue = self.answered_cue[0..p.cue_len];
        return .{ .command = c };
    }

    fn try_incomplete(
        self: *Interpreter,
        world: *const World,
        aliases: []const AliasDecl,
        frames: []const Frame,
        scope: *const Scope,
        words: []const []const u8,
        input: []const u8,
        allow_replay: bool,
    ) ?Outcome {
        for (frames) |*f| {
            const inc = match_incomplete_frame(f, words) orelse continue;
            if (inc.slots == 0) {
                if (gwim_candidate(world, scope, f.cue)) |target| {
                    const cmd = Command{ .cue = f.cue, .a = target, .inferred = true };
                    self.record_target(cmd, scope.actor);
                    if (allow_replay and input.len <= MAX_INPUT) {
                        @memcpy(self.last_input[0..input.len], input);
                        self.last_input_len = input.len;
                    }
                    return .{ .command = cmd };
                }
                var p = Pending{
                    .cue_len = @min(f.cue.len, 64),
                    .resolved = .{ null, null },
                    .open_slot = 0,
                    .slots = 1,
                    .candidates = undefined,
                    .candidate_count = 0,
                };
                @memcpy(p.cue_buf[0..p.cue_len], f.cue[0..p.cue_len]);
                self.pending = p;
                return .{ .orphan = build_orphan(words, null) };
            }
            if (inc.slots == 1) {
                switch (self.resolve_phrase(world, aliases, scope, inc.phrases[0])) {
                    .one => |entity| {
                        var p = Pending{
                            .cue_len = @min(f.cue.len, 64),
                            .resolved = .{ entity, null },
                            .open_slot = 1,
                            .slots = 2,
                            .candidates = undefined,
                            .candidate_count = 0,
                        };
                        @memcpy(p.cue_buf[0..p.cue_len], f.cue[0..p.cue_len]);
                        self.pending = p;
                        return .{ .orphan = build_orphan(words, entity) };
                    },
                    .none => {
                        for (inc.phrases[0]) |w| if (!known_word(world, aliases, scope, frames, w)) return .{ .unknown_word = w };
                        return .not_here;
                    },
                    .many => return null,
                }
            }
        }
        return null;
    }
};

fn expand_prompt_word(w: []const u8) []const u8 {
    if (std.mem.eql(u8, w, "l")) return "look";
    if (std.mem.eql(u8, w, "x")) return "examine";
    return w;
}

fn build_orphan(words: []const []const u8, target: ?EntityId) OrphanPrompt {
    var out = OrphanPrompt{ .target = target };
    if (target == null) {
        var w: std.Io.Writer = .fixed(&out.verb_buf);
        for (words, 0..) |tok, i| {
            if (i > 0) w.writeByte(' ') catch break;
            w.writeAll(expand_prompt_word(tok)) catch break;
        }
        out.verb_len = @intCast(w.end);
    } else if (words.len >= 3) {
        const verb = expand_prompt_word(words[0]);
        const vn = @min(verb.len, out.verb_buf.len);
        @memcpy(out.verb_buf[0..vn], verb[0..vn]);
        out.verb_len = @intCast(vn);
        const prep = words[words.len - 1];
        const pn = @min(prep.len, out.prep_buf.len);
        @memcpy(out.prep_buf[0..pn], prep[0..pn]);
        out.prep_len = @intCast(pn);
    }
    return out;
}

fn gwim_candidate(world: *const World, scope: *const Scope, cue: []const u8) ?EntityId {
    var found: ?EntityId = null;
    var count: usize = 0;
    for (scope.slice()) |entity| {
        if (!gwim_matches(world, scope.actor, scope.room, cue, entity)) continue;
        found = entity;
        count += 1;
        if (count > 1) return null;
    }
    return if (count == 1) found else null;
}

fn gwim_matches(world: *const World, actor: EntityId, room: EntityId, cue: []const u8, entity: EntityId) bool {
    const openable = has_trait(world, entity, OPENABLE_RELATION) or
        has_trait(world, entity, CLOSED_RELATION) or
        has_trait(world, entity, LOCKED_RELATION);
    if (std.mem.eql(u8, cue, "Opens")) return openable and is_closed(world, entity);
    if (std.mem.eql(u8, cue, "Closes")) return openable and !is_closed(world, entity);
    if (std.mem.eql(u8, cue, "Takes")) return eligible_for_all(world, actor, room, "Takes", entity, null);
    if (std.mem.eql(u8, cue, "Drops")) return eligible_for_all(world, actor, room, "Drops", entity, null);
    if (std.mem.eql(u8, cue, "Wears")) return held_by_actor(world, actor, entity) and has_trait(world, entity, WEARABLE_RELATION) and !is_worn_by_actor(world, actor, entity);
    if (std.mem.eql(u8, cue, "Removes")) return is_worn_by_actor(world, actor, entity);
    if (std.mem.eql(u8, cue, "SwitchesOn")) return has_trait(world, entity, SWITCHABLE_RELATION) and !has_trait(world, entity, ON_RELATION);
    if (std.mem.eql(u8, cue, "SwitchesOff")) return has_trait(world, entity, SWITCHABLE_RELATION) and has_trait(world, entity, ON_RELATION);
    return false;
}

fn is_multi_word(word: []const u8) bool {
    const words = [_][]const u8{ "all", "everything", "and", ",", "but", "except" };
    for (words) |w| if (std.mem.eql(u8, word, w)) return true;
    return false;
}

fn is_conjunction(word: []const u8) bool {
    return std.mem.eql(u8, word, "and") or std.mem.eql(u8, word, ",");
}

fn has_multi_syntax(phrase: []const []const u8) bool {
    for (phrase) |w| if (is_multi_word(w)) return true;
    return false;
}

fn is_multi_cue(cue: []const u8) bool {
    const cues = [_][]const u8{ "Takes", "TakesFrom", "Drops", "PutsIn", "PutsOn" };
    for (cues) |c| if (std.mem.eql(u8, cue, c)) return true;
    return false;
}

fn add_unique_entity(buf: *[MAX_MULTI + 1]EntityId, count: *usize, entity: EntityId) void {
    for (buf[0..count.*]) |e| if (e == entity) return;
    if (count.* >= buf.len) return;
    buf[count.*] = entity;
    count.* += 1;
}

fn remove_entity(buf: *[MAX_MULTI + 1]EntityId, count: *usize, entity: EntityId) void {
    var i: usize = 0;
    while (i < count.*) {
        if (buf[i] == entity) {
            var j = i;
            while (j + 1 < count.*) : (j += 1) buf[j] = buf[j + 1];
            count.* -= 1;
        } else {
            i += 1;
        }
    }
}

fn held_by_actor(world: *const World, actor: EntityId, entity: EntityId) bool {
    if (actor == .none) return false;
    for (HOLD_RELATIONS) |rel_name| {
        const rel = world.lookup_relation(rel_name) orelse continue;
        if (world.has_fact(actor, rel, entity.to_int())) return true;
    }
    return false;
}

fn held_by_anyone_rel(world: *const World, entity: EntityId) bool {
    for (HOLD_RELATIONS) |rel_name| {
        const rel = world.lookup_relation(rel_name) orelse continue;
        var q = world.query(null, rel, entity.to_int());
        if (q.next() != null) return true;
    }
    return false;
}

fn is_worn_by_actor(world: *const World, actor: EntityId, entity: EntityId) bool {
    if (actor == .none) return false;
    const rel = world.lookup_relation(WORN_RELATION) orelse return false;
    var q = world.query(actor, rel, entity.to_int());
    return q.next() != null;
}

fn holder_subject(world: *const World, rel_name: []const u8, entity: EntityId) ?EntityId {
    const rel = world.lookup_relation(rel_name) orelse return null;
    var q = world.query(null, rel, entity.to_int());
    if (q.next()) |f| return f.subject;
    return null;
}

fn has_rel_object(world: *const World, box: EntityId, rel_name: []const u8, entity: EntityId) bool {
    const rel = world.lookup_relation(rel_name) orelse return false;
    return world.has_fact(box, rel, entity.to_int());
}

fn inside_closed_container(world: *const World, item: EntityId) bool {
    var cur = item;
    var hop: usize = 0;
    while (hop < 4) : (hop += 1) {
        if (holder_subject(world, CONTAINS_RELATION, cur)) |box| {
            if (is_closed(world, box)) return true;
            cur = box;
            continue;
        }
        cur = holder_subject(world, SUPPORTS_RELATION, cur) orelse break;
    }
    return false;
}

fn is_entity_identifier(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isAlphabetic(name[0])) return false;
    for (name[1..]) |ch| {
        if (!std.ascii.isAlphanumeric(ch) and ch != '_') return false;
    }
    return true;
}

fn entity_in_world(world: *const World, spatial: ?*const SpatialSystem, aliases: []const AliasDecl, entity: EntityId) bool {
    if (spatial) |sp| {
        if (sp.agents.contains(entity)) return true;
        for (sp.hotspots.items) |hs| if (hs.entity == entity) return true;
    }
    for (aliases) |a| if (a.entity == entity) return true;
    var q_sub = world.query(entity, null, null);
    if (q_sub.next() != null) return true;
    var q_obj = world.query(null, null, entity.to_int());
    while (q_obj.next()) |fact| {
        const meta = world.get_relation_meta(fact.relation) orelse continue;
        if (meta.object_kind == .entity or meta.object_kind == .unknown) return true;
    }
    return false;
}

/// Searches world entities outside `scope` when an otherwise-matched frame fails noun resolution
/// (`P57-04`, `D-269`), returning the unique out-of-scope world entity named by the missing slot.
pub fn find_absent_target(
    world: *const World,
    spatial: ?*const SpatialSystem,
    aliases: []const AliasDecl,
    frames: []const Frame,
    scope: *const Scope,
    input: []const u8,
) ?EntityId {
    var words = Words{};
    tokenize(input, &words) catch return null;
    const wslice = words.slice();
    if (wslice.len == 0) return null;

    var matched: ?Match = null;
    for (frames) |*f| {
        if (match_frame(f, wslice)) |m| {
            matched = m;
            break;
        }
    }
    const m = matched orelse return null;
    for (0..m.slots) |slot_idx| {
        const phrase = m.phrases[slot_idx];
        if (resolve(world, aliases, scope, phrase) != .none) continue;
        var found: ?EntityId = null;
        var count: usize = 0;
        for (world.entity_names.items, 0..) |name, idx| {
            const id = EntityId.from_int(@intCast(idx + 1));
            if (id == scope.actor or scope.contains(id)) continue;
            if (!is_entity_identifier(name)) continue;
            if (!entity_in_world(world, spatial, aliases, id)) continue;
            if (!matches(world, aliases, id, phrase)) continue;
            found = id;
            count += 1;
            if (count > 1) return null;
        }
        return if (count == 1) found else null;
    }
    return null;
}

fn eligible_for_all(world: *const World, actor: EntityId, room: EntityId, cue: []const u8, entity: EntityId, second: ?EntityId) bool {
    if (std.mem.eql(u8, cue, "Takes")) {
        if (held_by_anyone_rel(world, entity) or inside_closed_container(world, entity)) return false;
        if (is_distant_at(world, entity, room)) return false;
        return has_trait(world, entity, LOCATION_RELATION) or
            has_trait(world, entity, "Portable") or
            holder_subject(world, CONTAINS_RELATION, entity) != null or
            holder_subject(world, SUPPORTS_RELATION, entity) != null;
    }
    if (std.mem.eql(u8, cue, "TakesFrom")) {
        const box = second orelse return false;
        if (has_rel_object(world, box, CONTAINS_RELATION, entity) and !is_closed(world, box)) return true;
        return has_rel_object(world, box, SUPPORTS_RELATION, entity);
    }
    if (std.mem.eql(u8, cue, "Drops")) {
        return held_by_actor(world, actor, entity) and !is_worn_by_actor(world, actor, entity);
    }
    if (std.mem.eql(u8, cue, "PutsIn") or std.mem.eql(u8, cue, "PutsOn")) {
        if (second) |b| if (entity == b) return false;
        return held_by_actor(world, actor, entity) and !is_worn_by_actor(world, actor, entity);
    }
    return false;
}
const testing = std.testing;

test "P26-01: tokenizer lowercases, drops articles and punctuation, keeps prepositions" {
    var words = Words{};
    try tokenize("> Pour the Grog into a MUG.", &words);
    try testing.expectEqual(@as(usize, 4), words.len);
    const expected = [_][]const u8{ "pour", "grog", "into", "mug" };
    for (expected, words.slice()) |want, got| try testing.expectEqualStrings(want, got);
    try testing.expect(is_preposition(words.items[2]));
    try tokenize("   ", &words);
    try testing.expectEqual(@as(usize, 0), words.len);
    try testing.expectError(Error.TooManyWords, tokenize("b c d e f g h i j k l m n o p q r", &words));
}

test "P26-01: frames parse slots and reject ambiguous or malformed shapes" {
    const pour = try parse_frame("Pours", "pour <thing> into <thing>");
    try testing.expectEqual(@as(usize, 4), pour.len);
    try testing.expectEqual(@as(usize, 2), pour.slots());
    try testing.expectEqualStrings("into", pour.elements[2].word);
    for (DEFAULT_FRAMES) |d| _ = try parse_frame(d.cue, d.text);
    const bad = [_][]const u8{ "", "<thing> on", "give <thing> <thing>", "use <thing> with <thing> on <thing>", "Look at <thing>", "look at the <thing>" };
    for (bad) |text| try testing.expectError(Error.InvalidFrame, parse_frame("LooksAt", text));
}

test "P26-01: entity names split into words at case changes and separators" {
    const cases = [_]struct { name: []const u8, words: []const []const u8 }{
        .{ .name = "ExposureSlip", .words = &.{ "exposure", "slip" } },
        .{ .name = "Great Hall", .words = &.{ "great", "hall" } },
        .{ .name = "cellar_door", .words = &.{ "cellar", "door" } },
        .{ .name = "Room25Key", .words = &.{ "room25", "key" } },
        .{ .name = "Ines", .words = &.{"ines"} },
    };
    for (cases) |c| {
        const got = NameWords.of(c.name);
        try testing.expectEqual(c.words.len, got.len);
        for (c.words, 0..) |want, i| try testing.expectEqualStrings(want, got.word(i));
    }
}

test "P26-01: nouns resolve within scope, through aliases, and report ambiguity" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const room = try world.intern_entity("CommandStudy");
    const elsewhere = try world.intern_entity("CommandCellar");
    const desk_wp = try spatial.graph.add_waypoint(room, 0, 0, "CommandDesk");
    _ = try world.intern_entity("CommandDesk"); // the compiler interns every mark
    const cellar_wp = try spatial.graph.add_waypoint(elsewhere, 0, 0, "CommandCellarFloor");
    const hero = try world.intern_entity("CommandHero");
    const butler = try world.intern_entity("CommandButler");
    const cook = try world.intern_entity("CommandCook");
    const brass = try world.intern_entity("BrassKey");
    const iron = try world.intern_entity("IronKey");
    const lamp = try world.intern_entity("OilLamp");
    try spatial.register_entity(hero, desk_wp, 1);
    try spatial.register_entity(butler, desk_wp, 1);
    try spatial.register_entity(cook, cellar_wp, 1);
    try spatial.add_hotspot(lamp, room, .{ .x = 0, .y = 0 }, 2, "Oil Lamp", "A lamp.");
    const carries = try world.intern_relation("Carries", .set);
    const inventory = try world.intern_relation("InInventory", .set);
    try world.remember(hero, carries, brass.to_int(), 0);
    try world.remember(hero, inventory, iron.to_int(), 0);

    const scope = Scope.gather(&world, &spatial, room, hero);
    try testing.expect(std.mem.indexOfScalar(EntityId, scope.slice(), butler) != null);
    try testing.expect(std.mem.indexOfScalar(EntityId, scope.slice(), cook) == null); // other room
    try testing.expect(std.mem.indexOfScalar(EntityId, scope.slice(), hero) == null); // the actor
    try testing.expect(std.mem.indexOfScalar(EntityId, scope.slice(), world.lookup_entity("CommandDesk").?) != null);

    const alias_phrases = [_][]const u8{"lantern"};
    const aliases = [_]AliasDecl{.{ .entity = lamp, .phrases = &alias_phrases }};
    try (aliases[0]).validate();
    try testing.expectEqual(Resolution{ .one = brass }, resolve(&world, &aliases, &scope, &.{ "brass", "key" }));
    try testing.expectEqual(Resolution{ .one = lamp }, resolve(&world, &aliases, &scope, &.{"lantern"}));
    try testing.expectEqual(Resolution{ .one = lamp }, resolve(&world, &aliases, &scope, &.{ "oil", "lamp" }));
    try testing.expectEqual(Resolution.none, resolve(&world, &aliases, &scope, &.{"cook"}));
    const keys = resolve(&world, &aliases, &scope, &.{"key"});
    try testing.expectEqual(@as(usize, 2), keys.many.len);

    const frames = [_]Frame{try parse_frame("LooksAt", "examine <thing>")};
    try testing.expect(known_word(&world, &aliases, &scope, &frames, "examine"));
    try testing.expect(known_word(&world, &aliases, &scope, &frames, "lantern"));
    try testing.expect(!known_word(&world, &aliases, &scope, &frames, "xyzzy"));
}

test "P49-04: At facts carry a prop between rooms, and a carried prop leaves its room" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const study = try world.intern_entity("DropStudy");
    const cellar = try world.intern_entity("DropCellar");
    _ = try spatial.graph.add_waypoint(study, 0, 0, "DropDesk");
    _ = try spatial.graph.add_waypoint(cellar, 0, 0, "DropFloor");
    const hero = try world.intern_entity("DropHero");
    const lamp = try world.intern_entity("DropLamp");
    const cook = try world.intern_entity("DropCook");
    try spatial.add_hotspot(lamp, study, .{ .x = 0, .y = 0 }, 2, "Lamp", "A lamp.");
    const has = struct {
        fn in(scope: Scope, e: EntityId) bool {
            return std.mem.indexOfScalar(EntityId, scope.slice(), e) != null;
        }
    }.in;
    // Declared in the study, with no facts yet: there, and only there.
    try testing.expect(has(Scope.gather(&world, &spatial, study, hero), lamp));
    try testing.expect(!has(Scope.gather(&world, &spatial, cellar, hero), lamp));

    // Someone else holds it: it is in no room's scope.
    const carries = try world.intern_relation("Carries", .set);
    try world.remember(cook, carries, lamp.to_int(), 0);
    try testing.expect(!has(Scope.gather(&world, &spatial, study, hero), lamp));
    _ = world.forget(cook, carries, lamp.to_int());

    // Dropped in the cellar: in the cellar's scope, not the study's.
    const at = try world.intern_relation("At", .set);
    try world.remember(lamp, at, cellar.to_int(), 0);
    try testing.expect(has(Scope.gather(&world, &spatial, cellar, hero), lamp));
    try testing.expect(!has(Scope.gather(&world, &spatial, study, hero), lamp));
    // Put back where it was declared, it is there again.
    _ = world.forget(lamp, at, cellar.to_int());
    try world.remember(lamp, at, study.to_int(), 0);
    try testing.expect(has(Scope.gather(&world, &spatial, study, hero), lamp));
    try testing.expect(!has(Scope.gather(&world, &spatial, cellar, hero), lamp));
    // Facts alone place a thing without a map, as a host with no spatial system has.
    try testing.expect(has(Scope.gather(&world, null, study, hero), lamp));
}

test "P26-02: frames match slots bounded by their next word" {
    const pour = try parse_frame("Pours", "pour <thing> into <thing>");
    const m = match_frame(&pour, &.{ "pour", "caustic", "grog", "into", "pewter", "mug" }).?;
    try testing.expectEqual(@as(usize, 2), m.slots);
    try testing.expectEqual(@as(usize, 2), m.phrases[0].len);
    try testing.expectEqualStrings("pewter", m.phrases[1][0]);
    try testing.expect(match_frame(&pour, &.{ "pour", "grog" }) == null); // missing "into"
    try testing.expect(match_frame(&pour, &.{ "pour", "into", "mug" }) == null); // empty slot
    const look = try parse_frame("LooksAt", "look at <thing>");
    try testing.expect(match_frame(&look, &.{ "look", "at" }) == null);
    try testing.expect(match_frame(&look, &.{ "look", "lamp" }) == null);
}

test "P26-02: the interpreter resolves commands, asks which, and explains failures" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const room = try world.intern_entity("ParseStudy");
    const desk_wp = try spatial.graph.add_waypoint(room, 0, 0, "ParseDesk");
    _ = try world.intern_entity("ParseDesk");
    const hero = try world.intern_entity("ParseHero");
    const butler = try world.intern_entity("ParseButler");
    const brass = try world.intern_entity("BrassKey");
    const iron = try world.intern_entity("IronKey");
    const lamp = try world.intern_entity("OilLamp");
    try spatial.register_entity(hero, desk_wp, 1);
    try spatial.register_entity(butler, desk_wp, 1);
    try spatial.add_hotspot(lamp, room, .{ .x = 0, .y = 0 }, 2, "Oil Lamp", "A lamp.");
    const carries = try world.intern_relation("Carries", .set);
    try world.remember(hero, carries, brass.to_int(), 0);
    try world.remember(hero, carries, iron.to_int(), 0);
    const scope = Scope.gather(&world, &spatial, room, hero);

    const script = [_]CommandDecl{.{ .cue = "Pours", .text = "pour <thing> into <thing>" }};
    const frames = FrameList.build(&script);
    const lantern = [_][]const u8{"lantern"};
    const aliases = [_]AliasDecl{.{ .entity = lamp, .phrases = &lantern }};
    var interp = Interpreter{};
    var buf: [128]u8 = undefined;

    const look = interp.interpret(&world, &aliases, frames.slice(), &scope, "> Examine the lantern.");
    try testing.expectEqualStrings("LooksAt", look.command.cue);
    try testing.expectEqual(lamp, look.command.a.?);

    const use = interp.interpret(&world, &aliases, frames.slice(), &scope, "use brass key on lamp");
    try testing.expectEqualStrings("Uses", use.command.cue);
    try testing.expectEqual(brass, use.command.a.?);
    try testing.expectEqual(lamp, use.command.b.?);

    const ask = interp.interpret(&world, &aliases, frames.slice(), &scope, "ask butler about iron key");
    try testing.expectEqualStrings("TalksTo", ask.command.cue);
    try testing.expectEqual(iron, ask.command.b.?);

    // A presentation names the evidence first and the person second (P44-03).
    const show = interp.interpret(&world, &aliases, frames.slice(), &scope, "present the brass key to butler");
    try testing.expectEqualStrings("Presents", show.command.cue);
    try testing.expectEqual(brass, show.command.a.?);
    try testing.expectEqual(butler, show.command.b.?);

    // "key" names two things: the interpreter asks, and a bare noun answers.
    const which = interp.interpret(&world, &aliases, frames.slice(), &scope, "use key on lamp");
    try testing.expectEqualStrings("Which do you mean: the brass key or the iron key?", which.message(&world, &buf).?);
    const answered = interp.interpret(&world, &aliases, frames.slice(), &scope, "iron");
    try testing.expectEqualStrings("Uses", answered.command.cue);
    try testing.expectEqual(iron, answered.command.a.?);
    try testing.expectEqual(lamp, answered.command.b.?);
    // The question is closed: the same bare noun now means nothing.
    try testing.expectEqual(Outcome.not_understood, interp.interpret(&world, &aliases, frames.slice(), &scope, "iron"));

    const unknown = interp.interpret(&world, &aliases, frames.slice(), &scope, "examine xyzzy");
    try testing.expectEqualStrings("I don't know the word \"xyzzy\".", unknown.message(&world, &buf).?);
    // A word known only from frames, naming nothing in scope.
    try testing.expectEqual(Outcome.not_here, interp.interpret(&world, &aliases, frames.slice(), &scope, "examine pour"));
    try testing.expectEqual(Outcome.not_understood, interp.interpret(&world, &aliases, frames.slice(), &scope, "lamp examine"));
    try testing.expectEqual(Outcome.empty, interp.interpret(&world, &aliases, frames.slice(), &scope, "  the  "));

    // Script frames are tried first and reach script cues.
    const poured = interp.interpret(&world, &aliases, frames.slice(), &scope, "pour lantern into brass key");
    try testing.expectEqualStrings("Pours", poured.command.cue);

    // Default shorthands match without breaking prepositional forms.
    for ([_][]const u8{ "look at lantern", "look lantern", "l lantern" }) |phrase| {
        const res = interp.interpret(&world, &aliases, frames.slice(), &scope, phrase);
        try testing.expectEqualStrings("LooksAt", res.command.cue);
        try testing.expectEqual(lamp, res.command.a.?);
    }
    const talk_short = interp.interpret(&world, &aliases, frames.slice(), &scope, "talk butler");
    try testing.expectEqualStrings("TalksTo", talk_short.command.cue);
    try testing.expectEqual(butler, talk_short.command.a.?);
}

test "P26-03: completion finishes unique words and extends shared prefixes" {
    var list = WordList{};
    for ([_][]const u8{ "examine", "exposure", "slip", "take", "take" }) |w| list.add(w);
    try testing.expectEqual(@as(usize, 4), list.len);
    var input: [32]u8 = undefined;
    @memcpy(input[0..7], "take sl");
    var n = list.complete(&input, 7);
    try testing.expectEqualStrings("take slip ", input[0..n]);
    @memcpy(input[0..2], "ex");
    n = list.complete(&input, 2);
    try testing.expectEqualStrings("ex", input[0..n]); // examine and exposure share only "ex"
    @memcpy(input[0..3], "exa");
    n = list.complete(&input, 3);
    try testing.expectEqualStrings("examine ", input[0..n]);
    @memcpy(input[0..5], "take ");
    try testing.expectEqual(@as(usize, 5), list.complete(&input, 5)); // nothing to complete
}

test "D-260 containment hides closed items, reveals open and nested items, and default frames parse verbs" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const room = try world.intern_entity("Deck");
    const hero = try world.intern_entity("Hero");
    const locker = try world.intern_entity("SteelLocker");
    const pouch = try world.intern_entity("LeatherPouch");
    const fuse = try world.intern_entity("SpareFuse");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    const contains_rel = try world.intern_relation(CONTAINS_RELATION, .set);
    const closed_rel = try world.intern_relation(CLOSED_RELATION, .set);

    try world.remember(locker, at_rel, room.to_int(), 0);
    try world.remember(locker, contains_rel, pouch.to_int(), 0);
    try world.remember(pouch, contains_rel, fuse.to_int(), 0);
    try world.remember(locker, closed_rel, 1, 0);

    // Closed locker hides both pouch and nested fuse.
    const closed_scope = Scope.gather(&world, null, room, hero);
    try testing.expectEqual(@as(usize, 1), closed_scope.len);
    try testing.expectEqual(locker, closed_scope.items[0]);

    // Opening the locker reveals both open pouch and nested fuse.
    _ = world.forget(locker, closed_rel, 1);
    const open_scope = Scope.gather(&world, null, room, hero);
    try testing.expectEqual(@as(usize, 3), open_scope.len);

    // Default frames cover bare look, open, close, take from, take, and put in.
    const list = FrameList.build(&.{});
    var interp = Interpreter{};
    const r_look = interp.interpret(&world, &.{}, list.slice(), &open_scope, "look");
    try testing.expectEqualStrings("Surveys", r_look.command.cue);
    const r_open = interp.interpret(&world, &.{}, list.slice(), &closed_scope, "open locker");
    try testing.expectEqualStrings("Opens", r_open.command.cue);
    try testing.expectEqual(locker, r_open.command.a.?);
    const r_close = interp.interpret(&world, &.{}, list.slice(), &open_scope, "close locker");
    try testing.expectEqualStrings("Closes", r_close.command.cue);
    try testing.expectEqual(locker, r_close.command.a.?);
    const r_take_from = interp.interpret(&world, &.{}, list.slice(), &open_scope, "take fuse from pouch");
    try testing.expectEqualStrings("TakesFrom", r_take_from.command.cue);
    try testing.expectEqual(fuse, r_take_from.command.a.?);
    try testing.expectEqual(pouch, r_take_from.command.b.?);
    const r_take = interp.interpret(&world, &.{}, list.slice(), &open_scope, "take fuse");
    try testing.expectEqualStrings("Takes", r_take.command.cue);
    try testing.expectEqual(fuse, r_take.command.a.?);
    const r_put = interp.interpret(&world, &.{}, list.slice(), &open_scope, "put fuse in locker");
    try testing.expectEqualStrings("PutsIn", r_put.command.cue);
    try testing.expectEqual(fuse, r_put.command.a.?);
    try testing.expectEqual(locker, r_put.command.b.?);
}

test "P56-01: pronoun it, again/g replay, preposition synonyms, and inventory/drop defaults" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const room = try world.intern_entity("Deck");
    const hero = try world.intern_entity("Hero");
    const locker = try world.intern_entity("SteelLocker");
    const fuse = try world.intern_entity("SpareFuse");
    const desk = try world.intern_entity("OakDesk");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    try world.remember(locker, at_rel, room.to_int(), 0);
    try world.remember(fuse, at_rel, room.to_int(), 0);

    const scope = Scope.gather(&world, null, room, hero);
    var other_scope = Scope{};
    other_scope.add(desk, hero);

    const custom = [_]CommandDecl{
        .{ .cue = "Places", .text = "put <thing> on <thing>" },
    };
    const list = FrameList.build(&custom);
    var interp = Interpreter{};
    var msg_buf: [64]u8 = undefined;

    // 1. Empty again/g reports Nothing to repeat.
    const empty_again = interp.interpret(&world, &.{}, list.slice(), &scope, "again");
    try testing.expectEqualStrings("Nothing to repeat.", empty_again.message(&world, &msg_buf).?);
    try testing.expect(interp.interpret(&world, &.{}, list.slice(), &scope, "g") == .nothing_to_repeat);

    // 2. Pronoun it before any target is not_here (recognized word, not unknown_word).
    try testing.expect(interp.interpret(&world, &.{}, list.slice(), &scope, "take it") == .not_here);

    // 3. Target resolution sets `it`; subsequent commands use `it`; `WalksTo`/`Inventory` preserve `it`.
    const r_open = interp.interpret(&world, &.{}, list.slice(), &scope, "open locker");
    try testing.expectEqualStrings("Opens", r_open.command.cue);
    try testing.expectEqual(locker, r_open.command.a.?);

    const r_look_it = interp.interpret(&world, &.{}, list.slice(), &scope, "look at it");
    try testing.expectEqualStrings("LooksAt", r_look_it.command.cue);
    try testing.expectEqual(locker, r_look_it.command.a.?);

    // Inventory & drop frames match; Inventory does not clobber last_target.
    try testing.expectEqualStrings("Inventory", interp.interpret(&world, &.{}, list.slice(), &scope, "i").command.cue);
    try testing.expectEqualStrings("Inventory", interp.interpret(&world, &.{}, list.slice(), &scope, "inv").command.cue);
    try testing.expectEqualStrings("Inventory", interp.interpret(&world, &.{}, list.slice(), &scope, "inventory").command.cue);

    const r_close_it = interp.interpret(&world, &.{}, list.slice(), &scope, "close it");
    try testing.expectEqualStrings("Closes", r_close_it.command.cue);
    try testing.expectEqual(locker, r_close_it.command.a.?);

    // 4. `again` and `g` replay the last resolved command against current scope.
    const r_g = interp.interpret(&world, &.{}, list.slice(), &scope, "g");
    try testing.expectEqualStrings("Closes", r_g.command.cue);
    try testing.expectEqual(locker, r_g.command.a.?);
    try testing.expect(interp.interpret(&world, &.{}, list.slice(), &other_scope, "again") == .not_here);

    // 5. Drop & Preposition synonyms (`inside`, `onto`, `using`, `toward`).
    const r_drop = interp.interpret(&world, &.{}, list.slice(), &scope, "drop fuse");
    try testing.expectEqualStrings("Drops", r_drop.command.cue);
    try testing.expectEqual(fuse, r_drop.command.a.?);

    const r_inside = interp.interpret(&world, &.{}, list.slice(), &scope, "put fuse inside locker");
    try testing.expectEqualStrings("PutsIn", r_inside.command.cue);
    try testing.expectEqual(fuse, r_inside.command.a.?);
    try testing.expectEqual(locker, r_inside.command.b.?);

    const r_onto = interp.interpret(&world, &.{}, list.slice(), &scope, "put fuse onto locker");
    try testing.expectEqualStrings("Places", r_onto.command.cue);
    try testing.expectEqual(fuse, r_onto.command.a.?);
    try testing.expectEqual(locker, r_onto.command.b.?);

    const r_using = interp.interpret(&world, &.{}, list.slice(), &scope, "use fuse using locker");
    try testing.expectEqualStrings("Uses", r_using.command.cue);
    try testing.expectEqual(fuse, r_using.command.a.?);
    try testing.expectEqual(locker, r_using.command.b.?);

    const r_toward = interp.interpret(&world, &.{}, list.slice(), &scope, "walk toward locker");
    try testing.expectEqualStrings("WalksTo", r_toward.command.cue);
    try testing.expectEqual(locker, r_toward.command.a.?);
}

test "P56-02: Supports, Transparent, Dark/Lit scope gating, and trait default frames" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const room = try world.intern_entity("Cellar");
    const hero = try world.intern_entity("Hero");
    const desk = try world.intern_entity("OakDesk");
    const glass_case = try world.intern_entity("GlassCase");
    const ruby = try world.intern_entity("RedRuby");
    const mug = try world.intern_entity("PewterMug");
    const coat = try world.intern_entity("RainCoat");
    const lamp = try world.intern_entity("BrassLamp");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    const carries_rel = try world.intern_relation(HOLD_RELATIONS[0], .set);
    const contains_rel = try world.intern_relation(CONTAINS_RELATION, .set);
    const closed_rel = try world.intern_relation(CLOSED_RELATION, .set);
    const supports_rel = try world.intern_relation(SUPPORTS_RELATION, .set);
    const transparent_rel = try world.intern_relation(TRANSPARENT_RELATION, .set);
    const dark_rel = try world.intern_relation(DARK_RELATION, .set);
    const lit_rel = try world.intern_relation(LIT_RELATION, .set);

    try world.remember(desk, at_rel, room.to_int(), 0);
    try world.remember(glass_case, at_rel, room.to_int(), 0);
    try world.remember(glass_case, closed_rel, 0, 0);
    try world.remember(glass_case, transparent_rel, 0, 0);
    try world.remember(glass_case, contains_rel, ruby.to_int(), 0);
    try world.remember(desk, supports_rel, mug.to_int(), 0);
    try world.remember(hero, carries_rel, coat.to_int(), 0);
    try world.remember(hero, carries_rel, lamp.to_int(), 0);

    // 1. Lit room: desk (room), glass_case (room), ruby (inside closed Transparent case),
    //    mug (on Supports surface), coat (held), lamp (held) -> 6 items.
    const lit_scope = Scope.gather(&world, null, room, hero);
    try testing.expect(is_room_lit(&world, null, room, hero));
    try testing.expectEqual(@as(usize, 6), lit_scope.len);
    try testing.expect(lit_scope.contains(ruby));
    try testing.expect(lit_scope.contains(mug));

    // 2. Dark unlit room: only carried coat and lamp stay in scope (2 items).
    try world.remember(room, dark_rel, 0, 0);
    try testing.expect(!is_room_lit(&world, null, room, hero));
    const dark_scope = Scope.gather(&world, null, room, hero);
    try testing.expectEqual(@as(usize, 2), dark_scope.len);
    try testing.expect(!dark_scope.contains(ruby));
    try testing.expect(dark_scope.contains(lamp));

    // Lighting carried lamp illuminates the dark room again (all 6 visible).
    try world.remember(lamp, lit_rel, 0, 0);
    try testing.expect(is_room_lit(&world, null, room, hero));
    try testing.expectEqual(@as(usize, 6), Scope.gather(&world, null, room, hero).len);

    // 3. New default frames parse without shadowing `take` or `put on` vs `put x on y`.
    const list = FrameList.build(&.{});
    var interp = Interpreter{};
    try testing.expectEqualStrings("PutsOn", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "put mug on desk").command.cue);
    try testing.expectEqualStrings("Wears", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "put on coat").command.cue);
    try testing.expectEqualStrings("Wears", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "wear coat").command.cue);
    try testing.expectEqualStrings("Removes", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "take off coat").command.cue);
    try testing.expectEqualStrings("Removes", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "remove coat").command.cue);
    try testing.expectEqualStrings("Takes", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "take mug").command.cue);
    try testing.expectEqualStrings("SwitchesOn", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "turn on lamp").command.cue);
    try testing.expectEqualStrings("SwitchesOn", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "switch on lamp").command.cue);
    try testing.expectEqualStrings("SwitchesOff", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "turn off lamp").command.cue);
    try testing.expectEqualStrings("SwitchesOff", interp.interpret(&world, &.{}, list.slice(), &lit_scope, "switch off lamp").command.cue);
}

test "P56-03: multi-object clauses (all, everything, but/except, and/comma chains, worn skip)" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const room = try world.intern_entity("Studio");
    const hero = try world.intern_entity("Hero");
    const crate = try world.intern_entity("SteelCrate");
    const desk = try world.intern_entity("OakDesk");
    const anvil = try world.intern_entity("IronAnvil");
    const key = try world.intern_entity("BrassKey");
    const coin = try world.intern_entity("GoldCoin");
    const gem = try world.intern_entity("BlueGem");
    const coat = try world.intern_entity("WoolCoat");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    const openable_rel = try world.intern_relation(OPENABLE_RELATION, .set);
    const contains_rel = try world.intern_relation(CONTAINS_RELATION, .set);
    const supporter_rel = try world.intern_relation(SUPPORTER_RELATION, .set);
    const supports_rel = try world.intern_relation(SUPPORTS_RELATION, .set);
    const carries_rel = try world.intern_relation(HOLD_RELATIONS[0], .set);
    const worn_rel = try world.intern_relation(WORN_RELATION, .set);

    try world.remember(anvil, at_rel, room.to_int(), 0); // Wait: anvil via Portable omitted? Use Portable vs non-At for fixed scenery
    _ = world.forget(anvil, at_rel, room.to_int());
    try world.remember(crate, openable_rel, 0, 0);
    try world.remember(desk, supporter_rel, 0, 0);
    try world.remember(crate, contains_rel, gem.to_int(), 0);
    try world.remember(desk, supports_rel, key.to_int(), 0);
    try world.remember(coin, at_rel, room.to_int(), 0);
    try world.remember(hero, carries_rel, coat.to_int(), 0);
    try world.remember(hero, worn_rel, coat.to_int(), 0);

    var scope = Scope{ .actor = hero };
    for ([_]EntityId{ crate, desk, anvil, key, coin, gem, coat }) |e| scope.include(e, hero);

    const list = FrameList.build(&.{});
    var interp = Interpreter{};
    var msg_buf: [128]u8 = undefined;

    // 1. `take all` collects coin, key (on desk), and gem (in open crate), skipping fixed scenery and carried coat.
    const r_take_all = interp.interpret(&world, &.{}, list.slice(), &scope, "take all");
    try testing.expectEqualStrings("Takes", r_take_all.command.cue);
    try testing.expectEqual(@as(usize, 3), r_take_all.command.target_count());

    // 2. `take all but coin` excludes coin.
    const r_but = interp.interpret(&world, &.{}, list.slice(), &scope, "take all except coin");
    try testing.expectEqual(@as(usize, 2), r_but.command.target_count());

    // 3. `take gem from crate` vs `take all from crate`.
    const r_from = interp.interpret(&world, &.{}, list.slice(), &scope, "take all from crate");
    try testing.expectEqualStrings("TakesFrom", r_from.command.cue);
    try testing.expectEqual(@as(usize, 1), r_from.command.target_count());
    try testing.expectEqual(gem, r_from.command.a.?);
    try testing.expectEqual(crate, r_from.command.b.?);

    // 4. `take key, coin, and gem` comma + `and` chain.
    const r_chain = interp.interpret(&world, &.{}, list.slice(), &scope, "take key, coin, and gem");
    try testing.expectEqualStrings("Takes", r_chain.command.cue);
    try testing.expectEqual(@as(usize, 3), r_chain.command.target_count());
    try testing.expectEqual(key, r_chain.command.target_at(0).?);
    try testing.expectEqual(coin, r_chain.command.target_at(1).?);
    try testing.expectEqual(gem, r_chain.command.target_at(2).?);

    // 5. `drop all` skips worn `coat` -> `.nothing_to_do` when nothing non-worn carried; adding `coin` drops only `coin`.
    const r_drop_worn = interp.interpret(&world, &.{}, list.slice(), &scope, "drop all");
    try testing.expect(r_drop_worn == .nothing_to_do);
    try testing.expectEqualStrings("There is nothing to do that with.", r_drop_worn.message(&world, &msg_buf).?);

    try world.remember(hero, carries_rel, coin.to_int(), 0);
    const r_drop_one = interp.interpret(&world, &.{}, list.slice(), &scope, "drop everything");
    try testing.expectEqualStrings("Drops", r_drop_one.command.cue);
    try testing.expectEqual(@as(usize, 1), r_drop_one.command.target_count());
    try testing.expectEqual(coin, r_drop_one.command.a.?);

    // 6. `open all` refused cleanly via `.too_many_objects`.
    const r_bad = interp.interpret(&world, &.{}, list.slice(), &scope, "open all");
    try testing.expect(r_bad == .too_many_objects);
    try testing.expectEqualStrings("You can't use multiple objects with that verb.", r_bad.message(&world, &msg_buf).?);
}

test "P56-04: canonical verb synonyms match single and multi-slot frames" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const room = try world.intern_entity("Lab");
    const hero = try world.intern_entity("Hero");
    const crate = try world.intern_entity("SteelCrate");
    const desk = try world.intern_entity("OakDesk");
    const key = try world.intern_entity("BrassKey");
    const coat = try world.intern_entity("WoolCoat");
    const toby = try world.intern_entity("Toby");

    var scope = Scope{ .actor = hero };
    for ([_]EntityId{ crate, desk, key, coat, toby }) |e| scope.include(e, hero);
    _ = room;

    const list = FrameList.build(&.{});
    var interp = Interpreter{};

    try testing.expectEqualStrings("Takes", interp.interpret(&world, &.{}, list.slice(), &scope, "grab key").command.cue);
    try testing.expectEqualStrings("TakesFrom", interp.interpret(&world, &.{}, list.slice(), &scope, "grab key from crate").command.cue);
    try testing.expectEqualStrings("Drops", interp.interpret(&world, &.{}, list.slice(), &scope, "discard key").command.cue);
    try testing.expectEqualStrings("PutsIn", interp.interpret(&world, &.{}, list.slice(), &scope, "insert key inside crate").command.cue);
    try testing.expectEqualStrings("PutsOn", interp.interpret(&world, &.{}, list.slice(), &scope, "place key onto desk").command.cue);
    try testing.expectEqualStrings("PutsOn", interp.interpret(&world, &.{}, list.slice(), &scope, "set key on desk").command.cue);
    try testing.expectEqualStrings("Closes", interp.interpret(&world, &.{}, list.slice(), &scope, "shut crate").command.cue);
    try testing.expectEqualStrings("LooksAt", interp.interpret(&world, &.{}, list.slice(), &scope, "inspect key").command.cue);
    try testing.expectEqualStrings("LooksAt", interp.interpret(&world, &.{}, list.slice(), &scope, "check key").command.cue);
    try testing.expectEqualStrings("TalksTo", interp.interpret(&world, &.{}, list.slice(), &scope, "speak to toby").command.cue);
    try testing.expectEqualStrings("TalksTo", interp.interpret(&world, &.{}, list.slice(), &scope, "speak toby").command.cue);
    try testing.expectEqualStrings("Wears", interp.interpret(&world, &.{}, list.slice(), &scope, "don coat").command.cue);
    try testing.expectEqualStrings("Removes", interp.interpret(&world, &.{}, list.slice(), &scope, "doff coat").command.cue);
}

test "P56-05: GWIM single-candidate inference and orphan prompt merging" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const room = try world.intern_entity("Workshop");
    const hero = try world.intern_entity("Hero");
    const crate = try world.intern_entity("SteelCrate");
    const locker = try world.intern_entity("OakLocker");
    const key = try world.intern_entity("BrassKey");
    const coat = try world.intern_entity("WoolCoat");
    const lamp = try world.intern_entity("BrassLamp");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    const openable_rel = try world.intern_relation(OPENABLE_RELATION, .set);
    const closed_rel = try world.intern_relation(CLOSED_RELATION, .set);
    const wearable_rel = try world.intern_relation(WEARABLE_RELATION, .set);
    const worn_rel = try world.intern_relation(WORN_RELATION, .set);
    const switchable_rel = try world.intern_relation(SWITCHABLE_RELATION, .set);
    const on_rel = try world.intern_relation(ON_RELATION, .set);
    const carries_rel = try world.intern_relation(HOLD_RELATIONS[0], .set);

    try world.remember(crate, openable_rel, 0, 0);
    try world.remember(crate, closed_rel, 0, 0);
    try world.remember(locker, openable_rel, 0, 0);
    try world.remember(key, at_rel, room.to_int(), 0);
    try world.remember(hero, carries_rel, coat.to_int(), 0);
    try world.remember(coat, wearable_rel, 0, 0);
    try world.remember(hero, carries_rel, lamp.to_int(), 0);
    try world.remember(lamp, switchable_rel, 0, 0);

    var scope = Scope{ .actor = hero };
    for ([_]EntityId{ crate, locker, key, coat, lamp }) |e| scope.include(e, hero);

    const list = FrameList.build(&.{});
    var interp = Interpreter{};
    var msg_buf: [128]u8 = undefined;

    // 1. GWIM unique matches across all 8 trait verbs.
    const r_open = interp.interpret(&world, &.{}, list.slice(), &scope, "open");
    try testing.expect(r_open.command.inferred);
    try testing.expectEqualStrings("Opens", r_open.command.cue);
    try testing.expectEqual(crate, r_open.command.a.?);

    const r_close = interp.interpret(&world, &.{}, list.slice(), &scope, "close");
    try testing.expect(r_close.command.inferred);
    try testing.expectEqualStrings("Closes", r_close.command.cue);
    try testing.expectEqual(locker, r_close.command.a.?);

    const r_take = interp.interpret(&world, &.{}, list.slice(), &scope, "grab");
    try testing.expect(r_take.command.inferred);
    try testing.expectEqualStrings("Takes", r_take.command.cue);
    try testing.expectEqual(key, r_take.command.a.?);

    const r_wear = interp.interpret(&world, &.{}, list.slice(), &scope, "wear");
    try testing.expect(r_wear.command.inferred);
    try testing.expectEqualStrings("Wears", r_wear.command.cue);
    try testing.expectEqual(coat, r_wear.command.a.?);

    try world.remember(hero, worn_rel, coat.to_int(), 0);
    const r_remove = interp.interpret(&world, &.{}, list.slice(), &scope, "remove");
    try testing.expect(r_remove.command.inferred);
    try testing.expectEqualStrings("Removes", r_remove.command.cue);
    try testing.expectEqual(coat, r_remove.command.a.?);

    const r_drop = interp.interpret(&world, &.{}, list.slice(), &scope, "drop");
    try testing.expect(r_drop.command.inferred);
    try testing.expectEqualStrings("Drops", r_drop.command.cue);
    try testing.expectEqual(lamp, r_drop.command.a.?); // coat is worn so lamp is unique droppable

    const r_on = interp.interpret(&world, &.{}, list.slice(), &scope, "turn on");
    try testing.expect(r_on.command.inferred);
    try testing.expectEqualStrings("SwitchesOn", r_on.command.cue);
    try testing.expectEqual(lamp, r_on.command.a.?);

    try world.remember(lamp, on_rel, 0, 0);
    const r_off = interp.interpret(&world, &.{}, list.slice(), &scope, "turn off");
    try testing.expect(r_off.command.inferred);
    try testing.expectEqualStrings("SwitchesOff", r_off.command.cue);
    try testing.expectEqual(lamp, r_off.command.a.?);

    // 2. Two closed containers disable GWIM and trigger 1-slot orphan prompt + merge + orphan->ambiguity.
    try world.remember(locker, closed_rel, 0, 0);
    const o_open = interp.interpret(&world, &.{}, list.slice(), &scope, "open");
    try testing.expectEqualStrings("What do you want to open?", o_open.message(&world, &msg_buf).?);

    // Partial noun matching 2 items ("brass") chains orphan -> ambiguous!
    const o_brass = interp.interpret(&world, &.{}, list.slice(), &scope, "brass");
    try testing.expect(o_brass == .ambiguous);
    const r_key_open = interp.interpret(&world, &.{}, list.slice(), &scope, "key");
    try testing.expectEqualStrings("Opens", r_key_open.command.cue);
    try testing.expectEqual(key, r_key_open.command.a.?);

    // 3. Bare `look at` and 2-slot `put key in` / `take key from` orphan prompts + merge.
    const o_look = interp.interpret(&world, &.{}, list.slice(), &scope, "look at");
    try testing.expectEqualStrings("What do you want to look at?", o_look.message(&world, &msg_buf).?);
    try testing.expectEqualStrings("LooksAt", interp.interpret(&world, &.{}, list.slice(), &scope, "lamp").command.cue);

    const o_put = interp.interpret(&world, &.{}, list.slice(), &scope, "put key in");
    try testing.expectEqualStrings("What do you want to put the brass key in?", o_put.message(&world, &msg_buf).?);
    const m_put = interp.interpret(&world, &.{}, list.slice(), &scope, "crate");
    try testing.expectEqualStrings("PutsIn", m_put.command.cue);
    try testing.expectEqual(key, m_put.command.a.?);
    try testing.expectEqual(crate, m_put.command.b.?);

    const o_take_from = interp.interpret(&world, &.{}, list.slice(), &scope, "take key from");
    try testing.expectEqualStrings("What do you want to take the brass key from?", o_take_from.message(&world, &msg_buf).?);
    // Issuing a new command drops pending orphan cleanly.
    try testing.expectEqualStrings("Surveys", interp.interpret(&world, &.{}, list.slice(), &scope, "look").command.cue);
}

test "P57-02: VisibleFrom cross-room scope, darkness, and distant take guard" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const hero = try world.intern_entity("Hero");
    const hall = try world.intern_entity("Hall");
    const yard = try world.intern_entity("Yard");
    const door = try world.intern_entity("IronDoor");
    const tower = try world.intern_entity("BeaconTower");
    const coin = try world.intern_entity("SilverCoin");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    const vf_rel = try world.intern_relation(VISIBLE_FROM_RELATION, .set);
    const dark_rel = try world.intern_relation(DARK_RELATION, .set);
    const lit_rel = try world.intern_relation(LIT_RELATION, .set);
    const portable_rel = try world.intern_relation("Portable", .set);

    try world.remember(door, vf_rel, hall.to_int(), 0);
    try world.remember(door, vf_rel, yard.to_int(), 0);
    try world.remember(tower, vf_rel, hall.to_int(), 0);
    try world.remember(coin, at_rel, yard.to_int(), 0);
    try world.remember(coin, portable_rel, 0, 0);
    try world.remember(coin, vf_rel, hall.to_int(), 0);

    const list = FrameList.build(&.{});
    var interp = Interpreter{};

    // VisibleFrom brings door, tower, and coin into Hall's scope, while distant coin is blocked from take all / GWIM take.
    const hall_scope = Scope.gather(&world, &spatial, hall, hero);
    try testing.expect(hall_scope.contains(door));
    try testing.expect(hall_scope.contains(tower));
    try testing.expect(hall_scope.contains(coin));
    try testing.expectEqual(coin, interp.interpret(&world, &.{}, list.slice(), &hall_scope, "look at coin").command.a.?);
    try testing.expect(interp.interpret(&world, &.{}, list.slice(), &hall_scope, "take all") == .nothing_to_do);
    try testing.expect(interp.interpret(&world, &.{}, list.slice(), &hall_scope, "take") == .orphan);

    // In Yard, SilverCoin is local and eligible for GWIM / take all, while BeaconTower is absent.
    const yard_scope = Scope.gather(&world, &spatial, yard, hero);
    try testing.expect(yard_scope.contains(door));
    try testing.expect(yard_scope.contains(coin));
    try testing.expect(!yard_scope.contains(tower));
    const gwim_take = interp.interpret(&world, &.{}, list.slice(), &yard_scope, "take");
    try testing.expectEqualStrings("Takes", gwim_take.command.cue);
    try testing.expectEqual(coin, gwim_take.command.a.?);

    // Dark rooms hide VisibleFrom landmarks unless Lit(tower) illuminates the room.
    try world.remember(hall, dark_rel, 0, 0);
    try testing.expect(!Scope.gather(&world, &spatial, hall, hero).contains(tower));
    try world.remember(tower, lit_rel, 0, 0);
    try testing.expect(Scope.gather(&world, &spatial, hall, hero).contains(tower));
}

test "P57-03: Waits, Listens, Smells, and posture frames" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const hero = try world.intern_entity("Hero");
    const radio = try world.intern_entity("BrassRadio");
    const soup = try world.intern_entity("HotSoup");
    const bench = try world.intern_entity("ParkBench");
    const chair = try world.intern_entity("ArmChair");
    const cot = try world.intern_entity("CampCot");

    var scope = Scope{ .actor = hero };
    for ([_]EntityId{ radio, soup, bench, chair, cot }) |e| scope.include(e, hero);

    const list = FrameList.build(&.{});
    var interp = Interpreter{};
    var msg_buf: [128]u8 = undefined;

    for ([_][]const u8{ "wait", "z" }) |line| {
        const res = interp.interpret(&world, &.{}, list.slice(), &scope, line);
        try testing.expectEqualStrings("Waits", res.command.cue);
        try testing.expect(res.command.a == null);
    }

    const r_listen0 = interp.interpret(&world, &.{}, list.slice(), &scope, "listen");
    try testing.expectEqualStrings("Listens", r_listen0.command.cue);
    try testing.expect(r_listen0.command.a == null);

    const r_listen1 = interp.interpret(&world, &.{}, list.slice(), &scope, "listen to radio");
    try testing.expectEqualStrings("Listens", r_listen1.command.cue);
    try testing.expectEqual(radio, r_listen1.command.a.?);
    // Targeted sensory command updates `it`.
    try testing.expectEqual(radio, interp.interpret(&world, &.{}, list.slice(), &scope, "examine it").command.a.?);

    try testing.expectEqual(radio, interp.interpret(&world, &.{}, list.slice(), &scope, "listen radio").command.a.?);
    const o_listen = interp.interpret(&world, &.{}, list.slice(), &scope, "listen to");
    try testing.expectEqualStrings("What do you want to listen to?", o_listen.message(&world, &msg_buf).?);
    try testing.expectEqualStrings("Surveys", interp.interpret(&world, &.{}, list.slice(), &scope, "look").command.cue);

    const r_smell0 = interp.interpret(&world, &.{}, list.slice(), &scope, "smell");
    try testing.expectEqualStrings("Smells", r_smell0.command.cue);
    try testing.expect(r_smell0.command.a == null);
    const r_smell1 = interp.interpret(&world, &.{}, list.slice(), &scope, "smell soup");
    try testing.expectEqualStrings("Smells", r_smell1.command.cue);
    try testing.expectEqual(soup, r_smell1.command.a.?);

    for ([_][]const u8{ "sit", "sit down" }) |line| {
        const r = interp.interpret(&world, &.{}, list.slice(), &scope, line);
        try testing.expectEqualStrings("Sits", r.command.cue);
        try testing.expect(r.command.a == null);
    }
    try testing.expectEqual(bench, interp.interpret(&world, &.{}, list.slice(), &scope, "sit on bench").command.a.?);
    try testing.expectEqual(chair, interp.interpret(&world, &.{}, list.slice(), &scope, "sit in chair").command.a.?);

    // `"get up"` resolves `Stands` ahead of `Takes` (`get <thing>`).
    for ([_][]const u8{ "stand", "stand up", "get up" }) |line| {
        const r = interp.interpret(&world, &.{}, list.slice(), &scope, line);
        try testing.expectEqualStrings("Stands", r.command.cue);
        try testing.expect(r.command.a == null);
    }

    for ([_][]const u8{ "lie", "lie down" }) |line| {
        const r = interp.interpret(&world, &.{}, list.slice(), &scope, line);
        try testing.expectEqualStrings("Lies", r.command.cue);
        try testing.expect(r.command.a == null);
    }
    for ([_][]const u8{ "lie on cot", "lie down on cot", "lie in cot" }) |line| {
        const r = interp.interpret(&world, &.{}, list.slice(), &scope, line);
        try testing.expectEqualStrings("Lies", r.command.cue);
        try testing.expectEqual(cot, r.command.a.?);
    }
}

test "P57-04: find_absent_target and sync_holdings pronoun continuity" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const hero = try world.intern_entity("Hero");
    const hall = try world.intern_entity("Hall");
    const yard = try world.intern_entity("Yard");
    const key = try world.intern_entity("BrassKey");
    const pass_card = try world.intern_entity("PassCard");
    // Punctuated speech sentence should never be treated as an entity identifier.
    _ = try world.intern_entity("Hero speaks about a brass key.");

    const at_rel = try world.intern_relation(LOCATION_RELATION, .set);
    const carries_rel = try world.intern_relation(HOLD_RELATIONS[0], .set);
    try world.remember(key, at_rel, yard.to_int(), 0);
    try world.remember(pass_card, at_rel, yard.to_int(), 0);

    const list = FrameList.build(&.{});
    const hall_scope = Scope.gather(&world, &spatial, hall, hero);

    // Out-of-scope world entity resolves via find_absent_target; gibberish stays null.
    try testing.expectEqual(key, find_absent_target(&world, &spatial, &.{}, list.slice(), &hall_scope, "examine brass key").?);
    try testing.expect(find_absent_target(&world, &spatial, &.{}, list.slice(), &hall_scope, "examine blargle") == null);

    // sync_holdings initializes cleanly on first call, then updates `it` (`last_target`) on new acquisitions.
    var interp = Interpreter{};
    interp.sync_holdings(&world, hero);
    try testing.expect(interp.last_target == null);
    try world.remember(hero, carries_rel, pass_card.to_int(), 0);
    _ = world.forget(pass_card, at_rel, yard.to_int());
    interp.sync_holdings(&world, hero);
    try testing.expectEqual(pass_card, interp.last_target.?);

    const updated_scope = Scope.gather(&world, &spatial, hall, hero);
    try testing.expectEqual(pass_card, interp.interpret(&world, &.{}, list.slice(), &updated_scope, "examine it").command.a.?);

    // Explicit set_pronoun updates `it` cleanly too.
    interp.set_pronoun(key);
    try testing.expectEqual(key, interp.last_target.?);
}

test "P74-25 / D-378: an alias in scope wins over me, and me does not answer which one" {
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const doll = try world.intern_entity("Doll");
    const brass = try world.intern_entity("BrassKey");
    const iron = try world.intern_entity("IronKey");
    var scope = Scope{ .actor = hero };
    for ([_]EntityId{ doll, brass, iron }) |e| scope.include(e, hero);
    const frames = [_]Frame{try parse_frame("Hugs", "hug <thing>")};
    var interp = Interpreter{};
    const phrases = [_][]const u8{"self"};
    const aliases = [_]AliasDecl{.{ .entity = doll, .phrases = &phrases }};
    try testing.expectEqual(doll, interp.interpret(&world, &aliases, &frames, &scope, "hug self").command.a.?);
    try testing.expectEqual(hero, interp.interpret(&world, &aliases, &frames, &scope, "hug me").command.a.?);
    try testing.expect(interp.interpret(&world, &.{}, &frames, &scope, "hug key") == .ambiguous);
    try testing.expect(interp.interpret(&world, &.{}, &frames, &scope, "me") != .command);
}
