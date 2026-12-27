const std = @import("std");
const ListWriter = @import("list_writer.zig").ListWriter;
const world_mod = @import("world.zig");
const phrase_mod = @import("phrase.zig");
const spatial_mod = @import("spatial.zig");
const bytecode_mod = @import("bytecode.zig");
const codegen_mod = @import("compiler/codegen.zig");
const status_mod = @import("status.zig");
const text_limits = @import("text_limits.zig");
const parser_mod = @import("compiler/parser.zig");
const draft_mod = @import("draft.zig");
const society_mod = @import("society.zig");
const duel_mod = @import("duel.zig");
const container_mod = @import("container.zig");
const grid_mod = @import("grid.zig");
const agency_mod = @import("agency.zig");
const hint_mod = @import("hint.zig");
const spell_mod = @import("spell.zig");
const decision_mod = @import("decision.zig");
const value_mod = @import("value.zig");
const dilemma_mod = @import("dilemma.zig");
const image_mod = @import("image.zig");
const walk_area_mod = @import("walk_area.zig");
const hypervisor_mod = @import("hypervisor.zig");
const qoi_mod = @import("qoi.zig");
const command_mod = @import("command.zig");
const mml = @import("mml.zig");
const music_clock = @import("music_clock.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;
const RelationKind = world_mod.RelationKind;
const RelationType = world_mod.RelationType;
const PatternClause = world_mod.PatternClause;
const PatternTerm = world_mod.PatternTerm;
const SpatialSystem = spatial_mod.SpatialSystem;
const BytecodeChunk = bytecode_mod.BytecodeChunk;
const Opcode = bytecode_mod.Opcode;
const CompiledProgram = codegen_mod.CompiledProgram;
const CompiledWhenRule = codegen_mod.CompiledWhenRule;
const WhenEdge = parser_mod.WhenEdge;

/// The 1.0 package format (P48-17, D-172, D-174, D-187): a 16-byte header (`BSP1`, the format
/// number, a CRC32 of the payload, and the payload's length), then sections. Each section is a
/// four-character tag, a flags byte whose bit 0 says a reader must understand it, its length,
/// and its bytes. A reader refuses an unknown required section and skips an unknown optional
/// one, so a 1.x addition is a new section rather than a new format; every 1.0 section is
/// required. A package writes only the sections its program uses, which is also how a browser
/// build knows which readers to link (`sections_in`). Every section is read through its own
/// bounded reader and must be consumed exactly.
pub const PACKAGE_MAGIC = [4]u8{ 'B', 'S', 'P', '1' };
/// The magic of packages written before 1.0, which 1.0 does not read (D-174).
pub const PRE_1_0_MAGIC = [4]u8{ 'B', 'S', 'P', 'B' };
pub const PACKAGE_FORMAT: u32 = 1;
pub const MAX_PACKAGE_PAYLOAD_SIZE: u32 = 64 * 1024 * 1024;
/// Upper bound on cast entries a package may declare; a larger count is corrupt input.
const MAX_CAST: u32 = 4096;
/// The most status lines a package may hold: the game's and one per scene, well under this.
const MAX_STATUS_LINES: u16 = 4096;
/// The most display names a package may hold; a larger count is corrupt input.
const MAX_DISPLAY_NAMES: usize = 4096;
/// Upper bounds on package section counts so corrupt streams fail fast without huge allocations.
const MAX_SOCIETY_ITEMS: u16 = 256;
const MAX_SOCIETIES: u32 = 64;
const MAX_DUELS: u32 = 64;
const MAX_DEGRADATIONS: u32 = 64;
const MAX_WAYPOINTS: u32 = std.math.maxInt(u16);
const MAX_EDGES: u32 = 65535;
const MAX_HOTSPOTS: u32 = 65535;

pub const PackageHeader = extern struct {
    magic: [4]u8 = PACKAGE_MAGIC,
    format: u32 = PACKAGE_FORMAT,
    crc32: u32 = 0,
    payload_size: u32 = 0,
};

/// The parts of a program, in the order a reader takes them: each later one may refer to an
/// earlier one (an agenda to entities, a guard to a cue handler, a dilemma to axes).
pub const Section = enum(u8) {
    names,
    places,
    code,
    rules,
    drafts,
    societies,
    duels,
    degradations,
    grids,
    agendas,
    commands,
    scores,
    cast,
    guards,
    goals,
    spellbooks,
    decisions,
    axes,
    red_lines,
    dilemmas,
    images,
    art,
    text,
    cycles,
    /// A script's room-block exits (P47-11, D-199). Required: a reader without it would play
    /// the game with its doorways shut, so it refuses the package by name instead.
    exits,
    /// The script's `player` line (P50-14, D-214). Optional: a reader without it falls back to
    /// the first routine's actor, as for every script before 1.3.
    player,
    /// The script's `speed` lines (P50-07, D-215). Optional: a reader without it walks everyone
    /// at the standard speed.
    speeds,
    /// The script's `button` lines (P50-24, D-221). Optional: a reader without it shows none.
    buttons,
    /// The script's `party` line (P50-25, D-222). Optional: a reader without it plays the
    /// player alone.
    party,
    /// Each duel's `deal among` and `stumped` lines (P50-11, D-226), in the duels' order.
    /// Optional: a reader without it deals nothing and uses the shared fallback lines.
    duel_bouts,
    /// The spellbook's `at` prop (P50-20, D-231). Optional: a reader without it opens no word
    /// menu, and the command bar's casts fire with no target.
    spell_prop,
    /// The script's `branch` blocks (P50-13, D-235). Optional: a reader without it opens no
    /// branch, and `open branch` does nothing.
    branches,
    /// Script-declared custom FM instruments (P53-04, D-257). Optional: a reader without it
    /// skips it unless a score references `@(Name)`.
    fm_patches,
    /// Script-declared custom SID instruments (P54-04, D-258). Optional: a reader without it
    /// skips it unless a score references `@(Name)`.
    sid_patches,
    /// Which cue guard and `when` rule clauses are negated (`where !Lit(room)`, D-271), as
    /// (guard, clause) pairs then (rule, clause) pairs. Required: a reader that skipped it
    /// would run each such handler exactly when its author meant it not to. Written only when
    /// a script negates a fact, so every other package is unchanged.
    negated_guards,
    /// Props' `respond` tables (P59-02, D-272): (entity, cue, text) rows, an empty cue for a
    /// table's `otherwise:` line. Required: a reader that skipped it would let the engine carry
    /// out verbs the script refuses. Written only when a script has a table.
    responses,
    /// `region` lines (P59-03, D-273): a region entity and its room entities. Required: a
    /// reader that skipped it would never move `Here(<Region>)` or fire its hooks.
    regions,
    /// Scenes' layer images (P60-02, D-279): each scene, its image, and its colour rules.
    /// Required: a reader that skipped it would fire no `Steps` cue and draw no walk-behind
    /// depth. Written only when a script names a layer image.
    layers,
    /// Scenes' scalers (P60-03, D-280): each scene and its two rows and sizes. Optional: a
    /// reader that skips it draws people at full size, which changes no fact, so an older
    /// reader may play the package. Written only when a room has a `scale` line.
    scalers,
    /// Sprites' and looks' direction loops (P60-04, D-281): per sprite then per look its mirror
    /// set and the walk and stand loops after the five 1.0 ones. Required: a reader that skipped
    /// it would draw a mirrored loop unflipped. Written only when a script declares a diagonal
    /// walk, a stand loop, or a mirror, so every other package is unchanged.
    directions,
    /// Scenes' walk areas (P60-05, D-282): each polygon's scene and corners in art pixels.
    /// Optional: a reader that skips it walks a ground click to the nearest mark, as before, so
    /// an older reader may play the package. Written only when a room has a `walk area` line.
    walk_areas,
    /// Props' walk-to points (P62-02, D-295): each prop, its point in art pixels, and the way a
    /// walker that stops there faces (0 for toward the prop, else a direction plus one).
    /// Optional: a reader that skips it walks to the mark nearest the prop's area, as before, so
    /// an older reader may play the package. Written only when a room has a `walk to` line.
    walk_tos,
    /// Walk areas' rules (P62-03, D-297), one entry per walk area in `WALK`'s order: the
    /// area's name entity (0 for none), a facing byte (0 for none, else a direction plus one),
    /// and a flag byte then, when set, its scale as four u16s (far row, far percent, near row,
    /// near percent). Optional: a reader that skips it keeps every area open, unturned, and
    /// sized by the room's scaler. Written only when a walk area has a name, facing, or scale.
    walk_rules,
    /// Talk loops (P62-04, D-298): the sprite and look counts, then per sprite and then per look
    /// its talk mirror bits and its nine talk loops (`talk`, then `talk <dir>` in `Direction`
    /// order), each a step count and (frame, duration) pairs. Optional: a reader that skips it
    /// shows a speaker's stand loop, as before. Written only when a sprite or look has a talk
    /// loop.
    talks,
    /// Palette effects (P62-05, D-299): the fade's display frames (u16), then the shades (a u16
    /// count; per shade its name entity, percent byte, and a u16 count of RGB colours), then the
    /// second palettes (a u16 count; per palette its name entity, `over` as a u16, and a u16
    /// count of (base RGB, new RGB) pairs). Optional: a reader that skips it cuts between rooms
    /// and draws the art as painted, while the `Shaded` and `Palette` facts still hold. Written
    /// only when a script declares a shade, a second palette, or a fade.
    palette_effects,
    /// Score jumps (P63-03, D-302): a u32 score count matching `SCOR`, then per score a byte
    /// count of jumps and per jump its from and to mark indexes, a flag byte (1: negated, 2: a
    /// two-place fact, 4: into another score), for a jump into another score that score's index
    /// (u16, P63-05, D-304), the fact's subject entity (u32) and relation (u16), and, for a
    /// two-place fact, its object (u32). Optional: a reader that skips it plays every score
    /// straight through, with its marks. Written only when a score has a `jump` line.
    score_jumps,
    /// Score layers (P63-04, D-303): a u32 score count matching `SCOR`, then per score a byte
    /// with one bit per guarded part, and per bit, in part order, a flag byte (1: negated, 2: a
    /// two-place fact), the fact's subject entity (u32) and relation (u16), for a two-place
    /// fact its object (u32), and the fade in beats (a byte). Optional: a reader that skips it
    /// hears every part. Written only when a score has a guarded part.
    score_layers,
    /// Scores that leave at a mark (P63-05, D-304): a u32 score count matching `SCOR`, then a
    /// byte per score, 1 when a change away from it waits for its next mark. Optional: a reader
    /// that skips it changes scores at once. Written only when a score says `leave at mark`.
    score_leaves,
    /// Score fade lines (P63-06, D-305): a u32 score count matching `SCOR`, then per score a
    /// byte count of lines and per line what it fades (a byte, `mml.FadeParam`), its target
    /// (i16), its beats (a byte), a flag byte (1: negated, 2: a two-place fact), the fact's
    /// subject entity (u32) and relation (u16), and for a two-place fact its object (u32).
    /// Optional: a reader that skips it plays the score unfaded. Written only when a score has a
    /// `fade` line.
    score_fades,
    /// Walk areas' heights (P64-03, D-309): a u16 count matching `WALK`, then per area its
    /// height in art pixels (i16, negative below the floor). Optional: a reader that skips it
    /// draws everyone on the floor, which changes no fact. Written only when a walk area has a
    /// `height`.
    walk_heights,
    /// Named verb sets (`verbset <Name>:`, P68-01, D-319): a u8 count, then per verbset its
    /// entity id (u32), name, u8 verb count, and per verb its cue, label, word, and flags
    /// (`bit 0 = at_range`). Optional: a reader that skips it keeps the stock 5-verb bar.
    verbsets,
    /// Constrained random draft rules (`DRND`, P69-03, D-329): a u32 rule count, then per
    /// random draft its `DRFT` index (u32), flags byte (`bit 0 = palindrome`), max note byte
    /// (`0..7`), and required note bitmask byte. Required: written only when random drafts
    /// exist so older readers refuse randomized packages instead of running placeholders.
    draft_rules,
    /// Where `say` lines are shown (`speech:`, P72-03, D-332): one byte, 1 for `click`, 2 for
    /// `timed`, and 3 for `above` (P72-04, D-352; a reader that does not know 3 refuses it with
    /// `InvalidSpeech`). Optional: a reader that skips the section shows every line in the
    /// message log, as before, which changes no fact. Written only when a script declares a
    /// style other than `log`.
    speech,
    /// Which cue guard and `when` rule clauses belong to an `or` branch (`when A(x) or B(x)`,
    /// P73-11, D-349), as (guard, clause, group) triples then (rule, clause, group) triples for
    /// each clause outside group 0. Required: a reader that skipped it would read the branches
    /// as one conjunction, which almost never holds, so the rule would silently never fire.
    /// Written only when a script uses `or`, so every other package is unchanged.
    or_groups,
    /// Declared ranges (P74-06, D-357): a u32 count, then per range its relation (u16) and its
    /// minimum and maximum (i64 each). Required: a reader that skipped it would store values
    /// past the range, which the script relies on never seeing. Written only when a script
    /// declares a range, so every other package is unchanged.
    ranges,
    /// Kept relations (P74-09, D-360): the profile key (a u16-length string), then a u32 count
    /// and each kept relation (u16). Required: a reader that skipped it would roll kept facts
    /// back on UNDO, rewind, RESTORE, and RESTART. Written only when a script keeps a relation.
    kept,
    /// Status lines (P74-19, D-368): a u16 count, then per line its scene (a u16-length string,
    /// empty for the game's line), a byte (1 for a template, 0 for `status: none`), and the
    /// template when there is one. Optional: a reader that skips it runs the game without the
    /// line, which nothing in the simulation reads. Written only when a script declares one.
    status,
    /// Buttons that wait while a choice set is open (P74-26, D-373): a byte count, then each
    /// button's index in `BTNS` (a byte, ascending). Required: a reader that skipped it would
    /// close a set a routine waits on, stranding the routine. Written only when a button waits.
    button_waits,
    /// `player <Name> unseen` (D-375): one byte, 1. Optional: a reader that skips it draws the
    /// player and walks it to what it clicks, which nothing in the simulation reads. Written
    /// only for an unseen player, and refused without a `PLYR` player.
    player_unseen,
    /// `cards: centred` (P74-30, D-376): one byte, 1. Optional: a reader that skips it puts the
    /// cards on the stage's bottom edge, which nothing in the simulation reads. Written only for
    /// a game that centres them.
    cards_centred,
    /// The log fades (P74-29, D-379), which every `speech: log` game built since P76-06 says
    /// unless its script has `log: stays`. A package without it, such as one from 1.x, keeps
    /// the log on screen.
    log_fades,
    /// The game's title (P76-07, D-390): a u16-length string, empty for `title: none`. Optional:
    /// a reader that skips it names the game itself, or has no opening card to name. Written
    /// only when a script says either.
    title,

    pub fn tag(self: Section) [4]u8 {
        return SECTION_TAGS[@intFromEnum(self)];
    }

    /// Flags byte written in the section header: `cycles` is optional (`0`) so 1.0 readers
    /// skip it and draw static QOI art (P49-01, D-190).
    pub fn flags(self: Section) u8 {
        return switch (self) {
            .cycles, .player, .speeds, .buttons, .party, .duel_bouts, .spell_prop, .branches, .fm_patches, .sid_patches, .scalers, .walk_areas, .walk_tos, .walk_rules, .talks, .palette_effects, .score_jumps, .score_layers, .score_leaves, .score_fades, .walk_heights, .verbsets, .speech, .status, .player_unseen, .cards_centred, .log_fades, .title => 0,
            else => SECTION_REQUIRED,
        };
    }

    pub fn from_tag(t: [4]u8) ?Section {
        for (SECTION_TAGS, 0..) |known, k| if (std.mem.eql(u8, &known, &t)) return @enumFromInt(k);
        return null;
    }
};

/// The most `or` branches one rule or guard may have (P73-11, D-349); the parser refuses more.
pub const MAX_OR_GROUPS: u8 = 8;

pub const SECTION_TAGS = [_][4]u8{
    "NAME".*, "PLAC".*, "CODE".*, "RULE".*, "DRFT".*, "SOCI".*, "DUEL".*, "DGRD".*,
    "GRID".*, "AGND".*, "CMND".*, "SCOR".*, "CAST".*, "GURD".*, "GOAL".*, "SPEL".*,
    "DCSN".*, "AXIS".*, "REDL".*, "DLMA".*, "IMGS".*, "ARTB".*, "TEXT".*, "CYCL".*,
    "EXIT".*, "PLYR".*, "SPED".*, "BTNS".*, "PRTY".*, "DBTS".*, "SPAT".*, "BRCH".*,
    "FMPT".*, "SDPT".*, "NGRD".*, "RESP".*, "REGN".*, "LAYR".*, "SCAL".*, "DIRS".*,
    "WALK".*, "WKTO".*, "WKRL".*, "TALK".*, "PEFX".*, "SJMP".*, "SLYR".*, "SLVE".*, "SFAD".*,
    "WKHT".*, "VRBS".*, "DRND".*, "SPCH".*, "ORGP".*, "RNGE".*, "KEPT".*, "STAT".*,
    "BTWT".*, "UNSN".*, "CRDS".*, "LOGF".*, "TITL".*,
};

comptime {
    if (SECTION_TAGS.len != @typeInfo(Section).@"enum".field_names.len) @compileError("one tag per section");
}

pub const SectionSet = std.EnumSet(Section);
pub const ALL_SECTIONS = SectionSet.full;
/// Flags bit 0: a reader that does not know the section must refuse the package.
pub const SECTION_REQUIRED: u8 = 1;
const SECTION_HEADER_LEN = 4 + 1 + 4;

/// The diagnostic for a package this engine cannot read: one from before 1.0 (D-174), or a
/// format newer than it knows.
pub fn format_unsupported_version(buf: []u8, found: u32) []const u8 {
    return std.fmt.bufPrint(buf, "unsupported .bspk format {d}; this engine reads format {d}", .{ found, PACKAGE_FORMAT }) catch "unsupported .bspk format";
}

pub const PRE_1_0_MESSAGE = "this package was built by a BeSpoke before 1.0, which 1.0 does not read; rebuild it from its script with `bespoke compile`";

/// The format number of an in-memory package, or null when it is not a 1.0 package. The
/// loader remains the authority for the checksum, bounds, and sections.
pub fn version_from_bytes(bytes: []const u8) ?u32 {
    if (bytes.len < 8 or !std.mem.eql(u8, bytes[0..4], &PACKAGE_MAGIC)) return null;
    return std.mem.readInt(u32, bytes[4..8], .little);
}

pub fn is_pre_1_0(bytes: []const u8) bool {
    return bytes.len >= 4 and std.mem.eql(u8, bytes[0..4], &PRE_1_0_MAGIC);
}

/// The sections a package holds, read when the module is built from bytes it embeds, so a
/// browser build links only the readers its game needs (D-172, D-187). A package this cannot
/// read is a compile error.
pub fn sections_in(comptime bytes: []const u8) SectionSet {
    @setEvalBranchQuota(100_000);
    if (bytes.len < @sizeOf(PackageHeader) or !std.mem.eql(u8, bytes[0..4], &PACKAGE_MAGIC)) @compileError("not a 1.0 package");
    var set = SectionSet.empty;
    var at: usize = @sizeOf(PackageHeader);
    while (at + SECTION_HEADER_LEN <= bytes.len) {
        const t: [4]u8 = bytes[at..][0..4].*;
        const len = std.mem.readInt(u32, bytes[at + 5 ..][0..4], .little);
        if (Section.from_tag(t)) |known| set.insert(known);
        at += SECTION_HEADER_LEN + len;
    }
    return set;
}

fn write_str(writer: anytype, str: []const u8) !void {
    try writer.writeInt(u16, @intCast(str.len), .little);
    try writer.writeAll(str);
}

fn read_str(allocator: std.mem.Allocator, reader: anytype) ![]const u8 {
    const len = try reader.takeInt(u16, .little);
    const buf = try allocator.alloc(u8, len);
    errdefer allocator.free(buf);
    try reader.readSliceAll(buf);
    return buf;
}

fn write_text_ref(world: *const World, writer: anytype, value: []const u8) !void {
    const entity = world.lookup_entity(value) orelse return error.UninternedProgramText;
    try writer.writeInt(u32, entity.to_int(), .little);
}

fn read_text_ref(world: *const World, reader: anytype) ![]const u8 {
    const raw = try reader.takeInt(u32, .little);
    return world.get_entity_name(EntityId.from_int(raw)) orelse error.InvalidProgramTextRef;
}

fn write_optional_index(writer: anytype, value: ?usize) !void {
    try writer.writeInt(i32, if (value) |v| @intCast(v) else -1, .little);
}

fn write_optional_waypoint(writer: anytype, value: ?spatial_mod.WaypointId) !void {
    try writer.writeInt(i32, if (value) |v| @intCast(v) else -1, .little);
}

fn write_societies(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.societies.items.len), .little);
    for (compiled.societies.items) |decl| {
        const config = decl.config;
        try writer.writeInt(u32, @intCast(config.needs.len), .little);
        for (config.needs) |need| {
            try write_text_ref(world, writer, need.name);
            try writer.writeByte(@intFromEnum(need.worse));
            try writer.writeInt(u32, need.max, .little);
            try writer.writeInt(u32, need.rate, .little);
            try writer.writeInt(u32, need.resting_rate, .little);
            try writer.writeInt(u32, need.seek, .little);
            switch (need.satisfy) {
                .stay => |stay| {
                    try writer.writeByte(0);
                    try writer.writeInt(u16, stay.at, .little);
                    try writer.writeInt(u32, stay.restore, .little);
                    try writer.writeInt(u32, stay.until, .little);
                    try writer.writeByte(@intCast(@intFromEnum(stay.activity)));
                    try writer.writeByte(@intFromBool(stay.unaware));
                    try write_text_ref(world, writer, stay.state);
                    try write_text_ref(world, writer, stay.verb);
                },
                .trade => |trade| {
                    try writer.writeByte(1);
                    try write_optional_index(writer, trade.provider);
                    try writer.writeInt(u32, trade.price, .little);
                    try writer.writeInt(u32, trade.relief, .little);
                    try writer.writeInt(u32, trade.floor, .little);
                    try writer.writeInt(i64, if (trade.critical) |value| @intCast(value) else -1, .little);
                    try writer.writeInt(u32, trade.theft_relief, .little);
                    try writer.writeInt(u32, trade.theft_floor, .little);
                    try write_text_ref(world, writer, trade.item);
                },
            }
        }
        try writer.writeInt(u32, @intCast(config.members.len), .little);
        for (config.members) |member| {
            try writer.writeInt(u32, member.entity.to_int(), .little);
            try writer.writeInt(u32, @intCast(member.needs.len), .little);
            for (member.needs) |need| {
                try writer.writeInt(u32, need.value, .little);
                try writer.writeInt(i64, if (need.rate) |value| @intCast(value) else -1, .little);
                try write_optional_index(writer, need.provider);
            }
            try writer.writeInt(u32, member.gold, .little);
            try writer.writeByte(@intCast(@intFromEnum(member.idle)));
            try writer.writeByte(if (member.routine.activity) |activity| @intCast(@intFromEnum(activity)) else 255);
            try writer.writeInt(u16, @intCast(member.routine.stops.len), .little);
            for (member.routine.stops) |stop| try writer.writeInt(u16, stop, .little);
            try writer.writeInt(u64, member.routine.period, .little);
            try writer.writeByte(@intFromBool(member.routine.work != null));
            if (member.routine.work) |work| {
                try writer.writeInt(u16, work.at, .little);
                try writer.writeInt(u64, work.every, .little);
                try writer.writeInt(u32, work.earn, .little);
                try writer.writeByte(@intFromBool(work.restock));
            }
            try writer.writeByte(@intFromBool(member.merchant != null));
            if (member.merchant) |merchant| {
                try writer.writeInt(u16, merchant.post, .little);
                try writer.writeInt(u32, merchant.goods.to_int(), .little);
            }
            const member_flags: u8 = (@as(u8, @intFromBool(member.broadcaster))) | (@as(u8, @intFromBool(member.enforcer)) << 1);
            try writer.writeByte(member_flags);
            try writer.writeInt(u16, @intCast(member.owns.len), .little);
            for (member.owns) |item| try writer.writeInt(u32, item.to_int(), .little);
            try writer.writeInt(u16, @intCast(member.carries.len), .little);
            for (member.carries) |item| try writer.writeInt(u32, item.to_int(), .little);
        }
        try write_optional_index(writer, config.enforcer);
        try write_optional_waypoint(writer, config.holding);
        try writer.writeInt(u16, config.gathering, .little);
        try writer.writeInt(u16, config.flight.to, .little);
        try write_optional_waypoint(writer, config.flight.then);
        try writer.writeInt(u64, config.flight.every, .little);
        try writer.writeInt(i32, config.radii.witness, .little);
        try writer.writeInt(i32, config.radii.culprit, .little);
        try writer.writeInt(i32, config.radii.rumor, .little);
        try writer.writeInt(i32, config.radii.arrest, .little);
        try writer.writeInt(u64, config.witness_grudge_ticks, .little);
        try writer.writeInt(u64, config.rumor_grudge_ticks, .little);
        try writer.writeInt(u16, config.warrant_priority, .little);
        try write_text_ref(world, writer, config.currency_unit);
        const r = config.relations;
        for ([_][]const u8{ r.currency, r.activity, r.tending, r.friend, r.rival, r.grudge, r.owns, r.carries, r.stolen_from, r.crime_scene, r.witnessed, r.knows_rumor, r.warrant_for, r.arrested }) |name| try write_text_ref(world, writer, name);
        try writer.writeInt(u32, @intCast(config.friends.len), .little);
        for (config.friends) |friend| {
            try writer.writeInt(u32, friend.a.to_int(), .little);
            try writer.writeInt(u32, friend.b.to_int(), .little);
        }
    }

}

fn write_duels(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.duels.items.len), .little);
    for (compiled.duels.items) |decl| {
        try writer.writeInt(u32, @intCast(decl.config.pairs.len), .little);
        for (decl.config.pairs) |pair| {
            try write_text_ref(world, writer, pair.name);
            try write_text_ref(world, writer, pair.challenge);
            try write_text_ref(world, writer, pair.reply);
            try writer.writeByte(@intCast(pair.variants.len));
            for (pair.variants) |variant| try write_text_ref(world, writer, variant);
        }
        try writer.writeByte(@intCast(decl.config.fallbacks.len));
        for (decl.config.fallbacks) |line| try write_text_ref(world, writer, line);
        try writer.writeInt(i64, if (decl.config.win_at) |value| @intCast(value) else -1, .little);
        const r = decl.config.relations;
        for ([_][]const u8{ r.heard, r.mastered, r.counters, r.variant_of, r.tier, r.advantage, r.wins }) |name| try write_text_ref(world, writer, name);
        try write_text_ref(world, writer, decl.fatigue.count_relation);
        try write_text_ref(world, writer, decl.fatigue.calm_label);
        try writer.writeByte(@intCast(decl.fatigue.stages.len));
        for (decl.fatigue.stages) |stage| {
            try write_text_ref(world, writer, stage.relation);
            try writer.writeInt(u32, stage.at, .little);
            try writer.writeInt(u64, stage.ttl, .little);
            try write_text_ref(world, writer, stage.label);
        }
        try writer.writeByte(@intCast(decl.tiers.len));
        for (decl.tiers) |tier| {
            try writer.writeInt(u32, tier.opponent.to_int(), .little);
            try writer.writeInt(u32, tier.tier, .little);
        }
    }

}

fn write_degradations(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.degradations.items.len), .little);
    for (compiled.degradations.items) |decl| {
        const config = decl.config;
        try writer.writeInt(u32, config.substance.to_int(), .little);
        try writer.writeInt(u32, config.spill_per_moving_tick, .little);
        try writer.writeByte(@intCast(config.stages.len));
        for (config.stages) |stage| {
            try writer.writeInt(u32, stage.entity.to_int(), .little);
            try writer.writeInt(u64, stage.duration_ticks, .little);
        }
        try writer.writeByte(@intCast(config.vessels.len));
        for (config.vessels) |vessel| {
            try writer.writeInt(u32, vessel.entity.to_int(), .little);
            try writer.writeInt(u32, vessel.capacity, .little);
            try writer.writeInt(u32, vessel.initial_volume, .little);
            try writer.writeByte(@intCast(vessel.initial_stage));
        }
        const r = config.relations;
        for ([_][]const u8{ r.contains, r.volume, r.stage, r.exposure, r.failed_at }) |name| try write_text_ref(world, writer, name);
    }

}

fn write_grids(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.grids.items.len), .little);
    for (compiled.grids.items) |decl| {
        const grid = decl.grid;
        try writer.writeInt(u32, grid.entity.to_int(), .little);
        try writer.writeInt(u32, grid.room.to_int(), .little);
        try writer.writeInt(u16, grid.width, .little);
        try writer.writeInt(u16, grid.height, .little);
        try writer.writeInt(u32, grid.cell_size, .little);
        try writer.writeInt(i32, grid.origin_x, .little);
        try writer.writeInt(i32, grid.origin_y, .little);
        try writer.writeInt(u32, @intCast(decl.cells.len), .little);
        for (decl.cells) |cell| {
            try writer.writeInt(u32, cell.index, .little);
            try writer.writeByte(@intFromEnum(cell.attribute));
        }
        const r = decl.rules;
        for ([_]u32{ r.burn_ticks, r.spread_ticks, r.dissipate_ticks, r.flow_ticks }) |rate| try writer.writeInt(u32, rate, .little);
    }

}

fn write_agendas(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.agendas.items.len), .little);
    for (compiled.agendas.items) |decl| {
        const a = decl.agenda;
        try writer.writeInt(u32, a.entity.to_int(), .little);
        try writer.writeInt(u32, a.actor.to_int(), .little);
        try writer.writeInt(u32, a.target.to_int(), .little);
        try writer.writeInt(u16, a.priority, .little);
        try writer.writeInt(u32, a.cooldown_ticks, .little);
        try writer.writeByte(@intFromBool(a.once));
        try writer.writeByte(@intCast(a.clauses.len));
        for (a.clauses) |clause| {
            try write_text_ref(world, writer, clause.relation);
            // Zero is the `_` wildcard; EntityId.none is never a real entity.
            try writer.writeInt(u32, if (clause.subject) |e| e.to_int() else 0, .little);
            try writer.writeInt(u32, if (clause.object) |e| e.to_int() else 0, .little);
            try writer.writeByte(@intFromBool(clause.negated));
        }
    }

}

fn write_commands(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.commands.items.len), .little);
    for (compiled.commands.items) |c| {
        try write_str(writer, c.cue);
        try write_str(writer, c.text);
    }
    try writer.writeInt(u32, @intCast(compiled.aliases.items.len), .little);
    for (compiled.aliases.items) |a| {
        try writer.writeInt(u32, a.entity.to_int(), .little);
        try writer.writeByte(@intCast(a.phrases.len));
        for (a.phrases) |phrase| try write_str(writer, phrase);
    }

}

fn write_scores(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.scores.items.len), .little);
    for (compiled.scores.items) |score| {
        try write_str(writer, score.name);
        try writer.writeByte(@intCast(score.scenes.len));
        for (score.scenes) |scene| try write_str(writer, scene);
        for (score.parts) |text| try write_str(writer, text);
    }

}

fn write_cast(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.cast.items.len), .little);
    for (compiled.cast.items) |place| {
        try writer.writeInt(u32, place.actor.to_int(), .little);
        try writer.writeInt(u16, place.mark, .little);
    }

}

fn write_guards(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.cue_guards.items.len), .little);
    for (compiled.cue_guards.items) |guard| {
        try writer.writeInt(u32, @intCast(guard.handler_pc), .little);
        for (guard.param_slots) |slot| try writer.writeByte(slot orelse NO_GUARD_SLOT);
        try writer.writeInt(u16, @intCast(guard.clauses.len), .little);
        for (guard.clauses) |clause| try write_pattern_clause(writer, clause);
    }

}

fn write_goals(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.goals.items.len), .little);
    for (compiled.goals.items) |decl| {
        try writer.writeInt(u32, decl.goal.entity.to_int(), .little);
        try writer.writeInt(u32, @intCast(decl.goal.needs.len), .little);
        for (decl.goal.needs) |need| {
            try writer.writeInt(u32, need.entity.to_int(), .little);
            try write_text_ref(world, writer, need.relation);
            // Zero is the `_` wildcard, as in an agenda clause.
            try writer.writeInt(u32, if (need.subject) |e| e.to_int() else 0, .little);
            try writer.writeInt(u32, if (need.object) |e| e.to_int() else 0, .little);
            try writer.writeInt(u32, if (need.room) |e| e.to_int() else 0, .little);
            try writer.writeByte(@intCast(need.after.len));
            for (need.after) |prerequisite| try writer.writeInt(u32, prerequisite.to_int(), .little);
            try writer.writeByte(@intCast(need.hints.len));
            for (need.hints) |hint| {
                try writer.writeByte(@intFromEnum(hint.tier));
                try write_str(writer, hint.text);
            }
        }
    }

}

fn write_spellbooks(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.spellbooks.items.len), .little);
    for (compiled.spellbooks.items) |decl| {
        try writer.writeInt(u32, decl.book.entity.to_int(), .little);
        try writer.writeInt(u32, @intCast(decl.book.words.len), .little);
        for (decl.book.words) |word| {
            try writer.writeInt(u32, word.entity.to_int(), .little);
            try writer.writeByte(@intFromEnum(word.kind));
            try writer.writeInt(u16, word.tier, .little);
        }
        try writer.writeInt(u32, @intCast(decl.book.spells.len), .little);
        for (decl.book.spells) |spell| {
            try writer.writeInt(u32, spell.entity.to_int(), .little);
            for (spell.words) |word| try writer.writeInt(u32, word.to_int(), .little);
        }
    }

}

fn write_decisions(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.decisions.items.len), .little);
    for (compiled.decisions.items) |decl| {
        const decision = decl.decision;
        try writer.writeInt(u32, decision.entity.to_int(), .little);
        try writer.writeInt(u32, decision.actor.to_int(), .little);
        try writer.writeInt(u32, decision.cue.to_int(), .little);
        try writer.writeByte(@intCast(decision.clauses.len));
        for (decision.clauses) |clause| try write_decision_clause(world, writer, clause);
        try writer.writeByte(@intCast(decision.options.len));
        for (decision.options) |option| {
            try writer.writeInt(u32, option.entity.to_int(), .little);
            try writer.writeByte(@intCast(option.picks.len));
            for (option.picks) |pick| {
                try writer.writeInt(i32, pick.points, .little);
                try write_decision_clause(world, writer, pick.clause);
            }
        }
    }

}

fn write_red_lines(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    _ = world;
    try writer.writeInt(u32, @intCast(compiled.red_lines.items.len), .little);
    for (compiled.red_lines.items) |decl| {
        try writer.writeInt(u32, decl.red_lines.actor.to_int(), .little);
        try writer.writeByte(@intCast(decl.red_lines.options.len));
        for (decl.red_lines.options) |option| try writer.writeInt(u32, option.to_int(), .little);
    }

}

fn write_dilemmas(world: *const World, writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.dilemmas.items.len), .little);
    for (compiled.dilemmas.items) |decl| {
        const d = decl.dilemma;
        try writer.writeInt(u32, d.entity.to_int(), .little);
        try writer.writeInt(u32, d.actor.to_int(), .little);
        try writer.writeInt(u32, d.cue.to_int(), .little);
        try writer.writeByte(@intCast(d.clauses.len));
        for (d.clauses) |clause| try write_decision_clause(world, writer, clause);
        try writer.writeInt(u16, d.axis.to_int(), .little);
        try writer.writeInt(u16, d.counter.to_int(), .little);
        try writer.writeByte(@intCast(d.leans.len));
        for (d.leans) |lean| {
            try writer.writeInt(i32, lean.points, .little);
            try write_decision_clause(world, writer, lean.clause);
        }
        for (d.responses) |response| {
            try writer.writeInt(u32, response.line.to_int(), .little);
            try writer.writeInt(u32, response.action.to_int(), .little);
        }
        try writer.writeByte(@intCast(d.drifts.len));
        for (d.drifts) |drift| {
            try writer.writeInt(u16, drift.axis.to_int(), .little);
            try writer.writeInt(i32, drift.points, .little);
            try write_decision_clause(world, writer, drift.clause);
        }
        try writer.writeByte(@intCast(d.appeals.len));
        for (d.appeals) |appeal| {
            try writer.writeInt(u16, appeal.axis.to_int(), .little);
            try writer.writeInt(u32, appeal.entity.to_int(), .little);
            try writer.writeInt(i32, appeal.points, .little);
        }
        // The author's numbers (D-183).
        try writer.writeAll(&.{ d.strong_at, d.moderate_at, d.drift_cap });
    }

}

/// Version 27: each (handler pc, next handler pc) link of handlers sharing a signature
/// (D-160), in ascending pc order so the same program always writes the same bytes. Links are
/// few (one per repeated guarded handler), so finding each next-smallest pc in turn costs
/// nothing worth an allocation.
fn write_cue_chain(writer: anytype, compiled: *const CompiledProgram) !void {
    const chain = &compiled.cue_handler_chain;
    try writer.writeInt(u32, chain.count(), .little);
    var last: ?usize = null;
    var written: u32 = 0;
    while (written < chain.count()) : (written += 1) {
        var best: ?usize = null;
        var it = chain.keyIterator();
        while (it.next()) |pc| {
            if (last != null and pc.* <= last.?) continue;
            if (best == null or pc.* < best.?) best = pc.*;
        }
        const pc = best.?;
        try writer.writeInt(u32, @intCast(pc), .little);
        try writer.writeInt(u32, @intCast(chain.get(pc).?), .little);
        last = pc;
    }
}

/// Version 31: display names by entity, then phrase overrides by key, each sorted so the same
/// program writes the same bytes (P48-09, D-179).
fn write_player_text(world: *const World, writer: anytype) !void {
    if (world.display_names.count() > MAX_DISPLAY_NAMES) return error.InvalidPlayerText;
    var ids: [MAX_DISPLAY_NAMES]u32 = undefined;
    var n: usize = 0;
    var names = world.display_names.keyIterator();
    while (names.next()) |id| : (n += 1) ids[n] = id.*;
    std.mem.sort(u32, ids[0..n], {}, std.sort.asc(u32));
    try writer.writeInt(u32, @intCast(n), .little);
    for (ids[0..n]) |id| {
        try writer.writeInt(u32, id, .little);
        try write_str(writer, world.display_names.get(id).?);
    }
    var count: u32 = 0;
    for (phrase_mod.ENTRIES) |entry| {
        if (world.phrase_override(entry.name) != null) count += 1;
    }
    try writer.writeInt(u32, count, .little);
    for (phrase_mod.ENTRIES) |entry| {
        const text = world.phrase_override(entry.name) orelse continue;
        try write_str(writer, entry.name);
        try write_str(writer, text);
    }
}

/// Version 33: named looks (name, image, animations as in the version 25 sprites), then parts
/// (entity, host, offset) (P48-11, D-181).
const NO_OWNER_SLOT: u8 = 0xFF;

fn write_art_looks(writer: anytype, art: image_mod.Art) !void {
    try writer.writeInt(u32, @intCast(art.looks.len), .little);
    for (art.looks) |look| {
        try write_str(writer, look.name);
        try writer.writeInt(u16, look.image, .little);
        for (look.animations[0..image_mod.LEGACY_ANIM_COUNT]) |steps| {
            try writer.writeByte(@intCast(steps.len));
            for (steps) |step| {
                try writer.writeInt(u16, step.frame, .little);
                try writer.writeInt(u16, step.duration, .little);
            }
        }
    }
    try writer.writeInt(u32, @intCast(art.parts.len), .little);
    for (art.parts) |part| {
        try writer.writeInt(u32, part.entity.to_int(), .little);
        try writer.writeInt(u32, part.host.to_int(), .little);
        try writer.writeInt(i16, part.dx, .little);
        try writer.writeInt(i16, part.dy, .little);
    }
}

/// Untrusted input: counts are bounded before allocation, entities must exist, and
/// `Art.validate` checks images, frames, names, and offsets.
fn read_art_looks(allocator: std.mem.Allocator, world: *const World, reader: anytype, art: *image_mod.Art) !void {
    const look_count = try reader.takeInt(u32, .little);
    if (look_count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
    const looks = try allocator.alloc(image_mod.Look, look_count);
    for (looks) |*look| look.* = .{ .name = &.{}, .image = 0 };
    art.looks = looks;
    for (looks) |*look| {
        look.name = try read_str(allocator, reader);
        look.image = try reader.takeInt(u16, .little);
        for (look.animations[0..image_mod.LEGACY_ANIM_COUNT]) |*steps| {
            const count = try reader.takeByte();
            if (count > image_mod.MAX_STEPS) return error.InvalidImageBinding;
            const own = try allocator.alloc(image_mod.Step, count);
            steps.* = own;
            for (own) |*step| step.* = .{
                .frame = try reader.takeInt(u16, .little),
                .duration = try reader.takeInt(u16, .little),
            };
        }
    }
    const part_count = try reader.takeInt(u32, .little);
    if (part_count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
    const parts = try allocator.alloc(image_mod.Part, part_count);
    art.parts = parts;
    for (parts) |*part| {
        const entity = read_entity_ref(world, reader) catch |err| return if (err == error.EndOfStream) err else error.InvalidImageBinding;
        const host = read_entity_ref(world, reader) catch |err| return if (err == error.EndOfStream) err else error.InvalidImageBinding;
        part.* = .{ .entity = entity, .host = host, .dx = try reader.takeInt(i16, .little), .dy = try reader.takeInt(i16, .little) };
    }
    art.validate() catch |err| return switch (err) {
        error.InvalidImageBinding => error.InvalidImageBinding,
        else => err,
    };
}

/// Untrusted input: counts are bounded, each name belongs to an entity in the package, and each
/// phrase names a known key and only its placeholders.
fn read_player_text(allocator: std.mem.Allocator, world: *World, reader: anytype) !void {
    const names = try reader.takeInt(u32, .little);
    if (names > MAX_DISPLAY_NAMES) return error.InvalidPlayerText;
    for (0..names) |_| {
        const entity = read_entity_ref(world, reader) catch |err| return if (err == error.EndOfStream) err else error.InvalidPlayerText;
        const text = try read_str(allocator, reader);
        defer allocator.free(text);
        try world.set_display_name(entity, text);
    }
    const phrases = try reader.takeInt(u32, .little);
    if (phrases > phrase_mod.ENTRIES.len) return error.InvalidPlayerText;
    for (0..phrases) |_| {
        const key_name = try read_str(allocator, reader);
        defer allocator.free(key_name);
        const text = try read_str(allocator, reader);
        defer allocator.free(text);
        const key = phrase_mod.find(key_name) orelse return error.InvalidPlayerText;
        phrase_mod.validate(key, text) catch return error.InvalidPlayerText;
        try world.set_phrase(key_name, text);
    }
}

fn read_cue_chain(
    allocator: std.mem.Allocator,
    reader: anytype,
    entries: *const std.StringHashMap(usize),
    bytecode_len: u32,
) !std.AutoHashMapUnmanaged(usize, usize) {
    const count = try reader.takeInt(u32, .little);
    if (count > MAX_CUE_GUARDS) return error.InvalidCueChain;
    var chain: std.AutoHashMapUnmanaged(usize, usize) = .empty;
    errdefer chain.deinit(allocator);
    try chain.ensureTotalCapacity(allocator, count);
    var nexts: std.AutoHashMapUnmanaged(usize, void) = .empty;
    defer nexts.deinit(allocator);
    try nexts.ensureTotalCapacity(allocator, count);
    var i: u32 = 0;
    while (i < count) : (i += 1) {
        const pc: usize = try reader.takeInt(u32, .little);
        const next: usize = try reader.takeInt(u32, .little);
        if (next >= bytecode_len) return error.InvalidCueChain;
        if (!nexts.contains(pc) and !is_first_handler(entries, pc)) return error.InvalidCueChain;
        if (chain.contains(pc) or nexts.contains(next) or is_first_handler(entries, next)) return error.InvalidCueChain;
        chain.putAssumeCapacity(pc, next);
        nexts.putAssumeCapacity(next, {});
    }
    return chain;
}

fn is_chained_handler(chain: *const std.AutoHashMapUnmanaged(usize, usize), pc: usize) bool {
    var it = chain.valueIterator();
    while (it.next()) |v| {
        if (v.* == pc) return true;
    }
    return false;
}

fn is_first_handler(entries: *const std.StringHashMap(usize), pc: usize) bool {
    var it = entries.valueIterator();
    while (it.next()) |v| {
        if (v.* == pc) return true;
    }
    return false;
}

/// Untrusted input: the count is bounded before allocation, entities must exist, and
/// `Art.validate` checks each rectangle against the art.
fn read_art_areas(allocator: std.mem.Allocator, world: *const World, reader: anytype, art: *image_mod.Art) !void {
    const count = try reader.takeInt(u32, .little);
    if (count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
    const areas = try allocator.alloc(image_mod.Area, count);
    art.areas = areas;
    for (areas) |*a| {
        const entity = read_entity_ref(world, reader) catch |err| return if (err == error.EndOfStream) err else error.InvalidImageBinding;
        var v: [4]u16 = undefined;
        for (&v) |*n| n.* = try reader.takeInt(u16, .little);
        a.* = .{ .entity = entity, .x = v[0], .y = v[1], .w = v[2], .h = v[3] };
    }
    art.validate() catch |err| return switch (err) {
        error.InvalidImageBinding => error.InvalidImageBinding,
        else => err,
    };
}

/// Version 25: each backdrop's scene and image, then each sprite's entity, image, and its
/// animations in `image.Anim` order as a step count and (frame, duration) pairs.
fn write_art_bindings(writer: anytype, art: image_mod.Art) !void {
    try writer.writeInt(u32, @intCast(art.backdrops.len), .little);
    for (art.backdrops) |b| {
        try writer.writeInt(u32, b.scene.to_int(), .little);
        try writer.writeInt(u16, b.image, .little);
    }
    try writer.writeInt(u32, @intCast(art.sprites.len), .little);
    for (art.sprites) |sprite| {
        try writer.writeInt(u32, sprite.entity.to_int(), .little);
        try writer.writeInt(u16, sprite.image, .little);
        for (sprite.animations[0..image_mod.LEGACY_ANIM_COUNT]) |steps| {
            try writer.writeByte(@intCast(steps.len));
            for (steps) |step| {
                try writer.writeInt(u16, step.frame, .little);
                try writer.writeInt(u16, step.duration, .little);
            }
        }
    }
}

/// Untrusted input: counts are bounded before anything is allocated, entities must exist in the
/// loaded table, and `Art.validate` checks every image index, backdrop size, and step.
fn read_art_bindings(allocator: std.mem.Allocator, world: *const World, reader: anytype, art: *image_mod.Art) !void {
    const backdrop_count = try reader.takeInt(u32, .little);
    if (backdrop_count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
    const backdrops = try allocator.alloc(image_mod.Backdrop, backdrop_count);
    art.backdrops = backdrops;
    for (backdrops) |*b| {
        b.scene = read_entity_ref(world, reader) catch |err| return if (err == error.EndOfStream) err else error.InvalidImageBinding;
        b.image = try reader.takeInt(u16, .little);
    }
    const sprite_count = try reader.takeInt(u32, .little);
    if (sprite_count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
    const sprites = try allocator.alloc(image_mod.Sprite, sprite_count);
    for (sprites) |*sprite| sprite.* = .{ .entity = .none, .image = 0 };
    art.sprites = sprites;
    for (sprites) |*sprite| {
        sprite.entity = read_entity_ref(world, reader) catch |err| return if (err == error.EndOfStream) err else error.InvalidImageBinding;
        sprite.image = try reader.takeInt(u16, .little);
        for (sprite.animations[0..image_mod.LEGACY_ANIM_COUNT]) |*steps| {
            const count = try reader.takeByte();
            if (count > image_mod.MAX_STEPS) return error.InvalidImageBinding;
            const own = try allocator.alloc(image_mod.Step, count);
            steps.* = own;
            for (own) |*step| step.* = .{
                .frame = try reader.takeInt(u16, .little),
                .duration = try reader.takeInt(u16, .little),
            };
        }
    }
    art.validate() catch |err| return switch (err) {
        error.InvalidImageBinding => error.InvalidImageBinding,
        else => err,
    };
}

/// The image count, then each image's name, sheet size, frame size, and QOI stream with its
/// byte length (D-182).
fn write_art(allocator: std.mem.Allocator, writer: anytype, art: image_mod.Art) !void {
    try art.validate();
    try writer.writeInt(u32, @intCast(art.images.len), .little);
    for (art.images) |image| {
        try write_str(writer, image.name);
        for ([_]u16{ image.width, image.height, image.frame_width, image.frame_height }) |side| try writer.writeInt(u16, side, .little);
        const stream = try qoi_mod.encode(allocator, image.pixels, image.width, image.height);
        defer allocator.free(stream);
        try writer.writeInt(u32, @intCast(stream.len), .little);
        try writer.writeAll(stream);
    }
}

/// Untrusted input. Each count and size is checked before the bytes behind it are read, so a
/// corrupt package can ask for at most one bounded sheet at a time and 8 MiB of art in all,
/// and `Art.validate` runs on the whole set before the program sees it. Errors name the first
/// thing wrong (D-153, D-182).
fn read_art(allocator: std.mem.Allocator, reader: anytype) !image_mod.Art {
    const image_count = try reader.takeInt(u32, .little);
    if (image_count > image_mod.MAX_IMAGES) return error.InvalidImageCount;
    var images = try std.ArrayListUnmanaged(image_mod.Image).initCapacity(allocator, image_count);
    errdefer {
        for (images.items) |image| image_mod.free_image(allocator, image);
        images.deinit(allocator);
    }
    var total: usize = 0;
    for (0..image_count) |_| {
        const name = try read_str(allocator, reader);
        errdefer allocator.free(name);
        try image_mod.validate_name(name);
        var sides: [4]u16 = undefined;
        for (&sides) |*side| side.* = try reader.takeInt(u16, .little);
        try image_mod.validate_size(sides[0], sides[1], sides[2], sides[3]);
        const count = @as(usize, sides[0]) * sides[1];
        total += count;
        if (total > image_mod.MAX_ART_PIXELS) return error.InvalidImageSize;
        // No stream codes a pixel in more than five bytes, so a longer length is corrupt.
        const len = try reader.takeInt(u32, .little);
        if (len > qoi_mod.HEADER_LEN + 8 + 5 * count) return error.InvalidImageData;
        const stream = try reader.take(len);
        const pixels = qoi_mod.decode(allocator, stream, sides[0], sides[1]) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.QoiAlpha => error.InvalidImagePixel,
            else => error.InvalidImageData,
        };
        images.appendAssumeCapacity(.{
            .name = name,
            .width = sides[0],
            .height = sides[1],
            .frame_width = sides[2],
            .frame_height = sides[3],
            .pixels = pixels,
        });
    }
    var art = image_mod.Art{ .images = try images.toOwnedSlice(allocator) };
    errdefer art.deinit_owned(allocator);
    try art.validate();
    return art;
}

fn write_art_cycles(writer: anytype, art: image_mod.Art) !void {
    try writer.writeInt(u16, @intCast(art.cycles.len), .little);
    for (art.cycles) |cycle| {
        try writer.writeInt(u16, cycle.every, .little);
        try writer.writeInt(u16, @intCast(cycle.colours.len), .little);
        for (cycle.colours) |c| try writer.writeAll(&.{ c.r, c.g, c.b });
    }
}

/// Untrusted input: cycle count and per-cycle colour count are bounded before allocating, and
/// `art.validate()` checks intervals, non-zero bounds, and disjoint RGBs (P49-01, D-190).
fn read_art_cycles(allocator: std.mem.Allocator, reader: anytype, art: *image_mod.Art) !void {
    const count = try reader.takeInt(u16, .little);
    if (count > image_mod.MAX_CYCLES) return error.InvalidImageBinding;
    const cycles = try allocator.alloc(image_mod.ColourCycle, count);
    for (cycles) |*c| c.* = .{ .colours = &.{} };
    art.cycles = cycles;
    for (cycles) |*cycle| {
        cycle.every = try reader.takeInt(u16, .little);
        const len = try reader.takeInt(u16, .little);
        if (len < 2 or len >= image_mod.MAX_COLOURS) return error.InvalidImageBinding;
        const colours = try allocator.alloc(image_mod.Colour, len);
        cycle.colours = colours;
        for (colours) |*c| {
            var rgb: [3]u8 = undefined;
            try reader.readSliceAll(&rgb);
            c.* = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] };
        }
    }
    art.validate() catch |err| return switch (err) {
        error.InvalidImageBinding => error.InvalidImageBinding,
        else => err,
    };
}

/// Whether any sprite or look has a walk or stand loop past the five 1.0 ones, or a mirror
/// among them (D-281). Talk loops and their mirrors are `TALK`'s (D-298).
fn uses_directions(art: image_mod.Art) bool {
    for (art.sprites) |sp| {
        if (sp.mirror & image_mod.DIRS_MIRRORS != 0) return true;
        for (sp.animations[image_mod.LEGACY_ANIM_COUNT..image_mod.DIRS_ANIM_END]) |steps| if (steps.len > 0) return true;
    }
    for (art.looks) |lk| {
        if (lk.mirror & image_mod.DIRS_MIRRORS != 0) return true;
        for (lk.animations[image_mod.LEGACY_ANIM_COUNT..image_mod.DIRS_ANIM_END]) |steps| if (steps.len > 0) return true;
    }
    return false;
}

/// Whether any sprite or look has a talk loop or mirrors one (D-298).
fn uses_talks(art: image_mod.Art) bool {
    for (art.sprites) |sp| {
        if (sp.mirror & image_mod.TALK_MIRRORS != 0) return true;
        for (sp.animations[image_mod.DIRS_ANIM_END..]) |steps| if (steps.len > 0) return true;
    }
    for (art.looks) |lk| {
        if (lk.mirror & image_mod.TALK_MIRRORS != 0) return true;
        for (lk.animations[image_mod.DIRS_ANIM_END..]) |steps| if (steps.len > 0) return true;
    }
    return false;
}

fn write_steps(writer: anytype, steps: []const image_mod.Step) !void {
    try writer.writeByte(@intCast(steps.len));
    for (steps) |step| {
        try writer.writeInt(u16, step.frame, .little);
        try writer.writeInt(u16, step.duration, .little);
    }
}

fn read_steps(allocator: std.mem.Allocator, reader: anytype) ![]const image_mod.Step {
    const count = try reader.takeByte();
    if (count > image_mod.MAX_STEPS) return error.InvalidImageBinding;
    const own = try allocator.alloc(image_mod.Step, count);
    for (own) |*step| step.* = .{
        .frame = try reader.takeInt(u16, .little),
        .duration = try reader.takeInt(u16, .little),
    };
    return own;
}

/// Version 1 `DIRS` (D-281): the sprite and look counts, then per sprite and then per look its
/// mirror set and its loops after the five 1.0 ones, as a step count and (frame, duration)
/// pairs.
fn write_art_directions(writer: anytype, art: image_mod.Art) !void {
    try writer.writeInt(u32, @intCast(art.sprites.len), .little);
    try writer.writeInt(u32, @intCast(art.looks.len), .little);
    for (art.sprites) |sp| {
        try writer.writeInt(u32, sp.mirror & image_mod.DIRS_MIRRORS, .little);
        for (sp.animations[image_mod.LEGACY_ANIM_COUNT..image_mod.DIRS_ANIM_END]) |steps| try write_steps(writer, steps);
    }
    for (art.looks) |lk| {
        try writer.writeInt(u32, lk.mirror & image_mod.DIRS_MIRRORS, .little);
        for (lk.animations[image_mod.LEGACY_ANIM_COUNT..image_mod.DIRS_ANIM_END]) |steps| try write_steps(writer, steps);
    }
}

/// Untrusted input (D-299): counts are bounded before allocating, each name exists, and
/// `art.validate()` checks percents, blend times, the fade, and one shade or palette per name.
/// Reads `SJMP` into the scores' clocks. Untrusted: the score count must match `SCOR`, each
/// mark index must name a mark of its score, and the fact's thing and relation must exist.
fn read_score_jumps(allocator: std.mem.Allocator, world: *const World, reader: anytype, scores: []mml.ScoreDecl) !void {
    if (try reader.takeInt(u32, .little) != scores.len) return error.InvalidScoreConfig;
    for (scores) |*score| {
        const n = try reader.takeByte();
        if (n > mml.MAX_JUMPS or (n > 0 and !score.clock.has_marks())) return error.InvalidScoreConfig;
        if (n == 0) continue;
        const jumps = try allocator.alloc(mml.ClockJump, n);
        errdefer allocator.free(jumps);
        for (jumps) |*j| {
            const head = try reader.takeArray(3);
            if (head[0] >= score.clock.marks.len or head[2] & ~@as(u8, 7) != 0) return error.InvalidScoreConfig;
            // A jump into another score lands on one of that score's marks (D-304).
            var into: ?u16 = null;
            var to_clock = &score.clock;
            if (head[2] & 4 != 0) {
                const k = try reader.takeInt(u16, .little);
                if (k >= scores.len) return error.InvalidScoreConfig;
                into = k;
                to_clock = &scores[k].clock;
            }
            if (head[1] >= to_clock.marks.len) return error.InvalidScoreConfig;
            const subject = try reader.takeInt(u32, .little);
            const relation = try reader.takeInt(u16, .little);
            if (world.get_entity_name(EntityId.from_int(subject)) == null or world.get_relation_meta(RelationKind.from_int(relation)) == null) return error.InvalidScoreConfig;
            j.* = .{ .from = head[0], .to = head[1], .score = into, .negated = head[2] & 1 != 0, .subject = subject, .relation = relation };
            if (head[2] & 2 != 0) j.object = try reader.takeInt(u32, .little);
        }
        score.clock.jumps = jumps;
    }
}

/// Reads `SFAD` into the scores' clocks (D-305). Untrusted: the score count must match `SCOR`,
/// a score with fade lines must have marks, each line's what, target, and beats must be in range,
/// and the fact's thing and relation must exist.
fn read_score_fades(allocator: std.mem.Allocator, world: *const World, reader: anytype, scores: []mml.ScoreDecl) !void {
    if (try reader.takeInt(u32, .little) != scores.len) return error.InvalidScoreConfig;
    for (scores) |*score| {
        const n = try reader.takeByte();
        if (n > mml.MAX_FADE_LINES or (n > 0 and !score.clock.has_marks())) return error.InvalidScoreConfig;
        if (n == 0) continue;
        const fades = try allocator.alloc(mml.ClockFade, n);
        errdefer allocator.free(fades);
        for (fades) |*f| {
            const which = try reader.takeByte();
            if (which >= mml.FadeParam.COUNT) return error.InvalidScoreConfig;
            const param: mml.FadeParam = @enumFromInt(which);
            const target: i32 = try reader.takeInt(i16, .little);
            const r = param.range();
            const beats = try reader.takeByte();
            const flags = try reader.takeByte();
            if (target < r.min or target > r.max or beats > mml.MAX_LAYER_FADE or flags & ~@as(u8, 3) != 0) return error.InvalidScoreConfig;
            const subject = try reader.takeInt(u32, .little);
            const relation = try reader.takeInt(u16, .little);
            if (world.get_entity_name(EntityId.from_int(subject)) == null or world.get_relation_meta(RelationKind.from_int(relation)) == null) return error.InvalidScoreConfig;
            f.* = .{ .param = param, .target = target, .beats = beats, .negated = flags & 1 != 0, .subject = subject, .relation = relation };
            if (flags & 2 != 0) f.object = try reader.takeInt(u32, .little);
        }
        score.clock.fades = fades;
    }
}

/// Reads `SLYR` into the scores' clocks (D-303). Untrusted: the score count must match `SCOR`,
/// a score with layers must have marks, the fade is bounded, and the fact's thing and relation
/// must exist.
fn read_score_layers(world: *const World, reader: anytype, scores: []mml.ScoreDecl) !void {
    if (try reader.takeInt(u32, .little) != scores.len) return error.InvalidScoreConfig;
    for (scores) |*score| {
        const mask = try reader.takeByte();
        if (mask >> mml.PART_COUNT != 0 or (mask != 0 and !score.clock.has_marks())) return error.InvalidScoreConfig;
        for (&score.clock.layers, 0..) |*out, i| {
            if (mask & (@as(u8, 1) << @intCast(i)) == 0) continue;
            const flags = try reader.takeByte();
            if (flags & ~@as(u8, 3) != 0) return error.InvalidScoreConfig;
            const subject = try reader.takeInt(u32, .little);
            const relation = try reader.takeInt(u16, .little);
            if (world.get_entity_name(EntityId.from_int(subject)) == null or world.get_relation_meta(RelationKind.from_int(relation)) == null) return error.InvalidScoreConfig;
            const object: ?u32 = if (flags & 2 != 0) try reader.takeInt(u32, .little) else null;
            const fade = try reader.takeByte();
            if (fade > mml.MAX_LAYER_FADE) return error.InvalidScoreConfig;
            out.* = .{ .negated = flags & 1 != 0, .subject = subject, .relation = relation, .object = object, .fade = fade };
        }
    }
}

fn read_palette_effects(allocator: std.mem.Allocator, world: *const World, reader: anytype, art: *image_mod.Art) !void {
    art.fade = try reader.takeInt(u16, .little);
    const shade_count = try reader.takeInt(u16, .little);
    if (shade_count > image_mod.MAX_SHADES) return error.InvalidImageBinding;
    const shades = try allocator.alloc(image_mod.Shade, shade_count);
    for (shades) |*sh| sh.* = .{ .name = .none, .percent = 0, .colours = &.{} };
    art.shades = shades;
    for (shades) |*sh| {
        sh.name = EntityId.from_int(try reader.takeInt(u32, .little));
        if (world.get_entity_name(sh.name) == null) return error.InvalidImageBinding;
        sh.percent = try reader.takeByte();
        const n = try reader.takeInt(u16, .little);
        if (n == 0 or n >= image_mod.MAX_COLOURS) return error.InvalidImageBinding;
        const colours = try allocator.alloc(image_mod.Colour, n);
        sh.colours = colours;
        for (colours) |*c| {
            var rgb: [3]u8 = undefined;
            try reader.readSliceAll(&rgb);
            c.* = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] };
        }
    }
    const palette_count = try reader.takeInt(u16, .little);
    if (palette_count > image_mod.MAX_PALETTES) return error.InvalidImageBinding;
    const palettes = try allocator.alloc(image_mod.AltPalette, palette_count);
    for (palettes) |*p| p.* = .{ .name = .none, .recolours = &.{} };
    art.palettes = palettes;
    for (palettes) |*p| {
        p.name = EntityId.from_int(try reader.takeInt(u32, .little));
        if (world.get_entity_name(p.name) == null) return error.InvalidImageBinding;
        p.over = try reader.takeInt(u16, .little);
        const n = try reader.takeInt(u16, .little);
        if (n == 0 or n >= image_mod.MAX_COLOURS) return error.InvalidImageBinding;
        const recolours = try allocator.alloc(image_mod.Recolour, n);
        p.recolours = recolours;
        for (recolours) |*r| {
            var six: [6]u8 = undefined;
            try reader.readSliceAll(&six);
            r.* = .{ .from = .{ .r = six[0], .g = six[1], .b = six[2] }, .to = .{ .r = six[3], .g = six[4], .b = six[5] } };
        }
    }
    try art.validate();
}

/// Version 1 `TALK` (D-298): the sprite and look counts, then per sprite and then per look its
/// talk mirror bits and its talk loops, as `DIRS` writes its own.
fn write_art_talks(writer: anytype, art: image_mod.Art) !void {
    try writer.writeInt(u32, @intCast(art.sprites.len), .little);
    try writer.writeInt(u32, @intCast(art.looks.len), .little);
    for (art.sprites) |sp| {
        try writer.writeInt(u32, sp.mirror & image_mod.TALK_MIRRORS, .little);
        for (sp.animations[image_mod.DIRS_ANIM_END..]) |steps| try write_steps(writer, steps);
    }
    for (art.looks) |lk| {
        try writer.writeInt(u32, lk.mirror & image_mod.TALK_MIRRORS, .little);
        for (lk.animations[image_mod.DIRS_ANIM_END..]) |steps| try write_steps(writer, steps);
    }
}

/// Untrusted input: the counts must match the sprites and looks already read, the mirror bits
/// name only talk loops, and `art.validate()` checks every frame.
fn read_art_talks(allocator: std.mem.Allocator, reader: anytype, art: *image_mod.Art) !void {
    const sprite_count = try reader.takeInt(u32, .little);
    const look_count = try reader.takeInt(u32, .little);
    if (sprite_count != art.sprites.len or look_count != art.looks.len) return error.InvalidImageBinding;
    const sprites: []image_mod.Sprite = @constCast(art.sprites);
    for (sprites) |*sp| {
        const mirror = try reader.takeInt(u32, .little);
        if (mirror & ~image_mod.TALK_MIRRORS != 0) return error.InvalidImageBinding;
        sp.mirror |= mirror;
        for (sp.animations[image_mod.DIRS_ANIM_END..]) |*steps| steps.* = try read_steps(allocator, reader);
    }
    const looks: []image_mod.Look = @constCast(art.looks);
    for (looks) |*lk| {
        const mirror = try reader.takeInt(u32, .little);
        if (mirror & ~image_mod.TALK_MIRRORS != 0) return error.InvalidImageBinding;
        lk.mirror |= mirror;
        for (lk.animations[image_mod.DIRS_ANIM_END..]) |*steps| steps.* = try read_steps(allocator, reader);
    }
    art.validate() catch |err| return switch (err) {
        error.InvalidImageBinding => error.InvalidImageBinding,
        else => err,
    };
}

/// Untrusted input: the counts must match the sprites and looks already read, a mirror set
/// names only loops this reader knows, and `art.validate()` checks every frame.
fn read_art_directions(allocator: std.mem.Allocator, reader: anytype, art: *image_mod.Art) !void {
    const sprite_count = try reader.takeInt(u32, .little);
    const look_count = try reader.takeInt(u32, .little);
    if (sprite_count != art.sprites.len or look_count != art.looks.len) return error.InvalidImageBinding;
    // `DIRS` carries the walk and stand loops only; talk loops and their mirrors are `TALK`'s
    // (D-298), which is read after this and adds its bits.
    const known = image_mod.DIRS_MIRRORS;
    const sprites: []image_mod.Sprite = @constCast(art.sprites);
    for (sprites) |*sp| {
        sp.mirror = try reader.takeInt(u32, .little);
        if (sp.mirror & ~known != 0) return error.InvalidImageBinding;
        for (sp.animations[image_mod.LEGACY_ANIM_COUNT..image_mod.DIRS_ANIM_END]) |*steps| steps.* = try read_steps(allocator, reader);
    }
    const looks: []image_mod.Look = @constCast(art.looks);
    for (looks) |*lk| {
        lk.mirror = try reader.takeInt(u32, .little);
        if (lk.mirror & ~known != 0) return error.InvalidImageBinding;
        for (lk.animations[image_mod.LEGACY_ANIM_COUNT..image_mod.DIRS_ANIM_END]) |*steps| steps.* = try read_steps(allocator, reader);
    }
    art.validate() catch |err| return switch (err) {
        error.InvalidImageBinding => error.InvalidImageBinding,
        else => err,
    };
}

/// Version 1 `LAYR` (D-279): per layer its scene and image, then each rule's kind, colour,
/// baseline, and prop.
fn write_art_layers(writer: anytype, art: image_mod.Art) !void {
    try writer.writeInt(u16, @intCast(art.layers.len), .little);
    for (art.layers) |layer| {
        try writer.writeInt(u32, layer.scene.to_int(), .little);
        try writer.writeInt(u16, layer.image, .little);
        try writer.writeInt(u16, @intCast(layer.rules.len), .little);
        for (layer.rules) |rule| {
            try writer.writeAll(&.{ @intFromEnum(rule.kind), rule.colour.r, rule.colour.g, rule.colour.b });
            try writer.writeInt(u16, rule.y, .little);
            try writer.writeInt(u32, rule.prop.to_int(), .little);
        }
    }
}

/// Untrusted input: counts are bounded before allocating, every entity must exist, a kind is
/// one the reader knows, and `art.validate()` checks images, sizes, rules, and duplicates.
fn read_art_layers(allocator: std.mem.Allocator, world: *const World, reader: anytype, art: *image_mod.Art) !void {
    const count = try reader.takeInt(u16, .little);
    if (count == 0 or count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
    const layers = try allocator.alloc(image_mod.Layer, count);
    for (layers) |*l| l.* = .{ .scene = .none, .image = 0, .rules = &.{} };
    art.layers = layers;
    for (layers) |*layer| {
        layer.scene = EntityId.from_int(try reader.takeInt(u32, .little));
        if (world.get_entity_name(layer.scene) == null) return error.InvalidImageBinding;
        layer.image = try reader.takeInt(u16, .little);
        const n = try reader.takeInt(u16, .little);
        if (n == 0 or n > image_mod.MAX_LAYER_RULES) return error.InvalidImageBinding;
        const rules = try allocator.alloc(image_mod.LayerRule, n);
        layer.rules = rules;
        for (rules) |*rule| {
            var head: [4]u8 = undefined;
            try reader.readSliceAll(&head);
            if (head[0] > @intFromEnum(image_mod.LayerKind.no_go)) return error.InvalidImageBinding;
            const kind: image_mod.LayerKind = @enumFromInt(head[0]);
            const y = try reader.takeInt(u16, .little);
            const prop = EntityId.from_int(try reader.takeInt(u32, .little));
            if (prop != .none and world.get_entity_name(prop) == null) return error.InvalidImageBinding;
            rule.* = .{ .kind = kind, .colour = .{ .r = head[1], .g = head[2], .b = head[3] }, .y = y, .prop = prop };
        }
    }
    try art.validate();
}

/// Untrusted input: entities must exist; `dilemma.validate` checks the axis, the axis entity,
/// and the points when the whole set is validated.
fn read_appeals(allocator: std.mem.Allocator, world: *const World, reader: anytype) ![]const dilemma_mod.Appeal {
    const count = try reader.takeByte();
    if (count > dilemma_mod.MAX_APPEALS) return error.InvalidDilemmaConfig;
    const appeals = try allocator.alloc(dilemma_mod.Appeal, count);
    errdefer allocator.free(appeals);
    for (appeals) |*appeal| appeal.* = .{
        .axis = RelationKind.from_int(try reader.takeInt(u16, .little)),
        .entity = try read_entity_ref(world, reader),
        .points = try reader.takeInt(i32, .little),
    };
    return appeals;
}

/// Untrusted input: the axis must be a bounded relation; the generated accumulator and step
/// relations are interned from its name, as the compiler does, and validated with the dilemma.
fn read_drifts(allocator: std.mem.Allocator, world: *World, reader: anytype) ![]const dilemma_mod.Drift {
    const count = try reader.takeByte();
    if (count > dilemma_mod.MAX_DRIFTS) return error.InvalidDilemmaConfig;
    const drifts = try allocator.alloc(dilemma_mod.Drift, count);
    errdefer allocator.free(drifts);
    for (drifts) |*drift| {
        const axis = RelationKind.from_int(try reader.takeInt(u16, .little));
        if (world.axis_bound(axis) == null) return error.InvalidDilemmaConfig;
        const points = try reader.takeInt(i32, .little);
        const clause = try read_decision_clause(world, reader);
        const rels = dilemma_mod.drift_relations(world, axis) catch return error.InvalidDilemmaConfig;
        drift.* = .{ .axis = axis, .points = points, .clause = clause, .accumulator = rels.accumulator, .spent = rels.spent };
    }
    return drifts;
}

/// Untrusted input: counts are bounded and entities must exist; the caller validates the whole
/// set against the loaded axes, decisions, and red lines, as the compiler does (P45-03).
fn read_dilemma(allocator: std.mem.Allocator, world: *World, axes: []const value_mod.Axis, reader: anytype) !dilemma_mod.Declaration {
    const entity = try read_entity_ref(world, reader);
    const actor = try read_entity_ref(world, reader);
    const cue = try read_entity_ref(world, reader);
    const clause_count = try reader.takeByte();
    if (clause_count == 0 or clause_count > dilemma_mod.MAX_CLAUSES) return error.InvalidDilemmaConfig;
    const clauses = try allocator.alloc(decision_mod.Clause, clause_count);
    errdefer allocator.free(clauses);
    for (clauses) |*clause| clause.* = try read_decision_clause(world, reader);
    const axis = RelationKind.from_int(try reader.takeInt(u16, .little));
    const counter = RelationKind.from_int(try reader.takeInt(u16, .little));
    const lean_count = try reader.takeByte();
    if (lean_count > dilemma_mod.MAX_LEANS) return error.InvalidDilemmaConfig;
    const leans = try allocator.alloc(dilemma_mod.Lean, lean_count);
    errdefer allocator.free(leans);
    for (leans) |*lean| lean.* = .{
        .points = try reader.takeInt(i32, .little),
        .clause = try read_decision_clause(world, reader),
    };
    var responses: [dilemma_mod.TIER_COUNT]dilemma_mod.Response = undefined;
    for (&responses) |*response| response.* = .{
        .line = try read_entity_ref(world, reader),
        .action = try read_entity_ref(world, reader),
    };
    const drifts = try read_drifts(allocator, world, reader);
    errdefer allocator.free(drifts);
    // Each drift line takes its axis's points per step, as the compiler does (D-183).
    for (@constCast(drifts)) |*drift| drift.step = value_mod.drift_step_of(axes, drift.axis);
    const appeals = try read_appeals(allocator, world, reader);
    errdefer allocator.free(appeals);
    const numbers = try reader.takeArray(3);
    return .{ .dilemma = .{
        .entity = entity,
        .actor = actor,
        .cue = cue,
        .clauses = clauses,
        .axis = axis,
        .counter = counter,
        .leans = leans,
        .responses = responses,
        .drifts = drifts,
        .appeals = appeals,
        .strong_at = numbers[0],
        .moderate_at = numbers[1],
        .drift_cap = numbers[2],
    } };
}

/// Untrusted input: counts are bounded and entities must exist; the caller validates the sets
/// against the loaded decisions, as the compiler does (P45-02).
fn read_red_lines(allocator: std.mem.Allocator, world: *const World, reader: anytype) !decision_mod.RedLineDeclaration {
    const actor = try read_entity_ref(world, reader);
    const count = try reader.takeByte();
    if (count == 0 or count > decision_mod.MAX_RED_LINES) return error.InvalidRedLineConfig;
    const options = try allocator.alloc(EntityId, count);
    errdefer allocator.free(options);
    for (options) |*option| option.* = try read_entity_ref(world, reader);
    return .{ .red_lines = .{ .actor = actor, .options = options } };
}

/// Writes the value axes (P45-01): each axis's property relation and its two pole entities.
fn write_axes(writer: anytype, compiled: *const CompiledProgram) !void {
    try writer.writeInt(u32, @intCast(compiled.axes.items.len), .little);
    for (compiled.axes.items) |axis| {
        try writer.writeInt(u16, axis.relation.to_int(), .little);
        for (axis.poles) |pole| try writer.writeInt(u32, pole.to_int(), .little);
        try writer.writeByte(axis.drift_step);
    }
}

/// Untrusted input: the relation must already be a property in the package's relation table,
/// the poles must be entities, and the loader bounds the relation before validating, so a
/// package cannot declare an axis whose range differs from the compiler's (D-144).
fn read_axis(world: *World, reader: anytype) !value_mod.Axis {
    const relation = RelationKind.from_int(try reader.takeInt(u16, .little));
    const meta = world.get_relation_meta(relation) orelse return error.InvalidAxisConfig;
    if (meta.rel_type != .property) return error.InvalidAxisConfig;
    const axis = value_mod.Axis{
        .relation = relation,
        .poles = .{ try read_entity_ref(world, reader), try read_entity_ref(world, reader) },
        .drift_step = try reader.takeByte(),
    };
    world.bound_relation(relation, value_mod.MIN, value_mod.MAX) catch return error.InvalidAxisConfig;
    value_mod.validate(world, axis) catch return error.InvalidAxisConfig;
    return axis;
}

/// Writes one trigger or scoring line; a null subject or object is the `_` wildcard.
fn write_decision_clause(world: *const World, writer: anytype, clause: decision_mod.Clause) !void {
    try write_text_ref(world, writer, clause.relation);
    try writer.writeInt(u32, if (clause.subject) |e| e.to_int() else 0, .little);
    try writer.writeInt(u32, if (clause.object) |e| e.to_int() else 0, .little);
    try writer.writeByte(if (clause.negated) 1 else 0);
}

/// Marks a cue parameter with no guard variable slot in a package (D-072).
const NO_GUARD_SLOT: u8 = 0xFF;
const MAX_CUE_GUARDS: u32 = 4096;
const MAX_GUARD_CLAUSES: u16 = 64;

fn write_pattern_term(writer: anytype, term: PatternTerm) !void {
    switch (term) {
        .wildcard => {
            try writer.writeByte(0);
            try writer.writeInt(u32, 0, .little);
        },
        .constant => |val| {
            try writer.writeByte(1);
            try writer.writeInt(u32, val, .little);
        },
        .variable => |v| {
            try writer.writeByte(2);
            try writer.writeInt(u32, @as(u32, v), .little);
        },
    }
}

fn write_pattern_clause(writer: anytype, clause: PatternClause) !void {
    try writer.writeInt(u16, clause.relation.to_int(), .little);
    try write_pattern_term(writer, clause.subject);
    try write_pattern_term(writer, clause.object);
}

/// Untrusted input: a variable index must name one of the eight binding slots
/// (`VariableBindings`); a larger value would truncate when narrowed to `u8`.
fn read_pattern_term(reader: anytype) !PatternTerm {
    const tag = try reader.takeByte();
    const val = try reader.takeInt(u32, .little);
    return switch (tag) {
        0 => .{ .wildcard = {} },
        1 => .{ .constant = val },
        2 => if (val < 8) .{ .variable = @intCast(val) } else error.InvalidPatternVariable,
        else => error.InvalidPatternTermTag,
    };
}

fn read_pattern_clause(reader: anytype) !PatternClause {
    const rel_kind = try reader.takeInt(u16, .little);
    return .{
        .relation = RelationKind.from_int(rel_kind),
        .subject = try read_pattern_term(reader),
        .object = try read_pattern_term(reader),
    };
}

fn read_entity_ref(world: *const World, reader: anytype) !EntityId {
    const raw = try reader.takeInt(u32, .little);
    if (world.get_entity_name(EntityId.from_int(raw)) == null) return error.InvalidProgramEntity;
    return EntityId.from_int(raw);
}

fn read_optional_index(reader: anytype) !?usize {
    const raw = try reader.takeInt(i32, .little);
    if (raw < -1) return error.InvalidProgramIndex;
    return if (raw < 0) null else @intCast(raw);
}

fn read_optional_waypoint(reader: anytype, waypoint_count: usize) !?spatial_mod.WaypointId {
    const raw = try reader.takeInt(i32, .little);
    if (raw < -1 or raw > waypoint_count or raw == 0) return error.InvalidProgramWaypoint;
    return if (raw < 0) null else @intCast(raw);
}

fn read_waypoint(reader: anytype, waypoint_count: usize) !spatial_mod.WaypointId {
    const value = try reader.takeInt(u16, .little);
    if (value == 0 or value > waypoint_count) return error.InvalidProgramWaypoint;
    return value;
}

fn read_activity(reader: anytype) !society_mod.Activity {
    const raw = try reader.takeByte();
    if (raw > @intFromEnum(society_mod.Activity.arrested)) return error.InvalidProgramActivity;
    return @enumFromInt(raw);
}

fn read_society_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype, waypoint_count: usize) !society_mod.Declaration {
    const need_count = try reader.takeInt(u32, .little);
    if (need_count == 0 or need_count > society_mod.MAX_NEEDS) return error.InvalidSocietyConfig;
    const needs = try allocator.alloc(society_mod.Need, need_count);
    errdefer allocator.free(needs);
    for (needs) |*need| {
        const name = try read_text_ref(world, reader);
        const worse_raw = try reader.takeByte();
        if (worse_raw > 1) return error.InvalidSocietyConfig;
        const max = try reader.takeInt(u32, .little);
        const rate = try reader.takeInt(u32, .little);
        const resting_rate = try reader.takeInt(u32, .little);
        const seek = try reader.takeInt(u32, .little);
        const kind = try reader.takeByte();
        need.* = .{
            .name = name,
            .worse = @enumFromInt(worse_raw),
            .max = max,
            .rate = rate,
            .resting_rate = resting_rate,
            .seek = seek,
            .satisfy = switch (kind) {
                0 => .{ .stay = .{
                    .at = try read_waypoint(reader, waypoint_count),
                    .restore = try reader.takeInt(u32, .little),
                    .until = try reader.takeInt(u32, .little),
                    .activity = try read_activity(reader),
                    .unaware = switch (try reader.takeByte()) {
                        0 => false,
                        1 => true,
                        else => return error.InvalidSocietyConfig,
                    },
                    .state = try read_text_ref(world, reader),
                    .verb = try read_text_ref(world, reader),
                } },
                1 => blk: {
                    const provider = try read_optional_index(reader);
                    const price = try reader.takeInt(u32, .little);
                    const relief = try reader.takeInt(u32, .little);
                    const floor = try reader.takeInt(u32, .little);
                    const critical_raw = try reader.takeInt(i64, .little);
                    if (critical_raw < -1 or critical_raw > std.math.maxInt(u32)) return error.InvalidSocietyConfig;
                    break :blk .{ .trade = .{
                        .provider = provider,
                        .price = price,
                        .relief = relief,
                        .floor = floor,
                        .critical = if (critical_raw < 0) null else @intCast(critical_raw),
                        .theft_relief = try reader.takeInt(u32, .little),
                        .theft_floor = try reader.takeInt(u32, .little),
                        .item = try read_text_ref(world, reader),
                    } };
                },
                else => return error.InvalidSocietyConfig,
            },
        };
    }

    const member_count = try reader.takeInt(u32, .little);
    if (member_count == 0 or member_count > society_mod.MAX_MEMBERS) return error.InvalidSocietyConfig;
    for (needs) |need| switch (need.satisfy) {
        .trade => |trade| if (trade.provider) |idx| if (idx >= member_count) return error.InvalidSocietyConfig,
        .stay => {},
    };
    const members = try allocator.alloc(society_mod.Member, member_count);
    var built: usize = 0;
    errdefer {
        for (members[0..built]) |member| {
            allocator.free(member.needs);
            allocator.free(member.routine.stops);
            allocator.free(member.owns);
            allocator.free(member.carries);
        }
        allocator.free(members);
    }
    for (members) |*member| {
        const entity = try read_entity_ref(world, reader);
        const member_need_count = try reader.takeInt(u32, .little);
        if (member_need_count != need_count) return error.InvalidSocietyConfig;
        const member_needs = try allocator.alloc(society_mod.MemberNeed, member_need_count);
        errdefer allocator.free(member_needs);
        for (member_needs) |*need| {
            const value = try reader.takeInt(u32, .little);
            const rate_raw = try reader.takeInt(i64, .little);
            if (rate_raw < -1 or rate_raw > std.math.maxInt(u32)) return error.InvalidSocietyConfig;
            const provider = try read_optional_index(reader);
            if (provider) |idx| if (idx >= member_count) return error.InvalidSocietyConfig;
            need.* = .{ .value = value, .rate = if (rate_raw < 0) null else @intCast(rate_raw), .provider = provider };
        }
        const gold = try reader.takeInt(u32, .little);
        const idle = try read_activity(reader);
        const routine_activity_raw = try reader.takeByte();
        if (routine_activity_raw != 255 and routine_activity_raw > @intFromEnum(society_mod.Activity.arrested)) return error.InvalidProgramActivity;
        const stop_count = try reader.takeInt(u16, .little);
        if (stop_count > society_mod.MAX_STOPS) return error.InvalidSocietyConfig;
        const stops = try allocator.alloc(spatial_mod.WaypointId, stop_count);
        errdefer allocator.free(stops);
        for (stops) |*stop| stop.* = try read_waypoint(reader, waypoint_count);
        const period = try reader.takeInt(u64, .little);
        const has_work = try reader.takeByte();
        const work: ?society_mod.Work = switch (has_work) {
            0 => null,
            1 => .{ .at = try read_waypoint(reader, waypoint_count), .every = try reader.takeInt(u64, .little), .earn = try reader.takeInt(u32, .little), .restock = switch (try reader.takeByte()) {
                0 => false,
                1 => true,
                else => return error.InvalidSocietyConfig,
            } },
            else => return error.InvalidSocietyConfig,
        };
        const has_merchant = try reader.takeByte();
        const merchant: ?society_mod.Merchant = switch (has_merchant) {
            0 => null,
            1 => .{ .post = try read_waypoint(reader, waypoint_count), .goods = try read_entity_ref(world, reader) },
            else => return error.InvalidSocietyConfig,
        };
        const member_flags = try reader.takeByte();
        if (member_flags > 3) return error.InvalidSocietyConfig;
        const broadcaster = (member_flags & 1) != 0;
        const is_enforcer = (member_flags & 2) != 0;
        const owns_count = try reader.takeInt(u16, .little);
        if (owns_count > MAX_SOCIETY_ITEMS) return error.InvalidSocietyConfig;
        const owns = try allocator.alloc(EntityId, owns_count);
        errdefer allocator.free(owns);
        for (owns) |*item| item.* = try read_entity_ref(world, reader);
        const carries_count = try reader.takeInt(u16, .little);
        if (carries_count > MAX_SOCIETY_ITEMS) return error.InvalidSocietyConfig;
        const carries = try allocator.alloc(EntityId, carries_count);
        errdefer allocator.free(carries);
        for (carries) |*item| item.* = try read_entity_ref(world, reader);
        member.* = .{
            .entity = entity,
            .needs = member_needs,
            .gold = gold,
            .idle = idle,
            .routine = .{ .activity = if (routine_activity_raw == 255) null else @enumFromInt(routine_activity_raw), .stops = stops, .period = period, .work = work },
            .merchant = merchant,
            .broadcaster = broadcaster,
            .enforcer = is_enforcer,
            .owns = owns,
            .carries = carries,
        };
        built += 1;
    }

    const enforcer = try read_optional_index(reader);
    if (enforcer) |idx| if (idx >= member_count) return error.InvalidSocietyConfig;
    const holding = try read_optional_waypoint(reader, waypoint_count);
    const gathering = try read_waypoint(reader, waypoint_count);
    const flight_to = try read_waypoint(reader, waypoint_count);
    const flight_then = try read_optional_waypoint(reader, waypoint_count);
    const flight_every = try reader.takeInt(u64, .little);
    const radii = society_mod.Radii{
        .witness = try reader.takeInt(i32, .little),
        .culprit = try reader.takeInt(i32, .little),
        .rumor = try reader.takeInt(i32, .little),
        .arrest = try reader.takeInt(i32, .little),
    };
    const witness_grudge_ticks = try reader.takeInt(u64, .little);
    const rumor_grudge_ticks = try reader.takeInt(u64, .little);
    const warrant_priority = try reader.takeInt(u16, .little);
    const currency_unit = try read_text_ref(world, reader);
    var relation_names: [14][]const u8 = undefined;
    for (&relation_names) |*name| name.* = try read_text_ref(world, reader);
    const friend_count = try reader.takeInt(u32, .little);
    if (friend_count > society_mod.MAX_MEMBERS * society_mod.MAX_MEMBERS) return error.InvalidSocietyConfig;
    const friends = try allocator.alloc(society_mod.FriendLink, friend_count);
    errdefer allocator.free(friends);
    for (friends) |*friend| friend.* = .{ .a = try read_entity_ref(world, reader), .b = try read_entity_ref(world, reader) };
    return .{ .config = .{
        .needs = needs,
        .members = members,
        .enforcer = enforcer,
        .holding = holding,
        .gathering = gathering,
        .flight = .{ .to = flight_to, .then = flight_then, .every = flight_every },
        .radii = radii,
        .witness_grudge_ticks = witness_grudge_ticks,
        .rumor_grudge_ticks = rumor_grudge_ticks,
        .warrant_priority = warrant_priority,
        .currency_unit = currency_unit,
        .relations = .{
            .currency = relation_names[0],
            .activity = relation_names[1],
            .tending = relation_names[2],
            .friend = relation_names[3],
            .rival = relation_names[4],
            .grudge = relation_names[5],
            .owns = relation_names[6],
            .carries = relation_names[7],
            .stolen_from = relation_names[8],
            .crime_scene = relation_names[9],
            .witnessed = relation_names[10],
            .knows_rumor = relation_names[11],
            .warrant_for = relation_names[12],
            .arrested = relation_names[13],
        },
        .friends = friends,
    } };
}

fn read_duel_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !duel_mod.Declaration {
    const pair_count = try reader.takeInt(u32, .little);
    if (pair_count == 0 or pair_count > duel_mod.MAX_PAIRS) return error.InvalidDuelConfig;
    const pairs = try allocator.alloc(duel_mod.Pair, pair_count);
    var built: usize = 0;
    errdefer {
        for (pairs[0..built]) |pair| allocator.free(pair.variants);
        allocator.free(pairs);
    }
    for (pairs) |*pair| {
        const name = try read_text_ref(world, reader);
        const challenge = try read_text_ref(world, reader);
        const reply = try read_text_ref(world, reader);
        const variant_count = try reader.takeByte();
        if (variant_count >= duel_mod.MAX_TIERS) return error.InvalidDuelConfig;
        const variants = try allocator.alloc([]const u8, variant_count);
        errdefer allocator.free(variants);
        for (variants) |*variant| variant.* = try read_text_ref(world, reader);
        pair.* = .{ .name = name, .challenge = challenge, .reply = reply, .variants = variants };
        built += 1;
    }
    const fallback_count = try reader.takeByte();
    const fallback_limit: usize = duel_mod.MAX_FALLBACKS;
    if (fallback_count > fallback_limit) return error.InvalidDuelConfig;
    const fallbacks = try allocator.alloc([]const u8, fallback_count);
    errdefer allocator.free(fallbacks);
    for (fallbacks) |*line| line.* = try read_text_ref(world, reader);
    const win_raw = try reader.takeInt(i64, .little);
    if (win_raw < -1 or win_raw > std.math.maxInt(u32)) return error.InvalidDuelConfig;
    var relations: [7][]const u8 = undefined;
    for (&relations) |*name| name.* = try read_text_ref(world, reader);
    const count_relation = try read_text_ref(world, reader);
    const calm_label = try read_text_ref(world, reader);
    const stage_count = try reader.takeByte();
    if (stage_count == 0 or stage_count > duel_mod.MAX_STAGES) return error.InvalidFatigueConfig;
    const stages = try allocator.alloc(duel_mod.Stage, stage_count);
    errdefer allocator.free(stages);
    for (stages) |*stage| stage.* = .{ .relation = try read_text_ref(world, reader), .at = try reader.takeInt(u32, .little), .ttl = try reader.takeInt(u64, .little), .label = try read_text_ref(world, reader) };
    const tier_count = try reader.takeByte();
    const tiers = try allocator.alloc(duel_mod.TierAssignment, tier_count);
    errdefer allocator.free(tiers);
    for (tiers) |*tier| tier.* = .{ .opponent = try read_entity_ref(world, reader), .tier = try reader.takeInt(u32, .little) };
    return .{
        .config = .{
            .pairs = pairs,
            .fallbacks = fallbacks,
            .win_at = if (win_raw < 0) null else @intCast(win_raw),
            .relations = .{ .heard = relations[0], .mastered = relations[1], .counters = relations[2], .variant_of = relations[3], .tier = relations[4], .advantage = relations[5], .wins = relations[6] },
        },
        .fatigue = .{ .stages = stages, .count_relation = count_relation, .calm_label = calm_label },
        .tiers = tiers,
    };
}

/// Untrusted input: entity references, geometry, cell indexes, and attribute bytes are checked
/// before anything reaches the World or SpatialSystem. The cell count is bounded by the grid
/// area times the attribute count, the largest layout a valid declaration can hold.
fn read_grid_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !grid_mod.Declaration {
    const grid = grid_mod.Grid{
        .entity = try read_entity_ref(world, reader),
        .room = try read_entity_ref(world, reader),
        .width = try reader.takeInt(u16, .little),
        .height = try reader.takeInt(u16, .little),
        .cell_size = try reader.takeInt(u32, .little),
        .origin_x = try reader.takeInt(i32, .little),
        .origin_y = try reader.takeInt(i32, .little),
    };
    grid_mod.validate_grid(grid) catch return error.InvalidGridConfig;
    const attribute_count: usize = std.meta.tags(grid_mod.Attribute).len;
    const cell_count = try reader.takeInt(u32, .little);
    if (cell_count > grid.cell_count() * attribute_count) return error.InvalidGridConfig;
    const cells = try allocator.alloc(grid_mod.InitialCell, cell_count);
    errdefer allocator.free(cells);
    for (cells) |*cell| {
        const index = try reader.takeInt(u32, .little);
        const raw = try reader.takeByte();
        if (raw >= attribute_count) return error.InvalidGridConfig;
        cell.* = .{ .index = index, .attribute = @enumFromInt(raw) };
    }
    var rules = grid_mod.Rules{};
    rules.burn_ticks = try reader.takeInt(u32, .little);
    rules.spread_ticks = try reader.takeInt(u32, .little);
    rules.dissipate_ticks = try reader.takeInt(u32, .little);
    rules.flow_ticks = try reader.takeInt(u32, .little);
    const declaration = grid_mod.Declaration{ .grid = grid, .cells = cells, .rules = rules };
    declaration.validate() catch return error.InvalidGridConfig;
    return declaration;
}

/// Untrusted input: every entity and text reference, the clause count, and flag bytes are
/// checked before the agenda reaches the World.
fn read_agenda_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !agency_mod.Declaration {
    const entity = try read_entity_ref(world, reader);
    const actor = try read_entity_ref(world, reader);
    const target = try read_entity_ref(world, reader);
    const priority = try reader.takeInt(u16, .little);
    const cooldown_ticks = try reader.takeInt(u32, .little);
    const once = try read_flag(reader);
    const clause_count = try reader.takeByte();
    if (clause_count == 0 or clause_count > agency_mod.MAX_CLAUSES) return error.InvalidAgendaConfig;
    const clauses = try allocator.alloc(agency_mod.Clause, clause_count);
    errdefer allocator.free(clauses);
    for (clauses) |*clause| {
        clause.* = .{
            .relation = try read_text_ref(world, reader),
            .subject = try read_optional_entity_ref(world, reader),
            .object = try read_optional_entity_ref(world, reader),
            .negated = try read_flag(reader),
        };
    }
    const agenda = agency_mod.Agenda{
        .entity = entity,
        .actor = actor,
        .target = target,
        .priority = priority,
        .cooldown_ticks = cooldown_ticks,
        .once = once,
        .clauses = clauses,
    };
    agency_mod.validate(agenda) catch return error.InvalidAgendaConfig;
    return .{ .agenda = agenda };
}

/// Untrusted input: every entity and text reference, count, tier byte, and hint string is
/// checked before the need reaches the program.
fn read_goal_need(allocator: std.mem.Allocator, world: *const World, reader: anytype) !hint_mod.Need {
    const entity = try read_entity_ref(world, reader);
    const relation = try read_text_ref(world, reader);
    const subject = try read_optional_entity_ref(world, reader);
    const object = try read_optional_entity_ref(world, reader);
    const room = try read_optional_entity_ref(world, reader);
    const after_count = try reader.takeByte();
    if (after_count > hint_mod.MAX_AFTER) return error.InvalidGoalConfig;
    const after = try allocator.alloc(EntityId, after_count);
    errdefer allocator.free(after);
    for (after) |*prerequisite| prerequisite.* = try read_entity_ref(world, reader);
    const hint_count = try reader.takeByte();
    if (hint_count > hint_mod.MAX_TIERS) return error.InvalidGoalConfig;
    const hints = try allocator.alloc(hint_mod.Authored, hint_count);
    var made: usize = 0;
    errdefer {
        for (hints[0..made]) |hint| allocator.free(hint.text);
        allocator.free(hints);
    }
    for (hints) |*hint| {
        const tier = hint_mod.Tier.fromInt(try reader.takeByte()) orelse return error.InvalidGoalConfig;
        hint.* = .{ .tier = tier, .text = try read_str(allocator, reader) };
        made += 1;
    }
    return .{
        .entity = entity,
        .relation = relation,
        .subject = subject,
        .object = object,
        .after = after,
        .room = room,
        .hints = hints,
    };
}

fn read_goal_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !hint_mod.Declaration {
    const entity = try read_entity_ref(world, reader);
    const need_count = try reader.takeInt(u32, .little);
    if (need_count == 0 or need_count > hint_mod.MAX_NEEDS) return error.InvalidGoalConfig;
    const needs = try allocator.alloc(hint_mod.Need, need_count);
    var made: usize = 0;
    errdefer {
        for (needs[0..made]) |need| {
            for (need.hints) |hint| allocator.free(hint.text);
            allocator.free(need.hints);
            allocator.free(need.after);
        }
        allocator.free(needs);
    }
    while (made < needs.len) : (made += 1) needs[made] = try read_goal_need(allocator, world, reader);
    const declaration = hint_mod.Declaration{ .goal = .{ .entity = entity, .needs = needs } };
    hint_mod.validate(declaration) catch return error.InvalidGoalConfig;
    return declaration;
}

/// Untrusted input: counts are bounded, entity ids must exist, and the book is validated again
/// so a package cannot resolve a triple the compiler would have rejected (P44-04).
fn read_decision_clause(world: *const World, reader: anytype) !decision_mod.Clause {
    return .{
        .relation = try read_text_ref(world, reader),
        .subject = try read_optional_entity_ref(world, reader),
        .object = try read_optional_entity_ref(world, reader),
        .negated = try read_flag(reader),
    };
}

fn read_decision_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !decision_mod.Declaration {
    const entity = try read_entity_ref(world, reader);
    const actor = try read_entity_ref(world, reader);
    const cue = try read_entity_ref(world, reader);
    const clause_count = try reader.takeByte();
    if (clause_count == 0 or clause_count > decision_mod.MAX_CLAUSES) return error.InvalidDecisionConfig;
    const clauses = try allocator.alloc(decision_mod.Clause, clause_count);
    errdefer allocator.free(clauses);
    for (clauses) |*clause| clause.* = try read_decision_clause(world, reader);
    const option_count = try reader.takeByte();
    if (option_count == 0 or option_count > decision_mod.MAX_OPTIONS) return error.InvalidDecisionConfig;
    const options = try allocator.alloc(decision_mod.Option, option_count);
    var built: usize = 0;
    errdefer {
        for (options[0..built]) |option| allocator.free(option.picks);
        allocator.free(options);
    }
    for (options) |*option| {
        const option_entity = try read_entity_ref(world, reader);
        const pick_count = try reader.takeByte();
        if (pick_count == 0 or pick_count > decision_mod.MAX_PICKS) return error.InvalidDecisionConfig;
        const picks = try allocator.alloc(decision_mod.Pick, pick_count);
        errdefer allocator.free(picks);
        for (picks) |*pick| pick.* = .{
            .points = try reader.takeInt(i32, .little),
            .clause = try read_decision_clause(world, reader),
        };
        option.* = .{ .entity = option_entity, .picks = picks };
        built += 1;
    }
    const decision = decision_mod.Decision{
        .entity = entity,
        .actor = actor,
        .cue = cue,
        .clauses = clauses,
        .options = options,
    };
    decision_mod.validate(decision) catch return error.InvalidDecisionConfig;
    return .{ .decision = decision };
}

fn read_spellbook_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !spell_mod.Declaration {
    const entity = try read_entity_ref(world, reader);
    const word_count = try reader.takeInt(u32, .little);
    if (word_count == 0 or word_count > spell_mod.MAX_WORDS) return error.InvalidSpellbookConfig;
    const words = try allocator.alloc(spell_mod.Word, word_count);
    errdefer allocator.free(words);
    for (words) |*word| {
        word.entity = try read_entity_ref(world, reader);
        word.kind = spell_mod.Kind.fromInt(try reader.takeByte()) orelse return error.InvalidSpellbookConfig;
        word.tier = try reader.takeInt(u16, .little);
    }
    const spell_count = try reader.takeInt(u32, .little);
    if (spell_count == 0 or spell_count > spell_mod.MAX_SPELLS) return error.InvalidSpellbookConfig;
    const spells = try allocator.alloc(spell_mod.Spell, spell_count);
    errdefer allocator.free(spells);
    for (spells) |*spell| {
        spell.entity = try read_entity_ref(world, reader);
        for (&spell.words) |*word| word.* = try read_entity_ref(world, reader);
    }
    const declaration = spell_mod.Declaration{ .book = .{ .entity = entity, .words = words, .spells = spells } };
    spell_mod.validate(declaration) catch return error.InvalidSpellbookConfig;
    return declaration;
}

/// Untrusted input: frame text must parse, and alias entities, phrase counts, and phrase
/// characters are checked before use.
fn read_command_declaration(allocator: std.mem.Allocator, reader: anytype) !command_mod.CommandDecl {
    const cue = try read_str(allocator, reader);
    errdefer allocator.free(cue);
    const text = try read_str(allocator, reader);
    errdefer allocator.free(text);
    const decl = command_mod.CommandDecl{ .cue = cue, .text = text };
    _ = decl.frame() catch return error.InvalidCommandConfig;
    return decl;
}

fn read_alias_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !command_mod.AliasDecl {
    const entity = try read_entity_ref(world, reader);
    const count = try reader.takeByte();
    if (count == 0 or count > command_mod.MAX_ALIAS_PHRASES) return error.InvalidCommandConfig;
    const phrases = try allocator.alloc([]const u8, count);
    var made: usize = 0;
    errdefer {
        for (phrases[0..made]) |p| allocator.free(p);
        allocator.free(phrases);
    }
    for (phrases) |*phrase| {
        phrase.* = try read_str(allocator, reader);
        made += 1;
    }
    const decl = command_mod.AliasDecl{ .entity = entity, .phrases = phrases };
    decl.validate() catch return error.InvalidCommandConfig;
    return decl;
}

/// Untrusted input: scene counts are bounded and every part's MML is parsed again, so a
/// package cannot hand the audio thread a score the compiler would have rejected.
fn read_score_declaration_with(allocator: std.mem.Allocator, reader: anytype, resolver: mml.InstrumentResolver) !mml.ScoreDecl {
    var decl = mml.ScoreDecl{ .name = try read_str(allocator, reader) };
    var scenes_made: usize = 0;
    var parts_made: usize = 0;
    var scenes: []([]const u8) = &.{};
    errdefer {
        allocator.free(decl.name);
        for (scenes[0..scenes_made]) |scene| allocator.free(scene);
        allocator.free(scenes);
        for (decl.parts[0..parts_made]) |text| allocator.free(text);
    }
    const scene_count = try reader.takeByte();
    if (scene_count > mml.MAX_SCORE_SCENES) return error.InvalidScoreConfig;
    scenes = try allocator.alloc([]const u8, scene_count);
    for (scenes) |*scene| {
        scene.* = try read_str(allocator, reader);
        scenes_made += 1;
    }
    for (&decl.parts) |*text| {
        text.* = try read_str(allocator, reader);
        parts_made += 1;
    }
    decl.scenes = scenes;
    if (decl.name.len == 0) return error.InvalidScoreConfig;
    var diag = mml.Diagnostic{};
    var part: usize = 0;
    decl.validate_with(allocator, resolver, &diag, &part) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidScore => error.InvalidScoreConfig,
    };
    // The world's music clock reads the score's marks (P63-02, D-300).
    decl.clock = decl.build_clock(allocator, &diag, &part) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidScore => error.InvalidScoreConfig,
    };
    return decl;
}

fn write_fm_op(w: anytype, op: mml.FmOp) !void {
    try w.writeByte(op.mult);
    try w.writeInt(i32, op.detune, .little);
    try w.writeByte(@intFromEnum(op.wave));
    try w.writeByte(op.level);
    try w.writeInt(u16, op.attack, .little);
    try w.writeInt(u16, op.decay, .little);
    try w.writeInt(u16, op.sustain, .little);
    try w.writeInt(u16, op.release, .little);
}

fn read_fm_op(reader: anytype) !mml.FmOp {
    const mult = try reader.takeByte();
    if (mult == 0) return error.InvalidScoreConfig;
    const detune = try reader.takeInt(i32, .little);
    const wave_byte = try reader.takeByte();
    const wave = std.enums.fromInt(mml.FmWave, wave_byte) orelse return error.InvalidScoreConfig;
    const level = try reader.takeByte();
    const attack = try reader.takeInt(u16, .little);
    const decay = try reader.takeInt(u16, .little);
    const sustain = try reader.takeInt(u16, .little);
    if (sustain > 256) return error.InvalidScoreConfig;
    const release = try reader.takeInt(u16, .little);
    return .{
        .mult = mult,
        .detune = detune,
        .wave = wave,
        .level = level,
        .attack = attack,
        .decay = decay,
        .sustain = sustain,
        .release = release,
    };
}

fn write_fm_patches(w: anytype, patches: []const mml.FmPatchDecl) !void {
    try w.writeByte(@intCast(patches.len));
    for (patches) |decl| {
        try write_str(w, decl.name);
        try w.writeByte(@intFromEnum(decl.patch.algorithm));
        try w.writeByte(@intCast(decl.patch.feedback));
        try write_fm_op(w, decl.patch.modulator);
        try write_fm_op(w, decl.patch.carrier);
    }
}

fn valid_instrument_name(name: []const u8) bool {
    if (name.len == 0 or name.len > mml.MAX_INSTRUMENT_NAME) return false;
    for (name) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn read_fm_patches(allocator: std.mem.Allocator, reader: anytype, out: *std.array_list.Managed(mml.FmPatchDecl)) !void {
    const count = try reader.takeByte();
    if (count == 0 or count > mml.MAX_CUSTOM_FM) return error.InvalidScoreConfig;
    for (0..count) |_| {
        const name = try read_str(allocator, reader);
        errdefer allocator.free(name);
        if (!valid_instrument_name(name)) return error.InvalidScoreConfig;
        for (out.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return error.InvalidScoreConfig;
        }
        const algo_byte = try reader.takeByte();
        const algorithm = std.enums.fromInt(mml.FmAlgorithm, algo_byte) orelse return error.InvalidScoreConfig;
        const fb_byte = try reader.takeByte();
        if (fb_byte > 7) return error.InvalidScoreConfig;
        const modulator = try read_fm_op(reader);
        const carrier = try read_fm_op(reader);
        try out.append(.{
            .name = name,
            .patch = .{
                .algorithm = algorithm,
                .feedback = @intCast(fb_byte),
                .modulator = modulator,
                .carrier = carrier,
            },
        });
    }
}

fn write_sid_patches(w: anytype, patches: []const mml.SidPatchDecl) !void {
    try w.writeByte(@intCast(patches.len));
    for (patches) |decl| {
        const p = decl.patch;
        try write_str(w, decl.name);
        const wave_mask: u8 = (@as(u8, @intFromBool(p.wave.triangle))) |
            (@as(u8, @intFromBool(p.wave.saw)) << 1) |
            (@as(u8, @intFromBool(p.wave.pulse)) << 2) |
            (@as(u8, @intFromBool(p.wave.noise)) << 3);
        try w.writeByte(wave_mask);
        try w.writeInt(u16, p.duty, .little);
        try w.writeInt(u32, p.pwm_rate, .little);
        try w.writeInt(u16, p.pwm_depth, .little);
        const sync_flags: u8 = (@as(u8, @intFromBool(p.hard_sync))) | (@as(u8, @intFromBool(p.ring_mod)) << 1);
        try w.writeByte(sync_flags);
        try w.writeByte(@bitCast(p.sync_semitones));
        try w.writeInt(i32, p.sync_detune, .little);
        try w.writeByte(@intFromEnum(p.filter_mode));
        try w.writeInt(u16, p.cutoff, .little);
        try w.writeInt(i16, p.cutoff_sweep, .little);
        try w.writeByte(p.resonance);
        try w.writeInt(u16, p.attack, .little);
        try w.writeInt(u16, p.decay, .little);
        try w.writeInt(u16, p.sustain, .little);
        try w.writeInt(u16, p.release, .little);
        try w.writeByte(p.arp_len);
        for (p.arp_offsets) |off| try w.writeByte(@bitCast(off));
        try w.writeInt(u16, p.arp_samples, .little);
    }
}

fn read_sid_patches(
    allocator: std.mem.Allocator,
    reader: anytype,
    fm_patches: []const mml.FmPatchDecl,
    out: *std.array_list.Managed(mml.SidPatchDecl),
) !void {
    const count = try reader.takeByte();
    if (count == 0 or count > mml.MAX_CUSTOM_SID) return error.InvalidScoreConfig;
    for (0..count) |_| {
        const name = try read_str(allocator, reader);
        errdefer allocator.free(name);
        if (!valid_instrument_name(name)) return error.InvalidScoreConfig;
        for (fm_patches) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return error.InvalidScoreConfig;
        }
        for (out.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return error.InvalidScoreConfig;
        }
        const wave_mask = try reader.takeByte();
        if (wave_mask == 0 or (wave_mask & ~@as(u8, 0x0F)) != 0) return error.InvalidScoreConfig;
        const duty = try reader.takeInt(u16, .little);
        if (duty < 2048 or duty > 63488) return error.InvalidScoreConfig;
        const pwm_rate = try reader.takeInt(u32, .little);
        const pwm_depth = try reader.takeInt(u16, .little);
        const sync_flags = try reader.takeByte();
        if ((sync_flags & ~@as(u8, 0x03)) != 0) return error.InvalidScoreConfig;
        const sync_semitones: i8 = @bitCast(try reader.takeByte());
        if (sync_semitones < -24 or sync_semitones > 24) return error.InvalidScoreConfig;
        const sync_detune = try reader.takeInt(i32, .little);
        const filter_mode = std.enums.fromInt(mml.SidFilterMode, try reader.takeByte()) orelse return error.InvalidScoreConfig;
        const cutoff = try reader.takeInt(u16, .little);
        if (cutoff < 128 or cutoff > 16384) return error.InvalidScoreConfig;
        const cutoff_sweep = try reader.takeInt(i16, .little);
        const resonance = try reader.takeByte();
        const attack = try reader.takeInt(u16, .little);
        const decay = try reader.takeInt(u16, .little);
        const sustain = try reader.takeInt(u16, .little);
        if (sustain > 256) return error.InvalidScoreConfig;
        const release = try reader.takeInt(u16, .little);
        const arp_len = try reader.takeByte();
        if (arp_len < 1 or arp_len > 3) return error.InvalidScoreConfig;
        var arp_offsets: [3]i8 = undefined;
        for (&arp_offsets) |*off| {
            off.* = @bitCast(try reader.takeByte());
            if (off.* < -24 or off.* > 24) return error.InvalidScoreConfig;
        }
        const arp_samples = try reader.takeInt(u16, .little);
        if (arp_samples == 0) return error.InvalidScoreConfig;

        try out.append(.{
            .name = name,
            .patch = .{
                .wave = .{
                    .triangle = (wave_mask & 0x01) != 0,
                    .saw = (wave_mask & 0x02) != 0,
                    .pulse = (wave_mask & 0x04) != 0,
                    .noise = (wave_mask & 0x08) != 0,
                },
                .duty = duty,
                .pwm_rate = pwm_rate,
                .pwm_depth = pwm_depth,
                .hard_sync = (sync_flags & 0x01) != 0,
                .ring_mod = (sync_flags & 0x02) != 0,
                .sync_semitones = sync_semitones,
                .sync_detune = sync_detune,
                .filter_mode = filter_mode,
                .cutoff = cutoff,
                .cutoff_sweep = cutoff_sweep,
                .resonance = resonance,
                .attack = attack,
                .decay = decay,
                .sustain = sustain,
                .release = release,
                .arp_offsets = arp_offsets,
                .arp_len = arp_len,
                .arp_samples = arp_samples,
            },
        });
    }
}

fn read_flag(reader: anytype) !bool {
    return switch (try reader.takeByte()) {
        0 => false,
        1 => true,
        else => error.InvalidAgendaConfig,
    };
}

fn read_optional_entity_ref(world: *const World, reader: anytype) !?EntityId {
    const raw = try reader.takeInt(u32, .little);
    if (raw == 0) return null;
    if (world.get_entity_name(EntityId.from_int(raw)) == null) return error.InvalidProgramEntity;
    return EntityId.from_int(raw);
}

fn read_degradation_declaration(allocator: std.mem.Allocator, world: *const World, reader: anytype) !container_mod.Declaration {
    const substance = try read_entity_ref(world, reader);
    const spill_per_moving_tick = try reader.takeInt(u32, .little);
    const stage_count = try reader.takeByte();
    if (stage_count < 2 or stage_count > container_mod.MAX_STAGES) return error.InvalidContainerConfig;
    const stages = try allocator.alloc(container_mod.Stage, stage_count);
    errdefer allocator.free(stages);
    for (stages, 0..) |*stage, i| {
        stage.* = .{ .entity = try read_entity_ref(world, reader), .duration_ticks = try reader.takeInt(u64, .little) };
        if ((i == stages.len - 1) != (stage.duration_ticks == 0)) return error.InvalidContainerConfig;
        for (stages[0..i]) |prior| if (prior.entity == stage.entity) return error.InvalidContainerConfig;
    }
    const vessel_count = try reader.takeByte();
    if (vessel_count == 0 or vessel_count > container_mod.MAX_VESSELS) return error.InvalidContainerConfig;
    const vessels = try allocator.alloc(container_mod.Vessel, vessel_count);
    errdefer allocator.free(vessels);
    for (vessels, 0..) |*vessel, i| {
        vessel.* = .{
            .entity = try read_entity_ref(world, reader),
            .capacity = try reader.takeInt(u32, .little),
            .initial_volume = try reader.takeInt(u32, .little),
            .initial_stage = try reader.takeByte(),
        };
        if (vessel.capacity == 0 or vessel.initial_volume > vessel.capacity or vessel.initial_stage >= stages.len - 1)
            return error.InvalidContainerConfig;
        for (vessels[0..i]) |prior| if (prior.entity == vessel.entity) return error.InvalidContainerConfig;
    }
    var relations: [5][]const u8 = undefined;
    for (&relations) |*name| name.* = try read_text_ref(world, reader);
    const config = container_mod.Config{
        .substance = substance,
        .stages = stages,
        .vessels = vessels,
        .spill_per_moving_tick = spill_per_moving_tick,
        .relations = .{ .contains = relations[0], .volume = relations[1], .stage = relations[2], .exposure = relations[3], .failed_at = relations[4] },
    };
    try container_mod.validate(config);
    return .{ .config = config };
}

/// Serializes a CompiledProgram and associated spatial topology to a binary package stream (P15-02, D-018).
pub fn save_package(
    allocator: std.mem.Allocator,
    writer: anytype,
    compiled: *const CompiledProgram,
    world: *const World,
    spatial: ?*const SpatialSystem,
) !void {
    var payload = std.array_list.Managed(u8).init(allocator);
    defer payload.deinit();
    var body = std.array_list.Managed(u8).init(allocator);
    defer body.deinit();
    inline for (comptime std.enums.values(Section)) |which| {
        body.clearRetainingCapacity();
        var bw = ListWriter.init(&body);
        if (try write_section(allocator, which, &bw.writer, compiled, world, spatial)) {
            var pw = ListWriter.init(&payload);
            try pw.writer.writeAll(&which.tag());
            try pw.writer.writeByte(which.flags());
            try pw.writer.writeInt(u32, @intCast(body.items.len), .little);
            try pw.writer.writeAll(body.items);
        }
    }
    if (payload.items.len > MAX_PACKAGE_PAYLOAD_SIZE) return error.PackagePayloadTooLarge;
    const crc = std.hash.Crc32.hash(payload.items);
    const payload_size: u32 = @intCast(payload.items.len);
    try writer.writeAll(&PACKAGE_MAGIC);
    try writer.writeInt(u32, PACKAGE_FORMAT, .little);
    try writer.writeInt(u32, crc, .little);
    try writer.writeInt(u32, payload_size, .little);
    try writer.writeAll(payload.items);
}

fn sorted_map_keys(allocator: std.mem.Allocator, map: anytype) ![][]const u8 {
    const keys = try allocator.alloc([]const u8, map.count());
    var i: usize = 0;
    var it = map.keyIterator();
    while (it.next()) |k| : (i += 1) keys[i] = k.*;
    std.mem.sort([]const u8, keys, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    return keys;
}

/// Writes one section's bytes and says whether the program uses it; an unused section is not
/// written at all. Names and code are always written.
fn write_section(allocator: std.mem.Allocator, comptime which: Section, w: anytype, compiled: *const CompiledProgram, world: *const World, spatial: ?*const SpatialSystem) !bool {
    switch (which) {
        .names => {
            try w.writeInt(u32, @intCast(world.entity_names.items.len), .little);
            for (world.entity_names.items) |name| try write_str(w, name);
            try w.writeInt(u32, @intCast(world.relation_meta.items.len), .little);
            for (world.relation_meta.items) |rel| {
                try write_str(w, rel.name);
                // Low bits: bit 0 is RelationType, bit 1 is `script_owned` (D-180, P48-23).
                // High four bits: ObjectKind (D-178).
                try w.writeByte(
                    @as(u8, if (rel.rel_type == .property) 1 else 0) |
                        (@as(u8, if (rel.script_owned) 2 else 0)) |
                        (@as(u8, @intFromEnum(rel.object_kind)) << 4),
                );
            }
            return true;
        },
        .places => {
            const sp = spatial orelse return false;
            if (sp.graph.waypoints.items.len == 0 and sp.graph.edges.items.len == 0 and sp.hotspots.items.len == 0) return false;
            try w.writeInt(u32, @intCast(sp.graph.waypoints.items.len), .little);
            for (sp.graph.waypoints.items) |wp| {
                try w.writeInt(u32, wp.room.to_int(), .little);
                try w.writeInt(i32, wp.pos.x, .little);
                try w.writeInt(i32, wp.pos.y, .little);
                try write_str(w, wp.name);
            }
            try w.writeInt(u32, @intCast(sp.graph.edges.items.len), .little);
            for (sp.graph.edges.items) |edge| {
                try w.writeInt(u16, edge.from, .little);
                try w.writeInt(u16, edge.to, .little);
                try w.writeInt(u32, edge.cost, .little);
            }
            try w.writeInt(u32, @intCast(sp.hotspots.items.len), .little);
            for (sp.hotspots.items) |hs| {
                try w.writeInt(u32, hs.entity.to_int(), .little);
                try w.writeInt(u32, hs.room.to_int(), .little);
                try w.writeInt(i32, hs.pos.x, .little);
                try w.writeInt(i32, hs.pos.y, .little);
                try w.writeInt(u32, hs.radius, .little);
                try write_str(w, hs.name);
                try write_str(w, hs.examine_text);
            }
            return true;
        },
        .code => {
            if (compiled.chunk.code.items.len > bytecode_mod.MAX_BYTECODE_LEN) return error.BytecodeTooLarge;
            try w.writeInt(u32, @intCast(compiled.chunk.code.items.len), .little);
            try w.writeAll(compiled.chunk.code.items);
            try w.writeInt(i64, if (compiled.initial_entry) |ie| @intCast(ie) else -1, .little);
            const r_keys = try sorted_map_keys(allocator, &compiled.routine_entries);
            defer allocator.free(r_keys);
            try w.writeInt(u32, @intCast(r_keys.len), .little);
            for (r_keys) |key| {
                try write_str(w, key);
                try w.writeInt(u32, @intCast(compiled.routine_entries.get(key).?), .little);
                try write_str(w, compiled.routine_entities.get(key) orelse "");
            }
            const c_keys = try sorted_map_keys(allocator, &compiled.cue_handler_entries);
            defer allocator.free(c_keys);
            try w.writeInt(u32, @intCast(c_keys.len), .little);
            for (c_keys) |key| {
                try write_str(w, key);
                try w.writeInt(u32, @intCast(compiled.cue_handler_entries.get(key).?), .little);
            }
            try write_cue_chain(w, compiled);
            // Which build this is, for saves (D-162), and whether rewinds reroll (D-184).
            try w.writeInt(u32, compiled.save_version, .little);
            try w.writeInt(u64, compiled.fingerprint, .little);
            try w.writeByte(@intFromBool(compiled.rewinds_reroll));
            // The game's clock (D-188).
            try w.writeByte(@intFromBool(compiled.turn_clock));
            return true;
        },
        .rules => {
            if (compiled.when_rule_entries.items.len == 0 and compiled.reactive_rules.items.len == 0) return false;
            try w.writeInt(u32, @intCast(compiled.when_rule_entries.items.len), .little);
            for (compiled.when_rule_entries.items) |pc| try w.writeInt(u32, @intCast(pc), .little);
            try w.writeInt(u32, @intCast(compiled.reactive_rules.items.len), .little);
            for (compiled.reactive_rules.items) |r| {
                try w.writeInt(u32, r.target_entity.to_int(), .little);
                try w.writeInt(u16, r.priority, .little);
                try w.writeInt(u32, @intCast(r.handler_pc), .little);
                try w.writeByte(@intFromEnum(r.edge));
                // `when each` and the variable whose entity runs its body (D-186).
                try w.writeAll(&.{ @intFromBool(r.each), r.owner_slot orelse NO_OWNER_SLOT });
                try w.writeInt(u16, @intCast(r.clauses.len), .little);
                for (r.clauses) |clause| try write_pattern_clause(w, clause);
            }
            return true;
        },
        .drafts => {
            if (compiled.drafts.items.len == 0) return false;
            try w.writeInt(u32, @intCast(compiled.drafts.items.len), .little);
            for (compiled.drafts.items) |d| {
                try w.writeInt(u32, d.entity.to_int(), .little);
                for (d.notes) |n| try w.writeByte(@intFromEnum(n));
                try w.writeByte(if (d.inverse != null) 1 else 0);
                try w.writeInt(u32, if (d.inverse) |inv| inv.to_int() else 0, .little);
            }
            return true;
        },
        .societies => return used(compiled.societies.items.len) and try done(write_societies(world, w, compiled)),
        .duels => return used(compiled.duels.items.len) and try done(write_duels(world, w, compiled)),
        .degradations => return used(compiled.degradations.items.len) and try done(write_degradations(world, w, compiled)),
        .grids => return used(compiled.grids.items.len) and try done(write_grids(world, w, compiled)),
        .agendas => return used(compiled.agendas.items.len) and try done(write_agendas(world, w, compiled)),
        .commands => return used(compiled.commands.items.len + compiled.aliases.items.len) and try done(write_commands(world, w, compiled)),
        .scores => return used(compiled.scores.items.len) and try done(write_scores(world, w, compiled)),
        .cast => return used(compiled.cast.items.len) and try done(write_cast(world, w, compiled)),
        .guards => return used(compiled.cue_guards.items.len) and try done(write_guards(world, w, compiled)),
        .goals => return used(compiled.goals.items.len) and try done(write_goals(world, w, compiled)),
        .spellbooks => return used(compiled.spellbooks.items.len) and try done(write_spellbooks(world, w, compiled)),
        .decisions => return used(compiled.decisions.items.len) and try done(write_decisions(world, w, compiled)),
        .axes => return used(compiled.axes.items.len) and try done(write_axes(w, compiled)),
        .red_lines => return used(compiled.red_lines.items.len) and try done(write_red_lines(world, w, compiled)),
        .dilemmas => return used(compiled.dilemmas.items.len) and try done(write_dilemmas(world, w, compiled)),
        .images => return used(compiled.art.images.len) and try done(write_art(compiled.chunk.allocator, w, compiled.art)),
        .art => {
            const a = compiled.art;
            if (a.backdrops.len + a.sprites.len + a.areas.len + a.looks.len + a.parts.len == 0) return false;
            try write_art_bindings(w, a);
            try w.writeInt(u32, @intCast(a.areas.len), .little);
            for (a.areas) |area| {
                try w.writeInt(u32, area.entity.to_int(), .little);
                for ([_]u16{ area.x, area.y, area.w, area.h }) |v| try w.writeInt(u16, v, .little);
            }
            try write_art_looks(w, a);
            return true;
        },
        .text => {
            var any = world.display_names.count() > 0;
            for (phrase_mod.ENTRIES) |entry| {
                if (world.phrase_override(entry.name) != null) any = true;
            }
            if (!any) return false;
            try write_player_text(world, w);
            return true;
        },
        .cycles => return used(compiled.art.cycles.len) and try done(write_art_cycles(w, compiled.art)),
        .layers => return used(compiled.art.layers.len) and try done(write_art_layers(w, compiled.art)),
        .directions => return uses_directions(compiled.art) and try done(write_art_directions(w, compiled.art)),
        .talks => return uses_talks(compiled.art) and try done(write_art_talks(w, compiled.art)),
        .score_jumps => {
            for (compiled.scores.items) |score| {
                if (score.clock.jumps.len > 0) break;
            } else return false;
            try w.writeInt(u32, @intCast(compiled.scores.items.len), .little);
            for (compiled.scores.items) |score| {
                try w.writeByte(@intCast(score.clock.jumps.len));
                for (score.clock.jumps) |j| {
                    try w.writeAll(&.{ j.from, j.to, @as(u8, if (j.negated) 1 else 0) | @as(u8, if (j.object != null) 2 else 0) | @as(u8, if (j.score != null) 4 else 0) });
                    if (j.score) |k| try w.writeInt(u16, k, .little);
                    try w.writeInt(u32, j.subject, .little);
                    try w.writeInt(u16, j.relation, .little);
                    if (j.object) |o| try w.writeInt(u32, o, .little);
                }
            }
            return true;
        },
        .score_fades => {
            for (compiled.scores.items) |score| {
                if (score.clock.fades.len > 0) break;
            } else return false;
            try w.writeInt(u32, @intCast(compiled.scores.items.len), .little);
            for (compiled.scores.items) |score| {
                try w.writeByte(@intCast(score.clock.fades.len));
                for (score.clock.fades) |f| {
                    try w.writeByte(@intFromEnum(f.param));
                    try w.writeInt(i16, @intCast(f.target), .little);
                    try w.writeAll(&.{ f.beats, @as(u8, if (f.negated) 1 else 0) | @as(u8, if (f.object != null) 2 else 0) });
                    try w.writeInt(u32, f.subject, .little);
                    try w.writeInt(u16, f.relation, .little);
                    if (f.object) |o| try w.writeInt(u32, o, .little);
                }
            }
            return true;
        },
        .score_leaves => {
            for (compiled.scores.items) |score| {
                if (score.clock.leave_at_mark) break;
            } else return false;
            try w.writeInt(u32, @intCast(compiled.scores.items.len), .little);
            for (compiled.scores.items) |score| try w.writeByte(@intFromBool(score.clock.leave_at_mark));
            return true;
        },
        .score_layers => {
            for (compiled.scores.items) |score| {
                if (music_clock.has_layers(&score.clock)) break;
            } else return false;
            try w.writeInt(u32, @intCast(compiled.scores.items.len), .little);
            for (compiled.scores.items) |score| {
                var mask: u8 = 0;
                for (score.clock.layers, 0..) |l, i| if (l != null) {
                    mask |= @as(u8, 1) << @intCast(i);
                };
                try w.writeByte(mask);
                for (score.clock.layers) |maybe| if (maybe) |l| {
                    try w.writeByte(@as(u8, if (l.negated) 1 else 0) | @as(u8, if (l.object != null) 2 else 0));
                    try w.writeInt(u32, l.subject, .little);
                    try w.writeInt(u16, l.relation, .little);
                    if (l.object) |o| try w.writeInt(u32, o, .little);
                    try w.writeByte(l.fade);
                };
            }
            return true;
        },
        .palette_effects => {
            const art = compiled.art;
            if (art.shades.len == 0 and art.palettes.len == 0 and art.fade == 0) return false;
            try w.writeInt(u16, art.fade, .little);
            try w.writeInt(u16, @intCast(art.shades.len), .little);
            for (art.shades) |sh| {
                try w.writeInt(u32, sh.name.to_int(), .little);
                try w.writeByte(sh.percent);
                try w.writeInt(u16, @intCast(sh.colours.len), .little);
                for (sh.colours) |c| try w.writeAll(&.{ c.r, c.g, c.b });
            }
            try w.writeInt(u16, @intCast(art.palettes.len), .little);
            for (art.palettes) |p| {
                try w.writeInt(u32, p.name.to_int(), .little);
                try w.writeInt(u16, p.over, .little);
                try w.writeInt(u16, @intCast(p.recolours.len), .little);
                for (p.recolours) |r| try w.writeAll(&.{ r.from.r, r.from.g, r.from.b, r.to.r, r.to.g, r.to.b });
            }
            return true;
        },
        .scalers => {
            if (compiled.art.scalers.len == 0) return false;
            try w.writeInt(u16, @intCast(compiled.art.scalers.len), .little);
            for (compiled.art.scalers) |sc| {
                try w.writeInt(u32, sc.scene.to_int(), .little);
                for ([_]u16{ sc.far_y, sc.far_pct, sc.near_y, sc.near_pct }) |v| try w.writeInt(u16, v, .little);
            }
            return true;
        },
        .walk_areas => {
            if (compiled.art.walk_areas.len == 0) return false;
            try w.writeInt(u16, @intCast(compiled.art.walk_areas.len), .little);
            for (compiled.art.walk_areas) |wa| {
                try w.writeInt(u32, wa.scene.to_int(), .little);
                try w.writeByte(@intCast(wa.points.len));
                for (wa.points) |p| {
                    try w.writeInt(u16, p.x, .little);
                    try w.writeInt(u16, p.y, .little);
                }
            }
            return true;
        },
        .walk_tos => {
            if (compiled.art.walk_tos.len == 0) return false;
            try w.writeInt(u16, @intCast(compiled.art.walk_tos.len), .little);
            for (compiled.art.walk_tos) |wt| {
                try w.writeInt(u32, wt.entity.to_int(), .little);
                try w.writeInt(u16, wt.at.x, .little);
                try w.writeInt(u16, wt.at.y, .little);
                try w.writeByte(if (wt.facing) |d| @as(u8, @intFromEnum(d)) + 1 else 0);
            }
            return true;
        },
        .walk_rules => {
            const any = for (compiled.art.walk_areas) |wa| {
                if (wa.ruled()) break true;
            } else false;
            if (!any) return false;
            try w.writeInt(u16, @intCast(compiled.art.walk_areas.len), .little);
            for (compiled.art.walk_areas) |wa| {
                try w.writeInt(u32, wa.name.to_int(), .little);
                try w.writeByte(if (wa.facing) |d| @as(u8, @intFromEnum(d)) + 1 else 0);
                if (wa.scale) |sc| {
                    try w.writeByte(1);
                    for ([_]u16{ sc.far_y, sc.far_pct, sc.near_y, sc.near_pct }) |v| try w.writeInt(u16, v, .little);
                } else try w.writeByte(0);
            }
            return true;
        },
        .walk_heights => {
            const any = for (compiled.art.walk_areas) |wa| {
                if (wa.height != 0) break true;
            } else false;
            if (!any) return false;
            try w.writeInt(u16, @intCast(compiled.art.walk_areas.len), .little);
            for (compiled.art.walk_areas) |wa| try w.writeInt(i16, wa.height, .little);
            return true;
        },
        .exits => return used(compiled.exits.items.len) and try done(write_exits(w, compiled.exits.items)),
        .player => return compiled.player != .none and try done(w.writeInt(u32, compiled.player.to_int(), .little)),
        .player_unseen => return compiled.player_unseen and try done(w.writeByte(1)),
        .cards_centred => return compiled.cards_centred and try done(w.writeByte(1)),
        .log_fades => return compiled.log_fades and try done(w.writeByte(1)),
        .title => return if (compiled.title) |t| try done(write_str(w, t)) else false,
        .speech => return compiled.speech != .log and try done(w.writeByte(@intFromEnum(compiled.speech))),
        .status => return used(compiled.status_lines.items.len) and try done(write_status(w, compiled.status_lines.items)),
        .spell_prop => return compiled.spell_prop != .none and try done(w.writeInt(u32, compiled.spell_prop.to_int(), .little)),
        .branches => {
            if (compiled.branches.items.len == 0) return false;
            try w.writeByte(@intCast(compiled.branches.items.len));
            for (compiled.branches.items) |b| {
                for ([_]EntityId{ b.name, b.receiver, b.keystone, b.scene, b.mark }) |e| try w.writeInt(u32, e.to_int(), .little);
                try w.writeInt(u32, b.ticks, .little);
                for ([_][]const hypervisor_mod.BranchFact{ b.carry[0..b.carry_len], b.keep[0..b.keep_len] }) |facts| {
                    try w.writeByte(@intCast(facts.len));
                    for (facts) |f| {
                        try w.writeInt(u32, f.subject, .little);
                        try w.writeInt(u16, f.relation, .little);
                        try w.writeInt(u32, f.object, .little);
                        try w.writeByte(@as(u8, @intFromBool(f.any_subject)) | (@as(u8, @intFromBool(f.any_object)) << 1));
                    }
                }
            }
            return true;
        },
        .speeds => {
            if (compiled.speeds.items.len == 0) return false;
            try w.writeInt(u16, @intCast(compiled.speeds.items.len), .little);
            for (compiled.speeds.items) |sd| {
                try w.writeInt(u32, sd.actor.to_int(), .little);
                try w.writeInt(u16, @intCast(sd.speed), .little);
            }
            return true;
        },
        .duel_bouts => {
            var any = false;
            for (compiled.duels.items) |decl| any = any or decl.deal.len + decl.stumped.len > 0;
            if (!any) return false;
            try w.writeByte(@intCast(compiled.duels.items.len));
            for (compiled.duels.items) |decl| {
                try w.writeByte(@intCast(decl.deal.len));
                for (decl.deal) |who| try w.writeInt(u32, who.to_int(), .little);
                try w.writeByte(@intCast(decl.stumped.len));
                for (decl.stumped) |st| {
                    try w.writeInt(u32, st.fighter.to_int(), .little);
                    try w.writeByte(@intCast(st.lines.len));
                    for (st.lines) |line| try write_text_ref(world, w, line);
                }
            }
            return true;
        },
        .party => {
            if (compiled.party.items.len == 0) return false;
            try w.writeByte(@intCast(compiled.party.items.len));
            for (compiled.party.items) |member| try w.writeInt(u32, member.to_int(), .little);
            return true;
        },
        .button_waits => {
            var count: u8 = 0;
            for (compiled.buttons.items) |b| count += @intFromBool(b.waits);
            if (count == 0) return false;
            try w.writeByte(count);
            for (compiled.buttons.items, 0..) |b, i| if (b.waits) try w.writeByte(@intCast(i));
            return true;
        },
        .buttons => {
            if (compiled.buttons.items.len == 0) return false;
            try w.writeByte(@intCast(compiled.buttons.items.len));
            for (compiled.buttons.items) |b| {
                try write_str(w, b.cue);
                try write_str(w, b.label);
                try w.writeByte(b.key);
            }
            return true;
        },
        .verbsets => {
            if (compiled.verbsets.items.len == 0) return false;
            try w.writeByte(@intCast(compiled.verbsets.items.len));
            for (compiled.verbsets.items) |vs| {
                try w.writeInt(u32, vs.entity.to_int(), .little);
                try write_str(w, vs.name);
                try w.writeByte(@intCast(vs.verbs.len));
                for (vs.verbs) |v| {
                    try write_str(w, v.cue);
                    try write_str(w, v.label);
                    try write_str(w, v.word);
                    try w.writeByte(if (v.at_range) 1 else 0);
                }
            }
            return true;
        },
        .draft_rules => {
            var rand_count: u32 = 0;
            for (compiled.drafts.items) |d| {
                if (d.kind == .random) rand_count += 1;
            }
            if (rand_count == 0) return false;
            try w.writeInt(u32, rand_count, .little);
            for (compiled.drafts.items, 0..) |d, idx| {
                if (d.kind != .random) continue;
                try w.writeInt(u32, @intCast(idx), .little);
                try w.writeByte(if (d.rule.palindrome) 1 else 0);
                try w.writeByte(@intFromEnum(d.rule.max_note));
                try w.writeByte(d.rule.required_mask);
            }
            return true;
        },
        .fm_patches => return used(compiled.fm_patches.items.len) and try done(write_fm_patches(w, compiled.fm_patches.items)),
        .sid_patches => return used(compiled.sid_patches.items.len) and try done(write_sid_patches(w, compiled.sid_patches.items)),
        .regions => {
            if (compiled.regions.items.len == 0) return false;
            try w.writeInt(u32, @intCast(compiled.regions.items.len), .little);
            for (compiled.regions.items) |rg| {
                try w.writeInt(u32, rg.entity.to_int(), .little);
                try w.writeInt(u16, @intCast(rg.rooms.len), .little);
                for (rg.rooms) |room| try w.writeInt(u32, room.to_int(), .little);
            }
            return true;
        },
        .responses => {
            if (compiled.responses.items.len == 0) return false;
            try w.writeInt(u32, @intCast(compiled.responses.items.len), .little);
            for (compiled.responses.items) |r| {
                try w.writeInt(u32, r.entity.to_int(), .little);
                try write_str(w, r.cue);
                try write_str(w, r.text);
            }
            return true;
        },
        .kept => {
            if (world.kept_relations.items.len == 0) return false;
            try write_str(w, compiled.profile_key());
            try w.writeInt(u32, @intCast(world.kept_relations.items.len), .little);
            for (world.kept_relations.items) |name| {
                const relation = world.lookup_relation(name) orelse return error.InvalidKeptRelation;
                try w.writeInt(u16, relation.to_int(), .little);
            }
            return true;
        },
        .ranges => {
            var count: u32 = 0;
            for (world.value_bounds.items) |b| if (!b.axis) {
                count += 1;
            };
            if (count == 0) return false;
            try w.writeInt(u32, count, .little);
            for (world.value_bounds.items) |b| if (!b.axis) {
                try w.writeInt(u16, b.relation.to_int(), .little);
                try w.writeInt(i64, b.min, .little);
                try w.writeInt(i64, b.max, .little);
            };
            return true;
        },
        .or_groups => {
            var guard_rows: u32 = 0;
            for (compiled.cue_guards.items) |guard| for (guard.clauses) |c| {
                if (c.group != 0) guard_rows += 1;
            };
            var rule_rows: u32 = 0;
            for (compiled.reactive_rules.items) |rule| for (rule.clauses) |c| {
                if (c.group != 0) rule_rows += 1;
            };
            if (guard_rows + rule_rows == 0) return false;
            try w.writeInt(u32, guard_rows, .little);
            for (compiled.cue_guards.items, 0..) |guard, g| for (guard.clauses, 0..) |c, k| if (c.group != 0) {
                try w.writeInt(u32, @intCast(g), .little);
                try w.writeInt(u16, @intCast(k), .little);
                try w.writeByte(c.group);
            };
            try w.writeInt(u32, rule_rows, .little);
            for (compiled.reactive_rules.items, 0..) |rule, r| for (rule.clauses, 0..) |c, k| if (c.group != 0) {
                try w.writeInt(u32, @intCast(r), .little);
                try w.writeInt(u16, @intCast(k), .little);
                try w.writeByte(c.group);
            };
            return true;
        },
        .negated_guards => {
            var guard_pairs: u32 = 0;
            for (compiled.cue_guards.items) |guard| for (guard.clauses) |c| {
                if (c.negated) guard_pairs += 1;
            };
            var rule_pairs: u32 = 0;
            for (compiled.reactive_rules.items) |rule| for (rule.clauses) |c| {
                if (c.negated) rule_pairs += 1;
            };
            if (guard_pairs + rule_pairs == 0) return false;
            try w.writeInt(u32, guard_pairs, .little);
            for (compiled.cue_guards.items, 0..) |guard, g| for (guard.clauses, 0..) |c, k| if (c.negated) {
                try w.writeInt(u32, @intCast(g), .little);
                try w.writeInt(u16, @intCast(k), .little);
            };
            try w.writeInt(u32, rule_pairs, .little);
            for (compiled.reactive_rules.items, 0..) |rule, r| for (rule.clauses, 0..) |c, k| if (c.negated) {
                try w.writeInt(u32, @intCast(r), .little);
                try w.writeInt(u16, @intCast(k), .little);
            };
            return true;
        },
    }
}

/// The most exits a package may hold; one per mark at most, so the waypoint limit bounds it.
const MAX_EXITS: usize = std.math.maxInt(u16);

fn write_exits(w: anytype, exits: []const spatial_mod.Exit) !void {
    try w.writeInt(u16, @intCast(exits.len), .little);
    for (exits) |e| for ([_][]const u8{ e.scene, e.mark, e.to_scene, e.to_mark }) |text| try write_str(w, text);
}

/// Reads the exits and checks each against the loaded world and graph: both scenes are
/// entities, and each mark is a waypoint of its scene. Untrusted input (D-151 item 2).
fn read_exits(allocator: std.mem.Allocator, reader: anytype, world: *const World, spatial: ?*const SpatialSystem) !std.ArrayListUnmanaged(spatial_mod.Exit) {
    var list: std.ArrayListUnmanaged(spatial_mod.Exit) = .empty;
    errdefer free_exits(allocator, &list);
    const count = try reader.takeInt(u16, .little);
    try list.ensureTotalCapacity(allocator, count);
    for (0..count) |_| {
        var texts: [4][]const u8 = undefined;
        var got: usize = 0;
        errdefer for (texts[0..got]) |t| allocator.free(t);
        while (got < 4) : (got += 1) texts[got] = try read_str(allocator, reader);
        list.appendAssumeCapacity(.{ .scene = texts[0], .mark = texts[1], .to_scene = texts[2], .to_mark = texts[3] });
    }
    for (list.items) |e| {
        const from = world.lookup_entity(e.scene) orelse return error.InvalidProgramExit;
        const to = world.lookup_entity(e.to_scene) orelse return error.InvalidProgramExit;
        if (spatial) |sp| {
            if (sp.graph.find_waypoint_in_room(from, e.mark) == null) return error.InvalidProgramExit;
            if (sp.graph.find_waypoint_in_room(to, e.to_mark) == null) return error.InvalidProgramExit;
        }
    }
    return list;
}

fn write_status(w: anytype, lines: []const status_mod.Line) !void {
    try w.writeInt(u16, @intCast(lines.len), .little);
    for (lines) |line| {
        try write_str(w, line.scene);
        try w.writeByte(@intFromBool(line.text != null));
        if (line.text) |t| try write_str(w, t);
    }
}

/// Reads the status lines. Untrusted: each scene is a scene the package named (or empty for the
/// game's line, at most once and never `none`), and a template is only ever formatted into a
/// fixed buffer, so its text needs no further check.
fn read_status(allocator: std.mem.Allocator, reader: anytype, world: *const World) !std.ArrayListUnmanaged(status_mod.Line) {
    var list: std.ArrayListUnmanaged(status_mod.Line) = .empty;
    errdefer free_status(allocator, &list);
    const count = try reader.takeInt(u16, .little);
    if (count > MAX_STATUS_LINES) return error.InvalidStatusLine;
    try list.ensureTotalCapacity(allocator, count);
    var game_lines: usize = 0;
    for (0..count) |_| {
        const scene = try read_str(allocator, reader);
        errdefer allocator.free(scene);
        const has_text = switch (try reader.takeByte()) {
            0 => false,
            1 => true,
            else => return error.InvalidStatusLine,
        };
        if (scene.len == 0) {
            game_lines += 1;
            if (game_lines > 1 or !has_text) return error.InvalidStatusLine;
        } else if (world.lookup_entity(scene) == null) return error.InvalidStatusLine;
        const text: ?[]const u8 = if (has_text) try read_str(allocator, reader) else null;
        list.appendAssumeCapacity(.{ .scene = scene, .text = text });
    }
    return list;
}

fn free_status(allocator: std.mem.Allocator, list: *std.ArrayListUnmanaged(status_mod.Line)) void {
    for (list.items) |line| {
        allocator.free(line.scene);
        if (line.text) |t| allocator.free(t);
    }
    list.deinit(allocator);
}

fn free_exits(allocator: std.mem.Allocator, list: *std.ArrayListUnmanaged(spatial_mod.Exit)) void {
    for (list.items) |e| for ([_][]const u8{ e.scene, e.mark, e.to_scene, e.to_mark }) |t| allocator.free(t);
    list.deinit(allocator);
}

fn used(count: usize) bool {
    return count > 0;
}

fn done(result: anytype) !bool {
    try result;
    return true;
}

/// The bytes of each section a package holds, found before any is read.
const SectionTable = struct {
    bytes: [SECTION_TAGS.len]?[]const u8 = @splat(null),

    fn get(self: *const SectionTable, which: Section) ?[]const u8 {
        return self.bytes[@intFromEnum(which)];
    }
};

/// Untrusted input: section lengths stay inside the payload, a known tag appears once, flag
/// bits other than `SECTION_REQUIRED` are zero, and an unknown section is skipped only when it
/// is optional.
fn read_section_table(payload: []const u8) !SectionTable {
    var table = SectionTable{};
    var at: usize = 0;
    while (at < payload.len) {
        if (payload.len - at < SECTION_HEADER_LEN) return error.InvalidSection;
        const t: [4]u8 = payload[at..][0..4].*;
        const flags = payload[at + 4];
        const len = std.mem.readInt(u32, payload[at + 5 ..][0..4], .little);
        at += SECTION_HEADER_LEN;
        if (flags & ~SECTION_REQUIRED != 0) return error.InvalidSection;
        if (len > payload.len - at) return error.InvalidSection;
        const bytes = payload[at .. at + len];
        at += len;
        const which = Section.from_tag(t) orelse {
            if (flags & SECTION_REQUIRED != 0) return error.UnknownRequiredSection;
            continue;
        };
        if (table.bytes[@intFromEnum(which)] != null) return error.InvalidSection;
        table.bytes[@intFromEnum(which)] = bytes;
    }
    if (table.get(.names) == null or table.get(.code) == null) return error.InvalidSection;
    return table;
}

/// A section's reader must use every byte of it.
fn finish(stream: *const std.Io.Reader) !void {
    if (stream.seek != stream.end) return error.InvalidSection;
}

/// Loads and validates a binary package stream into a World, SpatialSystem, and CompiledProgram (P15-02, D-018).
pub fn load_package(
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
) !CompiledProgram {
    return load_package_linked(ALL_SECTIONS, allocator, reader, world, spatial);
}

/// `load_package` with only the readers for `linked` in the build (D-187); a package holding a
/// section outside it is refused with `UnlinkedSection`. A host whose package is fixed when it
/// is built passes `sections_in` of it.
pub fn load_package_linked(
    comptime linked: SectionSet,
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
) !CompiledProgram {
    // Each section's `comptime linked.contains` check is evaluated at compile time, and the
    // checks together pass Zig's default 1000 backward branches once there are more than 52
    // sections (SPCH, D-332). Raising the quota changes no code the reader runs.
    @setEvalBranchQuota(10_000);
    var raw_header: [16]u8 = undefined;
    const bytes_read = try reader.readSliceShort(&raw_header);
    if (bytes_read < raw_header.len) return error.EndOfStream;
    const magic = raw_header[0..4];
    if (std.mem.eql(u8, magic, &PRE_1_0_MAGIC)) return error.PackageFromBeforeOne;
    if (!std.mem.eql(u8, magic, &PACKAGE_MAGIC)) return error.InvalidPackageMagic;
    const format = std.mem.readInt(u32, raw_header[4..8], .little);
    if (format != PACKAGE_FORMAT) return error.UnsupportedPackageVersion;
    const expected_crc = std.mem.readInt(u32, raw_header[8..12], .little);
    const payload_size = std.mem.readInt(u32, raw_header[12..16], .little);
    if (payload_size > MAX_PACKAGE_PAYLOAD_SIZE) return error.PackagePayloadTooLarge;

    const payload = try allocator.alloc(u8, payload_size);
    defer allocator.free(payload);
    try reader.readSliceAll(payload);
    if (std.hash.Crc32.hash(payload) != expected_crc) return error.ChecksumMismatch;

    const table = try read_section_table(payload);
    inline for (comptime std.enums.values(Section)) |which| {
        if (comptime !linked.contains(which)) {
            if (table.get(which) != null) return error.UnlinkedSection;
        }
    }

    // Names: every entity and relation, so later sections can refer to them by id.
    {
        var stream: std.Io.Reader = .fixed(table.get(.names).?);
        const pr = &stream;
        const entity_count = try pr.takeInt(u32, .little);
        for (0..entity_count) |_| {
            const name = try read_str(allocator, pr);
            defer allocator.free(name);
            _ = try world.intern_entity(name);
        }
        const relation_count = try pr.takeInt(u32, .little);
        for (0..relation_count) |_| {
            const name = try read_str(allocator, pr);
            defer allocator.free(name);
            const flags = try pr.takeByte();
            const low = flags & 0x0f;
            if (low & ~@as(u8, 0x03) != 0) return error.InvalidRelationKind;
            const relation = try world.intern_relation(name, if (low & 0x01 != 0) .property else .set);
            if (low & 0x02 != 0) world.claim_relation(relation);
            const kind = std.enums.fromInt(world_mod.ObjectKind, flags >> 4) orelse return error.InvalidRelationKind;
            world.declare_object_kind(relation, kind) catch return error.InvalidRelationKind;
        }
        try finish(pr);
    }

    // Places: marks, walkways, and hotspots.
    var waypoint_count: usize = 0;
    if (comptime linked.contains(.places)) if (table.get(.places)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const pr = &stream;
        const wp_count = try pr.takeInt(u32, .little);
        if (wp_count > MAX_WAYPOINTS) return error.InvalidSection;
        waypoint_count = wp_count;
        for (0..wp_count) |_| {
            const room_int = try pr.takeInt(u32, .little);
            const x = try pr.takeInt(i32, .little);
            const y = try pr.takeInt(i32, .little);
            const name = try read_str(allocator, pr);
            defer allocator.free(name);
            if (spatial) |sp| _ = try sp.graph.add_waypoint(EntityId.from_int(room_int), x, y, name);
        }
        const edge_count = try pr.takeInt(u32, .little);
        if (edge_count > MAX_EDGES) return error.InvalidSection;
        for (0..edge_count) |_| {
            const from = try pr.takeInt(u16, .little);
            const to = try pr.takeInt(u16, .little);
            const cost = try pr.takeInt(u32, .little);
            // The section holds every edge in both directions, as the graph stores them, so
            // each is added as written; `connect` would add its reverse a second time.
            if (spatial) |sp| {
                if (sp.graph.get_waypoint(from) == null or sp.graph.get_waypoint(to) == null) return error.WaypointNotFound;
                try sp.graph.edges.append(.{ .from = from, .to = to, .cost = cost });
            }
        }
        const hotspot_count = try pr.takeInt(u32, .little);
        if (hotspot_count > MAX_HOTSPOTS) return error.InvalidSection;
        for (0..hotspot_count) |_| {
            const ent_int = try pr.takeInt(u32, .little);
            const room_int = try pr.takeInt(u32, .little);
            const x = try pr.takeInt(i32, .little);
            const y = try pr.takeInt(i32, .little);
            const radius = try pr.takeInt(u32, .little);
            const name = try read_str(allocator, pr);
            defer allocator.free(name);
            const desc = try read_str(allocator, pr);
            defer allocator.free(desc);
            if (spatial) |sp| try sp.add_hotspot(EntityId.from_int(ent_int), EntityId.from_int(room_int), .{ .x = x, .y = y }, radius, name, desc);
        }
        try finish(pr);
    };

    // Code: bytecode, entry points, the handler chain, and the program's identity.
    var chunk = BytecodeChunk.init(allocator);
    errdefer chunk.deinit();
    var routine_entries = std.StringHashMap(usize).init(allocator);
    errdefer routine_entries.deinit();
    var routine_entities = std.StringHashMap([]const u8).init(allocator);
    errdefer routine_entities.deinit();
    var allocated_cue_keys = std.array_list.Managed([]const u8).init(allocator);
    errdefer {
        for (allocated_cue_keys.items) |k| allocator.free(k);
        allocated_cue_keys.deinit();
    }
    var cue_handler_entries = std.StringHashMap(usize).init(allocator);
    errdefer cue_handler_entries.deinit();
    var cue_handler_chain: std.AutoHashMapUnmanaged(usize, usize) = .empty;
    errdefer cue_handler_chain.deinit(allocator);
    var initial_entry: ?usize = null;
    var save_version: u32 = 1;
    var fingerprint: u64 = 0;
    var rewinds_reroll = false;
    var turn_clock = false;
    {
        var stream: std.Io.Reader = .fixed(table.get(.code).?);
        const pr = &stream;
        const code_len = try pr.takeInt(u32, .little);
        if (code_len > bytecode_mod.MAX_BYTECODE_LEN) return error.BytecodeTooLarge;
        try chunk.code.appendSlice(try pr.take(code_len));
        bytecode_mod.validate(chunk.code.items) catch |err| return switch (err) {
            error.BytecodeTooLarge => error.BytecodeTooLarge,
            else => error.InvalidBytecode,
        };
        const ie = try pr.takeInt(i64, .little);
        if (ie < -1 or ie >= @as(i64, code_len)) return error.InvalidProgramIndex;
        initial_entry = if (ie >= 0) @intCast(ie) else null;
        const routine_count = try pr.takeInt(u32, .little);
        for (0..routine_count) |_| {
            const rname = try read_str(allocator, pr);
            var rname_owned = true;
            errdefer if (rname_owned) allocator.free(rname);
            const pc = try pr.takeInt(u32, .little);
            if (pc >= code_len) return error.InvalidProgramIndex;
            const actor = try read_str(allocator, pr);
            var actor_owned = true;
            errdefer if (actor_owned) allocator.free(actor);
            try allocated_cue_keys.ensureUnusedCapacity(2);
            allocated_cue_keys.appendAssumeCapacity(rname);
            rname_owned = false;
            allocated_cue_keys.appendAssumeCapacity(actor);
            actor_owned = false;
            try routine_entries.put(rname, pc);
            try routine_entities.put(rname, actor);
        }
        const cue_count = try pr.takeInt(u32, .little);
        for (0..cue_count) |_| {
            const sig = try read_str(allocator, pr);
            var sig_owned = true;
            errdefer if (sig_owned) allocator.free(sig);
            const pc = try pr.takeInt(u32, .little);
            if (pc >= code_len) return error.InvalidProgramIndex;
            try allocated_cue_keys.append(sig);
            sig_owned = false;
            try cue_handler_entries.put(sig, pc);
        }
        cue_handler_chain = try read_cue_chain(allocator, pr, &cue_handler_entries, code_len);
        save_version = try pr.takeInt(u32, .little);
        fingerprint = try pr.takeInt(u64, .little);
        // Zero means "unknown program" in a save, so no build may claim it (D-162).
        if (save_version == 0 or fingerprint == 0) return error.InvalidProgramIdentity;
        const flag = try pr.takeByte();
        if (flag > 1) return error.InvalidProgramIdentity;
        rewinds_reroll = flag == 1;
        const clock = try pr.takeByte();
        if (clock > 1) return error.InvalidProgramIdentity;
        turn_clock = clock == 1;
        try finish(pr);
    }
    const code_len = chunk.code.items.len;

    // Rules: `when` entry points and reactive rules.
    var when_rule_entries = std.array_list.Managed(usize).init(allocator);
    errdefer when_rule_entries.deinit();
    var reactive_rules = std.array_list.Managed(CompiledWhenRule).init(allocator);
    errdefer {
        for (reactive_rules.items) |r| allocator.free(r.clauses);
        reactive_rules.deinit();
    }
    if (comptime linked.contains(.rules)) if (table.get(.rules)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const pr = &stream;
        const entry_count = try pr.takeInt(u32, .little);
        if (entry_count > bytes.len / 4) return error.InvalidSection;
        try when_rule_entries.ensureTotalCapacity(entry_count);
        for (0..entry_count) |_| {
            const pc = try pr.takeInt(u32, .little);
            if (pc >= code_len) return error.InvalidProgramIndex;
            when_rule_entries.appendAssumeCapacity(pc);
        }
        const rule_count = try pr.takeInt(u32, .little);
        for (0..rule_count) |_| {
            const tent = try pr.takeInt(u32, .little);
            const priority = try pr.takeInt(u16, .little);
            const handler_pc = try pr.takeInt(u32, .little);
            if (handler_pc >= code_len) return error.InvalidProgramIndex;
            const edge: WhenEdge = switch (try pr.takeByte()) {
                0 => .rising,
                1 => .falling,
                2 => .on_expire,
                3 => .on_arrive,
                else => return error.InvalidWhenEdge,
            };
            const each_bytes = try pr.takeArray(2);
            const clause_count = try pr.takeInt(u16, .little);
            if (clause_count > MAX_GUARD_CLAUSES) return error.InvalidSection;
            const clauses = try allocator.alloc(PatternClause, clause_count);
            var clauses_owned = true;
            errdefer if (clauses_owned) allocator.free(clauses);
            for (clauses) |*cl| cl.* = try read_pattern_clause(pr);
            var rule = CompiledWhenRule{ .clauses = clauses, .target_entity = EntityId.from_int(tent), .priority = priority, .handler_pc = handler_pc, .edge = edge };
            try read_each(&rule, each_bytes.*);
            try reactive_rules.append(rule);
            clauses_owned = false;
        }
        try finish(pr);
    };

    // Drafts. Untrusted input: note bytes and entity ids are checked against the note range
    // and the entity table loaded above before entering the program.
    var drafts = std.array_list.Managed(draft_mod.CompiledDraft).init(allocator);
    errdefer drafts.deinit();
    if (comptime linked.contains(.drafts)) if (table.get(.drafts)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const pr = &stream;
        const draft_count = try pr.takeInt(u32, .little);
        const entity_limit = world.entity_names.items.len;
        for (0..draft_count) |_| {
            const ent_raw = try pr.takeInt(u32, .little);
            var notes: draft_mod.Notes = undefined;
            for (&notes) |*n| n.* = draft_mod.Note.from_int(try pr.takeByte()) orelse return error.InvalidDraftNote;
            const has_inverse = try pr.takeByte();
            const inv_raw = try pr.takeInt(u32, .little);
            if (ent_raw == 0 or ent_raw > entity_limit) return error.InvalidDraftEntity;
            if (has_inverse > 1) return error.InvalidDraftEntity;
            if (has_inverse == 1 and (inv_raw == 0 or inv_raw > entity_limit)) return error.InvalidDraftEntity;
            try drafts.append(.{ .entity = EntityId.from_int(ent_raw), .notes = notes, .inverse = if (has_inverse == 1) EntityId.from_int(inv_raw) else null });
        }
        try finish(pr);
    };
    if (comptime linked.contains(.draft_rules)) if (table.get(.draft_rules)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const pr = &stream;
        const rule_count = try pr.takeInt(u32, .little);
        if (rule_count == 0 or rule_count > drafts.items.len) return error.InvalidDraftRule;
        for (0..rule_count) |_| {
            const idx = try pr.takeInt(u32, .little);
            const r_flags = try pr.takeByte();
            const max_raw = try pr.takeByte();
            const req_mask = try pr.takeByte();
            if (idx >= drafts.items.len) return error.InvalidDraftRule;
            if ((r_flags & ~@as(u8, 1)) != 0) return error.InvalidDraftRule;
            const max_note = draft_mod.Note.from_int(max_raw) orelse return error.InvalidDraftRule;
            const d = &drafts.items[idx];
            if (d.kind != .fixed) return error.InvalidDraftRule;
            const is_pal = (r_flags & 1) != 0;
            if (is_pal and d.inverse != null) return error.InvalidDraftRule;
            d.kind = .random;
            d.rule = .{
                .palindrome = is_pal,
                .max_note = max_note,
                .required_mask = req_mask,
            };
            if (d.inverse) |inv_ent| {
                var found_inv = false;
                for (drafts.items) |*other| {
                    if (other.entity == inv_ent) {
                        if (other.kind != .fixed or other.inverse != d.entity) return error.InvalidDraftRule;
                        other.kind = .random_reverse;
                        found_inv = true;
                        break;
                    }
                }
                if (!found_inv) return error.InvalidDraftRule;
            }
        }
        try finish(pr);
        draft_mod.validate_pool(drafts.items) catch return error.InvalidDraftRule;
    };

    var societies = std.array_list.Managed(society_mod.Declaration).init(allocator);
    errdefer {
        for (societies.items) |*decl| decl.deinit_owned(allocator);
        societies.deinit();
    }
    if (comptime linked.contains(.societies)) if (table.get(.societies)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > MAX_SOCIETIES) return error.InvalidSocietyConfig;
        for (0..count) |_| {
            var decl = try read_society_declaration(allocator, world, &stream, waypoint_count);
            societies.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        try finish(&stream);
    };
    var duels = std.array_list.Managed(duel_mod.Declaration).init(allocator);
    errdefer {
        for (duels.items) |*decl| decl.deinit_owned(allocator);
        duels.deinit();
    }
    if (comptime linked.contains(.duels)) if (table.get(.duels)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > MAX_DUELS) return error.InvalidDuelConfig;
        for (0..count) |_| {
            var decl = try read_duel_declaration(allocator, world, &stream);
            duels.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        try finish(&stream);
    };
    // Each duel's deal and stumped lines (D-226), written only when a script has some.
    if (comptime linked.contains(.duel_bouts)) if (table.get(.duel_bouts)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeByte();
        // Untrusted: one entry per duel the package holds, each within a script's limits.
        if (count != duels.items.len) return error.InvalidDuelConfig;
        for (duels.items) |*decl| {
            const deal_n = try stream.takeByte();
            if (deal_n > duel_mod.MAX_DEAL) return error.InvalidDuelConfig;
            const deal = try allocator.alloc(EntityId, deal_n);
            decl.deal = deal;
            for (deal) |*who| {
                who.* = EntityId.from_int(try stream.takeInt(u32, .little));
                if (world.get_entity_name(who.*) == null) return error.InvalidDuelConfig;
            }
            const stumped_n = try stream.takeByte();
            if (stumped_n > duel_mod.MAX_DEAL) return error.InvalidDuelConfig;
            const stumped = try allocator.alloc(duel_mod.Stumped, stumped_n);
            for (stumped) |*st| st.* = .{ .fighter = .none, .lines = &.{} };
            decl.stumped = stumped;
            for (stumped) |*st| {
                st.fighter = EntityId.from_int(try stream.takeInt(u32, .little));
                if (world.get_entity_name(st.fighter) == null) return error.InvalidDuelConfig;
                const line_n = try stream.takeByte();
                if (line_n == 0 or line_n > duel_mod.MAX_STUMPED_LINES) return error.InvalidDuelConfig;
                const lines = try allocator.alloc([]const u8, line_n);
                st.lines = lines;
                for (lines) |*line| line.* = try read_text_ref(world, &stream);
            }
        }
        try finish(&stream);
    };
    var degradations = std.array_list.Managed(container_mod.Declaration).init(allocator);
    errdefer {
        for (degradations.items) |*decl| decl.deinit_owned(allocator);
        degradations.deinit();
    }
    if (comptime linked.contains(.degradations)) if (table.get(.degradations)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > MAX_DEGRADATIONS) return error.InvalidContainerConfig;
        for (0..count) |_| {
            var decl = try read_degradation_declaration(allocator, world, &stream);
            degradations.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        try finish(&stream);
    };
    var grids = std.array_list.Managed(grid_mod.Declaration).init(allocator);
    errdefer {
        for (grids.items) |*decl| decl.deinit_owned(allocator);
        grids.deinit();
    }
    if (comptime linked.contains(.grids)) if (table.get(.grids)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > grid_mod.MAX_GRIDS) return error.InvalidGridConfig;
        for (0..count) |_| {
            var decl = try read_grid_declaration(allocator, world, &stream);
            grids.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
            if (spatial) |sp| sp.add_grid(decl.grid) catch return error.InvalidGridConfig;
        }
        try finish(&stream);
    };
    var agendas = std.array_list.Managed(agency_mod.Declaration).init(allocator);
    errdefer {
        for (agendas.items) |*decl| decl.deinit_owned(allocator);
        agendas.deinit();
    }
    if (comptime linked.contains(.agendas)) if (table.get(.agendas)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > agency_mod.MAX_AGENDAS) return error.InvalidAgendaConfig;
        for (0..count) |_| {
            var decl = try read_agenda_declaration(allocator, world, &stream);
            agendas.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        agency_mod.validate_all(agendas.items) catch return error.InvalidAgendaConfig;
        try finish(&stream);
    };
    var commands = std.array_list.Managed(command_mod.CommandDecl).init(allocator);
    errdefer {
        for (commands.items) |*decl| decl.deinit_owned(allocator);
        commands.deinit();
    }
    var aliases = std.array_list.Managed(command_mod.AliasDecl).init(allocator);
    errdefer {
        for (aliases.items) |*decl| decl.deinit_owned(allocator);
        aliases.deinit();
    }
    if (comptime linked.contains(.commands)) if (table.get(.commands)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const command_count = try stream.takeInt(u32, .little);
        // Held to the frame list's room for script phrases (D-210): the most `limit commands`
        // allows, which is also what `FrameList.build` keeps.
        if (command_count > command_mod.MAX_FRAMES - command_mod.DEFAULT_FRAMES.len) return error.InvalidCommandConfig;
        for (0..command_count) |_| {
            var decl = try read_command_declaration(allocator, &stream);
            commands.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        const alias_count = try stream.takeInt(u32, .little);
        if (alias_count > 256) return error.InvalidCommandConfig;
        for (0..alias_count) |_| {
            var decl = try read_alias_declaration(allocator, world, &stream);
            aliases.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        try finish(&stream);
    };
    var fm_patches = std.array_list.Managed(mml.FmPatchDecl).init(allocator);
    errdefer {
        for (fm_patches.items) |*p| p.deinit_owned(allocator);
        fm_patches.deinit();
    }
    if (comptime linked.contains(.fm_patches)) if (table.get(.fm_patches)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_fm_patches(allocator, &stream, &fm_patches);
        try finish(&stream);
    };
    var sid_patches = std.array_list.Managed(mml.SidPatchDecl).init(allocator);
    errdefer {
        for (sid_patches.items) |*p| p.deinit_owned(allocator);
        sid_patches.deinit();
    }
    if (comptime linked.contains(.sid_patches)) if (table.get(.sid_patches)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_sid_patches(allocator, &stream, fm_patches.items, &sid_patches);
        try finish(&stream);
    };
    var scores = std.array_list.Managed(mml.ScoreDecl).init(allocator);
    errdefer {
        for (scores.items) |*decl| decl.deinit_owned(allocator);
        scores.deinit();
    }
    if (comptime linked.contains(.scores)) if (table.get(.scores)) |bytes| {
        const fm_names = try allocator.alloc([]const u8, fm_patches.items.len);
        defer allocator.free(fm_names);
        for (fm_patches.items, 0..) |decl, i| fm_names[i] = decl.name;
        const sid_names = try allocator.alloc([]const u8, sid_patches.items.len);
        defer allocator.free(sid_names);
        for (sid_patches.items, 0..) |decl, i| sid_names[i] = decl.name;
        const resolver = mml.InstrumentResolver{ .fm_names = fm_names, .sid_names = sid_names };
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > 256) return error.InvalidScoreConfig;
        for (0..count) |_| {
            var decl = try read_score_declaration_with(allocator, &stream, resolver);
            scores.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        try finish(&stream);
    };
    if (comptime linked.contains(.score_jumps)) if (table.get(.score_jumps)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_score_jumps(allocator, world, &stream, scores.items);
        try finish(&stream);
    };
    if (comptime linked.contains(.score_fades)) if (table.get(.score_fades)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_score_fades(allocator, world, &stream, scores.items);
        try finish(&stream);
    };
    if (comptime linked.contains(.score_leaves)) if (table.get(.score_leaves)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        if (try stream.takeInt(u32, .little) != scores.items.len) return error.InvalidScoreConfig;
        for (scores.items) |*score| {
            const flag = try stream.takeByte();
            if (flag > 1 or (flag == 1 and !score.clock.has_marks())) return error.InvalidScoreConfig;
            score.clock.leave_at_mark = flag == 1;
        }
        try finish(&stream);
    };
    if (comptime linked.contains(.score_layers)) if (table.get(.score_layers)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_score_layers(world, &stream, scores.items);
        try finish(&stream);
    };
    var cast = std.ArrayListUnmanaged(codegen_mod.CastPlace).empty;
    errdefer cast.deinit(allocator);
    if (comptime linked.contains(.cast)) if (table.get(.cast)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > MAX_CAST) return error.InvalidCastConfig;
        try cast.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const actor = try read_entity_ref(world, &stream);
            const mark = try read_waypoint(&stream, waypoint_count);
            cast.appendAssumeCapacity(.{ .actor = actor, .mark = mark });
        }
        try finish(&stream);
    };
    var cue_guards = std.ArrayListUnmanaged(codegen_mod.CueGuard).empty;
    errdefer {
        for (cue_guards.items) |guard| allocator.free(guard.clauses);
        cue_guards.deinit(allocator);
    }
    if (comptime linked.contains(.guards)) if (table.get(.guards)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const pr = &stream;
        const count = try pr.takeInt(u32, .little);
        if (count > MAX_CUE_GUARDS) return error.InvalidCueGuard;
        try cue_guards.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const handler_pc = try pr.takeInt(u32, .little);
            // A guard belongs to a cue handler: the first of its signature or a chained one.
            if (handler_pc >= code_len) return error.InvalidCueGuard;
            if (!is_first_handler(&cue_handler_entries, handler_pc) and !is_chained_handler(&cue_handler_chain, handler_pc)) return error.InvalidCueGuard;
            var guard = codegen_mod.CueGuard{ .handler_pc = handler_pc, .clauses = &.{} };
            for (&guard.param_slots) |*slot| {
                const raw = try pr.takeByte();
                slot.* = if (raw == NO_GUARD_SLOT) null else if (raw < 8) raw else return error.InvalidCueGuard;
            }
            const clause_count = try pr.takeInt(u16, .little);
            if (clause_count == 0 or clause_count > MAX_GUARD_CLAUSES) return error.InvalidCueGuard;
            const clauses = try allocator.alloc(PatternClause, clause_count);
            errdefer allocator.free(clauses);
            for (clauses) |*cl| cl.* = try read_pattern_clause(pr);
            guard.clauses = clauses;
            cue_guards.appendAssumeCapacity(guard);
        }
        try finish(pr);
    };
    if (comptime linked.contains(.negated_guards)) if (table.get(.negated_guards)) |bytes| {
        // Untrusted: each pair names a guard (or rule) and a clause the package holds, in
        // strictly rising order, so a clause is marked at most once; an empty section is
        // never written (D-271).
        var stream: std.Io.Reader = .fixed(bytes);
        var total: u64 = 0;
        inline for (.{ true, false }) |for_guards| {
            const count = try stream.takeInt(u32, .little);
            total += count;
            var last: ?u64 = null;
            for (0..count) |_| {
                const i = try stream.takeInt(u32, .little);
                const k = try stream.takeInt(u16, .little);
                const len = if (for_guards) cue_guards.items.len else reactive_rules.items.len;
                if (i >= len) return error.InvalidCueGuard;
                const clauses = if (for_guards) cue_guards.items[i].clauses else reactive_rules.items[i].clauses;
                // An arrival, expiry, or stop rule's one clause is never negated.
                if (!for_guards and reactive_rules.items[i].edge != .rising) return error.InvalidCueGuard;
                if (k >= clauses.len) return error.InvalidCueGuard;
                const key = (@as(u64, i) << 16) | k;
                if (last) |prev| if (key <= prev) return error.InvalidCueGuard;
                last = key;
                @constCast(clauses)[k].negated = true;
            }
        }
        if (total == 0) return error.InvalidCueGuard;
        try finish(&stream);
    };
    if (comptime linked.contains(.or_groups)) if (table.get(.or_groups)) |bytes| {
        // Untrusted: each triple names a guard (or rule) and a clause the package holds, in
        // strictly rising order, with a group above 0; an empty section is never written
        // (D-349). Afterwards every clause list must read as groups 0, 1, 2 in order, so the
        // matcher can split it into runs, and only a rising rule may have more than one.
        var stream: std.Io.Reader = .fixed(bytes);
        var total: u64 = 0;
        inline for (.{ true, false }) |for_guards| {
            const count = try stream.takeInt(u32, .little);
            total += count;
            var last: ?u64 = null;
            for (0..count) |_| {
                const i = try stream.takeInt(u32, .little);
                const k = try stream.takeInt(u16, .little);
                const group = try stream.takeByte();
                const len = if (for_guards) cue_guards.items.len else reactive_rules.items.len;
                if (i >= len) return error.InvalidCueGuard;
                const clauses = if (for_guards) cue_guards.items[i].clauses else reactive_rules.items[i].clauses;
                if (!for_guards and (reactive_rules.items[i].edge != .rising or reactive_rules.items[i].each)) return error.InvalidCueGuard;
                if (k >= clauses.len or group == 0 or group >= MAX_OR_GROUPS) return error.InvalidCueGuard;
                const key = (@as(u64, i) << 16) | k;
                if (last) |prev| if (key <= prev) return error.InvalidCueGuard;
                last = key;
                @constCast(clauses)[k].group = group;
            }
        }
        if (total == 0) return error.InvalidCueGuard;
        inline for (.{ true, false }) |for_guards| {
            const len = if (for_guards) cue_guards.items.len else reactive_rules.items.len;
            for (0..len) |i| {
                const clauses = if (for_guards) cue_guards.items[i].clauses else reactive_rules.items[i].clauses;
                var expect_group: u8 = 0;
                for (clauses, 0..) |c, k| {
                    if (k == 0) {
                        if (c.group != 0) return error.InvalidCueGuard;
                    } else if (c.group != clauses[k - 1].group) {
                        expect_group += 1;
                        if (c.group != expect_group) return error.InvalidCueGuard;
                    }
                }
            }
        }
        try finish(&stream);
    };
    var goals = std.array_list.Managed(hint_mod.Declaration).init(allocator);
    errdefer {
        for (goals.items) |*decl| decl.deinit_owned(allocator);
        goals.deinit();
    }
    if (comptime linked.contains(.goals)) if (table.get(.goals)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > hint_mod.MAX_GOALS) return error.InvalidGoalConfig;
        for (0..count) |_| {
            var decl = try read_goal_declaration(allocator, world, &stream);
            goals.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        hint_mod.validate_all(goals.items) catch return error.InvalidGoalConfig;
        try finish(&stream);
    };
    var spellbooks = std.array_list.Managed(spell_mod.Declaration).init(allocator);
    errdefer {
        for (spellbooks.items) |*decl| decl.deinit_owned(allocator);
        spellbooks.deinit();
    }
    if (comptime linked.contains(.spellbooks)) if (table.get(.spellbooks)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > spell_mod.MAX_BOOKS) return error.InvalidSpellbookConfig;
        for (0..count) |_| {
            var decl = try read_spellbook_declaration(allocator, world, &stream);
            spellbooks.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        spell_mod.validate_all(spellbooks.items) catch return error.InvalidSpellbookConfig;
        try finish(&stream);
    };
    var decisions = std.array_list.Managed(decision_mod.Declaration).init(allocator);
    errdefer {
        for (decisions.items) |*decl| decl.deinit_owned(allocator);
        decisions.deinit();
    }
    if (comptime linked.contains(.decisions)) if (table.get(.decisions)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > decision_mod.MAX_DECISIONS) return error.InvalidDecisionConfig;
        for (0..count) |_| {
            var decl = try read_decision_declaration(allocator, world, &stream);
            decisions.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        decision_mod.validate_all(decisions.items) catch return error.InvalidDecisionConfig;
        try finish(&stream);
    };
    var axes = std.array_list.Managed(value_mod.Axis).init(allocator);
    errdefer axes.deinit();
    if (comptime linked.contains(.axes)) if (table.get(.axes)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > value_mod.MAX_AXES) return error.InvalidAxisConfig;
        for (0..count) |_| try axes.append(try read_axis(world, &stream));
        value_mod.validate_all(world, axes.items) catch return error.InvalidAxisConfig;
        try finish(&stream);
    };
    var profile_buf: [parser_mod.MAX_PROFILE_KEY]u8 = undefined;
    var profile_len: u8 = 0;
    if (comptime linked.contains(.kept)) if (table.get(.kept)) |bytes| {
        // Untrusted: the key as the compiler allows it (D-360), at least one kept relation, each
        // a relation the package declared, none twice.
        var stream: std.Io.Reader = .fixed(bytes);
        const key_len = try stream.takeInt(u16, .little);
        if (key_len == 0 or key_len > parser_mod.MAX_PROFILE_KEY) return error.InvalidKeptConfig;
        try stream.readSliceAll(profile_buf[0..key_len]);
        for (profile_buf[0..key_len]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return error.InvalidKeptConfig;
        profile_len = @intCast(key_len);
        const count = try stream.takeInt(u32, .little);
        if (count == 0 or count > world.relation_meta.items.len) return error.InvalidKeptConfig;
        for (0..count) |_| {
            const rel = try stream.takeInt(u16, .little);
            if (rel == 0 or rel > world.relation_meta.items.len) return error.InvalidKeptConfig;
            const relation = world_mod.RelationKind.from_int(rel);
            if (world.is_kept(relation)) return error.InvalidKeptConfig;
            try world.keep_relation(relation);
        }
        try finish(&stream);
    };
    if (comptime linked.contains(.ranges)) if (table.get(.ranges)) |bytes| {
        // Untrusted: each range names a property the package declared, with bounds
        // `World.range_relation` accepts, never an axis (read just above); an empty section is
        // never written (D-357).
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count == 0) return error.InvalidRangeConfig;
        for (0..count) |_| {
            const rel = try stream.takeInt(u16, .little);
            const min = try stream.takeInt(i64, .little);
            const max = try stream.takeInt(i64, .little);
            if (rel == 0 or rel > world.relation_meta.items.len) return error.InvalidRangeConfig;
            const relation = world_mod.RelationKind.from_int(rel);
            if (world.axis_bound(relation) != null) return error.InvalidRangeConfig;
            world.range_relation(relation, min, max) catch return error.InvalidRangeConfig;
        }
        try finish(&stream);
    };
    var red_lines = std.array_list.Managed(decision_mod.RedLineDeclaration).init(allocator);
    errdefer {
        for (red_lines.items) |*decl| decl.deinit_owned(allocator);
        red_lines.deinit();
    }
    if (comptime linked.contains(.red_lines)) if (table.get(.red_lines)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > decision_mod.MAX_RED_LINE_SETS) return error.InvalidRedLineConfig;
        for (0..count) |_| {
            var decl = try read_red_lines(allocator, world, &stream);
            red_lines.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        decision_mod.validate_red_lines(decisions.items, red_lines.items) catch return error.InvalidRedLineConfig;
        try finish(&stream);
    };
    var dilemmas = std.array_list.Managed(dilemma_mod.Declaration).init(allocator);
    errdefer {
        for (dilemmas.items) |*decl| decl.deinit_owned(allocator);
        dilemmas.deinit();
    }
    if (comptime linked.contains(.dilemmas)) if (table.get(.dilemmas)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        if (count > dilemma_mod.MAX_DILEMMAS) return error.InvalidDilemmaConfig;
        for (0..count) |_| {
            var decl = try read_dilemma(allocator, world, axes.items, &stream);
            dilemmas.append(decl) catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
        }
        dilemma_mod.validate_all(world, dilemmas.items, decisions.items, red_lines.items) catch return error.InvalidDilemmaConfig;
        try finish(&stream);
    };
    var art = image_mod.Art{};
    errdefer art.deinit_owned(allocator);
    if (comptime linked.contains(.images)) if (table.get(.images)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        art = try read_art(allocator, &stream);
        try finish(&stream);
    };
    if (comptime linked.contains(.art)) if (table.get(.art)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_art_bindings(allocator, world, &stream, &art);
        try read_art_areas(allocator, world, &stream, &art);
        try read_art_looks(allocator, world, &stream, &art);
        try finish(&stream);
    };
    if (comptime linked.contains(.text)) if (table.get(.text)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_player_text(allocator, world, &stream);
        try finish(&stream);
    };
    if (comptime linked.contains(.cycles)) if (table.get(.cycles)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_art_cycles(allocator, &stream, &art);
        try finish(&stream);
    };
    if (comptime linked.contains(.layers)) if (table.get(.layers)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_art_layers(allocator, world, &stream, &art);
        try finish(&stream);
    };
    if (comptime linked.contains(.directions)) if (table.get(.directions)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_art_directions(allocator, &stream, &art);
        try finish(&stream);
    };
    if (comptime linked.contains(.talks)) if (table.get(.talks)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_art_talks(allocator, &stream, &art);
        try finish(&stream);
    };
    if (comptime linked.contains(.palette_effects)) if (table.get(.palette_effects)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        try read_palette_effects(allocator, world, &stream, &art);
        try finish(&stream);
    };
    if (comptime linked.contains(.scalers)) if (table.get(.scalers)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: the count is bounded before allocating, each scene exists, and
        // `art.validate()` checks rows, sizes, and one scaler per scene (D-280).
        const count = try stream.takeInt(u16, .little);
        if (count == 0 or count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
        const scalers = try allocator.alloc(image_mod.Scaler, count);
        art.scalers = scalers;
        for (scalers) |*sc| {
            const scene = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(scene) == null) return error.InvalidImageBinding;
            var v: [4]u16 = undefined;
            for (&v) |*x| x.* = try stream.takeInt(u16, .little);
            sc.* = .{ .scene = scene, .far_y = v[0], .far_pct = v[1], .near_y = v[2], .near_pct = v[3] };
        }
        try art.validate();
        try finish(&stream);
    };
    if (comptime linked.contains(.walk_areas)) if (table.get(.walk_areas)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: counts are bounded before allocating, each scene exists, and
        // `art.validate()` checks corners and areas per scene (D-282). Each area's corners are
        // owned as soon as they are read, so a failure part way frees what was read.
        const count = try stream.takeInt(u16, .little);
        if (count == 0 or count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
        const areas = try allocator.alloc(image_mod.WalkArea, count);
        for (areas) |*wa| wa.* = .{ .scene = .none, .points = &.{} };
        art.walk_areas = areas;
        for (areas) |*wa| {
            const scene = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(scene) == null) return error.InvalidImageBinding;
            const n = try stream.takeByte();
            if (n < 3 or n > image_mod.MAX_WALK_POINTS) return error.InvalidImageBinding;
            const points = try allocator.alloc(image_mod.ArtPoint, n);
            wa.* = .{ .scene = scene, .points = points };
            for (points) |*p| p.* = .{ .x = try stream.takeInt(u16, .little), .y = try stream.takeInt(u16, .little) };
        }
        try art.validate();
        try finish(&stream);
    };
    if (comptime linked.contains(.walk_tos)) if (table.get(.walk_tos)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: the count is bounded before allocating, each prop exists, the facing byte
        // names a direction, and `art.validate()` checks points and one line per prop (D-295).
        const count = try stream.takeInt(u16, .little);
        if (count == 0 or count > image_mod.MAX_BINDINGS) return error.InvalidImageBinding;
        const walk_tos = try allocator.alloc(image_mod.WalkTo, count);
        art.walk_tos = walk_tos;
        for (walk_tos) |*wt| {
            const entity = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(entity) == null) return error.InvalidImageBinding;
            const x = try stream.takeInt(u16, .little);
            const y = try stream.takeInt(u16, .little);
            const f = try stream.takeByte();
            if (f > 8) return error.InvalidImageBinding;
            wt.* = .{ .entity = entity, .at = .{ .x = x, .y = y }, .facing = if (f == 0) null else @enumFromInt(f - 1) };
        }
        try art.validate();
        try finish(&stream);
    };
    if (comptime linked.contains(.walk_rules)) if (table.get(.walk_rules)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: one entry per walk area already read, each name exists, the facing byte
        // names a direction, and `art.validate()` checks scales and one area per name (D-297).
        const count = try stream.takeInt(u16, .little);
        if (count != art.walk_areas.len) return error.InvalidImageBinding;
        const areas: []image_mod.WalkArea = @constCast(art.walk_areas);
        for (areas) |*wa| {
            const name = EntityId.from_int(try stream.takeInt(u32, .little));
            if (name != .none and world.get_entity_name(name) == null) return error.InvalidImageBinding;
            const f = try stream.takeByte();
            if (f > 8) return error.InvalidImageBinding;
            wa.name = name;
            wa.facing = if (f == 0) null else @enumFromInt(f - 1);
            const has_scale = try stream.takeByte();
            if (has_scale > 1) return error.InvalidImageBinding;
            if (has_scale == 1) {
                var v: [4]u16 = undefined;
                for (&v) |*x| x.* = try stream.takeInt(u16, .little);
                wa.scale = .{ .scene = wa.scene, .far_y = v[0], .far_pct = v[1], .near_y = v[2], .near_pct = v[3] };
            }
        }
        try art.validate();
        try finish(&stream);
    };
    if (comptime linked.contains(.walk_heights)) if (table.get(.walk_heights)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: one height per walk area already read; `art.validate()` checks the range.
        const count = try stream.takeInt(u16, .little);
        if (count != art.walk_areas.len) return error.InvalidImageBinding;
        const areas: []image_mod.WalkArea = @constCast(art.walk_areas);
        for (areas) |*wa| wa.height = try stream.takeInt(i16, .little);
        try art.validate();
        try finish(&stream);
    };
    var exits: std.ArrayListUnmanaged(spatial_mod.Exit) = .empty;
    errdefer free_exits(allocator, &exits);
    if (comptime linked.contains(.exits)) if (table.get(.exits)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        exits = try read_exits(allocator, &stream, world, spatial);
        try finish(&stream);
    };
    var player: EntityId = .none;
    if (comptime linked.contains(.player)) if (table.get(.player)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        player = EntityId.from_int(try stream.takeInt(u32, .little));
        // Untrusted: the player must be an entity the package named.
        if (world.get_entity_name(player) == null) return error.InvalidPlayer;
        try finish(&stream);
    };
    var player_unseen = false;
    if (comptime linked.contains(.player_unseen)) if (table.get(.player_unseen)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: the one byte is 1, and an unseen player needs a player.
        if (try stream.takeByte() != 1 or player == .none) return error.InvalidPlayer;
        player_unseen = true;
        try finish(&stream);
    };
    var speech: codegen_mod.SpeechMode = .log;
    if (comptime linked.contains(.speech)) if (table.get(.speech)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: only the modes this reader knows.
        speech = std.enums.fromInt(codegen_mod.SpeechMode, try stream.takeByte()) orelse return error.InvalidSpeech;
        if (speech == .log) return error.InvalidSpeech;
        try finish(&stream);
    };
    var cards_centred = false;
    if (comptime linked.contains(.cards_centred)) if (table.get(.cards_centred)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: the one byte is 1.
        if (try stream.takeByte() != 1) return error.InvalidSpeech;
        cards_centred = true;
        try finish(&stream);
    };
    var log_fades = false;
    if (comptime linked.contains(.log_fades)) if (table.get(.log_fades)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: the one byte is 1.
        if (try stream.takeByte() != 1) return error.InvalidSpeech;
        log_fades = true;
        try finish(&stream);
    };
    var title: ?[]const u8 = null;
    errdefer if (title) |t| allocator.free(t);
    if (comptime linked.contains(.title)) if (table.get(.title)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const text = try read_str(allocator, &stream);
        title = text;
        // Untrusted: a title the compiler would refuse is refused here.
        const columns = std.unicode.utf8CountCodepoints(text) catch return error.InvalidPlayerText;
        if (columns > text_limits.TITLE_COLUMNS or std.mem.indexOfScalar(u8, text, '\n') != null) return error.InvalidPlayerText;
        try finish(&stream);
    };
    var status_lines: std.ArrayListUnmanaged(status_mod.Line) = .empty;
    errdefer free_status(allocator, &status_lines);
    if (comptime linked.contains(.status)) if (table.get(.status)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        status_lines = try read_status(allocator, &stream, world);
        try finish(&stream);
    };
    var spell_prop: EntityId = .none;
    if (comptime linked.contains(.spell_prop)) if (table.get(.spell_prop)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        spell_prop = EntityId.from_int(try stream.takeInt(u32, .little));
        // Untrusted: the prop must be an entity the package named.
        if (world.get_entity_name(spell_prop) == null) return error.InvalidSpellProp;
        try finish(&stream);
    };
    var branches: std.ArrayListUnmanaged(hypervisor_mod.Branch) = .empty;
    errdefer branches.deinit(allocator);
    if (comptime linked.contains(.branches)) if (table.get(.branches)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeByte();
        // Untrusted: a script declares at most four branches, each naming entities the package
        // named and relations it declared, with at most eight carry and eight keep lines.
        if (count == 0 or count > parser_branch_cap) return error.InvalidBranch;
        for (0..count) |_| {
            var ids: [5]EntityId = undefined;
            for (&ids) |*e| {
                e.* = EntityId.from_int(try stream.takeInt(u32, .little));
                if (world.get_entity_name(e.*) == null) return error.InvalidBranch;
            }
            var b = hypervisor_mod.Branch{ .name = ids[0], .receiver = ids[1], .keystone = ids[2], .scene = ids[3], .mark = ids[4], .ticks = try stream.takeInt(u32, .little) };
            if (b.ticks == 0) return error.InvalidBranch;
            for (0..2) |which| {
                const n = try stream.takeByte();
                if (n > hypervisor_mod.MAX_BRANCH_FACTS) return error.InvalidBranch;
                for (0..n) |i| {
                    var f = hypervisor_mod.BranchFact{
                        .subject = try stream.takeInt(u32, .little),
                        .relation = try stream.takeInt(u16, .little),
                        .object = try stream.takeInt(u32, .little),
                    };
                    const flags = try stream.takeByte();
                    if (flags > 3) return error.InvalidBranch;
                    f.any_subject = flags & 1 != 0;
                    f.any_object = flags & 2 != 0;
                    if (world.get_relation_meta(@enumFromInt(f.relation)) == null) return error.InvalidBranch;
                    if (which == 0) b.carry[i] = f else b.keep[i] = f;
                }
                if (which == 0) b.carry_len = n else b.keep_len = n;
            }
            try branches.append(allocator, b);
        }
        try finish(&stream);
    };
    var party: std.ArrayListUnmanaged(EntityId) = .empty;
    errdefer party.deinit(allocator);
    if (comptime linked.contains(.party)) if (table.get(.party)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeByte();
        // Untrusted: two to four named members, each once, as a script may write.
        if (count < 2 or count > parser_party_cap) return error.InvalidParty;
        try party.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const member = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(member) == null or std.mem.indexOfScalar(EntityId, party.items, member) != null) return error.InvalidParty;
            party.appendAssumeCapacity(member);
        }
        try finish(&stream);
    };
    var buttons: std.ArrayListUnmanaged(command_mod.ButtonDecl) = .empty;
    errdefer {
        for (buttons.items) |*b| b.deinit_owned(allocator);
        buttons.deinit(allocator);
    }
    if (comptime linked.contains(.buttons)) if (table.get(.buttons)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeByte();
        // Untrusted: as many buttons, labels as long, and keys as a script may write.
        if (count == 0 or count > command_mod.MAX_BUTTONS) return error.InvalidButton;
        try buttons.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const cue = try read_str(allocator, &stream);
            const label = read_str(allocator, &stream) catch |err| {
                allocator.free(cue);
                return err;
            };
            var decl: command_mod.ButtonDecl = .{ .cue = cue, .label = label, .key = 0 };
            decl.key = stream.takeByte() catch |err| {
                decl.deinit_owned(allocator);
                return err;
            };
            if (cue.len == 0 or label.len == 0 or label.len > command_mod.MAX_BUTTON_LABEL or
                (decl.key != 0 and !command_mod.ButtonDecl.valid_key(decl.key)))
            {
                decl.deinit_owned(allocator);
                return error.InvalidButton;
            }
            buttons.appendAssumeCapacity(decl);
        }
        try finish(&stream);
    };
    if (comptime linked.contains(.button_waits)) if (table.get(.button_waits)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        // Untrusted: at least one index, each a button BTNS declared, ascending so none repeats.
        const count = try stream.takeByte();
        if (count == 0 or count > buttons.items.len) return error.InvalidButton;
        var next: usize = 0;
        for (0..count) |_| {
            const index = try stream.takeByte();
            if (index < next or index >= buttons.items.len) return error.InvalidButton;
            buttons.items[index].waits = true;
            next = index + 1;
        }
        try finish(&stream);
    };
    var verbsets: std.ArrayListUnmanaged(command_mod.VerbSetDecl) = .empty;
    errdefer {
        for (verbsets.items) |*vs| vs.deinit_owned(allocator);
        verbsets.deinit(allocator);
    }
    if (comptime linked.contains(.verbsets)) if (table.get(.verbsets)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeByte();
        if (count == 0 or count > command_mod.MAX_VERBSETS) return error.InvalidVerbSet;
        try verbsets.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const entity = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(entity) == null) return error.InvalidVerbSet;
            const name = try read_str(allocator, &stream);
            errdefer allocator.free(name);
            if (name.len == 0) return error.InvalidVerbSet;
            for (verbsets.items) |prior| {
                if (std.mem.eql(u8, prior.name, name)) return error.InvalidVerbSet;
            }
            const verb_count = try stream.takeByte();
            if (verb_count == 0 or verb_count > command_mod.MAX_VERBS_PER_SET) return error.InvalidVerbSet;
            const verbs = try allocator.alloc(command_mod.VerbDecl, verb_count);
            var initialized: usize = 0;
            errdefer {
                for (verbs[0..initialized]) |*v| v.deinit_owned(allocator);
                allocator.free(verbs);
            }
            for (0..verb_count) |vi| {
                const cue = try read_str(allocator, &stream);
                errdefer allocator.free(cue);
                const label = try read_str(allocator, &stream);
                errdefer allocator.free(label);
                const word = try read_str(allocator, &stream);
                errdefer allocator.free(word);
                const vflags = try stream.takeByte();
                if (cue.len == 0 or label.len == 0 or label.len > command_mod.MAX_VERB_LABEL or
                    word.len == 0 or word.len > command_mod.MAX_VERB_WORD or (vflags & ~@as(u8, 1)) != 0)
                {
                    return error.InvalidVerbSet;
                }
                for (verbs[0..vi]) |prior| {
                    if (std.mem.eql(u8, prior.cue, cue)) return error.InvalidVerbSet;
                }
                verbs[vi] = .{ .cue = cue, .label = label, .word = word, .at_range = (vflags & 1) != 0 };
                initialized += 1;
            }
            verbsets.appendAssumeCapacity(.{ .name = name, .entity = entity, .verbs = verbs });
        }
        try finish(&stream);
    };
    var responses: std.ArrayListUnmanaged(command_mod.Response) = .empty;
    errdefer {
        for (responses.items) |*r| r.deinit_owned(allocator);
        responses.deinit(allocator);
    }
    if (comptime linked.contains(.responses)) if (table.get(.responses)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        // Untrusted: each row names an entity the package holds, a cue in the words a script
        // may write, and words to say; a cue appears once per entity, and an empty section is
        // never written (D-272).
        if (count == 0 or count > MAX_RESPONSES) return error.InvalidResponse;
        try responses.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const entity = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(entity) == null) return error.InvalidResponse;
            const cue = try read_str(allocator, &stream);
            const text = read_str(allocator, &stream) catch |err| {
                allocator.free(cue);
                return err;
            };
            var row: command_mod.Response = .{ .entity = entity, .cue = cue, .text = text };
            var valid = text.len > 0;
            for (cue) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '_') {
                valid = false;
            };
            for (responses.items) |prior| {
                if (prior.entity == entity and std.mem.eql(u8, prior.cue, cue)) valid = false;
            }
            if (!valid) {
                row.deinit_owned(allocator);
                return error.InvalidResponse;
            }
            responses.appendAssumeCapacity(row);
        }
        try finish(&stream);
    };
    var regions: std.ArrayListUnmanaged(codegen_mod.Region) = .empty;
    errdefer {
        for (regions.items) |rg| allocator.free(rg.rooms);
        regions.deinit(allocator);
    }
    if (comptime linked.contains(.regions)) if (table.get(.regions)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u32, .little);
        // Untrusted: each region and room names an entity the package holds, a region is not
        // one of its own rooms nor listed twice, and a room appears once per region (D-273).
        if (count == 0 or count > MAX_REGIONS) return error.InvalidRegion;
        try regions.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const entity = EntityId.from_int(try stream.takeInt(u32, .little));
            if (world.get_entity_name(entity) == null) return error.InvalidRegion;
            for (regions.items) |prior| if (prior.entity == entity) return error.InvalidRegion;
            const n = try stream.takeInt(u16, .little);
            if (n == 0 or n > parser_mod.MAX_REGION_ROOMS) return error.InvalidRegion;
            const rooms = try allocator.alloc(EntityId, n);
            errdefer allocator.free(rooms);
            for (rooms, 0..) |*slot, k| {
                const room = EntityId.from_int(try stream.takeInt(u32, .little));
                if (world.get_entity_name(room) == null or room == entity or
                    std.mem.indexOfScalar(EntityId, rooms[0..k], room) != null) return error.InvalidRegion;
                slot.* = room;
            }
            regions.appendAssumeCapacity(.{ .entity = entity, .rooms = rooms });
        }
        try finish(&stream);
    };
    var speeds: std.ArrayListUnmanaged(codegen_mod.ActorSpeed) = .empty;
    errdefer speeds.deinit(allocator);
    if (comptime linked.contains(.speeds)) if (table.get(.speeds)) |bytes| {
        var stream: std.Io.Reader = .fixed(bytes);
        const count = try stream.takeInt(u16, .little);
        // Untrusted: one speed per named actor, each in the range a script may write.
        if (count > world.entity_names.items.len) return error.InvalidSpeed;
        try speeds.ensureTotalCapacity(allocator, count);
        for (0..count) |_| {
            const actor = EntityId.from_int(try stream.takeInt(u32, .little));
            const speed = try stream.takeInt(u16, .little);
            if (world.get_entity_name(actor) == null or speed < 1 or speed > parser_speed_cap) return error.InvalidSpeed;
            speeds.appendAssumeCapacity(.{ .actor = actor, .speed = speed });
        }
        try finish(&stream);
    };

    // Every walk in a room with a floor routes over it (D-287).
    if (spatial) |sp| try sp.set_floors(&art);
    return CompiledProgram{
        .drafts = drafts,
        .chunk = chunk,
        .routine_entries = routine_entries,
        .routine_entities = routine_entities,
        .when_rule_entries = when_rule_entries,
        .cue_handler_entries = cue_handler_entries,
        .allocated_cue_keys = allocated_cue_keys,
        .allocated_routine_names = std.array_list.Managed([]const u8).init(allocator),
        .reactive_rules = reactive_rules,
        .initial_entry = initial_entry,
        .societies = societies,
        .duels = duels,
        .degradations = degradations,
        .grids = grids,
        .agendas = agendas,
        .goals = goals,
        .spellbooks = spellbooks,
        .decisions = decisions,
        .axes = axes,
        .red_lines = red_lines,
        .dilemmas = dilemmas,
        .commands = commands,
        .aliases = aliases,
        .scores = scores,
        .fm_patches = fm_patches,
        .sid_patches = sid_patches,
        .cast = cast,
        .cue_guards = cue_guards,
        .cue_handler_chain = cue_handler_chain,
        .save_version = save_version,
        .rewinds_reroll = rewinds_reroll,
        .profile_key_buf = profile_buf,
        .profile_key_len = profile_len,
        .turn_clock = turn_clock,
        .speech = speech,
        .cards_centred = cards_centred,
        .log_fades = log_fades,
        .title = title,
        .status_lines = status_lines,
        .fingerprint = fingerprint,
        .art = art,
        .exits = exits,
        .player = player,
        .player_unseen = player_unseen,
        .spell_prop = spell_prop,
        .branches = branches,
        .speeds = speeds,
        .buttons = buttons,
        .verbsets = verbsets,
        .responses = responses,
        .regions = regions,
        .party = party,
    };
}

/// The most `respond` rows a package may hold (D-272): far past any table a script writes.
const MAX_RESPONSES: u32 = 65_536;
/// The most regions a package may hold (D-273).
const MAX_REGIONS: u32 = 4096;

/// The fastest speed a package may hold: the most a script may write (D-215).
const parser_speed_cap = @import("compiler/parser.zig").MAX_SPEED;
/// The most branches a package may hold: the most a script may declare (D-235).
const parser_branch_cap = @import("compiler/parser.zig").MAX_BRANCHES;
/// The most party members a package may hold: the most a script may list (D-222).
const parser_party_cap = @import("compiler/parser.zig").MAX_PARTY;

/// Untrusted input: `each` is only on a rising rule, and an owner slot must be the variable the
/// first clause's subject is (D-186).
fn read_each(rule: *CompiledWhenRule, bytes: [2]u8) !void {
    if (bytes[0] > 1) return error.InvalidWhenEdge;
    rule.each = bytes[0] == 1;
    if (rule.each and rule.edge == .on_arrive) return error.InvalidWhenEdge;
    if (bytes[1] == NO_OWNER_SLOT) return;
    if (!rule.each or rule.clauses.len == 0) return error.InvalidWhenEdge;
    switch (rule.clauses[0].subject) {
        .variable => |slot| if (slot != bytes[1]) return error.InvalidWhenEdge,
        else => return error.InvalidWhenEdge,
    }
    rule.owner_slot = bytes[1];
}

/// Saves a compiled program package directly to a file on disk (P15-02).
pub fn save_package_file(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    compiled: *const CompiledProgram,
    world: *const World,
    spatial: ?*const SpatialSystem,
) !void {
    const file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var file_writer = file.writer(io, &buf);
    try save_package(allocator, &file_writer.interface, compiled, world, spatial);
    try file_writer.interface.flush();
}

/// Loads a compiled program package directly from a file on disk (P15-02).
pub fn load_package_file(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    world: *World,
    spatial: ?*SpatialSystem,
) !CompiledProgram {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var file_reader = file.reader(io, &buf);
    return try load_package(allocator, &file_reader.interface, world, spatial);
}

// =========================================================================
// Unit Tests (P15-02)
// =========================================================================


// --- Tests (P48-17, D-172, D-187) ---

fn compile_for_test(allocator: std.mem.Allocator, world: *World, spatial: ?*SpatialSystem, source: []const u8) !CompiledProgram {
    return @import("compiler.zig").compile_source(allocator, world, spatial, source);
}

test "D-345: labelled society and degradation rows compile to the positional rows' package" {
    const head =
        \\scene Town:
        \\  cast: Baker, Drifter
        \\  marks: Bakery, Cottages, Square, Farm
        \\
    ;
    const positional = head ++
        \\society Hamlet:
        \\  need Hunger high 100 3 1 55 trade Baker 5 50 5 80 60 10 "a meal"
        \\  need Energy low 100 2 0 22 stay Cottages 14 90 sleeping true "tired" "sleep"
        \\  member Baker 30 working:
        \\    need Hunger 25 none none
        \\    need Energy 85 none none
        \\    routine working 1 Bakery
        \\    work Bakery 5 1 true
        \\    merchant Bakery Bread
        \\  member Drifter 0 socializing:
        \\    need Hunger 64 4 Baker
        \\    need Energy 75 none none
        \\    routine none 4 Square, Bakery
        \\    work Farm 4 2 false
        \\  gathering Square
        \\  flight Farm Cottages 4
        \\degradation Cups:
        \\  substance Grog
        \\  stage Sound 4
        \\  stage Failed 0
        \\  vessel CupA 10 8 Sound
        \\
    ;
    const labelled = head ++
        \\society Hamlet:
        \\  need Hunger:
        \\    item "a meal"
        \\    worse high
        \\    max 100
        \\    worsens 3, at rest 1
        \\    seeks at 55
        \\    steals past 80: relief 60, floor 10
        \\    trade from Baker: price 5, relief 50, floor 5
        \\  need Energy:
        \\    worse low, max 100
        \\    worsens 2, at rest 0
        \\    seeks at 22
        \\    stay at Cottages: restore 14, until 90
        \\    activity sleeping, unaware
        \\    state "tired", verb "sleep"
        \\  member Baker:
        \\    gold 30, idle working
        \\    need Hunger starts 25
        \\    need Energy starts 85
        \\    routine working every 1 tick at Bakery
        \\    work at Bakery every 5 ticks, earns 1, restocks
        \\    merchant Bakery Bread
        \\  member Drifter:
        \\    idle socializing
        \\    gold 0
        \\    need Hunger starts 64, worsens 4, buys from Baker
        \\    need Energy starts 75
        \\    routine every 4 ticks at Square, Bakery
        \\    work at Farm every 4 ticks, earns 2
        \\  gathering Square
        \\  flight to Farm then Cottages every 4 ticks
        \\degradation Cups:
        \\  substance Grog
        \\  stage Sound lasts 4 ticks
        \\  stage Failed lasts forever
        \\  vessel CupA holds 10, filled 8, starts Sound
        \\
    ;
    var a = std.array_list.Managed(u8).init(std.testing.allocator);
    defer a.deinit();
    var b = std.array_list.Managed(u8).init(std.testing.allocator);
    defer b.deinit();
    try package_of(std.testing.allocator, positional, &a);
    try package_of(std.testing.allocator, labelled, &b);
    try std.testing.expectEqualSlices(u8, a.items, b.items);
}

/// Writes `source`'s program as a package into `out`.
fn package_of(allocator: std.mem.Allocator, source: []const u8, out: *std.array_list.Managed(u8)) !void {
    var world = try World.init(allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(allocator);
    defer spatial.deinit();
    var compiled = try compile_for_test(allocator, &world, &spatial, source);
    defer compiled.deinit();
    var lw = ListWriter.init(out);
    try save_package(allocator, &lw.writer, &compiled, &world, &spatial);
}

test "P74-04: a far program packs past 64 KiB and loads back unchanged" {
    const testing = std.testing;
    var source = std.array_list.Managed(u8).init(testing.allocator);
    defer source.deinit();
    try source.appendSlice("entity Hero\nroutine Go(Hero):\n  if Flag(Hero):\n");
    for (0..4000) |_| try source.appendSlice("    remember Junk(Hero)\n");
    try source.appendSlice("  wait 1 ticks\n");
    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    try package_of(testing.allocator, source.items, &pkg);
    const code = section_slice(pkg.items, .code);
    var loaded = try load_for_test(pkg.items);
    defer loaded.deinit();
    // CODE starts with the bytecode's u32 length and its bytes; the loader keeps them as written.
    const len = std.mem.readInt(u32, code[0..4], .little);
    try testing.expectEqualSlices(u8, code[4..][0..len], loaded.chunk.code.items);
    try testing.expect(loaded.chunk.count() > bytecode_mod.MAX_NEAR_BYTECODE_LEN);
    try testing.expect(std.mem.indexOfScalar(u8, loaded.chunk.code.items, @intFromEnum(Opcode.jump_if_false_far)) != null);
}

test "P74-09: kept relations and the profile key ride in KEPT and are checked on load" {
    const testing = std.testing;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    try package_of(testing.allocator, "entity Hero\nrelation Seen(who)\n", &plain);
    try testing.expect(!(try sections_of(plain.items)).contains(.kept));

    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    try package_of(testing.allocator, "entity Hero\nprofile \"trs\"\nkept relation Unlocked(who)\nrelation Seen(who)\n", &pkg);
    try testing.expect((try sections_of(pkg.items)).contains(.kept));
    try testing.expect(Section.kept.flags() == SECTION_REQUIRED);
    {
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(pkg.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqualStrings("trs", loaded.profile_key());
        try testing.expect(world.is_kept(world.lookup_relation("Unlocked").?));
        try testing.expect(!world.is_kept(world.lookup_relation("Seen").?));
    }
    // Untrusted bytes: a key with a dot, a relation id past the table.
    const kept = section_slice(pkg.items, .kept);
    kept[2] = '.';
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidKeptConfig, load_for_test(pkg.items));
    kept[2] = 't';
    std.mem.writeInt(u16, kept[9..11], 999, .little);
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidKeptConfig, load_for_test(pkg.items));
}

test "P74-06: a declared range rides in RNGE and is checked on load" {
    const testing = std.testing;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    try package_of(testing.allocator, "entity Hero\nproperty Rep(who, value)\nremember Rep(Hero, 5)\n", &plain);
    try testing.expect(!(try sections_of(plain.items)).contains(.ranges));

    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    try package_of(testing.allocator,
        \\entity Hero
        \\axis Mercy between Vengeance and Pity
        \\property Rep(who, value) from 0 to 100
        \\property Temp(who, degrees) from -20 to 20
        \\remember Rep(Hero, 5)
        \\
    , &pkg);
    try testing.expect((try sections_of(pkg.items)).contains(.ranges));
    try testing.expect(Section.ranges.flags() == SECTION_REQUIRED);
    {
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(pkg.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const rep = world.value_bound(world.lookup_relation("Rep").?).?;
        try testing.expect(!rep.axis);
        try testing.expectEqual(@as(i64, 100), rep.max);
        try testing.expect(world.value_bound(world.lookup_relation("Temp").?).?.signed());
        try testing.expect(world.axis_bound(world.lookup_relation("Mercy").?) != null);
        const hero = world.lookup_entity("Hero").?;
        try world.remember(hero, world.lookup_relation("Rep").?, 500, 0);
        try testing.expectEqual(@as(u32, 100), world.get_property(hero, world.lookup_relation("Rep").?).?);
    }
    // Untrusted bytes: bounds out of order, or a range laid on an axis, refuse the package.
    const rnge = section_slice(pkg.items, .ranges);
    const saved_min = std.mem.readInt(i64, rnge[6..14], .little);
    std.mem.writeInt(i64, rnge[6..14], 1000, .little);
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidRangeConfig, load_for_test(pkg.items));
    std.mem.writeInt(i64, rnge[6..14], saved_min, .little);
    reseal_for_test(pkg.items);
    const saved_rel = std.mem.readInt(u16, rnge[4..6], .little);
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    {
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(pkg.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        loaded.deinit();
    }
    std.mem.writeInt(u16, rnge[4..6], world.lookup_relation("Mercy").?.to_int(), .little);
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidRangeConfig, load_for_test(pkg.items));
    std.mem.writeInt(u16, rnge[4..6], saved_rel, .little);
}

fn load_for_test(bytes: []const u8) !CompiledProgram {
    var world = try World.init(std.testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(std.testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(bytes);
    return load_package(std.testing.allocator, &stream, &world, &spatial);
}

/// The sections a package holds, read at run time, for tests.
fn sections_of(bytes: []const u8) !SectionSet {
    const table = try read_section_table(bytes[@sizeOf(PackageHeader)..]);
    var set = SectionSet.empty;
    for (table.bytes, 0..) |b, k| if (b != null) set.insert(@enumFromInt(k));
    return set;
}

/// The mutable bytes of one section, for tests that break it.
fn section_slice(bytes: []u8, which: Section) []u8 {
    var at: usize = @sizeOf(PackageHeader);
    while (at + SECTION_HEADER_LEN <= bytes.len) {
        const len = std.mem.readInt(u32, bytes[at + 5 ..][0..4], .little);
        if (std.mem.eql(u8, bytes[at..][0..4], &which.tag())) return bytes[at + SECTION_HEADER_LEN ..][0..len];
        at += SECTION_HEADER_LEN + len;
    }
    unreachable;
}

/// Recomputes a package's checksum after a test changed its payload.
fn reseal_for_test(bytes: []u8) void {
    const header: *align(1) PackageHeader = @ptrCast(bytes[0..@sizeOf(PackageHeader)]);
    header.payload_size = @intCast(bytes.len - @sizeOf(PackageHeader));
    header.crc32 = std.hash.Crc32.hash(bytes[@sizeOf(PackageHeader)..]);
}

/// One script per part of a program, each read from `tests/fixtures/sections/` when the test
/// runs, with the section it must produce.
const ROUND_TRIPS = [_]struct { file: []const u8, section: Section }{
    .{ .file = "drafts.bespoke", .section = .drafts },
    .{ .file = "degradations.bespoke", .section = .degradations },
    .{ .file = "grids.bespoke", .section = .grids },
    .{ .file = "agendas.bespoke", .section = .agendas },
    .{ .file = "commands.bespoke", .section = .commands },
    .{ .file = "scores.bespoke", .section = .scores },
    .{ .file = "paths.bespoke", .section = .code },
    .{ .file = "arrival.bespoke", .section = .rules },
    .{ .file = "society-and-duel.bespoke", .section = .societies },
    .{ .file = "cast.bespoke", .section = .cast },
    .{ .file = "guards.bespoke", .section = .guards },
    .{ .file = "goals.bespoke", .section = .goals },
    .{ .file = "looks-and-parts.bespoke", .section = .art },
    .{ .file = "spellbook.bespoke", .section = .spellbooks },
    .{ .file = "decision.bespoke", .section = .decisions },
    .{ .file = "axes.bespoke", .section = .axes },
    .{ .file = "red-lines.bespoke", .section = .red_lines },
    .{ .file = "dilemma.bespoke", .section = .dilemmas },
    .{ .file = "drift.bespoke", .section = .dilemmas },
    .{ .file = "appeal.bespoke", .section = .dilemmas },
    .{ .file = "sprites.bespoke", .section = .images },
    .{ .file = "areas.bespoke", .section = .art },
    .{ .file = "tuning.bespoke", .section = .dilemmas },
};

fn round_trip_source(allocator: std.mem.Allocator, index: usize) ![]u8 {
    var path_buf: [96]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buf, "tests/fixtures/sections/{s}", .{ROUND_TRIPS[index].file});
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, allocator, .limited(64 * 1024));
}

test "P48-17: every part of a program round-trips through its own section, byte for byte" {
    const testing = std.testing;
    for (ROUND_TRIPS, 0..) |case, k| {
        errdefer std.debug.print("round trip '{s}'\n", .{case.file});
        const source = try round_trip_source(testing.allocator, k);
        defer testing.allocator.free(source);
        var first = std.array_list.Managed(u8).init(testing.allocator);
        defer first.deinit();
        try package_of(testing.allocator, source, &first);
        try testing.expectEqualSlices(u8, &PACKAGE_MAGIC, first.items[0..4]);
        try testing.expectEqual(PACKAGE_FORMAT, version_from_bytes(first.items).?);
        const sections = try sections_of(first.items);
        try testing.expect(sections.contains(.names) and sections.contains(.code) and sections.contains(case.section));

        // Loading and saving again writes the same bytes.
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(first.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        var again = std.array_list.Managed(u8).init(testing.allocator);
        defer again.deinit();
        var lw = ListWriter.init(&again);
        try save_package(testing.allocator, &lw.writer, &loaded, &world, &spatial);
        try testing.expectEqualSlices(u8, first.items, again.items);
    }
}

const SMALL_SCRIPT =
    \\entity Hero
    \\relation Ready(who)
    \\routine Idle(Hero):
    \\  wait 1 ticks
    \\  remember Ready(Hero)
    \\
;

test "P48-17: a package writes only the sections its program uses" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, SMALL_SCRIPT, &bytes);
    const sections = try sections_of(bytes.items);
    // A log fades unless the script says it stays, and a package says so: one without the
    // section means what it did in 1.x (P76-06, D-388).
    try testing.expectEqual(@as(usize, 3), sections.count());
    try testing.expect(sections.contains(.names) and sections.contains(.code) and sections.contains(.log_fades));
    var compiled = try load_for_test(bytes.items);
    defer compiled.deinit();
    try testing.expect(compiled.routine_entries.contains("Idle"));
    try testing.expect(compiled.art.is_empty());
}

test "P49-05: a package holds every phrase a raised 'limit commands' allows" {
    const testing = std.testing;
    var source = std.array_list.Managed(u8).init(testing.allocator);
    defer source.deinit();
    try source.appendSlice("limit commands 300\nentity Hero\ncommand Says: ");
    for (0..300) |i| {
        if (i > 0) try source.appendSlice(", ");
        try source.print("\"say{d}\"", .{i});
    }
    try source.appendSlice("\n");
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, source.items, &bytes);
    var compiled = try load_for_test(bytes.items);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 300), compiled.commands.items.len);
    // Every script phrase and every engine frame has room.
    const frames = command_mod.FrameList.build(compiled.commands.items);
    try testing.expectEqual(300 + command_mod.DEFAULT_FRAMES.len, frames.len);
}

test "P48-17: an unknown optional section is skipped and an unknown required one refused" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, SMALL_SCRIPT, &bytes);
    const Case = struct { tag: [4]u8, flags: u8, err: ?anyerror };
    const cases = [_]Case{
        // A later 1.x section a 1.0 reader does not know, marked optional: the program loads.
        .{ .tag = "LIPS".*, .flags = 0, .err = null },
        .{ .tag = "LIPS".*, .flags = SECTION_REQUIRED, .err = error.UnknownRequiredSection },
        // A flag bit 1.0 does not define, and a known section twice, are corrupt.
        .{ .tag = "LIPS".*, .flags = 2, .err = error.InvalidSection },
        .{ .tag = "CODE".*, .flags = SECTION_REQUIRED, .err = error.InvalidSection },
    };
    for (cases) |case| {
        var extended = std.array_list.Managed(u8).init(testing.allocator);
        defer extended.deinit();
        try extended.appendSlice(bytes.items);
        try extended.appendSlice(&case.tag);
        try extended.append(case.flags);
        var len: [4]u8 = undefined;
        std.mem.writeInt(u32, &len, 3, .little);
        try extended.appendSlice(&len);
        try extended.appendSlice(&.{ 1, 2, 3 });
        reseal_for_test(extended.items);
        if (case.err) |err| {
            try testing.expectError(err, load_for_test(extended.items));
        } else {
            var compiled = try load_for_test(extended.items);
            compiled.deinit();
        }
    }
}

test "P48-17: a package's framing is checked before any section is read" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, SMALL_SCRIPT, &bytes);

    // Before 1.0, another magic, a later format, a bad checksum, and an oversized payload.
    const Case = struct { at: usize, bytes: []const u8, err: anyerror, reseal: bool = false };
    const cases = [_]Case{
        .{ .at = 0, .bytes = &PRE_1_0_MAGIC, .err = error.PackageFromBeforeOne },
        .{ .at = 0, .bytes = "NOPE", .err = error.InvalidPackageMagic },
        .{ .at = 4, .bytes = &.{ 2, 0, 0, 0 }, .err = error.UnsupportedPackageVersion },
        .{ .at = @sizeOf(PackageHeader) + 2, .bytes = &.{0x5a}, .err = error.ChecksumMismatch },
        .{ .at = 12, .bytes = &.{ 0xff, 0xff, 0xff, 0x7f }, .err = error.PackagePayloadTooLarge },
        // A section longer than what is left of the payload.
        .{ .at = @sizeOf(PackageHeader) + 5, .bytes = &.{ 0xff, 0xff, 0, 0 }, .err = error.InvalidSection, .reseal = true },
    };
    for (cases) |case| {
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        @memcpy(bad[case.at..][0..case.bytes.len], case.bytes);
        if (case.reseal) reseal_for_test(bad);
        try testing.expectError(case.err, load_for_test(bad));
    }

    // A section with a byte its reader does not use is corrupt, as is a package without code.
    var padded = std.array_list.Managed(u8).init(testing.allocator);
    defer padded.deinit();
    const names = section_slice(bytes.items, .names);
    const names_end = @intFromPtr(names.ptr) - @intFromPtr(bytes.items.ptr) + names.len;
    try padded.appendSlice(bytes.items[0..names_end]);
    try padded.append(0);
    try padded.appendSlice(bytes.items[names_end..]);
    std.mem.writeInt(u32, padded.items[names_end - names.len - 4 ..][0..4], @intCast(names.len + 1), .little);
    reseal_for_test(padded.items);
    try testing.expectError(error.InvalidSection, load_for_test(padded.items));
    const code_only = try testing.allocator.dupe(u8, bytes.items[0..names_end]);
    defer testing.allocator.free(code_only);
    reseal_for_test(code_only);
    try testing.expectError(error.InvalidSection, load_for_test(code_only));
}

test "P48-17: a build that links fewer readers refuses a package that needs another" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    const source = try round_trip_source(testing.allocator, 0);
    defer testing.allocator.free(source);
    try package_of(testing.allocator, source, &bytes);
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    comptime var core = SectionSet.empty;
    comptime core.insert(.names);
    comptime core.insert(.code);
    var stream: std.Io.Reader = .fixed(bytes.items);
    try testing.expectError(error.UnlinkedSection, load_package_linked(core, testing.allocator, &stream, &world, null));

    // `sections_in` reads the tags of a package known when the module is built.
    const header = PackageHeader{};
    const fake = comptime std.mem.asBytes(&header) ++ "NAME".* ++ [_]u8{ 1, 0, 0, 0, 0 } ++ "IMGS".* ++ [_]u8{ 1, 0, 0, 0, 0 };
    const found = comptime sections_in(fake);
    try testing.expect(found.contains(.names) and found.contains(.images) and !found.contains(.code));
}

test "P48-17: a section's own contents are still checked" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    const source = try round_trip_source(testing.allocator, 0);
    defer testing.allocator.free(source);
    try package_of(testing.allocator, source, &bytes);
    // A draft note past B.
    const bad = try testing.allocator.dupe(u8, bytes.items);
    defer testing.allocator.free(bad);
    section_slice(bad, .drafts)[4 + 4] = 99;
    reseal_for_test(bad);
    try testing.expectError(error.InvalidDraftNote, load_for_test(bad));
    // A zero program identity, which would read as "unknown program" in a save (D-162).
    const code = section_slice(bytes.items, .code);
    @memset(code[code.len - 2 - 8 .. code.len - 2], 0);
    reseal_for_test(bytes.items);
    try testing.expectError(error.InvalidProgramIdentity, load_for_test(bytes.items));
}

test "P48-17: an image stream that is not QOI, or holds partial alpha, is refused" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    const source = try round_trip_source(testing.allocator, 20);
    defer testing.allocator.free(source);
    try package_of(testing.allocator, source, &bytes);
    // Image count, then the first image's name (u16 length and text), four sides, stream length.
    const images = section_slice(bytes.items, .images);
    const name_len = std.mem.readInt(u16, images[4..6], .little);
    const stream_at = 4 + 2 + name_len + 8 + 4;
    const Case = struct { at: usize, bytes: []const u8, err: anyerror };
    const cases = [_]Case{
        .{ .at = stream_at, .bytes = "QOIF", .err = error.InvalidImageData },
        .{ .at = stream_at + 14, .bytes = &.{ 0xff, 1, 2, 3, 128 }, .err = error.InvalidImagePixel },
        .{ .at = 0, .bytes = &.{ 0x40, 0x42, 0x0f, 0x00 }, .err = error.InvalidImageCount },
    };
    for (cases) |case| {
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        @memcpy(section_slice(bad, .images)[case.at..][0..case.bytes.len], case.bytes);
        reseal_for_test(bad);
        try testing.expectError(case.err, load_for_test(bad));
    }
}

test "P48-17: checked-in 1.0 package fixture loads every part" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-package.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(PACKAGE_FORMAT, version_from_bytes(fixture).?);
    var compiled = try load_for_test(fixture);
    defer compiled.deinit();
    try testing.expect(compiled.rewinds_reroll);
    try testing.expect(compiled.turn_clock);
    try testing.expectEqual(@as(u32, 2), compiled.save_version);
    try testing.expectEqual(@as(u8, 8), compiled.dilemmas.items[0].dilemma.strong_at);
    try testing.expect(compiled.reactive_rules.items[0].each);
    try testing.expectEqual(@as(usize, 2), compiled.art.looks.len);
    const sections = try sections_of(fixture);
    for ([_]Section{ .names, .places, .code, .rules, .goals, .axes, .dilemmas, .images, .art, .text }) |which| try testing.expect(sections.contains(which));
}

test "P48-23: packages preserve script_owned, reject reserved relation bits, and sort CODE maps" {
    const testing = std.testing;
    const reserved = @import("reserved.zig");
    const source =
        \\entity Hero
        \\relation Claimed(who)
        \\routine Alpha(Hero):
        \\  remember Claimed(Hero)
        \\routine Beta(Hero):
        \\  wait 1 ticks
        \\on cue Uses(Hero, _):
        \\  wait 1 ticks
        \\on cue LooksAt(Hero, _):
        \\  wait 1 ticks
        \\
    ;
    var world0 = try World.init(testing.allocator, 1024 * 1024);
    defer world0.deinit();
    var compiled0 = try compile_for_test(testing.allocator, &world0, null, source);
    defer compiled0.deinit();
    world0.claim_relation(world0.lookup_relation("Claimed").?);
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw0 = ListWriter.init(&bytes);
    try save_package(testing.allocator, &lw0.writer, &compiled0, &world0, null);

    // Loading restores script_owned so reserved.engine_may_use honors it.
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world, null);
    defer loaded.deinit();
    const claimed = world.lookup_relation("Claimed").?;
    try testing.expect(world.get_relation_meta(claimed).?.script_owned);
    try testing.expect(!reserved.engine_may_use(&world, "Claimed"));

    // Saving again produces identical CODE bytes even across different HashMap orders.
    var again = std.array_list.Managed(u8).init(testing.allocator);
    defer again.deinit();
    var lw = ListWriter.init(&again);
    try save_package(testing.allocator, &lw.writer, &loaded, &world, null);
    try testing.expectEqualSlices(u8, section_slice(bytes.items, .code), section_slice(again.items, .code));

    // Reserved low flag bits (bit 2+) in NAME are refused.
    const names = section_slice(bytes.items, .names);
    names[names.len - 1] |= 0x04;
    reseal_for_test(bytes.items);
    try testing.expectError(error.InvalidRelationKind, load_for_test(bytes.items));
}

test "P48-24: read_str frees buffer on truncated stream and package bounds refuse corrupt counts/PCs" {
    const testing = std.testing;

    // 1. Truncated read_str does not leak under testing.allocator.
    var trunc_stream: std.Io.Reader = .fixed(&.{ 10, 0, 'a', 'b' });
    try testing.expectError(error.EndOfStream, read_str(testing.allocator, &trunc_stream));

    // 2. Out-of-range PCs in CODE (routine and cue) and RULE are rejected.
    const rule_src =
        \\entity Hero
        \\relation Flag(who)
        \\routine Alpha(Hero):
        \\  wait 1 ticks
        \\on cue Uses(Hero, _):
        \\  wait 1 ticks
        \\when Flag(?who):
        \\  wait 1 ticks
        \\
    ;
    var base = std.array_list.Managed(u8).init(testing.allocator);
    defer base.deinit();
    try package_of(testing.allocator, rule_src, &base);
    {
        const bad = try testing.allocator.dupe(u8, base.items);
        defer testing.allocator.free(bad);
        const code = section_slice(bad, .code);
        const code_len = std.mem.readInt(u32, code[0..4], .little);
        // After code_len(4) + code + initial_entry(8) + routine_count(4) + rname(u16 + text) sits routine pc.
        const rname_off = 4 + code_len + 8 + 4;
        const rname_len = std.mem.readInt(u16, code[rname_off..][0..2], .little);
        std.mem.writeInt(u32, code[rname_off + 2 + rname_len ..][0..4], code_len, .little);
        reseal_for_test(bad);
        try testing.expectError(error.InvalidProgramIndex, load_for_test(bad));
    }
    {
        const bad = try testing.allocator.dupe(u8, base.items);
        defer testing.allocator.free(bad);
        const rules = section_slice(bad, .rules);
        // entry_count(4) + entries + rule_count(4) + tent(4) + priority(2) + handler_pc(4)
        const entry_count = std.mem.readInt(u32, rules[0..4], .little);
        const pc_off = 4 + entry_count * 4 + 4 + 4 + 2;
        std.mem.writeInt(u32, rules[pc_off..][0..4], 0x7fffffff, .little);
        reseal_for_test(bad);
        try testing.expectError(error.InvalidProgramIndex, load_for_test(bad));
    }

    // 3. Oversized PLAC waypoint count is rejected.
    const stage_src = try round_trip_source(testing.allocator, 7); // arrival.bespoke uses marks/PLAC
    defer testing.allocator.free(stage_src);
    var stage_pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer stage_pkg.deinit();
    try package_of(testing.allocator, stage_src, &stage_pkg);
    {
        const bad = try testing.allocator.dupe(u8, stage_pkg.items);
        defer testing.allocator.free(bad);
        const plac = section_slice(bad, .places);
        std.mem.writeInt(u32, plac[0..4], MAX_WAYPOINTS + 1, .little);
        reseal_for_test(bad);
        try testing.expectError(error.InvalidSection, load_for_test(bad));
    }

    // 4. Out-of-range society enforcer / friend_count is rejected cleanly without leaks.
    const soc_src = try round_trip_source(testing.allocator, 8); // society-and-duel.bespoke
    defer testing.allocator.free(soc_src);
    var soc_pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer soc_pkg.deinit();
    try package_of(testing.allocator, soc_src, &soc_pkg);
    {
        const bad = try testing.allocator.dupe(u8, soc_pkg.items);
        defer testing.allocator.free(bad);
        const soci = section_slice(bad, .societies);
        // Trailing friend_count sits after society FriendLink array; zero friend_links means last 4 bytes are friend_count = 0.
        // Instead patch society count? No, patch trailing 4 bytes if friend_count == 0, or walk to friend_count via known layout:
        // Verify InvalidSocietyConfig when last 4 bytes are overwritten with a huge friend_count (or when FriendLink count is patched).
        // Let's write society count > MAX_SOCIETIES cleanly first, and test bad enforcer on a known society buffer.
        std.mem.writeInt(u32, soci[0..4], MAX_SOCIETIES + 1, .little);
        reseal_for_test(bad);
        try testing.expectError(error.InvalidSocietyConfig, load_for_test(bad));
    }
    // Out-of-range enforcer index inside read_society_declaration is rejected cleanly without leaks.
    var w = try World.init(testing.allocator, 256 * 1024);
    defer w.deinit();
    var sp_mut = SpatialSystem.init(testing.allocator);
    defer sp_mut.deinit();
    var cp = try compile_for_test(testing.allocator, &w, &sp_mut, soc_src);
    defer cp.deinit();
    const orig_enforcer = cp.societies.items[0].config.enforcer;
    cp.societies.items[0].config.enforcer = 99;
    defer cp.societies.items[0].config.enforcer = orig_enforcer;
    var soc_buf = std.array_list.Managed(u8).init(testing.allocator);
    defer soc_buf.deinit();
    var sw = ListWriter.init(&soc_buf);
    try write_societies(&w, &sw.writer, &cp);
    var soc_stream: std.Io.Reader = .fixed(soc_buf.items[4..]);
    try testing.expectError(error.InvalidSocietyConfig, read_society_declaration(testing.allocator, &w, &soc_stream, sp_mut.graph.waypoints.items.len));

    // P67-03: multi-enforcer member flags round-trip through package save and load.
    const multi_src =
        \\scene Town:
        \\  cast: GuardA, GuardB, Thief
        \\  marks: Plaza, Jail
        \\society Watch:
        \\  need Rest low 100 0 0 22 stay Jail 14 90 sleeping true "weary" "rest"
        \\  gathering Plaza
        \\  holding Jail
        \\  flight Plaza none 4
        \\  member GuardA 0 patrolling:
        \\    need Rest 95 none none
        \\    enforcer
        \\  member GuardB 0 working:
        \\    need Rest 95 none none
        \\    enforcer
        \\    broadcaster
        \\  member Thief 0 working:
        \\    need Rest 95 none none
        \\    routine working 1 Plaza
    ;
    var multi_pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer multi_pkg.deinit();
    try package_of(testing.allocator, multi_src, &multi_pkg);
    var wm = try World.init(testing.allocator, 256 * 1024);
    defer wm.deinit();
    var spm = SpatialSystem.init(testing.allocator);
    defer spm.deinit();
    var multi_stream: std.Io.Reader = .fixed(multi_pkg.items);
    var loaded_multi = try load_package(testing.allocator, &multi_stream, &wm, &spm);
    defer loaded_multi.deinit();
    const members = loaded_multi.societies.items[0].config.members;
    try testing.expect(members[0].enforcer);
    try testing.expect(!members[0].broadcaster);
    try testing.expect(members[1].enforcer);
    try testing.expect(members[1].broadcaster);
    try testing.expect(!members[2].enforcer);

    // 5. Malformed bytecode in CODE is rejected at package load time (D-189).
    var code_pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer code_pkg.deinit();
    try package_of(testing.allocator, "entity Hero\nroutine Go(Hero):\n  wait 1 ticks\n", &code_pkg);
    {
        const bad = try testing.allocator.dupe(u8, code_pkg.items);
        defer testing.allocator.free(bad);
        const code = section_slice(bad, .code);
        code[4] = 0xFF; // undefined opcode at byte 0 of chunk
        reseal_for_test(bad);
        try testing.expectError(error.InvalidBytecode, load_for_test(bad));
    }
    {
        const bad = try testing.allocator.dupe(u8, code_pkg.items);
        defer testing.allocator.free(bad);
        const code = section_slice(bad, .code);
        code[4] = @intFromEnum(Opcode.emit_cue);
        std.mem.writeInt(u16, code[5..7], 2, .little);
        code[7] = 5; // arg_count > MAX_CUE_ARGS
        reseal_for_test(bad);
        try testing.expectError(error.InvalidBytecode, load_for_test(bad));
    }
    {
        const bad = try testing.allocator.dupe(u8, code_pkg.items);
        defer testing.allocator.free(bad);
        const code = section_slice(bad, .code);
        const code_len = std.mem.readInt(u32, code[0..4], .little);
        code[4 + code_len - 1] = @intFromEnum(Opcode.push_const); // truncated operand
        reseal_for_test(bad);
        try testing.expectError(error.InvalidBytecode, load_for_test(bad));
    }
    {
        const bad = try testing.allocator.dupe(u8, code_pkg.items);
        defer testing.allocator.free(bad);
        const code = section_slice(bad, .code);
        std.mem.writeInt(u32, code[0..4], bytecode_mod.MAX_BYTECODE_LEN + 1, .little);
        reseal_for_test(bad);
        try testing.expectError(error.BytecodeTooLarge, load_for_test(bad));
    }
}

test "D-199: room exits round-trip in a required EXIT section that a reader without it refuses" {
    const testing = std.testing;
    const src =
        \\scene Yard:
        \\  cast: Hero
        \\  props: Bucket
        \\  marks: Gate, Well, Shed
        \\
        \\scene Hall:
        \\  marks: Door, Hearth
        \\
        \\room Yard:
        \\  mark Gate at 40 120
        \\  mark Well at 200 132
        \\  mark Shed at 120 60
        \\  prop Bucket at 214 128
        \\  walkway Gate to Well
        \\  exit Well to Hall at Door
        \\
        \\room Hall:
        \\  mark Door at 30 140
        \\  mark Hearth at 250 140
        \\
        \\routine Stroll(Hero):
        \\  walk Hero to Well
        \\
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_for_test(testing.allocator, &world, &spatial, src);
    defer compiled.deinit();
    var bytes: std.Io.Writer.Allocating = .init(testing.allocator);
    defer bytes.deinit();
    try save_package(testing.allocator, &bytes.writer, &compiled, &world, &spatial);
    const table = try read_section_table(bytes.written()[@sizeOf(PackageHeader)..]);
    const exit_bytes = table.get(.exits).?;
    // Required: the flags byte sits just before the section's length.
    const header_at = @intFromPtr(exit_bytes.ptr) - @intFromPtr(bytes.written().ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("EXIT", bytes.written()[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.written()[header_at + 4]);
    {
        var w2 = try World.init(testing.allocator, 1024 * 1024);
        defer w2.deinit();
        var s2 = SpatialSystem.init(testing.allocator);
        defer s2.deinit();
        var stream: std.Io.Reader = .fixed(bytes.written());
        var loaded = try load_package(testing.allocator, &stream, &w2, &s2);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 1), loaded.exits.items.len);
        try testing.expectEqualStrings("Door", loaded.exits.items[0].to_mark);
        try testing.expectEqual(compiled.fingerprint, loaded.fingerprint);
    }
    {
        var w3 = try World.init(testing.allocator, 1024 * 1024);
        defer w3.deinit();
        var stream: std.Io.Reader = .fixed(bytes.written());
        const without = comptime ALL_SECTIONS.differenceWith(SectionSet.initOne(.exits));
        try testing.expectError(error.UnlinkedSection, load_package_linked(without, testing.allocator, &stream, &w3, null));
    }
}

test "D-226: a duel's deal and stumped lines ride in an optional DBTS section" {
    const testing = std.testing;
    const script =
        \\scene Dock:
        \\cast: Hero, Rival, Mate
        \\marks: Pier
        \\duel Spar:
        \\  pair One:
        \\    challenge "Slow as a barge!"
        \\    reply "Steady wins the tide."
        \\  deal among Rival, Mate
        \\  stumped Rival: "Uh.", "Er."
        \\  fatigue Inquiries calm:
        \\    stage Annoyed 3 10 "annoyed"
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const dbts = table.get(.duel_bouts).?;
    const header_at = @intFromPtr(dbts.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("DBTS", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const decl = loaded.duels.items[0];
    try testing.expectEqual(@as(usize, 2), decl.deal.len);
    try testing.expectEqual(world.lookup_entity("Mate").?, decl.deal[1]);
    try testing.expectEqual(world.lookup_entity("Rival").?, decl.stumped[0].fighter);
    try testing.expectEqualStrings("Er.", decl.stumped[0].lines[1]);
}

test "D-222: a party rides in an optional PRTY section, and a repeated member is refused" {
    const testing = std.testing;
    const script =
        \\scene Yard:
        \\cast: Ossie, Nell, Juno
        \\marks: Gate
        \\party Ossie, Nell, Juno
        \\player Nell
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const prty = table.get(.party).?;
    const header_at = @intFromPtr(prty.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("PRTY", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 3), loaded.party.items.len);
        try testing.expectEqual(world.lookup_entity("Juno").?, loaded.party.items[2]);
        try testing.expectEqual(world.lookup_entity("Nell").?, loaded.player);
    }
    {
        // The second member written as the first again is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(prty.ptr) - @intFromPtr(bytes.items.ptr) + 1;
        @memcpy(bad[at + 4 ..][0..4], bad[at..][0..4]);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidParty, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-373: waiting buttons ride in a required BTWT section, written only when a button waits" {
    const testing = std.testing;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\nbutton Spits: \"Spit\" key P\n", &plain);
    try testing.expect(!(try sections_of(plain.items)).contains(.button_waits));

    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\nbutton Spits: \"Spit\" key P\nbutton Helps: \"Help\" waits\n", &pkg);
    try testing.expect((try sections_of(pkg.items)).contains(.button_waits));
    try testing.expect(Section.button_waits.flags() == SECTION_REQUIRED);
    {
        var loaded = try load_for_test(pkg.items);
        defer loaded.deinit();
        try testing.expect(!loaded.buttons.items[0].waits);
        try testing.expect(loaded.buttons.items[1].waits);
    }
    // An index past the last button is refused.
    const waits = section_slice(pkg.items, .button_waits);
    waits[1] = 2;
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidButton, load_for_test(pkg.items));
}

test "D-375: an unseen player rides in an optional UNSN section, refused without a player" {
    const testing = std.testing;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\nplayer Tamsin\n", &plain);
    try testing.expect(!(try sections_of(plain.items)).contains(.player_unseen));

    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\nplayer Tamsin unseen\n", &pkg);
    try testing.expect((try sections_of(pkg.items)).contains(.player_unseen));
    try testing.expect(Section.player_unseen.flags() == 0);
    {
        var loaded = try load_for_test(pkg.items);
        defer loaded.deinit();
        try testing.expect(loaded.player_unseen);
    }
    // Any byte but 1 is refused.
    const unseen = section_slice(pkg.items, .player_unseen);
    unseen[0] = 2;
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidPlayer, load_for_test(pkg.items));
}

test "D-376: centred cards ride in an optional CRDS section, written only when a game centres them" {
    const testing = std.testing;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\ncards: bottom\n", &plain);
    try testing.expect(!(try sections_of(plain.items)).contains(.cards_centred));

    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\ncards: centred\n", &pkg);
    try testing.expect((try sections_of(pkg.items)).contains(.cards_centred));
    try testing.expect(Section.cards_centred.flags() == 0);
    {
        var loaded = try load_for_test(pkg.items);
        defer loaded.deinit();
        try testing.expect(loaded.cards_centred);
    }
    const byte = section_slice(pkg.items, .cards_centred);
    byte[0] = 0;
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidSpeech, load_for_test(pkg.items));
}

test "D-379, P76-06: a log fades unless the script says it stays or shows none, in an optional LOGF section" {
    const testing = std.testing;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    // A package without the section keeps its log, as 1.x packages mean by leaving it out.
    inline for (.{ "log: stays\n", "speech: click\n", "speech: click\nlog: stays\n" }) |line| {
        plain.clearRetainingCapacity();
        try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\n" ++ line, &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.log_fades));
        var loaded = try load_for_test(plain.items);
        defer loaded.deinit();
        try testing.expect(!loaded.log_fades);
    }

    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    inline for (.{ "log: fades\n", "speech: log\n", "" }) |line| {
        pkg.clearRetainingCapacity();
        try package_of(testing.allocator, "scene Green:\ncast: Tamsin\nmarks: Line\n" ++ line, &pkg);
        try testing.expect((try sections_of(pkg.items)).contains(.log_fades));
    }
    try testing.expect(Section.log_fades.flags() == 0);
    {
        var loaded = try load_for_test(pkg.items);
        defer loaded.deinit();
        try testing.expect(loaded.log_fades);
    }
    const byte = section_slice(pkg.items, .log_fades);
    byte[0] = 0;
    reseal_for_test(pkg.items);
    try testing.expectError(error.InvalidSpeech, load_for_test(pkg.items));
}

test "P76-07: a title rides in an optional TITL section, empty for none, and a bad one is refused" {
    const testing = std.testing;
    const scene = "scene Green:\ncast: Tamsin\nmarks: Line\n";
    var pkg = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg.deinit();
    // A game that says nothing is named by its host, which must not take it for `none`.
    try package_of(testing.allocator, scene, &pkg);
    try testing.expect(!(try sections_of(pkg.items)).contains(.title));
    {
        var loaded = try load_for_test(pkg.items);
        defer loaded.deinit();
        try testing.expect(loaded.title == null);
    }
    inline for (.{ .{ "title: none\n", "" }, .{ "title \"The Green\"\n", "The Green" } }) |case| {
        pkg.clearRetainingCapacity();
        try package_of(testing.allocator, case[0] ++ scene, &pkg);
        var loaded = try load_for_test(pkg.items);
        defer loaded.deinit();
        try testing.expectEqualStrings(case[1], loaded.title.?);
    }
    try testing.expect(Section.title.flags() == 0);
    const bytes = section_slice(pkg.items, .title);
    const last = bytes.len - 1;
    for ([_]u8{ '\n', 0xff }) |bad| {
        bytes[last] = bad;
        reseal_for_test(pkg.items);
        try testing.expectError(error.InvalidPlayerText, load_for_test(pkg.items));
    }
}

test "D-221: buttons ride in an optional BTNS section, and a bad key is refused" {
    const testing = std.testing;
    const script =
        \\scene Green:
        \\cast: Tamsin
        \\marks: Line
        \\button Spits: "Spit" key p
        \\button Waves: "Wave"
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const btns = table.get(.buttons).?;
    const header_at = @intFromPtr(btns.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("BTNS", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 2), loaded.buttons.items.len);
        try testing.expectEqualStrings("Spits", loaded.buttons.items[0].cue);
        try testing.expectEqualStrings("Spit", loaded.buttons.items[0].label);
        try testing.expectEqual(@as(u8, 'P'), loaded.buttons.items[0].key);
        try testing.expectEqual(@as(u8, 0), loaded.buttons.items[1].key);
    }
    {
        // A key the pages keep for themselves is refused: the first button's key byte.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(btns.ptr) - @intFromPtr(bytes.items.ptr) + 1 + (2 + "Spits".len) + (2 + "Spit".len);
        try testing.expectEqual(@as(u8, 'P'), bad[at]);
        bad[at] = 'S';
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidButton, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-215: speeds ride in an optional SPED section, and a bad one is refused" {
    const testing = std.testing;
    const script =
        \\scene Base:
        \\cast: Guard, Maren
        \\marks: Doorway, Hall
        \\speed Maren 3
        \\speed Guard 40
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const sped = table.get(.speeds).?;
    const header_at = @intFromPtr(sped.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SPED", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 2), loaded.speeds.items.len);
        try testing.expectEqual(world.lookup_entity("Maren").?, loaded.speeds.items[0].actor);
        try testing.expectEqual(@as(u32, 3), loaded.speeds.items[0].speed);
    }
    {
        // A speed past the most a script may write is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(sped.ptr) - @intFromPtr(bytes.items.ptr) + 2 + 4;
        std.mem.writeInt(u16, bad[at..][0..2], 500, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidSpeed, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-214: the player rides in an optional PLYR section that older readers skip" {
    const testing = std.testing;
    const script =
        \\scene Base:
        \\cast: Guard, Maren
        \\marks: Doorway
        \\player Maren
        \\routine Pace(Guard):
        \\  wait 1 ticks
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const plyr = table.get(.player).?;
    const header_at = @intFromPtr(plyr.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("PLYR", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        // The player line wins over the first routine's actor, the Guard.
        try testing.expectEqual(world.lookup_entity("Maren").?, loaded.player);
    }
    {
        // A reader that does not know PLYR skips it and falls back to the routine's actor.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "PLY9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(EntityId.none, loaded.player);
    }
    {
        // An entity id the package never named is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(plyr.ptr) - @intFromPtr(bytes.items.ptr);
        std.mem.writeInt(u32, bad[at..][0..4], 0xFFFF, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidPlayer, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "P49-01: colour cycles round-trip in optional CYCL section and 1.0 readers skip it cleanly" {
    const testing = std.testing;
    const script =
        \\scene Shore:
        \\  cast: Hero
        \\  marks: Pier
        \\palette:
        \\  "." transparent
        \\  "a" 10 20 30
        \\  "b" 40 50 60
        \\  "c" 70 80 90
        \\  "d" 100 110 120
        \\  "e" 130 140 150
        \\cycle "a" "b" "c" every 8
        \\cycle "d" "e"
        \\image Beacon:
        \\  "ab"
        \\  "de"
        \\sprite Hero: Beacon
        \\routine Idle(Hero):
        \\  wait 1 ticks
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);

    // 1. Verify CYCL section header has flags == 0 (optional).
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const cycl_bytes = table.get(.cycles).?;
    const cycl_header_offset = @intFromPtr(cycl_bytes.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("CYCL", bytes.items[cycl_header_offset..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[cycl_header_offset + 4]);

    // 2. Full round-trip loads both cycles intact.
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 2), loaded.art.cycles.len);
        try testing.expectEqual(@as(u16, 8), loaded.art.cycles[0].every);
        try testing.expectEqual(@as(usize, 3), loaded.art.cycles[0].colours.len);
        try testing.expectEqual(image_mod.Colour{ .r = 70, .g = 80, .b = 90 }, loaded.art.cycles[0].colours[2]);
        try testing.expectEqual(@as(u16, image_mod.DEFAULT_CYCLE_INTERVAL), loaded.art.cycles[1].every);
        try testing.expectEqual(@as(usize, 2), loaded.art.cycles[1].colours.len);
    }

    // 3. A build that omits .cycles refuses it as UnlinkedSection, while a 1.0 reader that does
    // not know the tag skips it cleanly when flags == 0.
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        const v1_sections = comptime ALL_SECTIONS.differenceWith(SectionSet.initOne(.cycles));
        var stream: std.Io.Reader = .fixed(bytes.items);
        try testing.expectError(error.UnlinkedSection, load_package_linked(v1_sections, testing.allocator, &stream, &world, &spatial));
    }
    {
        const unknown_opt = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown_opt);
        @memcpy(unknown_opt[cycl_header_offset..][0..4], "CYC9");
        reseal_for_test(unknown_opt);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown_opt);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.art.cycles.len);
        try testing.expectEqual(@as(usize, 1), loaded.art.images.len);
    }

    // 4. Corrupt CYCL payloads fail cleanly with zero leaks.
    const BadCycl = struct { bytes: []const u8, err: anyerror };
    const corrupt_cases = [_]BadCycl{
        .{ .bytes = &.{ 65, 0 }, .err = error.InvalidImageBinding }, // count > MAX_CYCLES
        .{ .bytes = &.{ 1, 0, 8, 0, 1, 0, 1, 2, 3 }, .err = error.InvalidImageBinding }, // len == 1 (< 2)
        .{ .bytes = &.{ 1, 0, 0, 0, 2, 0, 1, 2, 3, 4, 5, 6 }, .err = error.InvalidImageBinding }, // every == 0
        .{ .bytes = &.{ 1, 0, 8, 0, 2, 0, 1, 2, 3, 1, 2, 3 }, .err = error.InvalidImageBinding }, // duplicate RGB
        .{ .bytes = &.{ 1, 0, 8, 0, 2, 0, 1, 2, 3 }, .err = error.EndOfStream }, // truncated
        .{ .bytes = &.{ 1, 0, 8, 0, 2, 0, 1, 2, 3, 4, 5, 6, 99 }, .err = error.InvalidSection }, // trailing byte
    };
    for (corrupt_cases) |bad_cycl| {
        const prefix = bytes.items[0 .. cycl_header_offset + SECTION_HEADER_LEN];
        const suffix = bytes.items[cycl_header_offset + SECTION_HEADER_LEN + cycl_bytes.len ..];
        var bad = std.array_list.Managed(u8).init(testing.allocator);
        defer bad.deinit();
        try bad.appendSlice(prefix);
        try bad.appendSlice(bad_cycl.bytes);
        try bad.appendSlice(suffix);
        std.mem.writeInt(u32, bad.items[cycl_header_offset + 5 ..][0..4], @intCast(bad_cycl.bytes.len), .little);
        std.mem.writeInt(u32, bad.items[@sizeOf(PackageHeader) - 4 ..][0..4], @intCast(bad.items.len - @sizeOf(PackageHeader)), .little);
        reseal_for_test(bad.items);
        try testing.expectError(bad_cycl.err, load_for_test(bad.items));
    }
}

test "P47-11: compatibility fixture format-1-exits.bspk loads with its room-block exits" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-exits.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.exits));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(@as(usize, 2), loaded.exits.items.len);
    try testing.expectEqualStrings("Gangway", loaded.exits.items[0].mark);
    try testing.expectEqualStrings("Hold", loaded.exits.items[0].to_scene);
    try testing.expectEqualStrings("Hatch", loaded.exits.items[0].to_mark);
}

test "P49-01: compatibility fixture format-1-cycles.bspk loads with its colour cycle" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-cycles.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(@as(usize, 1), loaded.art.cycles.len);
    try testing.expectEqual(@as(u16, 8), loaded.art.cycles[0].every);
    try testing.expectEqual(@as(usize, 3), loaded.art.cycles[0].colours.len);
}

test "P53-04: FMPT optional section round-trips custom FM patches and rejects corrupt payloads" {
    const testing = std.testing;
    const src =
        \\instrument WarmBrass fm:
        \\  algorithm additive
        \\  feedback 4
        \\  modulator mult 2, detune -12, wave half_sine, level 180, attack 40, decay 80, sustain 140, release 50
        \\  carrier mult 3, detune 6, wave quarter_sine, level 220, attack 30, decay 60, sustain 200, release 70
        \\score Brass:
        \\  lead "@(WarmBrass) o4 l4 c d e"
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, src, &bytes);

    try testing.expect((try sections_of(bytes.items)).contains(.fm_patches));

    // Verify section flags byte is 0 (optional).
    var at: usize = @sizeOf(PackageHeader);
    var fmpt_header_offset: ?usize = null;
    var fmpt_len: usize = 0;
    while (at + SECTION_HEADER_LEN <= bytes.items.len) {
        const len = std.mem.readInt(u32, bytes.items[at + 5 ..][0..4], .little);
        if (std.mem.eql(u8, bytes.items[at..][0..4], &"FMPT".*)) {
            try testing.expectEqual(@as(u8, 0), bytes.items[at + 4]);
            fmpt_header_offset = at;
            fmpt_len = len;
            break;
        }
        at += SECTION_HEADER_LEN + len;
    }
    try testing.expect(fmpt_header_offset != null);

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();

    try testing.expectEqual(@as(usize, 1), loaded.fm_patches.items.len);
    const p = loaded.fm_patches.items[0];
    try testing.expectEqualStrings("WarmBrass", p.name);
    try testing.expectEqual(mml.FmAlgorithm.additive, p.patch.algorithm);
    try testing.expectEqual(@as(u3, 4), p.patch.feedback);
    try testing.expectEqual(@as(u8, 2), p.patch.modulator.mult);
    try testing.expectEqual(@as(i32, -12), p.patch.modulator.detune);
    try testing.expectEqual(mml.FmWave.half_sine, p.patch.modulator.wave);
    try testing.expectEqual(@as(u8, 180), p.patch.modulator.level);
    try testing.expectEqual(@as(u16, 40), p.patch.modulator.attack);
    try testing.expectEqual(@as(u16, 80), p.patch.modulator.decay);
    try testing.expectEqual(@as(u16, 140), p.patch.modulator.sustain);
    try testing.expectEqual(@as(u16, 50), p.patch.modulator.release);
    try testing.expectEqual(@as(u8, 3), p.patch.carrier.mult);
    try testing.expectEqual(@as(i32, 6), p.patch.carrier.detune);
    try testing.expectEqual(mml.FmWave.quarter_sine, p.patch.carrier.wave);
    try testing.expectEqual(@as(u8, 220), p.patch.carrier.level);
    try testing.expectEqual(@as(u16, 30), p.patch.carrier.attack);
    try testing.expectEqual(@as(u16, 60), p.patch.carrier.decay);
    try testing.expectEqual(@as(u16, 200), p.patch.carrier.sustain);
    try testing.expectEqual(@as(u16, 70), p.patch.carrier.release);

    // Corrupt FMPT count (0) and truncated payload must fail cleanly.
    const hdr_off = fmpt_header_offset.?;
    const prefix = bytes.items[0 .. hdr_off + SECTION_HEADER_LEN];
    const suffix = bytes.items[hdr_off + SECTION_HEADER_LEN + fmpt_len ..];
    const corrupt_cases = [_]struct { data: []const u8, err: anyerror }{
        .{ .data = &.{0}, .err = error.InvalidScoreConfig },
        .{ .data = &.{1}, .err = error.EndOfStream },
    };
    for (corrupt_cases) |c| {
        var bad = std.array_list.Managed(u8).init(testing.allocator);
        defer bad.deinit();
        try bad.appendSlice(prefix);
        try bad.appendSlice(c.data);
        try bad.appendSlice(suffix);
        std.mem.writeInt(u32, bad.items[hdr_off + 5 ..][0..4], @intCast(c.data.len), .little);
        reseal_for_test(bad.items);
        try testing.expectError(c.err, load_for_test(bad.items));
    }
}

test "P54-04: SDPT optional section round-trips custom SID patches and rejects corrupt payloads" {
    const testing = std.testing;
    const src =
        \\instrument AcidPulse sid:
        \\  wave saw, pulse
        \\  duty 20480
        \\  pwm rate 120000, depth 8192
        \\  sync hard true, ring true, semitones -5, detune 300
        \\  filter mode low_pass, cutoff 3600, sweep -12, resonance 190
        \\  envelope attack 100, decay 80, sustain 180, release 45
        \\  arp offsets -12 7, samples 735
        \\score Synth:
        \\  lead "@(AcidPulse) o4 l4 c d e"
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, src, &bytes);

    try testing.expect((try sections_of(bytes.items)).contains(.sid_patches));

    var at: usize = @sizeOf(PackageHeader);
    var sdpt_header_offset: ?usize = null;
    var sdpt_len: usize = 0;
    while (at + SECTION_HEADER_LEN <= bytes.items.len) {
        const len = std.mem.readInt(u32, bytes.items[at + 5 ..][0..4], .little);
        if (std.mem.eql(u8, bytes.items[at..][0..4], &"SDPT".*)) {
            try testing.expectEqual(@as(u8, 0), bytes.items[at + 4]);
            sdpt_header_offset = at;
            sdpt_len = len;
            break;
        }
        at += SECTION_HEADER_LEN + len;
    }
    try testing.expect(sdpt_header_offset != null);

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();

    try testing.expectEqual(@as(usize, 1), loaded.sid_patches.items.len);
    const p = loaded.sid_patches.items[0];
    try testing.expectEqualStrings("AcidPulse", p.name);
    try testing.expect(p.patch.wave.saw and p.patch.wave.pulse and !p.patch.wave.triangle and !p.patch.wave.noise);
    try testing.expectEqual(@as(u16, 20480), p.patch.duty);
    try testing.expectEqual(@as(u32, 120000), p.patch.pwm_rate);
    try testing.expectEqual(@as(u16, 8192), p.patch.pwm_depth);
    try testing.expect(p.patch.hard_sync and p.patch.ring_mod);
    try testing.expectEqual(@as(i8, -5), p.patch.sync_semitones);
    try testing.expectEqual(@as(i32, 300), p.patch.sync_detune);
    try testing.expectEqual(mml.SidFilterMode.low_pass, p.patch.filter_mode);
    try testing.expectEqual(@as(u16, 3600), p.patch.cutoff);
    try testing.expectEqual(@as(i16, -12), p.patch.cutoff_sweep);
    try testing.expectEqual(@as(u8, 190), p.patch.resonance);
    try testing.expectEqual(@as(u16, 100), p.patch.attack);
    try testing.expectEqual(@as(u16, 80), p.patch.decay);
    try testing.expectEqual(@as(u16, 180), p.patch.sustain);
    try testing.expectEqual(@as(u16, 45), p.patch.release);
    try testing.expectEqual([3]i8{ 0, -12, 7 }, p.patch.arp_offsets);
    try testing.expectEqual(@as(u8, 3), p.patch.arp_len);
    try testing.expectEqual(@as(u16, 735), p.patch.arp_samples);

    const hdr_off = sdpt_header_offset.?;
    const prefix = bytes.items[0 .. hdr_off + SECTION_HEADER_LEN];
    const suffix = bytes.items[hdr_off + SECTION_HEADER_LEN + sdpt_len ..];
    const corrupt_cases = [_]struct { data: []const u8, err: anyerror }{
        .{ .data = &.{0}, .err = error.InvalidScoreConfig },
        .{ .data = &.{1}, .err = error.EndOfStream },
    };
    for (corrupt_cases) |c| {
        var bad = std.array_list.Managed(u8).init(testing.allocator);
        defer bad.deinit();
        try bad.appendSlice(prefix);
        try bad.appendSlice(c.data);
        try bad.appendSlice(suffix);
        std.mem.writeInt(u32, bad.items[hdr_off + 5 ..][0..4], @intCast(c.data.len), .little);
        reseal_for_test(bad.items);
        try testing.expectError(c.err, load_for_test(bad.items));
    }
}


test "D-271: negated guard clauses ride in a required NGRD section, written only when used" {
    const testing = std.testing;
    const script =
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\relation Lit(x)
        \\relation Answered(x)
        \\on cue Rings(Hero) where Lit(Hall) and not Answered(Hero):
        \\  remember Answered(Hero)
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const ngrd = table.get(.negated_guards).?;
    const header_at = @intFromPtr(ngrd.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("NGRD", bytes.items[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const clauses = loaded.cue_guards.items[0].clauses;
        try testing.expectEqual(@as(usize, 2), clauses.len);
        try testing.expect(!clauses[0].negated);
        try testing.expect(clauses[1].negated);
    }
    {
        // A pair naming a clause the guard does not have is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(ngrd.ptr) - @intFromPtr(bytes.items.ptr) + 4 + 4;
        std.mem.writeInt(u16, bad[at..][0..2], 9, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidCueGuard, load_package(testing.allocator, &stream, &world, &spatial));
    }
    {
        // Without a negated fact there is no NGRD section, so the package is as 1.5 wrote it.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator,
            \\scene Hall:
            \\cast: Hero
            \\marks: Door
            \\relation Lit(x)
            \\on cue Rings(Hero) where Lit(Hall):
            \\  say Hero: "lit"
        , &plain);
        const plain_table = try read_section_table(plain.items[@sizeOf(PackageHeader)..]);
        try testing.expect(plain_table.get(.negated_guards) == null);
    }
}

test "D-271: compatibility fixture format-1-negation.bspk loads with its negated guard and rule" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-negation.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.negated_guards));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const guard = loaded.cue_guards.items[0].clauses;
    try testing.expect(!guard[0].negated and guard[1].negated);
    const rule = loaded.reactive_rules.items[0].clauses;
    try testing.expect(!rule[0].negated and rule[1].negated);
}

test "D-349: or branches ride in a required ORGP section, written only when used" {
    const testing = std.testing;
    const script =
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\props: Lamp, Torch
        \\relation Lit(x)
        \\relation Hot(x)
        \\relation Seen(x)
        \\on cue Rings(Hero, thing) where Lit(thing) or Hot(thing):
        \\  remember Seen(thing)
        \\when Lit(Lamp) or (Lit(Torch) and not Hot(Torch)):
        \\  remember Seen(Hall)
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const orgp = table.get(.or_groups).?;
    const header_at = @intFromPtr(orgp.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("ORGP", bytes.items[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const guard = loaded.cue_guards.items[0].clauses;
        try testing.expectEqual(@as(usize, 2), guard.len);
        try testing.expectEqual(@as(u8, 0), guard[0].group);
        try testing.expectEqual(@as(u8, 1), guard[1].group);
        const rule = loaded.reactive_rules.items[0].clauses;
        try testing.expectEqual(@as(usize, 3), rule.len);
        try testing.expectEqual(@as(u8, 0), rule[0].group);
        try testing.expectEqual(@as(u8, 1), rule[1].group);
        try testing.expectEqual(@as(u8, 1), rule[2].group);
        try testing.expect(rule[2].negated);
    }
    {
        // A group number that skips a branch is refused, since the matcher splits by run.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(orgp.ptr) - @intFromPtr(bytes.items.ptr) + 4 + 4 + 2;
        bad[at] = 5;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidCueGuard, load_package(testing.allocator, &stream, &world, &spatial));
    }
    {
        // Without `or` there is no ORGP section, so the package is as 1.12 wrote it.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator,
            \\scene Hall:
            \\cast: Hero
            \\marks: Door
            \\relation Lit(x)
            \\on cue Rings(Hero) where Lit(Hall) and Lit(Hero):
            \\  say Hero: "lit"
        , &plain);
        const plain_table = try read_section_table(plain.items[@sizeOf(PackageHeader)..]);
        try testing.expect(plain_table.get(.or_groups) == null);
    }
}

test "D-349: compatibility fixture format-1-or-groups.bspk loads with its or branches" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-or-groups.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.or_groups));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(@as(u8, 1), loaded.cue_guards.items[0].clauses[1].group);
    try testing.expectEqual(@as(u8, 1), loaded.reactive_rules.items[0].clauses[2].group);
}

test "D-350: compatibility fixture format-1-compare.bspk loads and its bytecode holds query_compare" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-compare.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    var found: usize = 0;
    for (loaded.chunk.code.items) |byte| {
        if (byte == @intFromEnum(bytecode_mod.Opcode.query_compare)) found += 1;
    }
    try testing.expect(found >= 2);
}

test "D-272: respond tables ride in a required RESP section, written only when used" {
    const testing = std.testing;
    const script =
        \\respond Door:
        \\  Takes: "It is bolted."
        \\  otherwise: "The door ignores you."
        \\scene Hall:
        \\  cast: Hero
        \\  props: Door
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const resp = table.get(.responses).?;
    const header_at = @intFromPtr(resp.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("RESP", bytes.items[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const door = world.lookup_entity("Door").?;
        try testing.expectEqual(@as(usize, 2), loaded.responses.items.len);
        try testing.expectEqualStrings("It is bolted.", command_mod.response_for(loaded.responses.items, "Takes", door, null).?);
        try testing.expectEqualStrings("The door ignores you.", command_mod.response_for(loaded.responses.items, "Opens", door, null).?);
        try testing.expect(command_mod.response_for(loaded.responses.items, "LooksAt", door, null) == null);
    }
    {
        // A row naming an entity the package does not hold is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(resp.ptr) - @intFromPtr(bytes.items.ptr) + 4;
        std.mem.writeInt(u32, bad[at..][0..4], 0xFFFF_0000, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidResponse, load_package(testing.allocator, &stream, &world, &spatial));
    }
    {
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator,
            \\scene Hall:
            \\  cast: Hero
            \\  props: Door
        , &plain);
        const plain_table = try read_section_table(plain.items[@sizeOf(PackageHeader)..]);
        try testing.expect(plain_table.get(.responses) == null);
    }
}

test "D-273: regions ride in a required REGN section, written only when used" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\region Deep: Cellar, Vault
        \\scene Cellar:
        \\  cast: Hero
        \\  marks: A
        \\scene Vault:
        \\  marks: B
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const regn = table.get(.regions).?;
    const header_at = @intFromPtr(regn.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("REGN", bytes.items[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 1), loaded.regions.items.len);
        const rg = loaded.regions.items[0];
        try testing.expectEqual(world.lookup_entity("Deep").?, rg.entity);
        try testing.expect(rg.holds(world.lookup_entity("Vault").?));
    }
    {
        // A region listing itself as a room is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(regn.ptr) - @intFromPtr(bytes.items.ptr);
        const region_id = std.mem.readInt(u32, bad[at + 4 ..][0..4], .little);
        std.mem.writeInt(u32, bad[at + 4 + 4 + 2 ..][0..4], region_id, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidRegion, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-272, D-273: compatibility fixture format-1-respond-regions.bspk loads its table and region" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-respond-regions.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    const sections = try sections_of(fixture);
    try testing.expect(sections.contains(.responses) and sections.contains(.regions));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const barrel = world.lookup_entity("Barrel").?;
    try testing.expectEqualStrings("It is too heavy.", command_mod.response_for(loaded.responses.items, "Takes", barrel, null).?);
    try testing.expectEqualStrings("The barrel ignores you.", command_mod.response_for(loaded.responses.items, "Opens", barrel, null).?);
    try testing.expectEqual(@as(usize, 1), loaded.regions.items.len);
    try testing.expect(loaded.regions.items[0].holds(world.lookup_entity("Vault").?));
}

test "D-279: compatibility fixture format-1-layers.bspk loads its layer" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-layers.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    const sections = try sections_of(fixture);
    try testing.expect(sections.contains(.layers));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const layer = loaded.art.layer_for(world.lookup_entity("Yard").?).?;
    try testing.expectEqual(@as(usize, 3), layer.rules.len);
    try testing.expectEqual(image_mod.LayerKind.behind, layer.rules[0].kind);
    try testing.expectEqual(@as(u16, 50), layer.rules[0].y);
    try testing.expectEqual(world.lookup_entity("Puddle").?, layer.rules[1].prop);
    try testing.expectEqual(image_mod.LayerKind.no_go, layer.rules[2].kind);
}

/// A script whose scene has a 320x180 layer image written as rows: a red puddle around Well and
/// a black wall between Shed and Barn (D-279).
fn layered_yard_source(allocator: std.mem.Allocator) ![]u8 {
    var src = std.array_list.Managed(u8).init(allocator);
    errdefer src.deinit();
    try src.appendSlice(
        \\scene Yard:
        \\  cast: Hero
        \\  props: Puddle
        \\  marks: Shed, Well, Barn
        \\  layers: Ground
        \\palette:
        \\  "." transparent
        \\  "r" 200 40 40
        \\  "k" 0 0 0
        \\image Ground:
        \\
    );
    for (0..image_mod.ART_HEIGHT) |y| {
        try src.appendSlice("  \"");
        for (0..image_mod.ART_WIDTH) |x| {
            const puddle = x >= 150 and x <= 170 and y >= 124 and y <= 140;
            const wall = x >= 168 and x <= 172 and y <= 92;
            try src.append(if (puddle) 'r' else if (wall) 'k' else '.');
        }
        try src.appendSlice("\"\n");
    }
    try src.appendSlice(
        \\room Yard:
        \\  mark Shed at 100 60
        \\  mark Well at 160 132
        \\  mark Barn at 240 100
        \\  prop Puddle at 160 132
        \\  walkway Shed to Barn
        \\  walkway Shed to Well
        \\  walkway Well to Barn
        \\  trigger 200 40 40: Puddle
        \\  no-go 0 0 0
        \\
    );
    return src.toOwnedSlice();
}

test "D-279: layers ride in a required LAYR section, and a no-go colour drops the walkway it crosses" {
    const testing = std.testing;
    const source = try layered_yard_source(testing.allocator);
    defer testing.allocator.free(source);
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, source, &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const layr = table.get(.layers).?;
    const header_at = @intFromPtr(layr.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("LAYR", bytes.items[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const yard = world.lookup_entity("Yard").?;
        const layer = loaded.art.layer_for(yard).?;
        try testing.expectEqual(@as(usize, 2), layer.rules.len);
        try testing.expectEqual(image_mod.LayerKind.trigger, layer.rules[0].kind);
        try testing.expectEqual(world.lookup_entity("Puddle").?, layer.rules[0].prop);
        try testing.expect(world.lookup_relation("#SteppedIn") != null);
        // Shed to Barn crosses the wall and is gone; the walkways round by Well remain.
        const shed = spatial.graph.find_waypoint_in_room(yard, "Shed").?;
        const well = spatial.graph.find_waypoint_in_room(yard, "Well").?;
        const barn = spatial.graph.find_waypoint_in_room(yard, "Barn").?;
        var shed_barn = false;
        var shed_well = false;
        for (spatial.graph.edges.items) |e| {
            if ((e.from == shed and e.to == barn) or (e.from == barn and e.to == shed)) shed_barn = true;
            if ((e.from == shed and e.to == well) or (e.from == well and e.to == shed)) shed_well = true;
        }
        try testing.expect(!shed_barn);
        try testing.expect(shed_well);
    }
    {
        // A rule kind the reader does not know is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(layr.ptr) - @intFromPtr(bytes.items.ptr);
        bad[at + 2 + 4 + 2 + 2] = 9;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-281: compatibility fixture format-1-directions.bspk loads its direction loops" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-directions.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.directions));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const sprite = loaded.art.sprite_for(world.lookup_entity("Hero").?).?;
    try testing.expectEqual(image_mod.bit(.walk_left) | image_mod.bit(.stand_left), sprite.mirror);
    try testing.expectEqual(@as(usize, 1), sprite.animations[@intFromEnum(image_mod.Anim.walk_down_right)].len);
    try testing.expectEqual(@as(u16, 8), sprite.animations[@intFromEnum(image_mod.Anim.walk_down_right)][0].duration);
    try testing.expectEqual(@as(u16, 2), sprite.animations[@intFromEnum(image_mod.Anim.stand_left)][0].frame);
    try testing.expect(world.lookup_relation("Faces") != null);
    try testing.expect(world.lookup_entity("DownLeft") != null);
}

test "D-281: direction loops ride in a required DIRS section, written only when used" {
    const testing = std.testing;
    const art =
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\palette:
        \\  "." transparent
        \\  "r" 200 40 40
        \\image HeroSheet frames 1x1:
        \\  "rr"
        \\
    ;
    var plain = std.array_list.Managed(u8).init(testing.allocator);
    defer plain.deinit();
    try package_of(testing.allocator, art ++ "sprite Hero: HeroSheet\n  idle: 0\n  walk right: 1\n", &plain);
    try testing.expect(!(try sections_of(plain.items)).contains(.directions));
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, art ++ "sprite Hero: HeroSheet\n  walk right: 1\n  walk left: mirror walk right\n  stand up-left: 0, 1 for 9\n", &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const dirs = table.get(.directions).?;
    const header_at = @intFromPtr(dirs.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("DIRS", bytes.items[header_at..][0..4]);
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const sprite = loaded.art.sprite_for(world.lookup_entity("Hero").?).?;
        try testing.expectEqual(image_mod.bit(.walk_left), sprite.mirror);
        try testing.expectEqual(@as(u16, 1), sprite.animations[@intFromEnum(image_mod.Anim.walk_left)][0].frame);
        const stand = sprite.animations[@intFromEnum(image_mod.Anim.stand_up_left)];
        try testing.expectEqual(@as(usize, 2), stand.len);
        try testing.expectEqual(@as(u16, 9), stand[1].duration);
    }
    {
        // A mirror bit for a loop this reader does not know is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(dirs.ptr) - @intFromPtr(bytes.items.ptr);
        std.mem.writeInt(u32, bad[at + 8 ..][0..4], 1 << 31, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
    {
        // An older reader does not know the tag and, as it is required, refuses the package.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "DIR9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        if (load_package(testing.allocator, &stream, &world, &spatial)) |ok| {
            var loaded = ok;
            loaded.deinit();
            return error.TestUnexpectedResult;
        } else |_| {}
    }
}

test "D-282: compatibility fixture format-1-walk-areas.bspk loads its walk areas" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-walk-areas.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.walk_areas));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(@as(usize, 2), loaded.art.walk_areas.len);
    try testing.expectEqual(world.lookup_entity("Yard").?, loaded.art.walk_areas[0].scene);
    try testing.expectEqual(@as(usize, 6), loaded.art.walk_areas[0].points.len);
    try testing.expectEqual(image_mod.ArtPoint{ .x = 120, .y = 140 }, loaded.art.walk_areas[0].points[2]);
    try testing.expectEqual(@as(usize, 4), loaded.art.walk_areas[1].points.len);
}

test "D-295: compatibility fixture format-1-walk-tos.bspk loads its walk-to points" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-walk-tos.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.walk_tos));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(@as(usize, 2), loaded.art.walk_tos.len);
    const well = loaded.art.walk_to_for(world.lookup_entity("Well").?).?;
    try testing.expectEqual(image_mod.ArtPoint{ .x = 200, .y = 130 }, well.at);
    try testing.expectEqual(image_mod.Direction.up, well.facing.?);
    try testing.expect(loaded.art.walk_to_for(world.lookup_entity("GatePost").?).?.facing == null);
}

test "D-297: compatibility fixture format-1-walk-rules.bspk loads its walk areas' rules" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-walk-rules.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.walk_rules));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const areas = loaded.art.walk_areas;
    try testing.expectEqual(@as(usize, 3), areas.len);
    try testing.expect(!areas[0].ruled());
    try testing.expectEqual(world.lookup_entity("Bridge").?, areas[1].name);
    try testing.expect(areas[1].facing == null and areas[1].scale == null);
    try testing.expectEqual(image_mod.Direction.up, areas[2].facing.?);
    try testing.expectEqual(@as(u16, 60), areas[2].scale.?.far_pct);
    try testing.expectEqual(@as(u16, 130), areas[2].scale.?.near_y);
    // The relation that shuts an area is there for a script to use.
    try testing.expect(world.lookup_relation(walk_area_mod.AREA_SHUT_RELATION) != null);
}

test "D-309: compatibility fixture format-1-heights.bspk loads its walk areas' heights" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-heights.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.walk_heights));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const areas = loaded.art.walk_areas;
    try testing.expectEqual(@as(usize, 3), areas.len);
    try testing.expectEqual(@as(i16, 0), areas[0].height);
    try testing.expectEqual(@as(i16, 24), areas[1].height);
    try testing.expectEqual(world.lookup_entity("Ledge").?, areas[1].name);
    try testing.expectEqual(@as(i16, -12), areas[2].height);
    try testing.expectEqual(image_mod.Direction.up, areas[2].facing.?);
    // The cue's `Raised` is a number property for the engine to read.
    const raised = world.lookup_relation("Raised").?;
    try testing.expectEqual(world_mod.ObjectKind.number, world.object_kind(raised));
}

test "D-299: compatibility fixture format-1-palette-effects.bspk loads its shade, palette, and fade" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-palette-effects.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.palette_effects));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const art = loaded.art;
    try testing.expectEqual(@as(u16, 20), art.fade);
    try testing.expectEqual(world.lookup_entity("Lamps").?, art.shades[0].name);
    try testing.expectEqual(@as(u8, 30), art.shades[0].percent);
    try testing.expectEqual(@as(usize, 2), art.shades[0].colours.len);
    const dusk = art.palettes[0];
    try testing.expectEqual(world.lookup_entity("Dusk").?, dusk.name);
    try testing.expectEqual(@as(u16, 120), dusk.over);
    try testing.expectEqual(image_mod.Colour{ .r = 60, .g = 40, .b = 120 }, dusk.colour_of(.{ .r = 100, .g = 160, .b = 240 }));
    // The relations a script turns them on with are there.
    try testing.expect(world.lookup_relation(image_mod.SHADED_RELATION) != null);
    try testing.expect(world.lookup_relation(image_mod.PALETTE_RELATION) != null);
}

test "D-299: palette effects ride in an optional PEFX section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\palette:
        \\  "." transparent
        \\  "y" 240 220 60
        \\shade Lamps: "y" to 0
        \\fade 12
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const pefx = table.get(.palette_effects).?;
    const header_at = @intFromPtr(pefx.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("PEFX", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        // A package with none writes no PEFX.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "scene Yard:\n  marks: Gate\npalette:\n  \".\" transparent\n  \"y\" 240 220 60\n", &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.palette_effects));
    }
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(u16, 12), loaded.art.fade);
        try testing.expectEqual(@as(u8, 0), loaded.art.shades[0].percent);
    }
    {
        // A reader that does not know the tag skips it: rooms cut and the art is as painted.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "PEF9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(u16, 0), loaded.art.fade);
        try testing.expectEqual(@as(usize, 0), loaded.art.shades.len);
    }
    {
        // A shade darkening past 100 percent is refused: fade (2), count (2), name (4), percent.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(pefx.ptr) - @intFromPtr(bytes.items.ptr);
        bad[at + 8] = 101;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-298: compatibility fixture format-1-talk.bspk loads its talk loops" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-talk.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    const sections = try sections_of(fixture);
    try testing.expect(sections.contains(.talks) and sections.contains(.directions));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const hero = loaded.art.sprite_for(world.lookup_entity("Hero").?).?;
    const talk = hero.animations[@intFromEnum(image_mod.Anim.talk)];
    try testing.expectEqual(@as(usize, 2), talk.len);
    try testing.expectEqual(@as(u16, 4), talk[1].duration);
    try testing.expectEqual(@as(u16, 2), hero.animations[@intFromEnum(image_mod.Anim.talk_left)][0].frame);
    try testing.expectEqual(image_mod.bit(.talk_left), hero.mirror);
    try testing.expectEqual(@as(usize, 1), hero.animations[@intFromEnum(image_mod.Anim.stand_right)].len);
    const cloaked = loaded.art.look_named("HeroCloaked").?;
    try testing.expectEqual(@as(u16, 2), cloaked.animations[@intFromEnum(image_mod.Anim.talk)][0].frame);
}

test "D-298: talk loops ride in an optional TALK section that an older reader skips, and leave DIRS as it was" {
    const testing = std.testing;
    const art =
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\palette:
        \\  "." transparent
        \\  "r" 200 40 40
        \\image HeroSheet frames 1x1:
        \\  "rr"
        \\
    ;
    {
        // A sprite with no talk loop writes no TALK.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, art ++ "sprite Hero: HeroSheet\n  idle: 0\n  stand left: 1\n", &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.talks));
    }
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    // Only talk loops, one mirrored: no DIRS, so a 1.6 reader loads the package.
    try package_of(testing.allocator, art ++ "sprite Hero: HeroSheet\n  idle: 0\n  talk right: 1, 0 for 3\n  talk left: mirror talk right\n", &bytes);
    try testing.expect(!(try sections_of(bytes.items)).contains(.directions));
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const talks = table.get(.talks).?;
    const header_at = @intFromPtr(talks.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("TALK", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const sprite = loaded.art.sprite_for(world.lookup_entity("Hero").?).?;
        try testing.expectEqual(image_mod.bit(.talk_left), sprite.mirror);
        try testing.expectEqual(@as(u16, 3), sprite.animations[@intFromEnum(image_mod.Anim.talk_left)][1].duration);
    }
    {
        // A reader that does not know the tag skips it: the speaker shows its other loops.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "TAL9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const sprite = loaded.art.sprite_for(world.lookup_entity("Hero").?).?;
        try testing.expectEqual(@as(image_mod.MirrorSet, 0), sprite.mirror);
        try testing.expectEqual(@as(usize, 0), sprite.animations[@intFromEnum(image_mod.Anim.talk_right)].len);
    }
    {
        // A TALK mirror bit for a walk or stand loop is refused: those are DIRS's.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(talks.ptr) - @intFromPtr(bytes.items.ptr);
        std.mem.writeInt(u32, bad[at + 8 ..][0..4], image_mod.bit(.walk_left), .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-309: walk area heights ride in an optional WKHT section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  walk area 10 100, 300 100, 300 170
        \\  walk area Pond: 10 60, 60 60, 60 100, 10 100 height -12
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const wkht = table.get(.walk_heights).?;
    const header_at = @intFromPtr(wkht.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("WKHT", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(i16, 0), loaded.art.walk_areas[0].height);
        try testing.expectEqual(@as(i16, -12), loaded.art.walk_areas[1].height);
    }
    {
        // A reader that does not know the tag skips it: everyone stands on the floor.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "WKH9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(i16, 0), loaded.art.walk_areas[1].height);
    }
    {
        // A package with no height writes no section.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator,
            \\scene Yard:
            \\  cast: Hero
            \\  marks: Gate
            \\room Yard:
            \\  mark Gate at 40 120
            \\  walk area 10 100, 300 100, 300 170
        , &plain);
        try testing.expect((try read_section_table(plain.items[@sizeOf(PackageHeader)..])).get(.walk_heights) == null);
    }
}

test "D-297: walk area rules ride in an optional WKRL section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  walk area 10 100, 300 100, 300 170
        \\  walk area Stairs: 10 60, 60 60, 60 100, 10 100 facing UpRight scale 80 at 100 to 50 at 60
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const wkrl = table.get(.walk_rules).?;
    const header_at = @intFromPtr(wkrl.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("WKRL", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        // It loads back into the floor the world walks.
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const stairs = loaded.art.walk_areas[1];
        try testing.expectEqual(world.lookup_entity("Stairs").?, stairs.name);
        try testing.expectEqual(image_mod.Direction.up_right, stairs.facing.?);
        try testing.expectEqual(@as(u16, 50), stairs.scale.?.percent_at(60));
        try testing.expectEqual(world.lookup_entity("Stairs").?, spatial.floor_in_room(world.lookup_entity("Yard").?).?.areas[1].name);
    }
    {
        // A reader that does not know the tag skips it: every area is open and plain.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "WKR9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 2), loaded.art.walk_areas.len);
        try testing.expect(!loaded.art.walk_areas[1].ruled());
    }
    {
        // A facing byte past the eight directions is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(wkrl.ptr) - @intFromPtr(bytes.items.ptr);
        // Count (2), then the first area's name (4), facing (1), and scale flag (1); then the
        // second area's name (4) and its facing byte.
        bad[at + 2 + 6 + 4] = 9;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-295: walk-to points ride in an optional WKTO section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  props: Well
        \\  marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  prop Well at 60 100
        \\  walk area 10 100, 300 100, 300 170
        \\  walk to Well at 250 120 facing UpLeft
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const wkto = table.get(.walk_tos).?;
    const header_at = @intFromPtr(wkto.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("WKTO", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        // It loads back, and the floor's reach ends on the point.
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const well = world.lookup_entity("Well").?;
        const w = loaded.art.walk_to_for(well).?;
        try testing.expectEqual(image_mod.ArtPoint{ .x = 250, .y = 120 }, w.at);
        try testing.expectEqual(image_mod.Direction.up_left, w.facing.?);
        try testing.expectEqual(spatial_mod.art_to_world(250, 120), spatial.prop_reach(world.lookup_entity("Yard").?, well).?.spot.?);
    }
    {
        // A reader that does not know the tag skips it: walks go to the mark nearest the prop.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "WKT9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.art.walk_tos.len);
    }
    {
        // A facing byte past the eight directions is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(wkto.ptr) - @intFromPtr(bytes.items.ptr);
        bad[at + 2 + 4 + 2 + 2] = 9;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-282: walk areas ride in an optional WALK section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  walk area 10 100, 300 100, 300 170
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const walk = table.get(.walk_areas).?;
    const header_at = @intFromPtr(walk.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("WALK", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        // A reader that does not know the tag skips it: ground clicks walk to the nearest mark.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "WAL9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.art.walk_areas.len);
    }
    {
        // A polygon of two corners is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(walk.ptr) - @intFromPtr(bytes.items.ptr);
        bad[at + 2 + 4] = 2;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
    {
        // A corner off the art is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(walk.ptr) - @intFromPtr(bytes.items.ptr);
        std.mem.writeInt(u16, bad[at + 2 + 4 + 1 ..][0..2], 400, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-280: compatibility fixture format-1-scalers.bspk loads its scaler" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-scalers.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.scalers));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const sc = loaded.art.scaler_for(world.lookup_entity("Yard").?).?;
    try testing.expectEqual(@as(u16, 75), sc.percent_at(110));
}

test "D-280: scalers ride in an optional SCAL section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  scale 100 at 160 to 50 at 60
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const scal = table.get(.scalers).?;
    const header_at = @intFromPtr(scal.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SCAL", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const sc = loaded.art.scaler_for(world.lookup_entity("Yard").?).?;
        try testing.expectEqual(@as(u16, 60), sc.far_y);
        try testing.expectEqual(@as(u16, 50), sc.far_pct);
        try testing.expectEqual(@as(u16, 160), sc.near_y);
        try testing.expectEqual(@as(u16, 100), sc.near_pct);
    }
    {
        // A reader that does not know the tag skips it and draws people at full size.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "SCA9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.art.scalers.len);
    }
    {
        // A size past the limits is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(scal.ptr) - @intFromPtr(bytes.items.ptr);
        std.mem.writeInt(u16, bad[at + 2 + 4 + 2 ..][0..2], 9, .little);
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidImageBinding, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-300: a packaged score keeps its marks, so a loaded program's music clock reads them" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\score Theme:
        \\  scene Yard
        \\  lead "t120 c1 !Bridge c1 L !Top c1"
        \\  bass "c1 !Bridge c1"
        \\on cue MusicAt(Theme, Bridge):
        \\  remember Heard(Bridge)
    , &bytes);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const clock = loaded.scores.items[0].clock;
    try testing.expectEqual(@as(usize, 2), clock.marks.len);
    try testing.expectEqual(@as(u32, 576), clock.first_len);
    try testing.expectEqual(@as(u32, 192), clock.loop_len);
    // The marks are things in the packaged world, and the clock's relations are declared.
    try testing.expect(world.lookup_entity("Bridge") != null and world.lookup_entity("Top") != null);
    try testing.expect(world.lookup_relation("#ClockAt") != null);
}

test "D-302: score jumps ride in an optional SJMP section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\score Calm: "c1 c1"
        \\score Theme:
        \\  scene Yard
        \\  lead "t120 c1 !Top c1 !Turn c1"
        \\  jump Turn to Top while !Safe(Harbour)
        \\  jump Top to Turn while Tide(Harbour, 3)
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const sjmp = table.get(.score_jumps).?;
    const header_at = @intFromPtr(sjmp.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SJMP", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.scores.items[0].clock.jumps.len);
        const jumps = loaded.scores.items[1].clock.jumps;
        try testing.expectEqual(@as(usize, 2), jumps.len);
        try testing.expectEqual(mml.ClockJump{ .from = 1, .to = 0, .negated = true, .subject = world.lookup_entity("Harbour").?.to_int(), .relation = world.lookup_relation("Safe").?.to_int() }, jumps[0]);
        try testing.expectEqual(@as(?u32, 3), jumps[1].object);
    }
    {
        // A package with none writes no SJMP.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "score Theme: \"c1 !Top c1\"\n", &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.score_jumps));
    }
    {
        // A reader that does not know the tag skips it: the score plays straight through.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "SJM9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.scores.items[1].clock.jumps.len);
    }
    {
        // A jump to a mark the score does not have is refused: count (4), jumps (1), from, to.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(sjmp.ptr) - @intFromPtr(bytes.items.ptr);
        bad[at + 4 + 1 + 1 + 1] = 9;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidScoreConfig, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-302: compatibility fixture format-1-score-jumps.bspk loads its marks and both jumps" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-score-jumps.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.score_jumps));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const clock = loaded.scores.items[0].clock;
    try testing.expectEqualSlices(u32, &.{ 192, 384 }, clock.mark_ticks);
    try testing.expectEqual(@as(usize, 2), clock.jumps.len);
    try testing.expect(clock.jumps[0].negated and clock.jumps[0].from == 1 and clock.jumps[0].to == 0);
    try testing.expectEqual(world.lookup_relation("Safe").?.to_int(), clock.jumps[0].relation);
    try testing.expectEqual(world.lookup_relation("Tide").?.to_int(), clock.jumps[1].relation);
    try testing.expectEqual(@as(?u32, 3), clock.jumps[1].object);
}

test "D-303: score layers ride in an optional SLYR section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\score Calm: "c1 c1"
        \\score Theme:
        \\  scene Yard
        \\  lead "t120 c1 !Top c1"
        \\  bass "c1 c1" while !Safe(Harbour)
        \\  drums "k1 k1" while Tide(Harbour, 3) fade 0
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const slyr = table.get(.score_layers).?;
    const header_at = @intFromPtr(slyr.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SLYR", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expect(!music_clock.has_layers(&loaded.scores.items[0].clock));
        const layers = loaded.scores.items[1].clock.layers;
        try testing.expect(layers[0] == null and layers[2] == null);
        try testing.expectEqual(mml.ClockLayer{ .negated = true, .subject = world.lookup_entity("Harbour").?.to_int(), .relation = world.lookup_relation("Safe").?.to_int() }, layers[1].?);
        try testing.expectEqual(@as(?u32, 3), layers[3].?.object);
        try testing.expectEqual(@as(u8, 0), layers[3].?.fade);
    }
    {
        // A package with none writes no SLYR.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "score Theme: \"c1 !Top c1\"\n", &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.score_layers));
    }
    {
        // A reader that does not know the tag skips it: every part is heard.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "SLY9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expect(!music_clock.has_layers(&loaded.scores.items[1].clock));
    }
    {
        // Layers on the score without marks are refused: count (4), Calm's mask.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(slyr.ptr) - @intFromPtr(bytes.items.ptr);
        bad[at + 4] = 1;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidScoreConfig, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-303: compatibility fixture format-1-score-layers.bspk loads both layers" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-score-layers.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.score_layers));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const layers = loaded.scores.items[0].clock.layers;
    try testing.expect(layers[0] == null and layers[2] == null);
    try testing.expect(layers[1].?.negated and layers[1].?.fade == 1);
    try testing.expectEqual(world.lookup_relation("Safe").?.to_int(), layers[1].?.relation);
    try testing.expectEqual(world.lookup_relation("Tide").?.to_int(), layers[3].?.relation);
    try testing.expectEqual(@as(?u32, 3), layers[3].?.object);
    try testing.expectEqual(@as(u8, 4), layers[3].?.fade);
}

test "D-304: leaving at a mark rides in an optional SLVE section, and a jump into another score in SJMP" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\score Theme:
        \\  scene Yard
        \\  leave at mark
        \\  lead "t120 c1 !Top c1"
        \\  jump Top to Chase Run while Danger(Harbour)
        \\score Chase:
        \\  lead "c1 !Go c1 !Run c1"
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const slve = table.get(.score_leaves).?;
    const header_at = @intFromPtr(slve.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SLVE", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expect(loaded.scores.items[0].clock.leave_at_mark);
        try testing.expect(!loaded.scores.items[1].clock.leave_at_mark);
        const j = loaded.scores.items[0].clock.jumps[0];
        try testing.expectEqual(@as(?u16, 1), j.score);
        try testing.expectEqual(@as(u8, 1), j.to);
    }
    {
        // A package with none writes no SLVE.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "score Theme: \"c1 !Top c1\"\n", &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.score_leaves));
    }
    {
        // A reader that does not know the tag skips it: the score changes at once.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "SLV9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expect(!loaded.scores.items[0].clock.leave_at_mark);
    }
    {
        // A jump into a score the package does not hold is refused: count (4), jumps (1),
        // from, to, flags, then the score index.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const sjmp = table.get(.score_jumps).?;
        const at = @intFromPtr(sjmp.ptr) - @intFromPtr(bytes.items.ptr);
        try testing.expectEqual(@as(u8, 4), bad[at + 4 + 1 + 2]);
        bad[at + 4 + 1 + 3] = 7;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidScoreConfig, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-304: compatibility fixture format-1-score-changes.bspk loads its leaving score and its jump into Chase" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-score-changes.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.score_leaves));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const theme = loaded.scores.items[0].clock;
    try testing.expect(theme.leave_at_mark);
    try testing.expectEqual(@as(?u16, 1), theme.jumps[0].score);
    try testing.expectEqual(@as(u8, 1), theme.jumps[0].from);
    try testing.expectEqual(@as(u8, 0), theme.jumps[0].to);
    try testing.expectEqual(world.lookup_relation("Danger").?.to_int(), theme.jumps[0].relation);
}

test "D-305: fade lines ride in an optional SFAD section that an older reader skips" {
    const testing = std.testing;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator,
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\score Calm: "c1 c1"
        \\score Theme:
        \\  scene Yard
        \\  lead "t120 c1 !Top c1"
        \\  fade transpose to -5 over 0 while !Safe(Harbour)
        \\  fade bass to 60 while Tide(Harbour, 3)
    , &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const sfad = table.get(.score_fades).?;
    const header_at = @intFromPtr(sfad.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SFAD", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.scores.items[0].clock.fades.len);
        const fades = loaded.scores.items[1].clock.fades;
        try testing.expectEqual(@as(usize, 2), fades.len);
        try testing.expectEqual(mml.ClockFade{ .param = .transpose, .target = -5, .beats = 0, .negated = true, .subject = world.lookup_entity("Harbour").?.to_int(), .relation = world.lookup_relation("Safe").?.to_int() }, fades[0]);
        try testing.expectEqual(mml.FadeParam.bass, fades[1].param);
        try testing.expectEqual(@as(u8, 1), fades[1].beats);
        try testing.expectEqual(@as(?u32, 3), fades[1].object);
    }
    {
        // A package with none writes no SFAD.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "score Theme: \"c1 !Top c1\"\n", &plain);
        try testing.expect(!(try sections_of(plain.items)).contains(.score_fades));
    }
    {
        // A reader that does not know the tag skips it: the score plays unfaded.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "SFA9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.scores.items[1].clock.fades.len);
    }
    {
        // A line fading a thing that does not exist is refused: count (4), Calm's lines (1),
        // Theme's lines (1), then the first line's what.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(sfad.ptr) - @intFromPtr(bytes.items.ptr);
        try testing.expectEqual(@as(u8, @intFromEnum(mml.FadeParam.transpose)), bad[at + 6]);
        bad[at + 6] = 9;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidScoreConfig, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-305: compatibility fixture format-1-score-fades.bspk loads both fade lines" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-score-fades.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.score_fades));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const fades = loaded.scores.items[0].clock.fades;
    try testing.expectEqual(@as(usize, 2), fades.len);
    try testing.expectEqual(mml.FadeParam.drums, fades[0].param);
    try testing.expectEqual(@as(i32, 30), fades[0].target);
    try testing.expectEqual(@as(u8, 4), fades[0].beats);
    try testing.expectEqual(world.lookup_relation("Calm").?.to_int(), fades[0].relation);
    try testing.expect(fades[1].negated and fades[1].param == .tempo and fades[1].target == 150 and fades[1].beats == 8);
}

test "D-308: compatibility fixture format-1-wide-room.bspk loads a room two screens wide" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-wide-room.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    const quay = world.lookup_entity("Quay").?;
    try testing.expectEqual(@as(u16, 640), loaded.art.room_width(quay));
    try testing.expectEqual(@as(u16, 640), loaded.art.images[loaded.art.layer_for(quay).?.image].width);
    // The crane's mark stands on the second screen.
    const crane = spatial.graph.find_waypoint_in_room(quay, "Crane").?;
    try testing.expectEqual(@as(u32, 600), spatial_mod.world_to_art(spatial.graph.get_waypoint(crane).?.pos).x);
}

test "P68-01 / D-319: verbsets ride in optional VRBS section, unknown readers skip it, and bad VRBS bytes are refused" {
    const testing = std.testing;
    const script =
        \\scene Reef:
        \\  cast: Hero
        \\  props: Anchor
        \\  marks: Bottom
        \\verbset Drowning:
        \\  verb Swims: "SWIM" word "Swim to"
        \\  verb Breathes: "BREATHE" at range
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, script, &bytes);
    const payload = bytes.items[@sizeOf(PackageHeader)..];
    const table = try read_section_table(payload);
    const vrbs = table.get(.verbsets).?;
    const header_at = @intFromPtr(vrbs.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("VRBS", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);

    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 1), loaded.verbsets.items.len);
        const vs = loaded.verbsets.items[0];
        try testing.expectEqualStrings("Drowning", vs.name);
        try testing.expectEqual(world.lookup_entity("Drowning").?, vs.entity);
        try testing.expectEqual(@as(usize, 2), vs.verbs.len);
        try testing.expectEqualStrings("Swim to", vs.verbs[0].word);
        try testing.expect(!vs.verbs[0].at_range);
        try testing.expect(vs.verbs[1].at_range);
    }
    {
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "VRB9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.verbsets.items.len);
    }
    {
        // Corrupt the first verb's flags byte: count (1) + entity (4) + name (2+8) + verb_count (1)
        // + cue (2+5) + label (2+4) + word (2+7) = 38 bytes into VRBS.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = @intFromPtr(vrbs.ptr) - @intFromPtr(bytes.items.ptr) + 38;
        try testing.expectEqual(@as(u8, 0), bad[at]);
        bad[at] = 2;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidVerbSet, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "P69-01: 8-note C5 drafts round-trip through DRFT and degree 8 is refused" {
    const testing = std.testing;
    const source =
        \\scene BellDeck:
        \\  cast: Maren
        \\  props: Chime
        \\  marks: Bench
        \\draft Ascend(C, E, G, C5) reverse Descend
        \\on cue Weave(Maren, Ascend, Chime):
        \\  say Maren: "High C!"
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, source, &bytes);

    var world2 = try World.init(testing.allocator, 256 * 1024);
    defer world2.deinit();
    var spatial2 = SpatialSystem.init(testing.allocator);
    defer spatial2.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world2, &spatial2);
    defer loaded.deinit();
    try testing.expectEqual(@as(usize, 2), loaded.drafts.items.len);
    try testing.expectEqual(draft_mod.Note.C5, loaded.drafts.items[0].notes[3]);
    try testing.expectEqual(draft_mod.Note.C5, loaded.drafts.items[1].notes[0]);

    // Degree 8 inside DRFT is outside 0..7 and is rejected with InvalidDraftNote.
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const drft = table.get(.drafts).?;
    // count (4) + ent (4) + notes[0..4] (at offset 8..12)
    const at = @intFromPtr(drft.ptr) - @intFromPtr(bytes.items.ptr) + 11;
    const bad = try testing.allocator.dupe(u8, bytes.items);
    defer testing.allocator.free(bad);
    try testing.expectEqual(@as(u8, 7), bad[at]);
    bad[at] = 8;
    reseal_for_test(bad);

    var world3 = try World.init(testing.allocator, 256 * 1024);
    defer world3.deinit();
    var spatial3 = SpatialSystem.init(testing.allocator);
    defer spatial3.deinit();
    var bad_stream: std.Io.Reader = .fixed(bad);
    try testing.expectError(error.InvalidDraftNote, load_package(testing.allocator, &bad_stream, &world3, &spatial3));
}

test "P69-03 / D-329: random draft rules round-trip through required DRND section and invalid rules are refused" {
    const testing = std.testing;
    const source =
        \\scene Choir:
        \\  cast: Maren
        \\  props: Bell
        \\  marks: Nave
        \\draft Open random palindrome up to E
        \\draft Invisibility random up to G needs G reverse Reveal
        \\draft Transcendence random palindrome needs C5
        \\on cue Weave(Maren, Open, Bell):
        \\  say Maren: "Open!"
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, source, &bytes);

    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const drnd = table.get(.draft_rules).?;
    const drnd_header_at = @intFromPtr(drnd.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqual(SECTION_REQUIRED, bytes.items[drnd_header_at + 4]);

    var world2 = try World.init(testing.allocator, 256 * 1024);
    defer world2.deinit();
    var spatial2 = SpatialSystem.init(testing.allocator);
    defer spatial2.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    var loaded = try load_package(testing.allocator, &stream, &world2, &spatial2);
    defer loaded.deinit();

    try testing.expectEqual(@as(usize, 4), loaded.drafts.items.len);
    try testing.expectEqual(draft_mod.DraftKind.random, loaded.drafts.items[0].kind);
    try testing.expect(loaded.drafts.items[0].rule.palindrome);
    try testing.expectEqual(draft_mod.Note.E, loaded.drafts.items[0].rule.max_note);
    try testing.expectEqual(draft_mod.DraftKind.random, loaded.drafts.items[1].kind);
    try testing.expectEqual(draft_mod.DraftKind.random_reverse, loaded.drafts.items[2].kind);
    try testing.expectEqual(draft_mod.Note.C5, loaded.drafts.items[3].rule.max_note);
    try testing.expect(draft_mod.uses_eighth_note(loaded.drafts.items));

    // Re-saving reproduces byte-for-byte identity.
    var again = std.array_list.Managed(u8).init(testing.allocator);
    defer again.deinit();
    var lw = ListWriter.init(&again);
    try save_package(testing.allocator, &lw.writer, &loaded, &world2, &spatial2);
    try testing.expectEqualSlices(u8, bytes.items, again.items);

    // Corrupting max_note past C5 in DRND fails with InvalidDraftRule.
    const bad = try testing.allocator.dupe(u8, bytes.items);
    defer testing.allocator.free(bad);
    // DRND: count(4) + idx(4) + flags(1) + max_note(1)
    const max_at = @intFromPtr(drnd.ptr) - @intFromPtr(bytes.items.ptr) + 9;
    bad[max_at] = 9;
    reseal_for_test(bad);

    var world3 = try World.init(testing.allocator, 256 * 1024);
    defer world3.deinit();
    var spatial3 = SpatialSystem.init(testing.allocator);
    defer spatial3.deinit();
    var bad_stream: std.Io.Reader = .fixed(bad);
    try testing.expectError(error.InvalidDraftRule, load_package(testing.allocator, &bad_stream, &world3, &spatial3));
}

test "D-332: the speech style rides in an optional SPCH section that an older reader skips" {
    const testing = std.testing;
    {
        // The default writes no section, so packages from before 1.10 are unchanged.
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "entity Hero\n", &plain);
        const table = try read_section_table(plain.items[@sizeOf(PackageHeader)..]);
        try testing.expect(table.get(.speech) == null);
    }
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, "speech: timed\nentity Hero\n", &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const spch = table.get(.speech).?;
    const header_at = @intFromPtr(spch.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("SPCH", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(codegen_mod.SpeechMode.timed, loaded.speech);
    }
    {
        // A reader that does not know the tag skips it and shows speech in the log.
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "SPC9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(codegen_mod.SpeechMode.log, loaded.speech);
    }
    {
        // A mode byte this reader does not know is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        bad[header_at + SECTION_HEADER_LEN] = 9;
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidSpeech, load_package(testing.allocator, &stream, &world, &spatial));
    }
}

test "D-352: compatibility fixture format-1-speech-above.bspk loads speech: above" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-speech-above.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.speech));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(codegen_mod.SpeechMode.above, loaded.speech);
}

test "D-332: compatibility fixture format-1-speech.bspk loads its speech style" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-1-speech.bspk", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expect((try sections_of(fixture)).contains(.speech));
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(fixture);
    var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try testing.expectEqual(codegen_mod.SpeechMode.click, loaded.speech);
}

test "P74-19 / D-368: status lines ride in an optional STAT section that an older reader skips" {
    const testing = std.testing;
    {
        var plain = std.array_list.Managed(u8).init(testing.allocator);
        defer plain.deinit();
        try package_of(testing.allocator, "entity Hero\n", &plain);
        const table = try read_section_table(plain.items[@sizeOf(PackageHeader)..]);
        try testing.expect(table.get(.status) == null);
    }
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    try package_of(testing.allocator, "status: \"GOLD {Gold(Hero)}\"\nscene Quay:\n  cast: Hero\n  status: none\nscene Pier:\n  status: \"Pier\"\nproperty Gold(who, value)\n", &bytes);
    const table = try read_section_table(bytes.items[@sizeOf(PackageHeader)..]);
    const stat = table.get(.status).?;
    const header_at = @intFromPtr(stat.ptr) - @intFromPtr(bytes.items.ptr) - SECTION_HEADER_LEN;
    try testing.expectEqualStrings("STAT", bytes.items[header_at..][0..4]);
    try testing.expectEqual(@as(u8, 0), bytes.items[header_at + 4]);
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bytes.items);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        const lines = loaded.status_lines.items;
        try testing.expectEqual(@as(usize, 3), lines.len);
        try testing.expectEqualStrings("GOLD {Gold(Hero)}", status_mod.pick(lines, "Dock").?);
        try testing.expect(status_mod.pick(lines, "Quay") == null);
        try testing.expectEqualStrings("Pier", status_mod.pick(lines, "Pier").?);
    }
    {
        const unknown = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(unknown);
        @memcpy(unknown[header_at..][0..4], "STA9");
        reseal_for_test(unknown);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(unknown);
        var loaded = try load_package(testing.allocator, &stream, &world, &spatial);
        defer loaded.deinit();
        try testing.expectEqual(@as(usize, 0), loaded.status_lines.items.len);
    }
    {
        // A scene the package never named is refused.
        const bad = try testing.allocator.dupe(u8, bytes.items);
        defer testing.allocator.free(bad);
        const at = std.mem.indexOf(u8, bad[header_at..], "Pier").? + header_at;
        @memcpy(bad[at..][0..4], "Peer");
        reseal_for_test(bad);
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var stream: std.Io.Reader = .fixed(bad);
        try testing.expectError(error.InvalidStatusLine, load_package(testing.allocator, &stream, &world, &spatial));
    }
}
