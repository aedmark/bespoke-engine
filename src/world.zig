const std = @import("std");
const ListWriter = @import("list_writer.zig").ListWriter;

/// Opaque 32-bit entity identifier (D-003). 0 is reserved for 'none'.
pub const EntityId = enum(u32) {
    none = 0,
    _,

    pub fn to_int(self: EntityId) u32 {
        return @intFromEnum(self);
    }

    pub fn from_int(val: u32) EntityId {
        return @enumFromInt(val);
    }
};

/// 16-bit identifier for relation types (D-003). 0 is reserved for 'none'.
pub const RelationKind = enum(u16) {
    none = 0,
    _,

    pub fn to_int(self: RelationKind) u16 {
        return @intFromEnum(self);
    }

    pub fn from_int(val: u16) RelationKind {
        return @enumFromInt(val);
    }
};

/// Semantics of a relation (D-007).
pub const RelationType = enum(u8) {
    /// Multiple facts allowed per subject (e.g. Carries(Holder, ItemA) and Carries(Holder, ItemB)).
    set = 0,
    /// Single scalar value or entity per subject; remember auto-overwrites existing value (e.g. Alertness, Gold).
    property = 1,
};

/// Flat 4-tuple relational row stored in contiguous SoA layout (D-003, D-007).
pub const Fact = struct {
    subject: EntityId,
    relation: RelationKind,
    object_or_value: u32, // EntityId or immediate scalar (D-007)
    expires_at_tick: u64, // 0 = permanent, >0 = tick when fact expires (D-003)
};

/// What a relation's object slot holds (P48-08, D-178). Fixed per relation: the compiler infers
/// it from the script and engine code declares it, so a load into another build of the game
/// translates entity objects by name, copies numbers, and drops transient state, which belongs
/// to routines that a compatible load restarts. `unknown` is a relation nothing has said yet.
pub const ObjectKind = enum(u4) {
    unknown = 0,
    entity = 1,
    number = 2,
    transient = 3,
};

pub const RelationMeta = struct {
    name: []const u8,
    rel_type: RelationType,
    object_kind: ObjectKind = .unknown,
    /// The script declared this relation itself, so an engine feature added after the script's
    /// language version leaves it alone (P48-10, D-180). Snapshots and packages carry it in
    /// bit 1 of the relation flags byte (P48-23).
    script_owned: bool = false,
};

/// A signed range on a property relation (P45-01, D-144). The value slot holds the integer as
/// two's complement, so -3 is stored as the bits of `@as(i32, -3)`. Every write through
/// `remember` clamps into the range, and so does `restore_state`, so no reader of a bounded
/// relation ever sees a value outside it. Bounds are program data, not fact data: the compiler
/// or package loader declares them, the world snapshot does not carry them, and `clone` copies
/// them so a branch world clamps the same way.
///
/// A declared range (P74-06, D-357) is the same clamp without the axis meaning: `axis` is false,
/// so dilemmas, appeals, and drift never take one for an axis. A range whose minimum is
/// negative is signed, as an axis is, and both bounds fit an i32; one whose minimum is 0 or
/// more holds unsigned values up to `maxInt(u32)`, so i64 holds either kind of bound.
pub const ValueBound = struct {
    relation: RelationKind,
    min: i64,
    max: i64,
    axis: bool = true,

    /// Whether values are stored as two's complement: every axis, and a range below 0.
    pub fn signed(self: ValueBound) bool {
        return self.min < 0;
    }

    pub fn clamp(self: ValueBound, raw: u32) u32 {
        if (self.signed()) {
            const value: i32 = @bitCast(raw);
            return @bitCast(@as(i32, @intCast(std.math.clamp(@as(i64, value), self.min, self.max))));
        }
        return @intCast(std.math.clamp(@as(i64, raw), self.min, self.max));
    }
};

/// Multi-clause pattern matching slot (P8-01, D-010).
pub const PatternTerm = union(enum) {
    wildcard: void,
    constant: u32,
    variable: u8, // Variable slot index 0..7
};

/// Single relational pattern clause with subject and object terms (P8-01, D-010).
pub const PatternClause = struct {
    relation: RelationKind,
    subject: PatternTerm,
    object: PatternTerm,
    /// Holds when no fact matches under the bindings so far (negation as failure, D-271). It
    /// binds nothing: a variable it names must already be bound, and an unbound one reads as `_`.
    negated: bool = false,
    /// The `or` branch this clause belongs to (P73-11, D-349). Clauses of one group are a
    /// conjunction; a rule or guard holds when any group does. A rule without `or` has only
    /// group 0. A group's clauses are contiguous, so a clause list splits into runs.
    group: u8 = 0,
};

/// Variable bindings result from relational pattern unification (P8-01, D-010).
pub const VariableBindings = struct {
    values: [8]?u32 = @as([8]?u32, @splat(null)),

    pub fn get(self: VariableBindings, var_idx: u8) ?u32 {
        if (var_idx >= 8) return null;
        return self.values[var_idx];
    }

    pub fn set(self: *VariableBindings, var_idx: u8, val: u32) bool {
        if (var_idx >= 8) return false;
        if (self.values[var_idx]) |existing| {
            return existing == val; // Must match consistently across joined clauses
        }
        self.values[var_idx] = val;
        return true;
    }
};

pub const DEFAULT_ARENA_SIZE: usize = 4 * 1024 * 1024; // 4 MB
pub const DEFAULT_MAX_FACTS: usize = 8192;

pub const SnapshotHeader = extern struct {
    magic: [4]u8 = [_]u8{ 'B', 'S', 'P', 'K' },
    version: u32 = 1,
    current_tick: u64,
    facts_len: u32,
    entity_count: u32,
    relation_count: u32,
    checksum: u32,
};

pub const SnapshotError = error{
    InvalidMagic,
    UnsupportedVersion,
    ChecksumMismatch,
    CapacityExceeded,
    /// A snapshot that leaves out the program's names (P74-15, D-365) met a World holding fewer.
    ProgramNamesMismatch,
};

/// The relational state database and entity registry for BeSpoke Engine.
pub const World = struct {
    backing_allocator: std.mem.Allocator,
    arena_buffer: []u8,
    fba: std.heap.FixedBufferAllocator,

    facts: std.MultiArrayList(Fact),
    current_tick: u64,

    // Dynamic String Interner (D-007)
    entity_names: std.ArrayListUnmanaged([]const u8),
    entity_map: std.StringHashMapUnmanaged(EntityId),

    relation_meta: std.ArrayListUnmanaged(RelationMeta),
    relation_map: std.StringHashMapUnmanaged(RelationKind),
    /// Signed ranges on property relations (P45-01, D-144); see `ValueBound`.
    value_bounds: std.ArrayListUnmanaged(ValueBound),
    /// What players read for an entity, when the script says (`name X: "..."`, D-179). Program
    /// data like `value_bounds`: the snapshot does not carry it and a restore keeps it.
    display_names: std.AutoHashMapUnmanaged(u32, []const u8) = .empty,
    /// The game's replacements for engine sentences, by phrase name (`phrase Key: "..."`).
    phrase_overrides: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// Kept relations by name (P74-09, D-360): their facts survive every restore of this world
    /// (UNDO, rewind, RESTORE, RESTART), so a restore keeps the live ones and drops the
    /// snapshot's. Program data like `value_bounds`, held by name because a restore rebuilds
    /// relation ids. A fresh world has none, so a restore into it (a clone, a branch) takes the
    /// snapshot's kept facts; copy the list only after that restore.
    kept_relations: std.ArrayListUnmanaged([]const u8) = .empty,

    // TTL Expiration tracking (P10-02, D-012)
    recently_expired: [16]Fact,
    recently_expired_count: usize,

    pub fn init(backing_allocator: std.mem.Allocator, arena_size: usize) !World {
        return initWithMaxFacts(backing_allocator, arena_size, DEFAULT_MAX_FACTS);
    }

    pub fn initWithMaxFacts(backing_allocator: std.mem.Allocator, arena_size: usize, max_facts: usize) !World {
        const buffer = try backing_allocator.alloc(u8, arena_size);
        errdefer backing_allocator.free(buffer);
        var fba = std.heap.FixedBufferAllocator.init(buffer);
        const alloc = fba.allocator();

        var facts = std.MultiArrayList(Fact){};
        try facts.ensureTotalCapacity(alloc, max_facts);

        return initWithFacts(backing_allocator, buffer, fba, facts);
    }

    /// An empty World with this one's allocator, arena size, and fact capacity: what the
    /// caller started from, for the compiler's far rerun (P74-04, D-355).
    pub fn init_like(self: *const World) !World {
        return initWithExactFacts(self.backing_allocator, self.arena_buffer.len, self.facts.capacity);
    }

    fn initWithExactFacts(backing_allocator: std.mem.Allocator, arena_size: usize, exact_facts: usize) !World {
        const buffer = try backing_allocator.alloc(u8, arena_size);
        errdefer backing_allocator.free(buffer);
        var fba = std.heap.FixedBufferAllocator.init(buffer);
        const alloc = fba.allocator();

        var facts = std.MultiArrayList(Fact){};
        try facts.setCapacity(alloc, exact_facts);

        return initWithFacts(backing_allocator, buffer, fba, facts);
    }

    fn initWithFacts(
        backing_allocator: std.mem.Allocator,
        buffer: []u8,
        fba: std.heap.FixedBufferAllocator,
        facts: std.MultiArrayList(Fact),
    ) World {
        return World{
            .backing_allocator = backing_allocator,
            .arena_buffer = buffer,
            .fba = fba,
            .facts = facts,
            .current_tick = 0,
            .entity_names = .empty,
            .entity_map = .{},
            .relation_meta = .empty,
            .relation_map = .{},
            .value_bounds = .empty,
            .recently_expired = undefined,
            .recently_expired_count = 0,
        };
    }

    pub fn deinit(self: *World) void {
        self.backing_allocator.free(self.arena_buffer);
        self.* = undefined;
    }

    /// Allocator backed by the contiguous fixed arena buffer.
    pub fn allocator(self: *World) std.mem.Allocator {
        return self.fba.allocator();
    }

    // --- Entity & Relation Interning ---

    /// Interns or retrieves an EntityId by name.
    pub fn intern_entity(self: *World, name: []const u8) !EntityId {
        if (self.entity_map.get(name)) |existing_id| {
            return existing_id;
        }

        const alloc = self.allocator();
        if (self.entity_names.items.len == std.math.maxInt(u32)) return error.EntityLimitExceeded;
        if (name.len > std.math.maxInt(u16)) return error.EntityNameTooLong;
        // Publish the ID only after every allocation succeeds. An exhausted arena can
        // still resolve existing names and must not leave an unindexed entity behind.
        try self.entity_names.ensureUnusedCapacity(alloc, 1);
        try self.entity_map.ensureUnusedCapacity(alloc, 1);
        const owned_name = try alloc.dupe(u8, name);
        const next_id_val: u32 = @intCast(self.entity_names.items.len + 1);
        const new_id = EntityId.from_int(next_id_val);

        self.entity_names.appendAssumeCapacity(owned_name);
        self.entity_map.putAssumeCapacityNoClobber(owned_name, new_id);

        return new_id;
    }

    /// Gets the human-readable name of an EntityId.
    pub fn get_entity_name(self: *const World, id: EntityId) ?[]const u8 {
        const int_val = id.to_int();
        if (int_val == 0 or int_val > self.entity_names.items.len) {
            return null;
        }
        return self.entity_names.items[int_val - 1];
    }

    /// Interns or retrieves a RelationKind by name with specified semantics.
    pub fn intern_relation(self: *World, name: []const u8, rel_type: RelationType) !RelationKind {
        if (self.relation_map.get(name)) |existing_kind| {
            return existing_kind;
        }

        const alloc = self.allocator();
        if (self.relation_meta.items.len == std.math.maxInt(u16)) return error.RelationLimitExceeded;
        if (name.len > std.math.maxInt(u16)) return error.RelationNameTooLong;
        // Publish the ID only after every allocation succeeds so arena exhaustion cannot leave
        // an unindexed entry in `relation_meta`.
        try self.relation_meta.ensureUnusedCapacity(alloc, 1);
        try self.relation_map.ensureUnusedCapacity(alloc, 1);
        const owned_name = try alloc.dupe(u8, name);
        const next_kind_val: u16 = @intCast(self.relation_meta.items.len + 1);
        const new_kind = RelationKind.from_int(next_kind_val);

        self.relation_meta.appendAssumeCapacity(.{
            .name = owned_name,
            .rel_type = rel_type,
        });
        self.relation_map.putAssumeCapacityNoClobber(owned_name, new_kind);

        return new_kind;
    }

    /// `intern_relation` that also fixes the object kind (D-178).
    pub fn intern_relation_kind(self: *World, name: []const u8, rel_type: RelationType, kind: ObjectKind) !RelationKind {
        const relation = try self.intern_relation(name, rel_type);
        try self.declare_object_kind(relation, kind);
        return relation;
    }

    /// Fixes what `relation`'s object holds (D-178). The first kind said stays; saying the same
    /// one again is a no-op, and saying a different one is `MixedRelationObject`.
    pub fn declare_object_kind(self: *World, relation: RelationKind, kind: ObjectKind) error{MixedRelationObject}!void {
        if (kind == .unknown) return;
        const index = relation.to_int();
        if (index == 0 or index > self.relation_meta.items.len) return;
        const meta = &self.relation_meta.items[index - 1];
        if (meta.object_kind == .unknown) {
            meta.object_kind = kind;
        } else if (meta.object_kind != kind) return error.MixedRelationObject;
    }

    /// Marks `relation` as the script's own (D-180).
    pub fn claim_relation(self: *World, relation: RelationKind) void {
        const index = relation.to_int();
        if (index == 0 or index > self.relation_meta.items.len) return;
        self.relation_meta.items[index - 1].script_owned = true;
    }

    pub fn object_kind(self: *const World, relation: RelationKind) ObjectKind {
        const meta = self.get_relation_meta(relation) orelse return .unknown;
        return meta.object_kind;
    }

    /// Sets what players read for `entity` (D-179). The text is copied into the arena.
    pub fn set_display_name(self: *World, entity: EntityId, text: []const u8) !void {
        const alloc = self.allocator();
        try self.display_names.put(alloc, entity.to_int(), try alloc.dupe(u8, text));
    }

    /// The script's display text for `entity`, or null when its name is derived (D-093).
    pub fn display_text(self: *const World, entity: EntityId) ?[]const u8 {
        return self.display_names.get(entity.to_int());
    }

    /// Replaces the engine sentence named `name` (D-179). Callers validate the template.
    pub fn set_phrase(self: *World, name: []const u8, text: []const u8) !void {
        const alloc = self.allocator();
        try self.phrase_overrides.put(alloc, try alloc.dupe(u8, name), try alloc.dupe(u8, text));
    }

    pub fn phrase_override(self: *const World, name: []const u8) ?[]const u8 {
        return self.phrase_overrides.get(name);
    }

    /// Bounds a property relation to a signed range (P45-01, D-144). Facts already stored are
    /// clamped at once, so declaring a bound after a host wrote a value cannot leave one out of
    /// range. Declaring the same bound again is a no-op; a different range for the same relation
    /// is an error, because two programs would disagree on what the value means.
    pub fn bound_relation(self: *World, relation: RelationKind, min: i32, max: i32) !void {
        return self.add_bound(.{ .relation = relation, .min = min, .max = max, .axis = true });
    }

    /// Bounds a number property to a declared range (P74-06, D-357): `from 0 to 100`. A
    /// negative minimum makes it signed and keeps both bounds inside an i32; otherwise the
    /// maximum may reach `maxInt(u32)`. Not an axis, and a relation cannot be both.
    pub fn range_relation(self: *World, relation: RelationKind, min: i64, max: i64) !void {
        if (min < 0) {
            if (min < std.math.minInt(i32) or max > std.math.maxInt(i32)) return error.InvalidValueBound;
        } else if (max > std.math.maxInt(u32)) return error.InvalidValueBound;
        return self.add_bound(.{ .relation = relation, .min = min, .max = max, .axis = false });
    }

    fn add_bound(self: *World, bound: ValueBound) !void {
        if (bound.min > bound.max) return error.InvalidValueBound;
        const meta = self.get_relation_meta(bound.relation) orelse return error.InvalidValueBound;
        if (meta.rel_type != .property) return error.InvalidValueBound;
        if (self.value_bound(bound.relation)) |existing| {
            if (existing.min == bound.min and existing.max == bound.max and existing.axis == bound.axis) return;
            return error.InvalidValueBound;
        }
        try self.value_bounds.append(self.allocator(), bound);
        self.clamp_bounded_facts();
    }

    /// Marks `relation` as kept (P74-09, D-360). Declaring it again is a no-op.
    pub fn keep_relation(self: *World, relation: RelationKind) !void {
        const meta = self.get_relation_meta(relation) orelse return error.InvalidKeptRelation;
        if (self.is_kept(relation)) return;
        try self.kept_relations.append(self.allocator(), meta.name);
    }

    pub fn is_kept(self: *const World, relation: RelationKind) bool {
        const meta = self.get_relation_meta(relation) orelse return false;
        return self.is_kept_name(meta.name);
    }

    pub fn is_kept_name(self: *const World, name: []const u8) bool {
        for (self.kept_relations.items) |kept| if (std.mem.eql(u8, kept, name)) return true;
        return false;
    }

    /// Copies `from`'s kept relation names into this world, which must hold its own relations
    /// by then (after a clone's restore).
    pub fn copy_kept_from(self: *World, from: *const World) !void {
        for (from.kept_relations.items) |name| {
            if (self.is_kept_name(name)) continue;
            const relation = self.relation_map.getKey(name) orelse try self.allocator().dupe(u8, name);
            try self.kept_relations.append(self.allocator(), relation);
        }
    }

    /// One kept fact by name, so it survives a restore that rebuilds ids (P74-09, D-360). The
    /// slices point into this world's arena, which a restore never frees.
    pub const KeptFact = struct {
        subject: []const u8,
        relation: []const u8,
        rel_type: RelationType,
        object_kind: ObjectKind,
        /// The object's name when the relation holds things, else null and `value` holds it.
        object_name: ?[]const u8,
        value: u32,
        /// Ticks left before it expires, or 0 for never.
        ttl: u64,
    };

    /// The kept facts as they stand, by name. The caller frees the list.
    pub fn capture_kept(self: *const World, gpa: std.mem.Allocator) !std.ArrayListUnmanaged(KeptFact) {
        var out: std.ArrayListUnmanaged(KeptFact) = .empty;
        errdefer out.deinit(gpa);
        if (self.kept_relations.items.len == 0) return out;
        const slice = self.facts.slice();
        for (0..self.facts.len) |i| {
            const meta = self.get_relation_meta(slice.items(.relation)[i]) orelse continue;
            if (!self.is_kept_name(meta.name)) continue;
            const subject = self.get_entity_name(slice.items(.subject)[i]) orelse continue;
            const raw = slice.items(.object_or_value)[i];
            const object_name = if (meta.object_kind == .entity) self.get_entity_name(EntityId.from_int(raw)) else null;
            if (meta.object_kind == .entity and object_name == null) continue;
            const expires = slice.items(.expires_at_tick)[i];
            if (expires != 0 and expires <= self.current_tick) continue;
            try out.append(gpa, .{
                .subject = subject,
                .relation = meta.name,
                .rel_type = meta.rel_type,
                .object_kind = meta.object_kind,
                .object_name = object_name,
                .value = raw,
                .ttl = if (expires == 0) 0 else expires - self.current_tick,
            });
        }
        return out;
    }

    /// Replaces every kept relation's facts with `kept`, re-binding each name, so a thing named
    /// at run time (a typed name) is interned again when the restored world lacks it.
    pub fn reapply_kept(self: *World, kept: []const KeptFact) !void {
        for (self.kept_relations.items) |name| {
            if (self.lookup_relation(name)) |relation| _ = self.forget_any(relation, null);
        }
        for (kept) |fact| {
            const subject = try self.intern_entity(fact.subject);
            const relation = try self.intern_relation_kind(fact.relation, fact.rel_type, fact.object_kind);
            const object: u32 = if (fact.object_name) |name| (try self.intern_entity(name)).to_int() else fact.value;
            try self.remember(subject, relation, object, fact.ttl);
        }
    }

    /// The axis bound of `relation`, or null when it has none or only a declared range.
    pub fn axis_bound(self: *const World, relation: RelationKind) ?ValueBound {
        const bound = self.value_bound(relation) orelse return null;
        return if (bound.axis) bound else null;
    }

    /// The signed range of a bounded relation, or null for an unbounded one (D-144).
    pub fn value_bound(self: *const World, relation: RelationKind) ?ValueBound {
        for (self.value_bounds.items) |bound| if (bound.relation == relation) return bound;
        return null;
    }

    fn clamp_bounded_facts(self: *World) void {
        if (self.value_bounds.items.len == 0) return;
        const slice = self.facts.slice();
        const relations = slice.items(.relation);
        const objects = slice.items(.object_or_value);
        for (relations[0..self.facts.len], objects[0..self.facts.len]) |relation, *object| {
            if (self.value_bound(relation)) |bound| object.* = bound.clamp(object.*);
        }
    }

    /// Read-only lookup of an interned EntityId by name.
    pub fn lookup_entity(self: *const World, name: []const u8) ?EntityId {
        return self.entity_map.get(name);
    }

    /// Read-only lookup of an interned RelationKind by name.
    pub fn lookup_relation(self: *const World, name: []const u8) ?RelationKind {
        return self.relation_map.get(name);
    }

    /// Gets the metadata of a RelationKind.
    pub fn get_relation_meta(self: *const World, kind: RelationKind) ?RelationMeta {
        const int_val = kind.to_int();
        if (int_val == 0 or int_val > self.relation_meta.items.len) {
            return null;
        }
        return self.relation_meta.items[int_val - 1];
    }

    pub fn fact_count(self: *const World) usize {
        return self.facts.len;
    }

    // --- Declarative Mutations (P1-02, D-003, D-007) ---

    /// Remembers a fact. If ttl_ticks > 0, the fact expires at current_tick + ttl_ticks.
    /// For Property relations, existing facts with the same (subject, relation) are overwritten (D-007).
    pub fn remember(
        self: *World,
        subject: EntityId,
        relation: RelationKind,
        raw_object_or_value: u32,
        ttl_ticks: u64,
    ) !void {
        const expires_at_tick: u64 = if (ttl_ticks > 0) self.current_tick + ttl_ticks else 0;
        const meta = self.get_relation_meta(relation) orelse RelationMeta{ .name = "", .rel_type = .set };
        // A bounded value is clamped here rather than rejected, so a host call or later drift
        // that overshoots stores the limit instead of failing mid-tick (D-144).
        const object_or_value = if (self.value_bound(relation)) |bound| bound.clamp(raw_object_or_value) else raw_object_or_value;

        if (meta.rel_type == .property) {
            // Functional property: overwrite existing entry if present
            var i: usize = 0;
            const slice = self.facts.slice();
            const subjects = slice.items(.subject);
            const relations = slice.items(.relation);

            while (i < self.facts.len) : (i += 1) {
                if (subjects[i] == subject and relations[i] == relation) {
                    slice.items(.object_or_value)[i] = object_or_value;
                    slice.items(.expires_at_tick)[i] = expires_at_tick;
                    return;
                }
            }
        } else {
            // Set relation: check if identical fact already exists to prevent duplicate rows
            var i: usize = 0;
            const slice = self.facts.slice();
            const subjects = slice.items(.subject);
            const relations = slice.items(.relation);
            const objects = slice.items(.object_or_value);

            while (i < self.facts.len) : (i += 1) {
                if (subjects[i] == subject and relations[i] == relation and objects[i] == object_or_value) {
                    // Update expiration if new TTL extends the life
                    if (expires_at_tick > slice.items(.expires_at_tick)[i] or expires_at_tick == 0) {
                        slice.items(.expires_at_tick)[i] = expires_at_tick;
                    }
                    return;
                }
            }
        }

        // New fact row: append using pre-allocated capacity
        if (self.facts.len >= self.facts.capacity) {
            return SnapshotError.CapacityExceeded;
        }
        self.facts.appendAssumeCapacity(.{
            .subject = subject,
            .relation = relation,
            .object_or_value = object_or_value,
            .expires_at_tick = expires_at_tick,
        });
    }

    /// Forgets facts matching (subject, relation, optional object_or_value).
    /// If object_or_value is null, forgets all facts with (subject, relation).
    /// Returns true if at least one fact was removed.
    pub fn forget(
        self: *World,
        subject: EntityId,
        relation: RelationKind,
        object_or_value: ?u32,
    ) bool {
        var removed = false;
        var i: usize = 0;

        while (i < self.facts.len) {
            const slice = self.facts.slice();
            const match_subj = slice.items(.subject)[i] == subject;
            const match_rel = slice.items(.relation)[i] == relation;
            const match_obj = if (object_or_value) |ov| slice.items(.object_or_value)[i] == ov else true;

            if (match_subj and match_rel and match_obj) {
                self.facts.swapRemove(i);
                removed = true;
                // Swap-remove places the last item at index i; do not increment i
            } else {
                i += 1;
            }
        }

        return removed;
    }

    /// Forgets the relation's facts for every subject, those with `object_or_value` only when it is
    /// given (P74-02, D-354): `forget Rel(_, X)` and `forget Rel(_)`. Returns true if any went.
    pub fn forget_any(self: *World, relation: RelationKind, object_or_value: ?u32) bool {
        var removed = false;
        var i: usize = 0;
        while (i < self.facts.len) {
            const slice = self.facts.slice();
            const match_obj = if (object_or_value) |ov| slice.items(.object_or_value)[i] == ov else true;
            if (slice.items(.relation)[i] == relation and match_obj) {
                // Swap-remove puts the last fact at i, so i is examined again.
                self.facts.swapRemove(i);
                removed = true;
            } else {
                i += 1;
            }
        }
        return removed;
    }

    /// Generalized item ownership transfer between two entities (P21-01, D-025).
    /// Executes an atomic relational swap: forgets ownership from sender and remembers for recipient.
    /// Supports InInventory and Carries relations, preserving zero-overhead matter conservation.
    pub fn transfer_item(
        self: *World,
        item: EntityId,
        from: EntityId,
        to: EntityId,
    ) !bool {
        var transferred = false;
        if (self.lookup_relation("InInventory")) |inv_rel| {
            if (self.has_fact(from, inv_rel, item.to_int())) {
                _ = self.forget(from, inv_rel, item.to_int());
                _ = try self.remember(to, inv_rel, item.to_int(), 0);
                transferred = true;
            }
        }
        if (self.lookup_relation("Carries")) |carr_rel| {
            if (self.has_fact(from, carr_rel, item.to_int())) {
                _ = self.forget(from, carr_rel, item.to_int());
                _ = try self.remember(to, carr_rel, item.to_int(), 0);
                transferred = true;
            }
        }
        return transferred;
    }

    /// Advances the simulation clock by 1 tick and prunes expired facts (P1-02).
    /// Returns the number of pruned facts.
    pub fn step_tick(self: *World) usize {
        self.current_tick += 1;
        return self.prune_expired();
    }

    /// Prunes facts whose expires_at_tick is non-zero and <= current_tick.
    pub fn prune_expired(self: *World) usize {
        self.recently_expired_count = 0;
        var pruned: usize = 0;
        var i: usize = 0;

        while (i < self.facts.len) {
            const slice = self.facts.slice();
            const exp = slice.items(.expires_at_tick)[i];

            if (exp > 0 and exp <= self.current_tick) {
                if (self.recently_expired_count < self.recently_expired.len) {
                    self.recently_expired[self.recently_expired_count] = .{
                        .subject = slice.items(.subject)[i],
                        .relation = slice.items(.relation)[i],
                        .object_or_value = slice.items(.object_or_value)[i],
                        .expires_at_tick = exp,
                    };
                    self.recently_expired_count += 1;
                }
                self.facts.swapRemove(i);
                pruned += 1;
            } else {
                i += 1;
            }
        }

        return pruned;
    }

    /// Gets slice of facts that expired during the most recent step_tick() (P10-02, D-012).
    pub fn get_recently_expired(self: *const World) []const Fact {
        return self.recently_expired[0..self.recently_expired_count];
    }

    // --- Pattern Matching & Queries (P1-03, D-006) ---

    /// Checks if any fact matches the given pattern. Null arguments act as wildcards (`_`).
    pub fn has_fact(
        self: *const World,
        subject: ?EntityId,
        relation: ?RelationKind,
        object_or_value: ?u32,
    ) bool {
        return self.find_first(subject, relation, object_or_value) != null;
    }

    /// Finds the first fact matching the pattern, or null if none found.
    pub fn find_first(
        self: *const World,
        subject: ?EntityId,
        relation: ?RelationKind,
        object_or_value: ?u32,
    ) ?Fact {
        if (self.facts.len == 0) return null;
        const slice = self.facts.slice();
        const subjects = slice.items(.subject);
        const relations = slice.items(.relation);
        const objects = slice.items(.object_or_value);
        const expirations = slice.items(.expires_at_tick);

        for (0..self.facts.len) |i| {
            if (subject != null and subjects[i] != subject.?) continue;
            if (relation != null and relations[i] != relation.?) continue;
            if (object_or_value != null and objects[i] != object_or_value.?) continue;

            return Fact{
                .subject = subjects[i],
                .relation = relations[i],
                .object_or_value = objects[i],
                .expires_at_tick = expirations[i],
            };
        }

        return null;
    }

    /// Gets the scalar value of a property relation on an entity (D-007).
    pub fn get_property(self: *const World, subject: EntityId, relation: RelationKind) ?u32 {
        if (self.find_first(subject, relation, null)) |f| {
            return f.object_or_value;
        }
        return null;
    }

    pub const QueryIterator = struct {
        world: *const World,
        subject: ?EntityId,
        relation: ?RelationKind,
        object_or_value: ?u32,
        index: usize = 0,

        pub fn next(self: *QueryIterator) ?Fact {
            if (self.world.facts.len == 0) return null;
            const slice = self.world.facts.slice();
            const subjects = slice.items(.subject);
            const relations = slice.items(.relation);
            const objects = slice.items(.object_or_value);
            const expirations = slice.items(.expires_at_tick);

            while (self.index < self.world.facts.len) {
                const i = self.index;
                self.index += 1;
                if (self.subject != null and subjects[i] != self.subject.?) continue;
                if (self.relation != null and relations[i] != self.relation.?) continue;
                if (self.object_or_value != null and objects[i] != self.object_or_value.?) continue;

                return Fact{
                    .subject = subjects[i],
                    .relation = relations[i],
                    .object_or_value = objects[i],
                    .expires_at_tick = expirations[i],
                };
            }
            return null;
        }
    };

    /// Iterates over all facts matching the given pattern with wildcards (P1-03, P7-03, D-006).
    pub fn query(
        self: *const World,
        subject: ?EntityId,
        relation: ?RelationKind,
        object_or_value: ?u32,
    ) QueryIterator {
        return QueryIterator{
            .world = self,
            .subject = subject,
            .relation = relation,
            .object_or_value = object_or_value,
        };
    }

    // --- Multi-Clause Pattern Matching & Relational Joins (P8-01, D-006, D-010) ---

    /// Recursively backtracks across multi-clause patterns against the fact table (P8-01).
    fn match_multi_step(
        self: *const World,
        clauses: []const PatternClause,
        clause_idx: usize,
        bindings: VariableBindings,
    ) ?VariableBindings {
        if (clause_idx >= clauses.len) {
            return bindings;
        }

        const clause = clauses[clause_idx];
        if (clause.negated) {
            if (self.clause_holds(clause, bindings)) return null;
            return self.match_multi_step(clauses, clause_idx + 1, bindings);
        }
        const slice = self.facts.slice();
        const subjects = slice.items(.subject);
        const relations = slice.items(.relation);
        const objects = slice.items(.object_or_value);

        for (0..self.facts.len) |i| {
            if (relations[i] != clause.relation) continue;

            var next_bindings = bindings;

            // Check & unify subject
            const fact_subj = subjects[i].to_int();
            switch (clause.subject) {
                .wildcard => {},
                .constant => |c| if (fact_subj != c) continue,
                .variable => |v| if (!next_bindings.set(v, fact_subj)) continue,
            }

            // Check & unify object
            const fact_obj = objects[i];
            switch (clause.object) {
                .wildcard => {},
                .constant => |c| if (fact_obj != c) continue,
                .variable => |v| if (!next_bindings.set(v, fact_obj)) continue,
            }

            // Unification succeeded for this fact; advance to next clause
            if (self.match_multi_step(clauses, clause_idx + 1, next_bindings)) |solution| {
                return solution;
            }
        }

        return null;
    }

    /// True when some fact matches `clause` under `bindings`; an unbound variable matches any
    /// value and is left unbound. A negated clause holds when this is false (D-271).
    fn clause_holds(self: *const World, clause: PatternClause, bindings: VariableBindings) bool {
        const slice = self.facts.slice();
        const subjects = slice.items(.subject);
        const relations = slice.items(.relation);
        const objects = slice.items(.object_or_value);
        for (0..self.facts.len) |i| {
            if (relations[i] != clause.relation) continue;
            if (!term_accepts(clause.subject, subjects[i].to_int(), bindings)) continue;
            if (!term_accepts(clause.object, objects[i], bindings)) continue;
            return true;
        }
        return false;
    }

    fn term_accepts(term: PatternTerm, value: u32, bindings: VariableBindings) bool {
        return switch (term) {
            .wildcard => true,
            .constant => |c| value == c,
            .variable => |v| if (bindings.get(v)) |bound| bound == value else true,
        };
    }

    /// Finds the first satisfying set of variable bindings for a conjunction of relational clauses (P8-01).
    pub fn find_first_match(self: *const World, clauses: []const PatternClause) ?VariableBindings {
        return self.find_first_match_from(clauses, VariableBindings{});
    }

    /// Like `find_first_match`, but starts from bindings already set, so a variable bound by the
    /// caller (a cue argument, D-072) must match that value in every clause that mentions it.
    pub fn find_first_match_from(self: *const World, clauses: []const PatternClause, initial: VariableBindings) ?VariableBindings {
        if (clauses.len == 0) return initial;
        // Branches are tried in source order, so the first `or` branch that holds supplies the
        // bindings (D-160's first-handler-wins reading, P73-11).
        var start: usize = 0;
        while (start < clauses.len) {
            const end = group_end(clauses, start);
            if (self.match_multi_step(clauses[start..end], 0, initial)) |found| return found;
            start = end;
        }
        return null;
    }

    /// One past the last clause of the group that begins at `start` (P73-11). A group's clauses
    /// are contiguous because codegen emits them branch by branch.
    fn group_end(clauses: []const PatternClause, start: usize) usize {
        var end = start + 1;
        while (end < clauses.len and clauses[end].group == clauses[start].group) end += 1;
        return end;
    }

    /// Tests whether a conjunction of relational clauses is satisfied in the active fact store (P8-01).
    pub fn has_multi_match(self: *const World, clauses: []const PatternClause) bool {
        return self.find_first_match(clauses) != null;
    }

    fn collect_multi_matches(
        self: *const World,
        clauses: []const PatternClause,
        clause_idx: usize,
        bindings: VariableBindings,
        results: *std.array_list.Managed(VariableBindings),
        limit: ?usize,
    ) !void {
        if (clause_idx >= clauses.len) {
            if (limit) |lim| {
                if (results.items.len >= lim) return error.TooManyMatches;
            }
            try results.append(bindings);
            return;
        }

        const clause = clauses[clause_idx];
        if (clause.negated) {
            if (self.clause_holds(clause, bindings)) return;
            return self.collect_multi_matches(clauses, clause_idx + 1, bindings, results, limit);
        }
        const slice = self.facts.slice();
        const subjects = slice.items(.subject);
        const relations = slice.items(.relation);
        const objects = slice.items(.object_or_value);

        for (0..self.facts.len) |i| {
            if (relations[i] != clause.relation) continue;

            var next_bindings = bindings;

            const fact_subj = subjects[i].to_int();
            switch (clause.subject) {
                .wildcard => {},
                .constant => |c| if (fact_subj != c) continue,
                .variable => |v| if (!next_bindings.set(v, fact_subj)) continue,
            }

            const fact_obj = objects[i];
            switch (clause.object) {
                .wildcard => {},
                .constant => |c| if (fact_obj != c) continue,
                .variable => |v| if (!next_bindings.set(v, fact_obj)) continue,
            }

            try self.collect_multi_matches(clauses, clause_idx + 1, next_bindings, results, limit);
        }
    }

    /// Finds all satisfying variable bindings for a multi-clause join query (P8-01).
    pub fn find_all_matches(
        self: *const World,
        alloc: std.mem.Allocator,
        clauses: []const PatternClause,
    ) ![]VariableBindings {
        var results = std.array_list.Managed(VariableBindings).init(alloc);
        errdefer results.deinit();
        if (clauses.len == 0) return results.toOwnedSlice();
        var start: usize = 0;
        while (start < clauses.len) {
            const end = group_end(clauses, start);
            try self.collect_multi_matches(clauses[start..end], 0, VariableBindings{}, &results, null);
            start = end;
        }
        return results.toOwnedSlice();
    }

    /// Bounded variant of `find_all_matches`; returns `error.TooManyMatches` if results exceed `limit`.
    pub fn find_all_matches_capped(
        self: *const World,
        alloc: std.mem.Allocator,
        clauses: []const PatternClause,
        limit: usize,
    ) ![]VariableBindings {
        var results = std.array_list.Managed(VariableBindings).init(alloc);
        errdefer results.deinit();
        if (clauses.len == 0) return results.toOwnedSlice();
        var start: usize = 0;
        while (start < clauses.len) {
            const end = group_end(clauses, start);
            try self.collect_multi_matches(clauses[start..end], 0, VariableBindings{}, &results, limit);
            start = end;
        }
        return results.toOwnedSlice();
    }

    // --- Deterministic Snapshot Serialization (P1-04, D-001, D-003) ---

    /// Writes a complete deterministic memory snapshot of the World state to a writer.
    /// Serializes current tick, entity & relation names, and SoA fact column slices.
    pub fn save_state(self: *const World, writer: anytype) !void {
        return self.write_snapshot(writer, 0);
    }

    /// `save_state` without the first `program_names` entity names: the names the program
    /// interned at load, which no later tick changes or removes, so a browser rewind moment
    /// need not carry them (P74-15, D-365). The header still counts every name. Only
    /// `restore_state_after` with the same count reads it back; saves keep the full form.
    pub fn save_state_after(self: *const World, writer: anytype, program_names: u32) !void {
        if (program_names > self.entity_names.items.len) return SnapshotError.ProgramNamesMismatch;
        return self.write_snapshot(writer, program_names);
    }

    /// A CRC-32 of the first `count` entity names, each with its length, so a moment written
    /// against one program's names is never laid over another's (P74-15, D-365).
    pub fn names_checksum(self: *const World, count: u32) ?u32 {
        if (count > self.entity_names.items.len) return null;
        var hasher = std.hash.Crc32.init();
        for (self.entity_names.items[0..count]) |name| {
            var len: [2]u8 = undefined;
            std.mem.writeInt(u16, &len, @intCast(name.len), .little);
            hasher.update(&len);
            hasher.update(name);
        }
        return hasher.final();
    }

    fn write_snapshot(self: *const World, writer: anytype, names_from: u32) !void {
        var hasher = std.hash.Crc32.init();

        const slice = self.facts.slice();
        const subjects_bytes = std.mem.sliceAsBytes(slice.items(.subject)[0..self.facts.len]);
        const relations_bytes = std.mem.sliceAsBytes(slice.items(.relation)[0..self.facts.len]);
        const objects_bytes = std.mem.sliceAsBytes(slice.items(.object_or_value)[0..self.facts.len]);
        const expirations_bytes = std.mem.sliceAsBytes(slice.items(.expires_at_tick)[0..self.facts.len]);

        hasher.update(subjects_bytes);
        hasher.update(relations_bytes);
        hasher.update(objects_bytes);
        hasher.update(expirations_bytes);

        const header = SnapshotHeader{
            .current_tick = self.current_tick,
            .facts_len = @intCast(self.facts.len),
            .entity_count = @intCast(self.entity_names.items.len),
            .relation_count = @intCast(self.relation_meta.items.len),
            .checksum = hasher.final(),
        };

        try writer.writeAll(&header.magic);
        try writer.writeInt(u32, header.version, .little);
        try writer.writeInt(u64, header.current_tick, .little);
        try writer.writeInt(u32, header.facts_len, .little);
        try writer.writeInt(u32, header.entity_count, .little);
        try writer.writeInt(u32, header.relation_count, .little);
        try writer.writeInt(u32, header.checksum, .little);

        // Write SoA fact columns
        try writer.writeAll(subjects_bytes);
        try writer.writeAll(relations_bytes);
        try writer.writeAll(objects_bytes);
        try writer.writeAll(expirations_bytes);

        // Write entity names, past any the reader already holds (`save_state_after`).
        for (self.entity_names.items[names_from..]) |name| {
            const len: u16 = @intCast(name.len);
            try writer.writeInt(u16, len, .little);
            try writer.writeAll(name);
        }

        // Write relation metadata
        for (self.relation_meta.items) |meta| {
            const len: u16 = @intCast(meta.name.len);
            try writer.writeInt(u16, len, .little);
            try writer.writeAll(meta.name);
            // Low bits: bit 0 is RelationType, bit 1 is `script_owned` (D-180, P48-23).
            // High four bits: ObjectKind (D-178).
            try writer.writeByte(
                @as(u8, @intFromEnum(meta.rel_type)) |
                    (@as(u8, if (meta.script_owned) 2 else 0)) |
                    (@as(u8, @intFromEnum(meta.object_kind)) << 4),
            );
        }
    }

    /// Restores the complete World state from a reader.
    pub fn restore_state(self: *World, reader: anytype) !void {
        return self.read_snapshot(reader, 0);
    }

    /// Reads a `save_state_after` snapshot: the first `program_names` names are this World's
    /// own, and the snapshot holds the rest. The caller checks `names_checksum` first; this
    /// refuses a World with fewer names before changing anything (P74-15, D-365).
    pub fn restore_state_after(self: *World, reader: anytype, program_names: u32) !void {
        if (program_names > self.entity_names.items.len) return SnapshotError.ProgramNamesMismatch;
        return self.read_snapshot(reader, program_names);
    }

    fn read_snapshot(self: *World, reader: anytype, names_kept: u32) !void {
        // Kept facts never roll back (P74-09, D-360): taken by name before the snapshot replaces
        // the names, and laid over the snapshot's own once it has.
        var kept = try self.capture_kept(self.backing_allocator);
        defer kept.deinit(self.backing_allocator);
        var magic: [4]u8 = undefined;
        try reader.readSliceAll(&magic);
        if (!std.mem.eql(u8, &magic, "BSPK")) {
            return SnapshotError.InvalidMagic;
        }
        const version = try reader.takeInt(u32, .little);
        if (version != 1) {
            return SnapshotError.UnsupportedVersion;
        }
        const header = SnapshotHeader{
            .magic = magic,
            .version = version,
            .current_tick = try reader.takeInt(u64, .little),
            .facts_len = try reader.takeInt(u32, .little),
            .entity_count = try reader.takeInt(u32, .little),
            .relation_count = try reader.takeInt(u32, .little),
            .checksum = try reader.takeInt(u32, .little),
        };
        if (header.facts_len > self.facts.capacity or header.relation_count > std.math.maxInt(u16)) {
            return SnapshotError.CapacityExceeded;
        }
        if (header.entity_count < names_kept) return SnapshotError.ProgramNamesMismatch;

        const flen: usize = header.facts_len;
        var tmp_facts: std.MultiArrayList(Fact) = .empty;
        defer tmp_facts.deinit(self.backing_allocator);
        try tmp_facts.resize(self.backing_allocator, flen);
        const tmp_slice = tmp_facts.slice();

        const subjects_bytes = std.mem.sliceAsBytes(tmp_slice.items(.subject)[0..flen]);
        const relations_bytes = std.mem.sliceAsBytes(tmp_slice.items(.relation)[0..flen]);
        const objects_bytes = std.mem.sliceAsBytes(tmp_slice.items(.object_or_value)[0..flen]);
        const expirations_bytes = std.mem.sliceAsBytes(tmp_slice.items(.expires_at_tick)[0..flen]);

        try reader.readSliceAll(subjects_bytes);
        try reader.readSliceAll(relations_bytes);
        try reader.readSliceAll(objects_bytes);
        try reader.readSliceAll(expirations_bytes);

        var hasher = std.hash.Crc32.init();
        hasher.update(subjects_bytes);
        hasher.update(relations_bytes);
        hasher.update(objects_bytes);
        hasher.update(expirations_bytes);

        if (hasher.final() != header.checksum) {
            return SnapshotError.ChecksumMismatch;
        }

        // Read and validate entities and relations into temporary backing memory before mutating
        // `self`, so a truncated or malformed snapshot leaves the World untouched.
        var tmp_entities = std.ArrayListUnmanaged([]u8).empty;
        defer {
            for (tmp_entities.items) |name| self.backing_allocator.free(name);
            tmp_entities.deinit(self.backing_allocator);
        }
        for (0..header.entity_count - names_kept) |_| {
            const len = try reader.takeInt(u16, .little);
            const buf = try self.backing_allocator.alloc(u8, len);
            errdefer self.backing_allocator.free(buf);
            try reader.readSliceAll(buf);
            try tmp_entities.append(self.backing_allocator, buf);
        }

        const PendingRelation = struct {
            name: []u8,
            rel_type: RelationType,
            object_kind: ObjectKind,
            script_owned: bool,
        };
        var tmp_relations = std.ArrayListUnmanaged(PendingRelation).empty;
        defer {
            for (tmp_relations.items) |rel| self.backing_allocator.free(rel.name);
            tmp_relations.deinit(self.backing_allocator);
        }
        for (0..header.relation_count) |_| {
            const len = try reader.takeInt(u16, .little);
            const buf = try self.backing_allocator.alloc(u8, len);
            errdefer self.backing_allocator.free(buf);
            try reader.readSliceAll(buf);
            const rel_type_byte = try reader.takeByte();
            const low = rel_type_byte & 0x0f;
            if (low & ~@as(u8, 0x03) != 0) return SnapshotError.UnsupportedVersion;
            const rel_type: RelationType = if (low & 0x01 != 0) .property else .set;
            const script_owned = (low & 0x02) != 0;
            const saved_kind = std.enums.fromInt(ObjectKind, rel_type_byte >> 4) orelse return SnapshotError.UnsupportedVersion;
            try tmp_relations.append(self.backing_allocator, .{
                .name = buf,
                .rel_type = rel_type,
                .object_kind = saved_kind,
                .script_owned = script_owned,
            });
        }

        // Reuse existing interned name slices from `self.fba` so repeated restores do not exhaust
        // the fixed arena; only names not already interned are duplicated into `self.allocator()`.
        const alloc = self.allocator();
        // The kept program names are this World's own slices, which live in its arena for its
        // whole life, so they stay valid while the registry is rebuilt below.
        const resolved_entities = try self.backing_allocator.alloc([]const u8, header.entity_count);
        defer self.backing_allocator.free(resolved_entities);
        @memcpy(resolved_entities[0..names_kept], self.entity_names.items[0..names_kept]);
        for (tmp_entities.items, resolved_entities[names_kept..]) |name, *out| {
            out.* = self.entity_map.getKey(name) orelse try alloc.dupe(u8, name);
        }
        const resolved_relations = try self.backing_allocator.alloc([]const u8, tmp_relations.items.len);
        defer self.backing_allocator.free(resolved_relations);
        for (tmp_relations.items, resolved_relations) |rel, *out| {
            out.* = self.relation_map.getKey(rel.name) orelse try alloc.dupe(u8, rel.name);
        }

        if (self.entity_names.capacity < header.entity_count) {
            try self.entity_names.ensureTotalCapacity(alloc, header.entity_count);
        }
        // HashMap.capacity() is raw bucket count, not max-load capacity (~80%), so compare via
        // ensureTotalCapacity directly rather than skipping on `.capacity() < count`.
        try self.entity_map.ensureTotalCapacity(alloc, @max(self.entity_map.count(), header.entity_count));
        if (self.relation_meta.capacity < header.relation_count) {
            try self.relation_meta.ensureTotalCapacity(alloc, header.relation_count);
        }
        try self.relation_map.ensureTotalCapacity(alloc, @max(self.relation_map.count(), header.relation_count));

        // All allocations and validations succeeded; commit atomically.
        self.recently_expired_count = 0;
        self.facts.len = flen;
        const dst_slice = self.facts.slice();
        @memcpy(dst_slice.items(.subject)[0..flen], tmp_slice.items(.subject)[0..flen]);
        @memcpy(dst_slice.items(.relation)[0..flen], tmp_slice.items(.relation)[0..flen]);
        @memcpy(dst_slice.items(.object_or_value)[0..flen], tmp_slice.items(.object_or_value)[0..flen]);
        @memcpy(dst_slice.items(.expires_at_tick)[0..flen], tmp_slice.items(.expires_at_tick)[0..flen]);
        self.current_tick = header.current_tick;

        self.entity_names.clearRetainingCapacity();
        self.entity_map.clearRetainingCapacity();
        for (resolved_entities) |name_buf| {
            const id_val: u32 = @intCast(self.entity_names.items.len + 1);
            const id = EntityId.from_int(id_val);
            self.entity_names.appendAssumeCapacity(name_buf);
            self.entity_map.putAssumeCapacity(name_buf, id);
        }

        self.relation_meta.clearRetainingCapacity();
        self.relation_map.clearRetainingCapacity();
        for (tmp_relations.items, resolved_relations) |rel, name_buf| {
            const kind_val: u16 = @intCast(self.relation_meta.items.len + 1);
            const kind = RelationKind.from_int(kind_val);
            self.relation_meta.appendAssumeCapacity(.{
                .name = name_buf,
                .rel_type = rel.rel_type,
                .object_kind = rel.object_kind,
                .script_owned = rel.script_owned,
            });
            self.relation_map.putAssumeCapacity(name_buf, kind);
        }
        // A save written before a bound existed, or edited by hand, may hold a value outside it.
        // Bounds are program data and survive the restore (D-144).
        self.clamp_bounded_facts();
        if (self.kept_relations.items.len > 0) try self.reapply_kept(kept.items);
    }

    /// Creates a complete independent deep copy of this World arena (D-003, D-027).
    /// Used by TemporalHypervisor to fork the branch world from the Primary Universe.
    pub fn clone(self: *const World, backing_allocator: std.mem.Allocator) !World {
        var cloned = try World.initWithExactFacts(backing_allocator, self.arena_buffer.len, self.facts.capacity);
        errdefer cloned.deinit();

        var stream_buf = std.array_list.Managed(u8).init(backing_allocator);
        defer stream_buf.deinit();

        var lw1 = ListWriter.init(&stream_buf);
        try self.save_state(&lw1.writer);
        var read_stream: std.Io.Reader = .fixed(stream_buf.items);
        try cloned.restore_state(&read_stream);
        try cloned.value_bounds.appendSlice(cloned.allocator(), self.value_bounds.items);
        try cloned.copy_kept_from(self);
        var names = self.display_names.iterator();
        while (names.next()) |entry| try cloned.set_display_name(EntityId.from_int(entry.key_ptr.*), entry.value_ptr.*);
        var phrases = self.phrase_overrides.iterator();
        while (phrases.next()) |entry| try cloned.set_phrase(entry.key_ptr.*, entry.value_ptr.*);

        return cloned;
    }
};

// --- Unit Tests (P1-01, P1-02, P1-03, P1-04) ---

test "P39-02: fact capacity rejects new rows but permits updates" {
    const testing = std.testing;
    var world = try World.initWithMaxFacts(testing.allocator, 4096, 4);
    defer world.deinit();
    const actor = try world.intern_entity("Actor");
    const seen = try world.intern_relation("Seen", .set);
    const capacity: u32 = @intCast(world.facts.capacity);
    for (0..capacity) |value| try world.remember(actor, seen, @intCast(value), 0);
    try world.remember(actor, seen, 0, 0);
    try testing.expectError(SnapshotError.CapacityExceeded, world.remember(actor, seen, capacity, 0));
    try testing.expectEqual(@as(usize, capacity), world.fact_count());
}

test "P39-02: entity arena exhaustion does not publish a partial entry" {
    const testing = std.testing;
    var world = try World.initWithMaxFacts(testing.allocator, 4096, 4);
    defer world.deinit();
    const actor = try world.intern_entity("Actor");
    const too_large = try testing.allocator.alloc(u8, 4096);
    defer testing.allocator.free(too_large);
    @memset(too_large, 'x');
    try testing.expectError(error.OutOfMemory, world.intern_entity(too_large));
    try testing.expectEqual(@as(usize, 1), world.entity_names.items.len);
    try testing.expectEqual(actor, try world.intern_entity("Actor"));

    const long_name = try testing.allocator.alloc(u8, @as(usize, std.math.maxInt(u16)) + 1);
    defer testing.allocator.free(long_name);
    @memset(long_name, 'x');
    try testing.expectError(error.EntityNameTooLong, world.intern_entity(long_name));
}

test "P1-01: world init and string interning" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const cheese = try world.intern_entity("Cheese");
    const guard_again = try world.intern_entity("Guard");

    try testing.expectEqual(guard, guard_again);
    try testing.expect(guard != cheese);
    try testing.expectEqualStrings("Guard", world.get_entity_name(guard).?);
    try testing.expectEqualStrings("Cheese", world.get_entity_name(cheese).?);

    const carries = try world.intern_relation("Carries", .set);
    const carries_again = try world.intern_relation("Carries", .set);
    try testing.expectEqual(carries, carries_again);
    try testing.expectEqualStrings("Carries", world.get_relation_meta(carries).?.name);
    try testing.expectEqual(RelationType.set, world.get_relation_meta(carries).?.rel_type);
}

test "P1-02: declarative remember, forget, and TTL pruning" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const cheese = try world.intern_entity("Cheese");
    const key = try world.intern_entity("Key");
    const carries = try world.intern_relation("Carries", .set);
    const alertness = try world.intern_relation("Alertness", .property);

    // Set relation: multiple items can be carried
    try world.remember(guard, carries, cheese.to_int(), 0); // permanent
    try world.remember(guard, carries, key.to_int(), 10); // expires at tick 10
    try testing.expectEqual(@as(usize, 2), world.fact_count());

    // Property relation: auto-overwrites
    try world.remember(guard, alertness, 100, 0);
    try testing.expectEqual(@as(usize, 3), world.fact_count());
    try testing.expectEqual(@as(u32, 100), world.get_property(guard, alertness).?);

    try world.remember(guard, alertness, 75, 0);
    try testing.expectEqual(@as(usize, 3), world.fact_count()); // count stays 3, value updated
    try testing.expectEqual(@as(u32, 75), world.get_property(guard, alertness).?);

    // Forget key
    try testing.expect(world.forget(guard, carries, key.to_int()));
    try testing.expectEqual(@as(usize, 2), world.fact_count());

    // Add temporary charmed buff
    const bard = try world.intern_entity("Bard");
    const charmed = try world.intern_relation("CharmedBy", .set);
    try world.remember(guard, charmed, bard.to_int(), 5); // expires at current_tick (0) + 5 = 5
    try testing.expectEqual(@as(usize, 3), world.fact_count());

    // Advance 4 ticks: should not expire yet
    _ = world.step_tick(); // tick 1
    _ = world.step_tick(); // tick 2
    _ = world.step_tick(); // tick 3
    _ = world.step_tick(); // tick 4
    try testing.expectEqual(@as(usize, 3), world.fact_count());

    // Advance to tick 5: should expire
    const pruned = world.step_tick(); // tick 5
    try testing.expectEqual(@as(usize, 1), pruned);
    try testing.expectEqual(@as(usize, 2), world.fact_count());
    try testing.expect(!world.has_fact(guard, charmed, bard.to_int()));
}

test "P1-03: pattern matching queries and wildcards" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const cat = try world.intern_entity("Cat");
    const cheese = try world.intern_entity("Cheese");
    const bard = try world.intern_entity("Bard");

    const carries = try world.intern_relation("Carries", .set);
    const charmed = try world.intern_relation("CharmedBy", .set);

    try world.remember(guard, carries, cheese.to_int(), 0);
    try world.remember(guard, charmed, bard.to_int(), 0);

    // Exact matches
    try testing.expect(world.has_fact(guard, carries, cheese.to_int()));
    try testing.expect(!world.has_fact(cat, carries, cheese.to_int()));

    // Wildcard matches: where Carries(Guard, _)
    try testing.expect(world.has_fact(guard, carries, null));
    try testing.expect(!world.has_fact(cat, carries, null));

    // Wildcard matches: where CharmedBy(_, Bard)
    try testing.expect(world.has_fact(null, charmed, bard.to_int()));

    // Pattern query finding loot: where Carries(Guard, loot)
    const match = world.find_first(guard, carries, null);
    try testing.expect(match != null);
    try testing.expectEqual(cheese.to_int(), match.?.object_or_value);
}

test "P1-04: deterministic save_state and restore_state" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const cheese = try world.intern_entity("Cheese");
    const carries = try world.intern_relation("Carries", .set);
    const alertness = try world.intern_relation("Alertness", .property);

    try world.remember(guard, carries, cheese.to_int(), 0);
    try world.remember(guard, alertness, 100, 0);

    // Advance 12 ticks
    for (0..12) |_| {
        _ = world.step_tick();
    }
    try testing.expectEqual(@as(u64, 12), world.current_tick);

    // Save state to buffer
    var save_stream = std.array_list.Managed(u8).init(testing.allocator);
    defer save_stream.deinit();
    var lw2 = ListWriter.init(&save_stream);
    try world.save_state(&lw2.writer);

    // Mutate world after save: alter alertness, add facts, advance ticks
    try world.remember(guard, alertness, 20, 0);
    const cat = try world.intern_entity("Cat");
    try world.remember(cat, carries, cheese.to_int(), 0);
    for (0..50) |_| {
        _ = world.step_tick();
    }
    try testing.expectEqual(@as(u64, 62), world.current_tick);
    try testing.expectEqual(@as(u32, 20), world.get_property(guard, alertness).?);

    // Restore state from snapshot
    var read_stream: std.Io.Reader = .fixed(save_stream.items);
    try world.restore_state(&read_stream);

    // Verify tick and state are precisely restored
    try testing.expectEqual(@as(u64, 12), world.current_tick);
    try testing.expectEqual(@as(u32, 100), world.get_property(guard, alertness).?);
    try testing.expect(world.has_fact(guard, carries, cheese.to_int()));
    try testing.expectEqual(@as(usize, 2), world.fact_count());
    // Also verify Cat is gone from restored world
    try testing.expect(!world.has_fact(cat, carries, cheese.to_int()));
}

test "P8-01: multi-clause relational pattern matcher and variable join queries" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const bard = try world.intern_entity("Bard");
    const cat = try world.intern_entity("Cat");
    const cheese = try world.intern_entity("Cheese");
    const key = try world.intern_entity("Key");

    const carries = try world.intern_relation("Carries", .set);
    const charmed_by = try world.intern_relation("CharmedBy", .set);
    const in_room = try world.intern_relation("InRoom", .property);
    const tavern = try world.intern_entity("Tavern");
    const cellar = try world.intern_entity("Cellar");

    // Facts:
    // Guard carries Cheese, is CharmedBy Bard, is InRoom Tavern
    try world.remember(guard, carries, cheese.to_int(), 0);
    try world.remember(guard, charmed_by, bard.to_int(), 0);
    try world.remember(guard, in_room, tavern.to_int(), 0);

    // Cat carries Key, is InRoom Tavern
    try world.remember(cat, carries, key.to_int(), 0);
    try world.remember(cat, in_room, tavern.to_int(), 0);

    // Query 1: Join on ?holder (var 0): Carries(?holder, Cheese) and CharmedBy(?holder, Bard)
    const clauses1 = [_]PatternClause{
        .{
            .relation = carries,
            .subject = .{ .variable = 0 },
            .object = .{ .constant = cheese.to_int() },
        },
        .{
            .relation = charmed_by,
            .subject = .{ .variable = 0 },
            .object = .{ .constant = bard.to_int() },
        },
    };

    try testing.expect(world.has_multi_match(&clauses1));
    const match1 = world.find_first_match(&clauses1);
    try testing.expect(match1 != null);
    try testing.expectEqual(guard.to_int(), match1.?.get(0).?);

    // Query 2: Contradictory join: Carries(?holder, Key) and CharmedBy(?holder, Bard)
    // Cat carries Key, but is NOT CharmedBy Bard -> should return null
    const clauses2 = [_]PatternClause{
        .{
            .relation = carries,
            .subject = .{ .variable = 0 },
            .object = .{ .constant = key.to_int() },
        },
        .{
            .relation = charmed_by,
            .subject = .{ .variable = 0 },
            .object = .{ .constant = bard.to_int() },
        },
    };
    try testing.expect(!world.has_multi_match(&clauses2));
    try testing.expect(world.find_first_match(&clauses2) == null);

    // Query 3: Multi-variable join: Carries(?actor, ?item) and InRoom(?actor, Tavern)
    // Both Guard and Cat should match!
    const clauses3 = [_]PatternClause{
        .{
            .relation = carries,
            .subject = .{ .variable = 0 }, // ?actor
            .object = .{ .variable = 1 }, // ?item
        },
        .{
            .relation = in_room,
            .subject = .{ .variable = 0 }, // ?actor
            .object = .{ .constant = tavern.to_int() },
        },
    };

    const all_matches = try world.find_all_matches(testing.allocator, &clauses3);
    defer testing.allocator.free(all_matches);

    try testing.expectEqual(@as(usize, 2), all_matches.len);
    // Verify one of them is Guard with Cheese, and one is Cat with Key
    var found_guard = false;
    var found_cat = false;
    for (all_matches) |m| {
        if (m.get(0).? == guard.to_int() and m.get(1).? == cheese.to_int()) {
            found_guard = true;
        }
        if (m.get(0).? == cat.to_int() and m.get(1).? == key.to_int()) {
            found_cat = true;
        }
    }
    try testing.expect(found_guard);
    try testing.expect(found_cat);

    // Cellar has nobody in it
    const clauses_cellar = [_]PatternClause{
        .{
            .relation = in_room,
            .subject = .{ .variable = 0 },
            .object = .{ .constant = cellar.to_int() },
        },
    };
    try testing.expect(!world.has_multi_match(&clauses_cellar));
}

test "P21-01: transfer_item atomic relational swap and conservation of matter" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const past_hero = try world.intern_entity("PastHero");
    const present_hero = try world.intern_entity("PresentHero");
    const wine = try world.intern_entity("Wine");
    const carries = try world.intern_relation("Carries", .set);

    // Initially, PresentHero possesses the wine
    _ = try world.remember(present_hero, carries, wine.to_int(), 0);
    try testing.expect(world.has_fact(present_hero, carries, wine.to_int()));
    try testing.expect(!world.has_fact(past_hero, carries, wine.to_int()));

    // Transfer wine from PresentHero to PastHero
    const ok = try world.transfer_item(wine, present_hero, past_hero);
    try testing.expect(ok);

    // PresentHero no longer carries wine; PastHero now carries wine
    try testing.expect(!world.has_fact(present_hero, carries, wine.to_int()));
    try testing.expect(world.has_fact(past_hero, carries, wine.to_int()));

    // Attempting to transfer wine from PresentHero again fails because PresentHero does not possess it
    const ok2 = try world.transfer_item(wine, present_hero, past_hero);
    try testing.expect(!ok2);
}

test "P31-01: World.clone creates independent deep copy for branch world forking" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();

    const hero = try primary.intern_entity("Hero");
    const bedroom = try primary.intern_entity("Bedroom");
    const in_room = try primary.intern_relation("InRoom", .property);
    _ = try primary.remember(hero, in_room, bedroom.to_int(), 0);

    var tangent = try primary.clone(testing.allocator);
    defer tangent.deinit();

    // Verify tangent inherited facts and entity names
    try testing.expectEqual(primary.current_tick, tangent.current_tick);
    try testing.expect(tangent.has_fact(hero, in_room, bedroom.to_int()));
    try testing.expectEqualStrings("Hero", tangent.get_entity_name(hero).?);

    // Mutating tangent does not mutate primary
    const elsewhere = try tangent.intern_entity("Elsewhere");
    _ = try tangent.remember(hero, in_room, elsewhere.to_int(), 0);
    _ = tangent.step_tick();

    try testing.expect(tangent.has_fact(hero, in_room, elsewhere.to_int()));
    try testing.expectEqual(@as(u64, 1), tangent.current_tick);
    try testing.expect(primary.has_fact(hero, in_room, bedroom.to_int()));
    try testing.expectEqual(@as(u64, 0), primary.current_tick);
}

test "P74-09: a restore keeps the live kept facts by name; a fresh world takes the snapshot's" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const slot = try world.intern_entity("Slot1");
    const unlocked = try world.intern_relation_kind("Unlocked", .set, .entity);
    const portrait = try world.intern_relation_kind("Portrait", .property, .number);
    const lit = try world.intern_relation("Lit", .set);
    try world.keep_relation(unlocked);
    try world.keep_relation(portrait);
    try world.keep_relation(unlocked);
    try testing.expectEqual(@as(usize, 2), world.kept_relations.items.len);
    try world.remember(hero, portrait, 1, 0);

    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    try world.save_state(&lw.writer);

    // After the snapshot: a kept fact naming a thing the snapshot never saw (a typed name), a
    // changed kept value, a kept fact with a timer, and an ordinary fact.
    const typed = try world.intern_entity("Zed");
    try world.remember(hero, unlocked, typed.to_int(), 0);
    try world.remember(hero, unlocked, slot.to_int(), 0);
    try world.remember(hero, portrait, 3, 0);
    try world.remember(slot, lit, 0, 0);
    world.current_tick = 10;
    try world.remember(slot, unlocked, hero.to_int(), 5);

    var stream: std.Io.Reader = .fixed(bytes.items);
    try world.restore_state(&stream);
    try testing.expectEqual(@as(u64, 0), world.current_tick);
    const h = world.lookup_entity("Hero").?;
    const s = world.lookup_entity("Slot1").?;
    const z = world.lookup_entity("Zed").?;
    try testing.expect(world.has_fact(h, world.lookup_relation("Unlocked").?, z.to_int()));
    try testing.expect(world.has_fact(h, world.lookup_relation("Unlocked").?, s.to_int()));
    try testing.expectEqual(@as(?u32, 3), world.get_property(h, world.lookup_relation("Portrait").?));
    try testing.expect(!world.has_fact(s, world.lookup_relation("Lit").?, null));
    // The timer keeps its five ticks from the restored clock.
    const timed_at = blk: {
        const slice = world.facts.slice();
        for (0..world.facts.len) |i| if (slice.items(.subject)[i] == s and slice.items(.relation)[i] == world.lookup_relation("Unlocked").?) break :blk slice.items(.expires_at_tick)[i];
        break :blk 0;
    };
    try testing.expectEqual(@as(u64, 5), timed_at);

    // A fresh world (a clone, a branch) has no kept list until after its restore, so it takes
    // the snapshot's kept facts; a write to the clone stays in the clone.
    var cloned = try world.clone(testing.allocator);
    defer cloned.deinit();
    try testing.expectEqual(@as(usize, 2), cloned.kept_relations.items.len);
    try testing.expectEqual(@as(?u32, 3), cloned.get_property(h, cloned.lookup_relation("Portrait").?));
    try cloned.remember(h, cloned.lookup_relation("Portrait").?, 9, 0);
    try testing.expectEqual(@as(?u32, 3), world.get_property(h, world.lookup_relation("Portrait").?));

    var fresh = try World.init(testing.allocator, 1024 * 1024);
    defer fresh.deinit();
    var again: std.Io.Reader = .fixed(bytes.items);
    try fresh.restore_state(&again);
    try testing.expectEqual(@as(?u32, 1), fresh.get_property(fresh.lookup_entity("Hero").?, fresh.lookup_relation("Portrait").?));
}

test "P74-06: a declared range clamps unsigned or signed, and is never an axis" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const rep = try world.intern_relation("Rep", .property);
    const temp = try world.intern_relation("Temp", .property);
    const mercy = try world.intern_relation("Mercy", .property);
    const seen = try world.intern_relation("Seen", .set);

    // Unsigned: a value past 2^31 is a large number, not a negative one, so it clamps to the top.
    try world.range_relation(rep, 0, 100);
    try world.remember(hero, rep, 140, 0);
    try testing.expectEqual(@as(u32, 100), world.get_property(hero, rep).?);
    try world.remember(hero, rep, 4_000_000_000, 0);
    try testing.expectEqual(@as(u32, 100), world.get_property(hero, rep).?);
    try world.range_relation(rep, 0, 100);
    try testing.expect(world.value_bound(rep) != null);
    try testing.expect(world.axis_bound(rep) == null);
    try testing.expect(!world.value_bound(rep).?.signed());

    // A range from 5 lifts a smaller value; one to maxInt(u32) is allowed.
    const big = try world.intern_relation("Big", .property);
    try world.range_relation(big, 5, std.math.maxInt(u32));
    try world.remember(hero, big, 2, 0);
    try testing.expectEqual(@as(u32, 5), world.get_property(hero, big).?);
    try world.remember(hero, big, std.math.maxInt(u32), 0);
    try testing.expectEqual(@as(u32, std.math.maxInt(u32)), world.get_property(hero, big).?);

    // Signed: a negative minimum stores two's complement and clamps both ways.
    try world.range_relation(temp, -20, 20);
    try world.remember(hero, temp, @bitCast(@as(i32, -30)), 0);
    try testing.expectEqual(@as(i32, -20), @as(i32, @bitCast(world.get_property(hero, temp).?)));
    try testing.expect(world.value_bound(temp).?.signed());

    // Refused: another range, a range on an axis or a set, bounds out of reach.
    try testing.expectError(error.InvalidValueBound, world.range_relation(rep, 0, 50));
    try world.bound_relation(mercy, -10, 10);
    try testing.expectError(error.InvalidValueBound, world.range_relation(mercy, -10, 10));
    try testing.expectError(error.InvalidValueBound, world.bound_relation(rep, -10, 10));
    try testing.expectError(error.InvalidValueBound, world.range_relation(seen, 0, 5));
    const odd = try world.intern_relation("Odd", .property);
    try testing.expectError(error.InvalidValueBound, world.range_relation(odd, -1, std.math.maxInt(u32)));
    try testing.expectError(error.InvalidValueBound, world.range_relation(odd, 0, @as(i64, std.math.maxInt(u32)) + 1));
    try testing.expectError(error.InvalidValueBound, world.range_relation(odd, 9, 3));
    try testing.expect(world.axis_bound(mercy) != null);
}

test "P45-01: a bounded property clamps writes, restores, and clones" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const captain = try world.intern_entity("Captain");
    const steadiness = try world.intern_relation("Steadiness", .property);
    const carries = try world.intern_relation("Carries", .set);

    // A value written before the bound exists is clamped when the bound arrives.
    try world.remember(captain, steadiness, 40, 0);
    try world.bound_relation(steadiness, -10, 10);
    try testing.expectEqual(@as(u32, 10), world.get_property(captain, steadiness).?);

    // Negative values are two's complement; writes past either end store the end.
    try world.remember(captain, steadiness, @bitCast(@as(i32, -3)), 0);
    try testing.expectEqual(@as(i32, -3), @as(i32, @bitCast(world.get_property(captain, steadiness).?)));
    try world.remember(captain, steadiness, @bitCast(@as(i32, -25)), 0);
    try testing.expectEqual(@as(i32, -10), @as(i32, @bitCast(world.get_property(captain, steadiness).?)));
    try testing.expectEqual(@as(usize, 1), world.fact_count());

    // The same bound again is a no-op; a different one, or a bound on a set, is refused.
    try world.bound_relation(steadiness, -10, 10);
    try testing.expectError(error.InvalidValueBound, world.bound_relation(steadiness, 0, 5));
    try testing.expectError(error.InvalidValueBound, world.bound_relation(carries, -10, 10));

    // A snapshot holding an out-of-range value (written before the bound, or by hand) is
    // clamped on restore.
    var unbounded = try World.init(testing.allocator, 1024 * 1024);
    defer unbounded.deinit();
    _ = try unbounded.intern_entity("Captain");
    const loose = try unbounded.intern_relation("Steadiness", .property);
    _ = try unbounded.intern_relation("Carries", .set);
    try unbounded.remember(captain, loose, 99, 0);
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    try unbounded.save_state(&lw.writer);
    var stream: std.Io.Reader = .fixed(bytes.items);
    try world.restore_state(&stream);
    try testing.expectEqual(@as(u32, 10), world.get_property(captain, steadiness).?);

    // A branch world clamps the same way.
    var branch = try world.clone(testing.allocator);
    defer branch.deinit();
    try branch.remember(captain, steadiness, 12, 0);
    try testing.expectEqual(@as(u32, 10), branch.get_property(captain, steadiness).?);
}

test "P48-23: snapshot header is 32-byte little-endian and preserves script_owned across restore and clone" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const hero = try world.intern_entity("Hero");
    const claimed = try world.intern_relation_kind("Claimed", .property, .entity);
    world.claim_relation(claimed);
    const plain = try world.intern_relation_kind("Plain", .set, .number);
    try world.remember(hero, claimed, hero.to_int(), 0);
    try world.remember(hero, plain, 5, 0);
    world.current_tick = 0x0102_0304_0506_0708;

    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    try world.save_state(&lw.writer);

    // 32-byte fixed-width little-endian SnapshotHeader regardless of host usize width.
    try testing.expectEqual(@as(usize, 32), @sizeOf(SnapshotHeader));
    try testing.expectEqualStrings("BSPK", bytes.items[0..4]);
    try testing.expectEqual(@as(u32, 1), std.mem.readInt(u32, bytes.items[4..8], .little));
    try testing.expectEqual(@as(u64, 0x0102_0304_0506_0708), std.mem.readInt(u64, bytes.items[8..16], .little));
    try testing.expectEqual(@as(u32, 2), std.mem.readInt(u32, bytes.items[16..20], .little));
    try testing.expectEqual(@as(u32, 1), std.mem.readInt(u32, bytes.items[20..24], .little));
    try testing.expectEqual(@as(u32, 2), std.mem.readInt(u32, bytes.items[24..28], .little));

    var restored = try World.init(testing.allocator, 256 * 1024);
    defer restored.deinit();
    var stream: std.Io.Reader = .fixed(bytes.items);
    try restored.restore_state(&stream);
    try testing.expect(restored.get_relation_meta(restored.lookup_relation("Claimed").?).?.script_owned);
    try testing.expect(!restored.get_relation_meta(restored.lookup_relation("Plain").?).?.script_owned);

    var cloned = try world.clone(testing.allocator);
    defer cloned.deinit();
    try testing.expect(cloned.get_relation_meta(cloned.lookup_relation("Claimed").?).?.script_owned);
    try testing.expect(!cloned.get_relation_meta(cloned.lookup_relation("Plain").?).?.script_owned);
}

test "P48-24: restore_state is atomic on error and reuses interned names across repeated restores" {
    const testing = std.testing;
    var world = try World.initWithMaxFacts(testing.allocator, 4 * 1024, 32);
    defer world.deinit();

    const hero = try world.intern_entity("Hero");
    const tavern = try world.intern_entity("Tavern");
    const loc = try world.intern_relation("At", .property);
    try world.remember(hero, loc, tavern.to_int(), 0);
    world.current_tick = 11;

    var snap = std.array_list.Managed(u8).init(testing.allocator);
    defer snap.deinit();
    var lw = ListWriter.init(&snap);
    try world.save_state(&lw.writer);

    // Mutate world, then attempt restores with a bad checksum and a truncated stream.
    world.current_tick = 22;
    try world.remember(hero, loc, hero.to_int(), 0);
    const bad_crc = try testing.allocator.dupe(u8, snap.items);
    defer testing.allocator.free(bad_crc);
    bad_crc[28] ^= 0xff;
    var s_crc: std.Io.Reader = .fixed(bad_crc);
    try testing.expectError(SnapshotError.ChecksumMismatch, world.restore_state(&s_crc));
    try testing.expectEqual(@as(u64, 22), world.current_tick);
    try testing.expectEqual(@as(?u32, hero.to_int()), world.get_property(hero, loc));

    var s_trunc: std.Io.Reader = .fixed(snap.items[0 .. snap.items.len - 2]);
    try testing.expectError(error.EndOfStream, world.restore_state(&s_trunc));
    try testing.expectEqual(@as(u64, 22), world.current_tick);
    try testing.expectEqual(@as(?u32, hero.to_int()), world.get_property(hero, loc));

    // Repeated save/restore cycles must reuse existing name slices without exhausting fba.
    for (0..200) |_| {
        var s_ok: std.Io.Reader = .fixed(snap.items);
        try world.restore_state(&s_ok);
    }
    try testing.expectEqual(@as(u64, 11), world.current_tick);
    try testing.expectEqual(@as(?u32, tavern.to_int()), world.get_property(hero, loc));
}

test "intern_relation bounds, restore_state expiry reset, and clone capacity preservation" {
    const testing = std.testing;
    var world = try World.initWithMaxFacts(testing.allocator, 4096, 4);
    defer world.deinit();

    const rel = try world.intern_relation("RelA", .set);
    const too_large = try testing.allocator.alloc(u8, 4096);
    defer testing.allocator.free(too_large);
    @memset(too_large, 'r');
    try testing.expectError(error.OutOfMemory, world.intern_relation(too_large, .set));
    try testing.expectEqual(@as(usize, 1), world.relation_meta.items.len);
    try testing.expectEqual(rel, try world.intern_relation("RelA", .set));

    const long_name = try testing.allocator.alloc(u8, @as(usize, std.math.maxInt(u16)) + 1);
    defer testing.allocator.free(long_name);
    @memset(long_name, 'r');
    try testing.expectError(error.RelationNameTooLong, world.intern_relation(long_name, .set));

    // restore_state clears recently_expired_count so pre-restore expirations cannot leak.
    const hero = try world.intern_entity("Hero");
    var snap = std.array_list.Managed(u8).init(testing.allocator);
    defer snap.deinit();
    var lw = ListWriter.init(&snap);
    try world.save_state(&lw.writer);

    try world.remember(hero, rel, hero.to_int(), 1);
    _ = world.step_tick();
    try testing.expectEqual(@as(usize, 1), world.get_recently_expired().len);
    var reader: std.Io.Reader = .fixed(snap.items);
    try world.restore_state(&reader);
    try testing.expectEqual(@as(usize, 0), world.get_recently_expired().len);

    // clone preserves non-default fact capacity (smaller and larger than DEFAULT_MAX_FACTS).
    var small_clone = try world.clone(testing.allocator);
    defer small_clone.deinit();
    try testing.expectEqual(world.facts.capacity, small_clone.facts.capacity);

    var big_world = try World.initWithMaxFacts(testing.allocator, 1024 * 1024, DEFAULT_MAX_FACTS * 2);
    defer big_world.deinit();
    var big_clone = try big_world.clone(testing.allocator);
    defer big_clone.deinit();
    try testing.expectEqual(big_world.facts.capacity, big_clone.facts.capacity);
}

test "find_all_matches_capped stops at limit and returns TooManyMatches" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const rel = try world.intern_relation("Rel", .set);
    for (0..5) |i| {
        var buf: [16]u8 = undefined;
        const name = try std.fmt.bufPrint(&buf, "E{d}", .{i});
        const e = try world.intern_entity(name);
        try world.remember(e, rel, 1, 0);
    }

    const clauses = [_]PatternClause{
        .{
            .subject = .{ .variable = 0 },
            .relation = rel,
            .object = .{ .constant = 1 },
        },
    };
    const ok_rows = try world.find_all_matches_capped(testing.allocator, &clauses, 5);
    defer testing.allocator.free(ok_rows);
    try testing.expectEqual(@as(usize, 5), ok_rows.len);

    try testing.expectError(error.TooManyMatches, world.find_all_matches_capped(testing.allocator, &clauses, 4));
}

test "P74-15 / D-365: a snapshot after the program's names reads back over them and refuses a World with fewer" {
    const testing = std.testing;
    var world = try World.initWithMaxFacts(testing.allocator, 64 * 1024, 64);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const lamp = try world.intern_entity("Lamp");
    const lit = try world.intern_relation("Lit", .set);
    const program: u32 = @intCast(world.entity_names.items.len);
    const late = try world.intern_entity("#text:Late");
    try world.remember(lamp, lit, late.to_int(), 0);

    var buf: [4096]u8 = undefined;
    var full: std.Io.Writer = .fixed(&buf);
    try world.save_state(&full);
    const full_len = full.end;
    var after: std.Io.Writer = .fixed(&buf);
    try world.save_state_after(&after, program);
    try testing.expectEqual(full_len - (2 + "Hero".len) - (2 + "Lamp".len), after.end);

    _ = try world.intern_entity("#text:Gone");
    var reader: std.Io.Reader = .fixed(buf[0..after.end]);
    try world.restore_state_after(&reader, program);
    try testing.expect(world.lookup_entity("#text:Gone") == null);
    try testing.expectEqual(late, world.lookup_entity("#text:Late").?);
    try testing.expectEqual(hero, world.lookup_entity("Hero").?);
    try testing.expect(world.has_fact(lamp, lit, late.to_int()));

    // A World holding fewer names than the snapshot left out is refused, and stays as it was.
    var small = try World.initWithMaxFacts(testing.allocator, 64 * 1024, 64);
    defer small.deinit();
    _ = try small.intern_entity("Hero");
    var again: std.Io.Reader = .fixed(buf[0..after.end]);
    try testing.expectError(SnapshotError.ProgramNamesMismatch, small.restore_state_after(&again, program));
    try testing.expectEqual(@as(usize, 1), small.entity_names.items.len);
    try testing.expect(small.names_checksum(2) == null);
}
