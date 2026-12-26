const std = @import("std");
const Suggestions = @import("diagnostic.zig").Suggestions;
const ListWriter = @import("../list_writer.zig").ListWriter;
const parser_mod = @import("parser.zig");
const hypervisor_mod = @import("../hypervisor.zig");
const lexer_mod = @import("lexer.zig");
const bytecode_mod = @import("../bytecode.zig");
const world_mod = @import("../world.zig");
const save_mod = @import("../save.zig");
const reserved_mod = @import("../reserved.zig");
const spatial_mod = @import("../spatial.zig");

pub const AST = parser_mod.AST;
pub const SpeechMode = parser_mod.SpeechMode;
pub const Stmt = parser_mod.Stmt;
pub const Expr = parser_mod.Expr;
pub const FactPattern = parser_mod.FactPattern;
pub const BytecodeChunk = bytecode_mod.BytecodeChunk;
pub const Opcode = bytecode_mod.Opcode;
pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const RelationKind = world_mod.RelationKind;
pub const SpatialSystem = spatial_mod.SpatialSystem;
pub const WhenEdge = parser_mod.WhenEdge;
const draft_mod = @import("../draft.zig");
const society_mod = @import("../society.zig");
const duel_mod = @import("../duel.zig");
const container_mod = @import("../container.zig");
const grid_mod = @import("../grid.zig");
const agency_mod = @import("../agency.zig");
const hint_mod = @import("../hint.zig");
const spell_mod = @import("../spell.zig");
const decision_mod = @import("../decision.zig");
const value_mod = @import("../value.zig");
const dilemma_mod = @import("../dilemma.zig");
const image_mod = @import("../image.zig");
const command_mod = @import("../command.zig");
const mover_mod = @import("../mover.zig");
const layers_mod = @import("../layers.zig");
const walk_area_mod = @import("../walk_area.zig");
const facing_mod = @import("../facing.zig");
const height_mod = @import("../height.zig");
const shake_mod = @import("../shake.zig");
const text_limits = @import("../text_limits.zig");
const status_mod = @import("../status.zig");
const mml = @import("../mml.zig");
const music_clock = @import("../music_clock.zig");
const camera_mod = @import("../camera.zig");
const dialogue_lifecycle = @import("../dialogue.zig");
pub const CompiledDraft = draft_mod.CompiledDraft;

/// Compiled reactive simulation rule representation (P8-02, D-010).
pub const CompiledWhenRule = struct {
    clauses: []const world_mod.PatternClause,
    target_entity: EntityId,
    priority: u16,
    handler_pc: usize,
    edge: WhenEdge = .rising,
    /// `when each` (D-170, D-186): fires per row; `owner_slot` is the variable of the first
    /// clause's subject, whose bound entity runs the row's body.
    each: bool = false,
    owner_slot: ?u8 = null,
};

/// Where a cast member starts: the first mark of the scene that lists it (D-065). The program
/// only records this; `host.place_cast` registers the actor, so hosts that place their own
/// actors (the proofs) are unaffected.
pub const CastPlace = struct {
    actor: EntityId,
    mark: spatial_mod.WaypointId,
};

/// `speed <Actor> <N>` (P50-07, D-215), carried in the optional `SPED` package section.
pub const ActorSpeed = struct {
    actor: EntityId,
    speed: u32,
};

/// Most parameters a cue handler binds: the actor and two targets (D-013).
pub const MAX_CUE_PARAMS = 3;

/// A cue handler's `where` guard (Q-006, D-072). Each variable parameter has a pattern
/// variable slot, filled from the fired cue's arguments before the clauses are joined, so
/// `on cue Steal(Cat, victim) where CharmedBy(victim, _)` asks about the actual victim.
/// Named parameters have no slot: their clauses already hold the entity as a constant.
pub const CueGuard = struct {
    handler_pc: usize,
    param_slots: [MAX_CUE_PARAMS]?u8 = .{ null, null, null },
    clauses: []const world_mod.PatternClause,
};

/// The handler a fired cue runs, with what its body reads (P48-02, D-161): the cue's
/// arguments in the order the handler declares them (a form matched with its targets swapped
/// swaps them back), and the variables its `where` guard bound, by guard slot.
pub const CueMatch = struct {
    pc: usize,
    args: [MAX_CUE_PARAMS]EntityId = .{ .none, .none, .none },
    bindings: world_mod.VariableBindings = .{},
};

/// Stack index of a handler's first guard binding: `bind_cue_args` pushes the three arguments
/// first (D-161).
pub const CUE_BINDING_BASE: u8 = MAX_CUE_PARAMS;

/// A `{v}` placeholder whose kinds bit waits for its relation's object kind (P74-03).
/// A `say` value whose kind waits for the whole script (D-178). A bound variable (P74-03)
/// starts as an entity and becomes a number; a fact placeholder (P74-05, `fact`) starts as a
/// number and becomes an entity.
const NumberPlaceholder = struct { relation: []const u8, bit: u8, context: []const u8, kinds_at: usize = 0, fact: bool = false };

/// A `region` line (P59-03, D-273): a name entity and the scene entities it groups, in source
/// order. `rooms` is owned by the program's allocator.
pub const Region = struct {
    entity: EntityId,
    rooms: []const EntityId,

    pub fn holds(self: Region, room: EntityId) bool {
        return std.mem.indexOfScalar(EntityId, self.rooms, room) != null;
    }
};

/// The stage's entity, which `say Scene:` narrates as and `hands off` and `game over` mark.
const STAGE_ENTITY = "Scene";
/// Engine bookkeeping relations; `host.zig` reads them by the same names (D-274, D-275).
pub const HANDS_OFF_RELATION = "#HandsOff";
pub const GAME_OVER_RELATION = "#GameOver";

pub const CompiledProgram = struct {
    chunk: BytecodeChunk,
    routine_entries: std.StringHashMap(usize),
    routine_entities: std.StringHashMap([]const u8),
    when_rule_entries: std.array_list.Managed(usize),
    cue_handler_entries: std.StringHashMap(usize),
    allocated_cue_keys: std.array_list.Managed([]const u8),
    /// Owned copies of routine names and entities; a `during` name with spaces is built in the
    /// parser's arena, which is freed before the program is used (P44-07).
    allocated_routine_names: std.array_list.Managed([]const u8),
    reactive_rules: std.array_list.Managed(CompiledWhenRule),
    initial_entry: ?usize = null,
    /// Draft note table (P22-01, D-029). Program data, not world state: never saved in `.sav`.
    drafts: std.array_list.Managed(CompiledDraft),
    /// Script-declared reusable subsystem configuration (P32-22, P32-24).
    societies: std.array_list.Managed(society_mod.Declaration),
    duels: std.array_list.Managed(duel_mod.Declaration),
    degradations: std.array_list.Managed(container_mod.Declaration),
    /// Grid overlays with their initial cell layouts (P25-01, D-054). Geometry is also
    /// registered in the SpatialSystem the program was compiled or loaded into.
    grids: std.array_list.Managed(grid_mod.Declaration),
    /// Agendas in declaration order, which breaks contention ties (P33-01, D-056).
    agendas: std.array_list.Managed(agency_mod.Declaration),
    /// Goals and their needs in declaration order, which is the hint search's tie-break
    /// (P44-01, D-134).
    goals: std.array_list.Managed(hint_mod.Declaration),
    /// Spellbooks with their words and combinations, in declaration order (P44-04).
    spellbooks: std.array_list.Managed(spell_mod.Declaration),
    /// Decisions in declaration order, which breaks score ties and orders choices (P44-05).
    decisions: std.array_list.Managed(decision_mod.Declaration),
    /// Value axes in declaration order (P45-01, D-144). Each bounds its property relation in
    /// the world the program was compiled or loaded into.
    axes: std.array_list.Managed(value_mod.Axis),
    /// Red lines per character, which veto decision options before scoring (P45-02, D-145).
    red_lines: std.array_list.Managed(decision_mod.RedLineDeclaration),
    /// Dilemmas in declaration order (P45-03, D-146).
    dilemmas: std.array_list.Managed(dilemma_mod.Declaration),
    /// Typed-command frames and noun aliases, in declaration order (P26-01, D-057).
    commands: std.array_list.Managed(command_mod.CommandDecl),
    aliases: std.array_list.Managed(command_mod.AliasDecl),
    /// Script music in declaration order, as validated MML text (P28-03, D-062).
    scores: std.array_list.Managed(mml.ScoreDecl),
    /// Script-declared custom FM instruments in declaration order (P53-04, D-257).
    fm_patches: std.array_list.Managed(mml.FmPatchDecl),
    /// Script-declared custom SID instruments in declaration order (P54-04, D-258).
    sid_patches: std.array_list.Managed(mml.SidPatchDecl),
    /// Each cast member's starting mark, in source order (D-065). Empty without a SpatialSystem.
    /// A script's own exits from its room blocks (P47-11, D-199), in source order; strings
    /// owned by `chunk.allocator`. Hosts take them after their own `host.Exit` lists.
    exits: std.ArrayListUnmanaged(spatial_mod.Exit) = .empty,
    cast: std.ArrayListUnmanaged(CastPlace) = .empty,
    /// `where` guards of cue handlers, in source order (D-072). Handlers without one are absent.
    cue_guards: std.ArrayListUnmanaged(CueGuard) = .empty,
    /// Handlers that share a signature, in source order (D-160): `cue_handler_entries` names
    /// the first, and this maps each handler's pc to the next one's. A failed guard falls
    /// through along the chain before the search moves to a broader signature. Owned by
    /// `chunk.allocator`.
    cue_handler_chain: std.AutoHashMapUnmanaged(usize, usize) = .empty,
    /// The script's `player` line (P50-14, D-214), or none: hosts then use the first routine's
    /// actor. Carried in the optional `PLYR` package section.
    player: EntityId = .none,
    /// `player <Name> unseen` (D-375): a first-person game. Hosts never draw the player, never
    /// let a click hit or walk it, and act on what it clicks from where it stands. Carried in
    /// the optional `UNSN` package section.
    player_unseen: bool = false,
    /// The spellbook's `at` prop (D-231), or none: USE or TALK on it opens the engine's word
    /// menu, and casts fire at it. Carried in the optional `SPAT` package section.
    spell_prop: EntityId = .none,
    /// The script's `branch` blocks (P50-13, D-235), in source order. Carried in the optional
    /// `BRCH` package section.
    branches: std.ArrayListUnmanaged(hypervisor_mod.Branch) = .empty,
    /// Walking speeds the script sets; an actor without one walks at the host's standard.
    speeds: std.ArrayListUnmanaged(ActorSpeed) = .empty,
    /// The script's `button` lines (P50-24, D-221), in source order, carried in the optional
    /// `BTNS` package section. Strings are owned.
    buttons: std.ArrayListUnmanaged(command_mod.ButtonDecl) = .empty,
    /// The script's `verbset` blocks (P68-01, D-319), in source order, carried in the optional
    /// `VRBS` package section. Strings are owned.
    verbsets: std.ArrayListUnmanaged(command_mod.VerbSetDecl) = .empty,
    /// The script's `respond` tables (P59-02, D-272), carried in the required `RESP`
    /// package section. Strings are owned.
    responses: std.ArrayListUnmanaged(command_mod.Response) = .empty,
    /// The script's `region` lines (P59-03, D-273), carried in the required `REGN` package
    /// section.
    regions: std.ArrayListUnmanaged(Region) = .empty,
    /// The script's `party` line (P50-25, D-222): the characters the player switches between,
    /// in portrait order, carried in the optional `PRTY` package section.
    party: std.ArrayListUnmanaged(EntityId) = .empty,
    /// The script's `save version N` (P48-08, D-162), 1 when it declares none.
    save_version: u32 = 1,
    /// `rewinds reroll`: a rewind restores everything but the dice (D-184).
    rewinds_reroll: bool = false,
    /// `clock: turns` (D-188): hosts advance the clock only when the player acts.
    turn_clock: bool = false,
    /// `speech:` (P72-03, D-332): where hosts show `say` lines. Presentation only, so it is not
    /// part of the fingerprint and a save loads across a change of it.
    speech: SpeechMode = .log,
    /// `cards: centred` (P74-30, D-376): hosts centre dialogue and message cards in the stage
    /// rather than on its bottom edge. Presentation only, in the optional `CRDS` section.
    cards_centred: bool = false,
    /// The message log fades once read, and L hides and shows it (P74-29, D-379): every
    /// `speech: log` game but one that says `log: stays` (P76-06, D-388).
    log_fades: bool = false,
    /// `title` (P76-07, D-390): what the opening card says, empty for `title: none`, and null
    /// when the script says neither, so the host names the game itself.
    title: ?[]const u8 = null,
    /// `status:` lines (P74-19, D-368): the game's (empty scene) and each scene's own, in the
    /// optional `STAT` package section. Presentation only, so not part of the fingerprint.
    /// Strings are owned by `chunk.allocator`.
    status_lines: std.ArrayListUnmanaged(status_mod.Line) = .empty,
    /// `profile "<key>"` (P74-09, D-360): the store kept relations live in; empty when the
    /// script names none. The kept relations themselves are in the World.
    profile_key_buf: [parser_mod.MAX_PROFILE_KEY]u8 = undefined,
    profile_key_len: u8 = 0,
    /// Identifies this build for saves (D-162): see `program_fingerprint`. Never 0 once compiled
    /// or loaded, since 0 marks a save whose program is unknown.
    fingerprint: u64 = 0,
    /// The game's palette and indexed images (P46-01, D-152). Presentation only: never written
    /// to the world, so it cannot change a replay. Owned by `chunk.allocator`.
    art: image_mod.Art = .{},

    /// Which build this is, for saves to record and loads to check (D-162).
    pub fn profile_key(self: *const CompiledProgram) []const u8 {
        return self.profile_key_buf[0..self.profile_key_len];
    }

    pub fn identity(self: *const CompiledProgram) save_mod.ProgramIdentity {
        return .{ .fingerprint = self.fingerprint, .save_version = self.save_version };
    }

    pub fn deinit(self: *CompiledProgram) void {
        for (self.status_lines.items) |line| {
            self.chunk.allocator.free(line.scene);
            if (line.text) |t| self.chunk.allocator.free(t);
        }
        self.status_lines.deinit(self.chunk.allocator);
        if (self.title) |t| self.chunk.allocator.free(t);
        for (self.exits.items) |e| for ([_][]const u8{ e.scene, e.mark, e.to_scene, e.to_mark }) |text| self.chunk.allocator.free(text);
        self.exits.deinit(self.chunk.allocator);
        self.art.deinit_owned(self.chunk.allocator);
        for (self.cue_guards.items) |guard| self.chunk.allocator.free(guard.clauses);
        self.cue_guards.deinit(self.chunk.allocator);
        self.cue_handler_chain.deinit(self.chunk.allocator);
        self.cast.deinit(self.chunk.allocator);
        self.speeds.deinit(self.chunk.allocator);
        for (self.buttons.items) |*b| b.deinit_owned(self.chunk.allocator);
        self.buttons.deinit(self.chunk.allocator);
        for (self.verbsets.items) |*vs| vs.deinit_owned(self.chunk.allocator);
        self.verbsets.deinit(self.chunk.allocator);
        for (self.responses.items) |*r| r.deinit_owned(self.chunk.allocator);
        self.responses.deinit(self.chunk.allocator);
        for (self.regions.items) |rg| self.chunk.allocator.free(rg.rooms);
        self.regions.deinit(self.chunk.allocator);
        self.party.deinit(self.chunk.allocator);
        self.branches.deinit(self.chunk.allocator);
        for (self.scores.items) |*score| score.deinit_owned(self.chunk.allocator);
        self.scores.deinit();
        for (self.fm_patches.items) |*patch| patch.deinit_owned(self.chunk.allocator);
        self.fm_patches.deinit();
        for (self.sid_patches.items) |*patch| patch.deinit_owned(self.chunk.allocator);
        self.sid_patches.deinit();
        for (self.societies.items) |*society| society.deinit_owned(self.chunk.allocator);
        self.societies.deinit();
        for (self.duels.items) |*duel| duel.deinit_owned(self.chunk.allocator);
        self.duels.deinit();
        for (self.degradations.items) |*degradation| degradation.deinit_owned(self.chunk.allocator);
        self.degradations.deinit();
        for (self.grids.items) |*grid| grid.deinit_owned(self.chunk.allocator);
        self.grids.deinit();
        for (self.agendas.items) |*agenda| agenda.deinit_owned(self.chunk.allocator);
        self.agendas.deinit();
        for (self.goals.items) |*goal| goal.deinit_owned(self.chunk.allocator);
        self.goals.deinit();
        for (self.spellbooks.items) |*book| book.deinit_owned(self.chunk.allocator);
        self.spellbooks.deinit();
        for (self.decisions.items) |*decision| decision.deinit_owned(self.chunk.allocator);
        self.decisions.deinit();
        self.axes.deinit();
        for (self.red_lines.items) |*decl| decl.deinit_owned(self.chunk.allocator);
        self.red_lines.deinit();
        for (self.dilemmas.items) |*decl| decl.deinit_owned(self.chunk.allocator);
        self.dilemmas.deinit();
        for (self.commands.items) |*c| c.deinit_owned(self.chunk.allocator);
        self.commands.deinit();
        for (self.aliases.items) |*a| a.deinit_owned(self.chunk.allocator);
        self.aliases.deinit();
        self.drafts.deinit();
        self.chunk.deinit();
        self.routine_entries.deinit();
        self.routine_entities.deinit();
        self.when_rule_entries.deinit();
        self.cue_handler_entries.deinit();
        for (self.allocated_cue_keys.items) |k| {
            self.chunk.allocator.free(k);
        }
        self.allocated_cue_keys.deinit();
        for (self.allocated_routine_names.items) |name| {
            self.chunk.allocator.free(name);
        }
        self.allocated_routine_names.deinit();
        for (self.reactive_rules.items) |r| {
            self.chunk.allocator.free(r.clauses);
        }
        self.reactive_rules.deinit();
    }

    /// Finds the handler for `Weave(caster, draft, target)` (P22-01, D-029). Matching is exact and
    /// ordered: unlike `find_cue_handler` it neither swaps operands (draft and target are not
    /// commutative) nor falls back to the bare cue name, because a fallback would run some other
    /// draft's effect where the weave should fizzle. A two-parameter `Weave(caster, draft)`
    /// handler serves as a target-agnostic effect.
    pub fn find_weave_handler(
        self: *const CompiledProgram,
        caster: []const u8,
        draft: []const u8,
        target: []const u8,
    ) ?usize {
        var buf: [256]u8 = undefined;
        if (std.fmt.bufPrint(&buf, "{s}:{s}:{s}:{s}", .{ draft_mod.WEAVE_CUE, caster, draft, target })) |sig| {
            if (self.cue_handler_entries.get(sig)) |pc| return pc;
        } else |_| {}
        if (std.fmt.bufPrint(&buf, "{s}:{s}:{s}", .{ draft_mod.WEAVE_CUE, caster, draft })) |sig| {
            if (self.cue_handler_entries.get(sig)) |pc| return pc;
        } else |_| {}
        return null;
    }

    /// Selects the ordered, guard-checked `Weave` handler for `(caster, draft, target)` without
    /// swapping `draft` and `target` (D-029, D-160, D-161).
    pub fn select_weave_match(
        self: *const CompiledProgram,
        world: ?*const World,
        caster: EntityId,
        draft: EntityId,
        target: EntityId,
    ) ?CueMatch {
        const w = world orelse return null;
        const who = w.get_entity_name(caster) orelse return null;
        const d = w.get_entity_name(draft) orelse return null;
        const t = w.get_entity_name(target) orelse return null;
        const args3 = [3]EntityId{ caster, draft, target };
        const forms3 = [_][3][]const u8{
            .{ who, d, t },
            .{ who, d, CUE_WILDCARD },
            .{ who, CUE_WILDCARD, t },
            .{ who, CUE_WILDCARD, CUE_WILDCARD },
            .{ CUE_WILDCARD, d, t },
            .{ CUE_WILDCARD, d, CUE_WILDCARD },
            .{ CUE_WILDCARD, CUE_WILDCARD, t },
            .{ CUE_WILDCARD, CUE_WILDCARD, CUE_WILDCARD },
        };
        for (forms3) |f| {
            if (self.first_admitted(w, self.lookup_cue(draft_mod.WEAVE_CUE, &f), &args3)) |m| return m;
        }
        const args2 = [2]EntityId{ caster, draft };
        const forms2 = [_][2][]const u8{
            .{ who, d },
            .{ who, CUE_WILDCARD },
            .{ CUE_WILDCARD, d },
            .{ CUE_WILDCARD, CUE_WILDCARD },
        };
        for (forms2) |f| {
            if (self.first_admitted(w, self.lookup_cue(draft_mod.WEAVE_CUE, &f), &args2)) |m| return m;
        }
        return null;
    }

    pub fn find_draft_by_notes(self: *const CompiledProgram, notes: draft_mod.Notes) ?CompiledDraft {
        return draft_mod.find_by_notes(self.drafts.items, notes);
    }

    pub fn find_draft_by_notes_in(self: *const CompiledProgram, world: *const World, notes: draft_mod.Notes) ?CompiledDraft {
        return draft_mod.find_by_notes_in(world, self.drafts.items, notes);
    }

    pub fn draft_notes_for(self: *const CompiledProgram, world: *const World, entity: EntityId) ?draft_mod.Notes {
        return draft_mod.notes_for(world, self.drafts.items, entity);
    }

    pub fn find_draft(self: *const CompiledProgram, entity: EntityId) ?CompiledDraft {
        return draft_mod.find_by_entity(self.drafts.items, entity);
    }

    /// Entry point of a path's fact initializer, or null when the script declares no such path.
    /// Path routines use ordinary routine names; only the initializer needs the reserved key.
    pub fn find_path(self: *const CompiledProgram, name: []const u8) ?usize {
        var buf: [256]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{s}{s}", .{ PATH_ROUTINE_PREFIX, name }) catch return null;
        return self.routine_entries.get(key);
    }

    /// Finds the handler for a fired cue by name alone, without evaluating `where` guards
    /// (D-009, D-013, D-037). Hosts dispatch through `select_cue_handler`, which also checks
    /// guards; this form answers "which handler does this signature name".
    pub fn find_cue_handler(
        self: *const CompiledProgram,
        cue_name: []const u8,
        actor: ?[]const u8,
        target_a: ?[]const u8,
        target_b: ?[]const u8,
    ) ?usize {
        const who = actor orelse return null;
        const found = self.resolve_cue(null, cue_name, who, target_a, target_b, .{ .none, .none, .none }) orelse return null;
        return found.pc;
    }

    /// Finds the handler a fired cue runs (D-009, D-013, D-037, D-072). Tried in order, most
    /// specific first: the exact signature (for two targets, also with the targets swapped),
    /// signatures whose parameters were declared as variables (stored as `*`), then the
    /// actor-only handler `on cue X(Actor):`. A handler with a `where` guard is taken only if the
    /// guard holds with its variable parameters bound to this cue's arguments; otherwise the
    /// search continues with the next, less specific signature. A cue no declared signature
    /// covers has no handler: there is no fallback to a handler written for a different actor
    /// or target.
    pub fn select_cue_handler(
        self: *const CompiledProgram,
        world: *const World,
        cue_name: []const u8,
        actor: EntityId,
        target_a: ?EntityId,
        target_b: ?EntityId,
    ) ?usize {
        const found = self.select_cue_match(world, cue_name, actor, target_a, target_b) orelse return null;
        return found.pc;
    }

    /// `select_cue_handler` with what the chosen handler's body reads (D-161).
    pub fn select_cue_match(
        self: *const CompiledProgram,
        world: *const World,
        cue_name: []const u8,
        actor: EntityId,
        target_a: ?EntityId,
        target_b: ?EntityId,
    ) ?CueMatch {
        const who = world.get_entity_name(actor) orelse return null;
        const name_a = if (target_a) |ta| world.get_entity_name(ta) else null;
        const name_b = if (target_b) |tb| world.get_entity_name(tb) else null;
        return self.resolve_cue(world, cue_name, who, name_a, name_b, .{
            actor,
            target_a orelse .none,
            target_b orelse .none,
        });
    }

    /// One search over the signature forms. With a World, each found handler's guard is checked
    /// against `ids`, reordered to match the form: a swapped form binds the second parameter
    /// to the second target, so a guard reads the arguments in the order its handler declares.
    fn resolve_cue(
        self: *const CompiledProgram,
        world: ?*const World,
        cue_name: []const u8,
        who: []const u8,
        target_a: ?[]const u8,
        target_b: ?[]const u8,
        ids: [3]EntityId,
    ) ?CueMatch {
        const straight = [3]EntityId{ ids[0], ids[1], ids[2] };
        const swapped = [3]EntityId{ ids[0], ids[2], ids[1] };

        if (target_a != null and target_b != null) {
            const a = target_a.?;
            const b = target_b.?;
            const tier1 = [_]?CueMatch{
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, a, b }), &straight),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, b, a }), &swapped),
            };
            if (earliest_match(&tier1)) |m| return m;

            const tier2 = [_]?CueMatch{
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, a, CUE_WILDCARD }), &straight),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, CUE_WILDCARD, b }), &straight),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, b, CUE_WILDCARD }), &swapped),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, CUE_WILDCARD, a }), &swapped),
            };
            if (earliest_match(&tier2)) |m| return m;

            if (self.first_admitted(world, self.lookup_cue(cue_name, &.{ who, CUE_WILDCARD, CUE_WILDCARD }), &straight)) |m| return m;

            const tier4 = [_]?CueMatch{
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, a, b }), &straight),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, b, a }), &swapped),
            };
            if (earliest_match(&tier4)) |m| return m;

            const tier5 = [_]?CueMatch{
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, a, CUE_WILDCARD }), &straight),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, CUE_WILDCARD, b }), &straight),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, b, CUE_WILDCARD }), &swapped),
                self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, CUE_WILDCARD, a }), &swapped),
            };
            if (earliest_match(&tier5)) |m| return m;

            if (self.first_admitted(world, self.lookup_cue(cue_name, &.{ CUE_WILDCARD, CUE_WILDCARD, CUE_WILDCARD }), &straight)) |m| return m;
        }

        if (target_a) |a| {
            const forms = [_][2][]const u8{
                .{ who, a },
                .{ who, CUE_WILDCARD },
                .{ CUE_WILDCARD, a },
                .{ CUE_WILDCARD, CUE_WILDCARD },
            };
            for (forms) |f| {
                if (self.first_admitted(world, self.lookup_cue(cue_name, &f), straight[0..2])) |pc| return pc;
            }
        }

        if (self.first_admitted(world, self.lookup_cue(cue_name, &.{who}), straight[0..1])) |pc| return pc;
        if (self.first_admitted(world, self.lookup_cue(cue_name, &.{CUE_WILDCARD}), straight[0..1])) |pc| return pc;
        return null;
    }

    /// Whether a handler that names one of the command's objects itself (not through a
    /// variable) would answer the cue (P59-02, D-272). A prop's `respond` line answers before
    /// handlers that reach every object only through variables, and after one that names any.
    pub fn handler_names_target(
        self: *const CompiledProgram,
        world: *const World,
        cue_name: []const u8,
        actor: EntityId,
        target_a: ?EntityId,
        target_b: ?EntityId,
    ) bool {
        const who = world.get_entity_name(actor) orelse return false;
        const a = target_a orelse return false;
        const na = world.get_entity_name(a) orelse return false;
        const straight = [3]EntityId{ actor, a, target_b orelse .none };
        const W = CUE_WILDCARD;
        if (target_b) |b| {
            const nb = world.get_entity_name(b) orelse return false;
            const swapped = [3]EntityId{ actor, b, a };
            const Form = struct { parts: [3][]const u8, args: *const [3]EntityId };
            const forms = [_]Form{
                .{ .parts = .{ who, na, nb }, .args = &straight }, .{ .parts = .{ who, nb, na }, .args = &swapped },
                .{ .parts = .{ who, na, W }, .args = &straight },  .{ .parts = .{ who, W, nb }, .args = &straight },
                .{ .parts = .{ who, nb, W }, .args = &swapped },   .{ .parts = .{ who, W, na }, .args = &swapped },
                .{ .parts = .{ W, na, nb }, .args = &straight },   .{ .parts = .{ W, nb, na }, .args = &swapped },
                .{ .parts = .{ W, na, W }, .args = &straight },    .{ .parts = .{ W, W, nb }, .args = &straight },
                .{ .parts = .{ W, nb, W }, .args = &swapped },     .{ .parts = .{ W, W, na }, .args = &swapped },
            };
            for (forms) |f| {
                if (self.first_admitted(world, self.lookup_cue(cue_name, &f.parts), f.args) != null) return true;
            }
        }
        // A two-parameter handler answers a two-object command through its first object too.
        for ([_][]const u8{ who, W }) |first| {
            if (self.first_admitted(world, self.lookup_cue(cue_name, &.{ first, na }), straight[0..2]) != null) return true;
        }
        return false;
    }

    fn earliest_match(candidates: []const ?CueMatch) ?CueMatch {
        var best: ?CueMatch = null;
        for (candidates) |cand| {
            const m = cand orelse continue;
            if (best == null or m.pc < best.?.pc) best = m;
        }
        return best;
    }

    /// The first handler of one signature, in source order, whose guard admits `args`
    /// (D-160). Starts at `head`, the handler `cue_handler_entries` names, and follows the
    /// chain; null when every handler of the signature declines.
    fn first_admitted(self: *const CompiledProgram, world: ?*const World, head: ?usize, args: []const EntityId) ?CueMatch {
        var next = head;
        while (next) |pc| : (next = self.cue_handler_chain.get(pc)) {
            if (self.guard_admits(world, pc, args)) |bindings| {
                var found = CueMatch{ .pc = pc, .bindings = bindings };
                for (args, 0..) |arg, i| found.args[i] = arg;
                return found;
            }
        }
        return null;
    }

    /// The `where` guard of the handler at `pc`, if it has one (D-072).
    pub fn find_cue_guard(self: *const CompiledProgram, pc: usize) ?*const CueGuard {
        for (self.cue_guards.items) |*guard| {
            if (guard.handler_pc == pc) return guard;
        }
        return null;
    }

    /// The guard's bindings when the handler at `pc` has no guard (none), no World was given
    /// (name-only lookup), or its guard's clauses match the World with each variable parameter
    /// bound to its argument; null when the guard fails.
    fn guard_admits(self: *const CompiledProgram, world: ?*const World, pc: usize, args: []const EntityId) ?world_mod.VariableBindings {
        const w = world orelse return .{};
        const guard = self.find_cue_guard(pc) orelse return .{};
        var bindings = world_mod.VariableBindings{};
        for (guard.param_slots, 0..) |slot, i| {
            const s = slot orelse continue;
            if (i >= args.len) return null;
            if (!bindings.set(s, args[i].to_int())) return null;
        }
        return w.find_first_match_from(guard.clauses, bindings);
    }

    fn lookup_cue(self: *const CompiledProgram, cue_name: []const u8, parts: []const []const u8) ?usize {
        var buf: [192]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        w.writeAll(cue_name) catch return null;
        for (parts) |part| {
            w.writeByte(':') catch return null;
            w.writeAll(part) catch return null;
        }
        return self.cue_handler_entries.get(w.buffered());
    }
};

/// A build's fingerprint (P48-08, D-162): its bytecode and the world's entity and relation
/// names in id order, which together fix what every id in the bytecode means. A comment or a
/// blank line changes neither; any change to what the program does or names changes one. The
/// package loader recomputes it the same way for packages that predate the field.
/// A program's exits change how it plays, so they join its identity (D-162, D-199). A program
/// without any keeps its fingerprint exactly as before.
pub fn fold_exits(fingerprint: u64, exits: []const spatial_mod.Exit) u64 {
    if (exits.len == 0) return fingerprint;
    var h = std.hash.Wyhash.init(fingerprint);
    for (exits) |e| for ([_][]const u8{ e.scene, e.mark, e.to_scene, e.to_mark }) |text| {
        h.update(text);
        h.update(&.{0});
    };
    const value = h.final();
    return if (value == 0) 1 else value;
}

/// The relations something can write in a script (P47-04, D-204): every `remember` in any
/// body, the engine's author-facing relations, and a duel's. Null for a script with societies
/// or degradations: their configured states and stages write relations by name in ways this
/// does not follow, and a false "never holds" would teach authors to ignore the true ones.
/// The caller deinits the set.
pub fn written_relations(allocator: std.mem.Allocator, ast: *const parser_mod.AST) !?std.StringHashMap(void) {
    if (ast.societies.items.len > 0 or ast.degradations.items.len > 0) return null;
    var written = std.StringHashMap(void).init(allocator);
    errdefer written.deinit();
    for (reserved_mod.AUTHOR_FACING) |entry| try written.put(entry.name, {});
    for (ast.duels.items) |d| {
        for (d.relations) |r| try written.put(r, {});
        try written.put(d.fatigue_count_relation, {});
        for (d.fatigue_stages) |st| try written.put(st.relation, {});
    }
    const Walk = struct {
        fn remembers(set: *std.StringHashMap(void), stmts: []const parser_mod.Stmt) !void {
            for (stmts) |st| switch (st) {
                .remember => |r| try set.put(r.relation, {}),
                .adjust => |a| try set.put(a.target.relation, {}),
                .roll_into => |r| try set.put(r.target.relation, {}),
                .pick_into => |p| try set.put(p.target.relation, {}),
                .ask => |a| try set.put(a.target.relation, {}),
                .loop_stmt => |b| try remembers(set, b),
                .if_stmt => |x| {
                    try remembers(set, x.body);
                    try remembers(set, x.else_body);
                },
                .interrupt_with => |x| try remembers(set, x.body),
                .choice_block => |cs| for (cs) |c| try remembers(set, c.body),
                else => {},
            };
        }
    };
    try Walk.remembers(&written, ast.initial_stmts.items);
    for (ast.routines.items) |r| try Walk.remembers(&written, r.body);
    for (ast.cue_handlers.items) |h| try Walk.remembers(&written, h.body);
    for (ast.when_rules.items) |r| try Walk.remembers(&written, r.body);
    for (ast.paths.items) |pd| {
        try Walk.remembers(&written, pd.facts);
        for (pd.routines) |r| try Walk.remembers(&written, r.body);
    }
    return written;
}

/// The fact patterns a choice is guarded by: its `if` condition's, then its `where` lines.
/// Of a compound condition (D-335), only the positive parts an `and` requires: a relation
/// nothing writes makes such a part fail, so the choice is never offered. Inside an `or` or a
/// `not (...)`, or negated within an `and`, a never-written relation decides nothing alone,
/// and the D-204 warning would be untrue.
pub fn guard_patterns(choice: parser_mod.DialogueChoice, out: *[9]parser_mod.FactPattern) []const parser_mod.FactPattern {
    var n: usize = 0;
    if (choice.guard) |g| switch (g) {
        .has_fact, .not_fact => |p| {
            out[n] = p;
            n += 1;
        },
        .count_at_least => |x| {
            out[n] = x.pattern;
            n += 1;
        },
        .points_at_least => |x| {
            out[n] = x.pattern;
            n += 1;
        },
        .compare => |x| {
            out[n] = x.pattern;
            n += 1;
        },
        .all_of => |parts| required_patterns(parts, out, &n),
        .roll_gte, .near, .any_of, .not_group => {},
    };
    for (choice.where_patterns) |p| if (n < out.len) {
        out[n] = p;
        n += 1;
    };
    return out[0..n];
}

fn compare_symbol(op: parser_mod.CompareOp) []const u8 {
    return switch (op) {
        .gte => ">=",
        .gt => ">",
        .lte => "<=",
        .lt => "<",
    };
}

/// True when a condition lowers to jumps: an `and` or `or` anywhere in it (D-335).
fn needs_jumps(expr: parser_mod.Expr) bool {
    return switch (expr) {
        .all_of, .any_of => true,
        .not_group => |inner| needs_jumps(inner.*),
        else => false,
    };
}

fn required_patterns(parts: []const parser_mod.Expr, out: *[9]parser_mod.FactPattern, n: *usize) void {
    for (parts) |part| {
        if (n.* == out.len) return;
        switch (part) {
            .has_fact => |p| {
                out[n.*] = p;
                n.* += 1;
            },
            .count_at_least => |x| {
                out[n.*] = x.pattern;
                n.* += 1;
            },
            .points_at_least => |x| {
                out[n.*] = x.pattern;
                n.* += 1;
            },
            .compare => |x| {
                out[n.*] = x.pattern;
                n.* += 1;
            },
            .all_of => |inner| required_patterns(inner, out, n),
            .not_fact, .roll_gte, .near, .any_of, .not_group => {},
        }
    }
}

pub fn program_fingerprint(code: []const u8, world: *const World) u64 {
    var h = std.hash.Wyhash.init(0x6265_7370_6f6b_6531);
    h.update(code);
    for (world.entity_names.items) |name| {
        h.update(name);
        h.update(&.{0});
    }
    h.update(&.{0xff});
    for (world.relation_meta.items) |meta| {
        h.update(meta.name);
        h.update(&.{ 0, @intFromEnum(meta.rel_type) });
    }
    const value = h.final();
    return if (value == 0) 1 else value;
}

/// The reserved property that picks a thing's look (P48-11, D-181).
pub const LOOKS_RELATION = "Looks";
pub const PORTRAIT_RELATION = "Portrait";

/// A lowercase first letter marks a variable wherever a name of a thing can stand (D-037,
/// D-161). `true` and `false` are values, not names.
/// A relation the engine shares with a script that declares it: a 1.0 author-facing name
/// (P48-10). A name a later release adopted is the script's own once declared (D-180).
fn is_engine_relation(name: []const u8) bool {
    for (reserved_mod.AUTHOR_FACING) |entry| if (std.mem.eql(u8, entry.name, name)) return !entry.since.newer_than(reserved_mod.LANGUAGE);
    return false;
}

pub fn is_variable_name(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isLower(name[0])) return false;
    return !std.mem.eql(u8, name, "true") and !std.mem.eql(u8, name, "false");
}

/// True when any text in `value`, a parsed statement or anything inside one, is exactly
/// `name`. Conservative: dialogue text that happens to equal the name also counts, which only
/// costs a handler an unneeded `bind_cue_args`.
/// True when a `say` text's placeholders name `name` (D-227): `{who}`, or a word of a
/// `{count Rel(who, _)}` pattern, so a `when each` body that only says its row still binds it.
fn placeholder_mentions(text: []const u8, name: []const u8) bool {
    var rest = text;
    while (std.mem.indexOfScalar(u8, rest, '{')) |open| {
        const close = std.mem.indexOfScalarPos(u8, rest, open, '}') orelse return false;
        var words = std.mem.tokenizeAny(u8, rest[open + 1 .. close], " (),");
        while (words.next()) |word| if (std.mem.eql(u8, word, name)) return true;
        rest = rest[close + 1 ..];
    }
    return false;
}

fn mentions(value: anytype, name: []const u8) bool {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .pointer => |ptr| {
            if (ptr.size == .slice) {
                if (ptr.child == u8) return std.mem.eql(u8, value, name) or placeholder_mentions(value, name);
                for (value) |item| {
                    if (mentions(item, name)) return true;
                }
                return false;
            }
            if (ptr.size == .one) return mentions(value.*, name);
            return false;
        },
        .@"struct" => |st| {
            inline for (st.field_names) |field_name| {
                if (mentions(@field(value, field_name), name)) return true;
            }
            return false;
        },
        .@"union" => {
            switch (value) {
                inline else => |payload| return mentions(payload, name),
            }
        },
        .optional => return if (value) |inner| mentions(inner, name) else false,
        else => return false,
    }
}

/// Stands in a handler signature for a parameter declared as a variable (D-037).
pub const CUE_WILDCARD = "*";

/// Routine-table key for a path's fact initializer. The `#` prefix cannot appear in a DSL
/// identifier, so it cannot collide with a routine name (P24-01).
pub const PATH_ROUTINE_PREFIX = "#path:";

/// A cue handler parameter is a variable when it starts with `?`, `_`, or a lowercase letter,
/// the same rule `when` trigger patterns use, except `true` and `false` values.
fn cue_param_key(param: []const u8) []const u8 {
    if (param.len == 0) return CUE_WILDCARD;
    return if (param[0] == '?' or param[0] == '_' or is_variable_name(param)) CUE_WILDCARD else param;
}

/// Tracks the canonical spelling of every entity, relation, routine, and scene name in a script
/// folded by ASCII case, refusing any second spelling that differs only in letter case (P48-20,
/// D-177). Borrowed canonical spellings point into the AST/World strings during `compile()`.
const CaseTable = struct {
    entries: std.StringHashMapUnmanaged([]const u8) = .empty,
    keys: std.ArrayListUnmanaged([]u8) = .empty,

    fn deinit(self: *CaseTable, allocator: std.mem.Allocator) void {
        for (self.keys.items) |k| allocator.free(k);
        self.keys.deinit(allocator);
        self.entries.deinit(allocator);
    }

    /// Registers `name` on first sight. Returns the existing canonical spelling when a different
    /// spelling with the same ASCII-folded form has already been registered; otherwise null.
    fn check_or_add(self: *CaseTable, allocator: std.mem.Allocator, name: []const u8) !?[]const u8 {
        if (name.len == 0) return null;
        var stack: [128]u8 = undefined;
        const heap_fold: ?[]u8 = if (name.len > stack.len) try allocator.alloc(u8, name.len) else null;
        defer if (heap_fold) |h| allocator.free(h);
        const folded = heap_fold orelse stack[0..name.len];
        for (name, 0..) |ch, i| folded[i] = std.ascii.toLower(ch);

        if (self.entries.get(folded)) |existing| {
            if (!std.mem.eql(u8, existing, name)) return existing;
            return null;
        }
        const key = try allocator.dupe(u8, folded);
        var key_owned = true;
        errdefer if (key_owned) allocator.free(key);
        try self.keys.append(allocator, key);
        key_owned = false;
        try self.entries.put(allocator, key, name);
        return null;
    }
};

/// One parameterised dialogue's values while its lines compile (D-344).
const Binding = struct { params: []const []const u8, args: []const []const u8 };

/// Ticks a walker waits at a door before going through (D-342). The page draws a tick behind,
/// so at one tick a walker could vanish before the player saw them arrive (jam F12).
const DOOR_PAUSE_TICKS: u32 = 2;

/// Where a name is used (P73-04): its first place in the source, and whether it appears in a
/// second. Codegen may compile one place twice (a dialogue run from two handlers), so places
/// are told apart by their address in the source rather than counted. Insertion order keeps
/// the warnings in source order.
const NameCensus = struct {
    const Use = struct {
        first: []const u8,
        many: bool = false,
        /// How many arguments a `remember` gave the relation, for the expiry warning's advice
        /// (D-340); 0 for other names.
        arity: u8 = 0,
    };
    map: std.StringArrayHashMapUnmanaged(Use) = .empty,

    fn note(self: *NameCensus, allocator: std.mem.Allocator, name: []const u8) !void {
        if (name.len == 0) return;
        const slot = try self.map.getOrPut(allocator, name);
        if (!slot.found_existing) {
            slot.value_ptr.* = .{ .first = name };
        } else if (slot.value_ptr.first.ptr != name.ptr) slot.value_ptr.many = true;
    }

    fn contains(self: *const NameCensus, name: []const u8) bool {
        return self.map.contains(name);
    }

    fn deinit(self: *NameCensus, allocator: std.mem.Allocator) void {
        self.map.deinit(allocator);
    }
};

pub const Warning = struct {
    context: []const u8,
    message: []const u8,
};

pub const Codegen = struct {
    // Borrowed AST text, mapped back to the source by the checker before the arena is freed.
    // These fields never enter CompiledProgram.
    error_context: []const u8 = "",
    error_suggestion: ?[]const u8 = null,
    /// Set with the context when the error points at a parsed name, including a quoted or
    /// multi-word name the parser built in its arena.
    error_line: u32 = 0,
    error_column: u32 = 0,
    /// A second source name the diagnostic cites, such as the earlier handler that makes a
    /// later one unreachable (D-160). Mapped to a line by the checker, like `error_context`.
    error_related: []const u8 = "",
    /// Looks named in `remember Looks(...)` lines, checked against the declared looks (D-181).
    look_uses: std.ArrayListUnmanaged([]const u8) = .empty,
    /// A `{v}` whose variable a guard or trigger binds as a relation's object (P74-03): its
    /// `format_text` kinds bit is settled once every relation's object kind is known.
    number_placeholders: std.ArrayListUnmanaged(NumberPlaceholder) = .empty,
    /// While a cue handler or `when` body compiles: the patterns that bind its variables.
    binding_patterns: []const parser_mod.FactPattern = &.{},
    /// Far mode (P74-04, D-355): every jump and absolute target takes its far twin. Set by
    /// `compile_source_with` when the near program overflows, or by `force_far` in tests.
    far: bool = false,
    /// True while a wait condition compiles: its jumps stay near in either mode.
    in_condition: bool = false,
    /// Portrait looks or images named in `remember Portrait(...)` lines (D-330).
    portrait_uses: std.ArrayListUnmanaged([]const u8) = .empty,
    /// Things worth an author's attention that do not stop the compile (P48-10, D-180). Each
    /// names the source text it is about, mapped to a line by the checker.
    warnings: std.ArrayListUnmanaged(Warning) = .empty,
    /// The engine's author-facing relations, with the release that added each; a test may
    /// substitute its own (D-180).
    engine_relations: []const reserved_mod.AuthorRelation = &reserved_mod.AUTHOR_FACING,
    /// Backs `error_suggestion` when the help is built rather than found, such as the
    /// capitalised spelling of an unbound lowercase name (D-161).
    suggestion_buf: [64]u8 = undefined,
    /// Tracks seen script names by ASCII lowercase to refuse case-only twins (P48-20, D-177).
    seen_names: CaseTable = .{},
    /// What `warn_names` reads (P73-04): things named where a thing goes, relations a
    /// condition reads and a `remember` writes, cues a `fire` or `act` line names, and walks
    /// to a name no scene has as a mark.
    thing_uses: NameCensus = .{},
    relation_reads: NameCensus = .{},
    relation_writes: NameCensus = .{},
    /// Relations a `remember ... for N ticks` writes, which can expire (P73-05).
    timed_writes: NameCensus = .{},
    cues_fired: NameCensus = .{},
    unknown_marks: NameCensus = .{},
    /// While a cue handler body compiles: each name its body may read, with the stack index
    /// `bind_cue_args` puts it at (D-161). Null in every other body.
    locals: ?*const std.StringHashMap(u8) = null,
    /// Subject variables of an active `when each` rule (always entities, not numbers).
    entity_locals: ?*const std.StringHashMap(void) = null,
    /// While a `when` rule body compiles: the rule's trigger patterns, so a variable from
    /// them is reported as unbindable rather than unbound (D-161).
    when_patterns: ?[]const parser_mod.FactPattern = null,
    allocator: std.mem.Allocator,
    world: *World,
    spatial: ?*SpatialSystem,
    chunk: BytecodeChunk,
    routine_entries: std.StringHashMap(usize),
    routine_entities: std.StringHashMap([]const u8),
    when_rule_entries: std.array_list.Managed(usize),
    cue_handler_entries: std.StringHashMap(usize),
    allocated_cue_keys: std.array_list.Managed([]const u8),
    allocated_routine_names: std.array_list.Managed([]const u8),
    reactive_rules: std.array_list.Managed(CompiledWhenRule),
    societies: std.array_list.Managed(society_mod.Declaration),
    duels: std.array_list.Managed(duel_mod.Declaration),
    degradations: std.array_list.Managed(container_mod.Declaration),
    grids: std.array_list.Managed(grid_mod.Declaration),
    agendas: std.array_list.Managed(agency_mod.Declaration),
    goals: std.array_list.Managed(hint_mod.Declaration),
    spellbooks: std.array_list.Managed(spell_mod.Declaration),
    decisions: std.array_list.Managed(decision_mod.Declaration),
    axes: std.array_list.Managed(value_mod.Axis),
    red_lines: std.array_list.Managed(decision_mod.RedLineDeclaration),
    dilemmas: std.array_list.Managed(dilemma_mod.Declaration),
    commands: std.array_list.Managed(command_mod.CommandDecl),
    aliases: std.array_list.Managed(command_mod.AliasDecl),
    scores: std.array_list.Managed(mml.ScoreDecl),
    fm_patches: std.array_list.Managed(mml.FmPatchDecl),
    sid_patches: std.array_list.Managed(mml.SidPatchDecl),
    exits: std.ArrayListUnmanaged(spatial_mod.Exit) = .empty,
    cast: std.ArrayListUnmanaged(CastPlace) = .empty,
    cue_guards: std.ArrayListUnmanaged(CueGuard) = .empty,
    cue_handler_chain: std.AutoHashMapUnmanaged(usize, usize) = .empty,
    player: EntityId = .none,
    /// Walking speeds the script sets; an actor without one walks at the host's standard.
    speeds: std.ArrayListUnmanaged(ActorSpeed) = .empty,
    /// The script's `button` lines (P50-24, D-221), in source order, carried in the optional
    /// `BTNS` package section. Strings are owned.
    buttons: std.ArrayListUnmanaged(command_mod.ButtonDecl) = .empty,
    /// The script's `verbset` blocks (P68-01, D-319), in source order, carried in the optional
    /// `VRBS` package section. Strings are owned.
    verbsets: std.ArrayListUnmanaged(command_mod.VerbSetDecl) = .empty,
    /// The script's `respond` tables (P59-02, D-272), carried in the required `RESP`
    /// package section. Strings are owned.
    responses: std.ArrayListUnmanaged(command_mod.Response) = .empty,
    /// The script's `region` lines (P59-03, D-273), carried in the required `REGN` package
    /// section.
    regions: std.ArrayListUnmanaged(Region) = .empty,
    /// The script's `party` line (P50-25, D-222): the characters the player switches between,
    /// in portrait order, carried in the optional `PRTY` package section.
    party: std.ArrayListUnmanaged(EntityId) = .empty,
    /// The scenes being compiled, so `transition to scene X at Mark` can tell a scene from a
    /// scene and its mark (D-214).
    scene_defs: []const parser_mod.SceneDef = &.{},
    /// The script's `text <Name>:` blocks (P73-03, D-338), borrowed from the AST for one compile.
    texts: []const parser_mod.TextDecl = &.{},
    /// The values of the parameterised dialogues being compiled, innermost last (D-344).
    bindings: std.ArrayListUnmanaged(Binding) = .empty,
    /// `hearing: room` (D-343): each line outside a dialogue carries a flag the VM reads.
    hearing_room: bool = false,
    /// The `say` text being expanded (D-338), in the source, for an error to point at.
    say_origin: []const u8 = "",
    /// `speech:` (D-332), read here for the surface a `say` line reaches (D-366).
    speech_mode: SpeechMode = .log,
    /// The bytes the surface of the `say` being compiled shows; 0 outside a `say` (D-366).
    line_limit: usize = 0,
    /// What that surface is called in a warning (D-366).
    line_surface: []const u8 = "",
    /// The rows that surface shows, or 0 where the log keeps going past them (P74-24).
    line_rows: usize = 0,
    /// Whether the body being compiled starts its own stack, so an expanded choice's variable
    /// has a known slot (P74-20, D-369): false in a `when` rule body that reads no row and in an
    /// `interrupt with` body, which run on top of the fiber they interrupt.
    stack_known: bool = true,
    /// The relations the script declares, for `forget everything about` (P74-22, D-371).
    script_relations: []const parser_mod.RelationDecl = &.{},
    /// The variables of the listed choices being compiled (D-369): bound by a pattern though
    /// a routine's slot for one sits below `CUE_BINDING_BASE`.
    choice_vars: [16][]const u8 = undefined,
    choice_var_count: u8 = 0,
    /// Expanded choices whose bodies enclose the code being compiled; each holds one slot.
    bound_depth: u8 = 0,
    /// A `prompt` line waiting for the choice set after it (P74-18, D-367).
    pending_prompt: ?@FieldType(Stmt, "choice_prompt") = null,

    pub fn init(allocator: std.mem.Allocator, world: *World, spatial: ?*SpatialSystem) Codegen {
        return Codegen{
            .allocator = allocator,
            .world = world,
            .spatial = spatial,
            .chunk = BytecodeChunk.init(allocator),
            .routine_entries = std.StringHashMap(usize).init(allocator),
            .routine_entities = std.StringHashMap([]const u8).init(allocator),
            .when_rule_entries = std.array_list.Managed(usize).init(allocator),
            .cue_handler_entries = std.StringHashMap(usize).init(allocator),
            .allocated_cue_keys = std.array_list.Managed([]const u8).init(allocator),
            .allocated_routine_names = std.array_list.Managed([]const u8).init(allocator),
            .reactive_rules = std.array_list.Managed(CompiledWhenRule).init(allocator),
            .societies = std.array_list.Managed(society_mod.Declaration).init(allocator),
            .duels = std.array_list.Managed(duel_mod.Declaration).init(allocator),
            .degradations = std.array_list.Managed(container_mod.Declaration).init(allocator),
            .grids = std.array_list.Managed(grid_mod.Declaration).init(allocator),
            .agendas = std.array_list.Managed(agency_mod.Declaration).init(allocator),
            .goals = std.array_list.Managed(hint_mod.Declaration).init(allocator),
            .spellbooks = std.array_list.Managed(spell_mod.Declaration).init(allocator),
            .decisions = std.array_list.Managed(decision_mod.Declaration).init(allocator),
            .axes = std.array_list.Managed(value_mod.Axis).init(allocator),
            .red_lines = std.array_list.Managed(decision_mod.RedLineDeclaration).init(allocator),
            .dilemmas = std.array_list.Managed(dilemma_mod.Declaration).init(allocator),
            .commands = std.array_list.Managed(command_mod.CommandDecl).init(allocator),
            .aliases = std.array_list.Managed(command_mod.AliasDecl).init(allocator),
            .scores = std.array_list.Managed(mml.ScoreDecl).init(allocator),
            .fm_patches = std.array_list.Managed(mml.FmPatchDecl).init(allocator),
            .sid_patches = std.array_list.Managed(mml.SidPatchDecl).init(allocator),
        };
    }

    pub fn deinit_owned(self: *Codegen) void {
        for (self.exits.items) |e| for ([_][]const u8{ e.scene, e.mark, e.to_scene, e.to_mark }) |text| self.chunk.allocator.free(text);
        self.exits.deinit(self.chunk.allocator);
        for (self.cue_guards.items) |guard| self.chunk.allocator.free(guard.clauses);
        self.cue_guards.deinit(self.chunk.allocator);
        self.cue_handler_chain.deinit(self.chunk.allocator);
        self.cast.deinit(self.chunk.allocator);
        self.speeds.deinit(self.chunk.allocator);
        for (self.buttons.items) |*b| b.deinit_owned(self.chunk.allocator);
        self.buttons.deinit(self.chunk.allocator);
        for (self.verbsets.items) |*vs| vs.deinit_owned(self.chunk.allocator);
        self.verbsets.deinit(self.chunk.allocator);
        for (self.responses.items) |*r| r.deinit_owned(self.chunk.allocator);
        self.responses.deinit(self.chunk.allocator);
        for (self.regions.items) |rg| self.chunk.allocator.free(rg.rooms);
        self.regions.deinit(self.chunk.allocator);
        self.party.deinit(self.chunk.allocator);
        for (self.scores.items) |*score| score.deinit_owned(self.chunk.allocator);
        self.scores.deinit();
        for (self.fm_patches.items) |*patch| patch.deinit_owned(self.chunk.allocator);
        self.fm_patches.deinit();
        for (self.sid_patches.items) |*patch| patch.deinit_owned(self.chunk.allocator);
        self.sid_patches.deinit();
        for (self.societies.items) |*society| society.deinit_owned(self.chunk.allocator);
        self.societies.deinit();
        for (self.duels.items) |*duel| duel.deinit_owned(self.chunk.allocator);
        self.duels.deinit();
        for (self.degradations.items) |*degradation| degradation.deinit_owned(self.chunk.allocator);
        self.degradations.deinit();
        for (self.grids.items) |*grid| grid.deinit_owned(self.chunk.allocator);
        self.grids.deinit();
        for (self.agendas.items) |*agenda| agenda.deinit_owned(self.chunk.allocator);
        self.agendas.deinit();
        for (self.goals.items) |*goal| goal.deinit_owned(self.chunk.allocator);
        self.goals.deinit();
        for (self.spellbooks.items) |*book| book.deinit_owned(self.chunk.allocator);
        self.spellbooks.deinit();
        for (self.decisions.items) |*decision| decision.deinit_owned(self.chunk.allocator);
        self.decisions.deinit();
        self.axes.deinit();
        for (self.red_lines.items) |*decl| decl.deinit_owned(self.chunk.allocator);
        self.red_lines.deinit();
        for (self.dilemmas.items) |*decl| decl.deinit_owned(self.chunk.allocator);
        self.dilemmas.deinit();
        for (self.commands.items) |*c| c.deinit_owned(self.chunk.allocator);
        self.commands.deinit();
        for (self.aliases.items) |*a| a.deinit_owned(self.chunk.allocator);
        self.aliases.deinit();
        self.chunk.deinit();
        self.routine_entries.deinit();
        self.routine_entities.deinit();
        self.when_rule_entries.deinit();
        self.cue_handler_entries.deinit();
        for (self.allocated_cue_keys.items) |k| self.chunk.allocator.free(k);
        self.allocated_cue_keys.deinit();
        for (self.allocated_routine_names.items) |name| self.chunk.allocator.free(name);
        self.allocated_routine_names.deinit();
        for (self.reactive_rules.items) |r| self.chunk.allocator.free(r.clauses);
        self.reactive_rules.deinit();
    }

    fn has_unguarded_cue(
        mut_self: *Codegen,
        sources: *const std.AutoHashMap(usize, parser_mod.CueHandler),
        sig: []const u8,
    ) ?parser_mod.CueHandler {
        var next = mut_self.cue_handler_entries.get(sig);
        while (next) |pc| : (next = mut_self.cue_handler_chain.get(pc)) {
            const earlier = sources.get(pc) orelse continue;
            if (earlier.where_patterns.len == 0) return earlier;
        }
        return null;
    }

    /// Adds a cue handler under its signature key (D-160). The first handler of a signature is
    /// the key's entry; each later one is chained after the last, in source order, so a failed
    /// guard falls through to it. A handler after an unguarded one of the same signature could
    /// never run, so it is refused, citing the earlier handler. Takes ownership of `sig`.
    fn register_cue_handler(
        mut_self: *Codegen,
        sources: *std.AutoHashMap(usize, parser_mod.CueHandler),
        sig: []const u8,
        cue: parser_mod.CueHandler,
        entry_pc: usize,
    ) !void {
        var sig_owned = true;
        errdefer if (sig_owned) mut_self.allocator.free(sig);
        try sources.put(entry_pc, cue);
        const head = mut_self.cue_handler_entries.get(sig) orelse {
            try mut_self.allocated_cue_keys.append(sig);
            sig_owned = false;
            try mut_self.cue_handler_entries.put(sig, entry_pc);
            return;
        };
        mut_self.allocator.free(sig);
        sig_owned = false;
        var tail = head;
        while (true) {
            const earlier = sources.get(tail).?;
            if (earlier.where_patterns.len == 0) {
                mut_self.error_related = earlier.cue_name;
                return error.UnreachableCueHandler;
            }
            tail = mut_self.cue_handler_chain.get(tail) orelse break;
        }
        try mut_self.cue_handler_chain.put(mut_self.allocator, tail, entry_pc);
    }

    /// Compiles an entire AST into a CompiledProgram (P4-03).
    /// Registers a routine under owned copies of its name and entity. Single-word names point
    /// into the source, which outlives the program, but a `during` name with spaces is built in
    /// the parser's arena and would dangle once `compile_source` frees it (P44-07).
    fn register_routine(mut_self: *Codegen, routine: parser_mod.Routine, entry_pc: usize) !void {
        try mut_self.check_thing_name(routine.name);
        try mut_self.check_thing_name(routine.entity);
        if (reserved_mod.is_bookkeeping(routine.name)) {
            mut_self.error_line = routine.line;
            mut_self.error_column = routine.column;
            return error.ReservedBookkeepingName;
        }
        // Top-level, path, and `during` declarations share one name space. A later declaration
        // would silently replace an earlier entry, so refuse it at the duplicate itself.
        if (mut_self.routine_entries.contains(routine.name)) {
            mut_self.error_line = routine.line;
            mut_self.error_column = routine.column;
            return error.DuplicateRoutineName;
        }
        try mut_self.check_case_twin_at(routine.name, routine.line, routine.column);
        try mut_self.check_case_twin(routine.entity);
        const name = try mut_self.chunk.allocator.dupe(u8, routine.name);
        var name_owned = true;
        errdefer if (name_owned) mut_self.chunk.allocator.free(name);
        const entity = try mut_self.chunk.allocator.dupe(u8, routine.entity);
        var entity_owned = true;
        errdefer if (entity_owned) mut_self.chunk.allocator.free(entity);
        try mut_self.allocated_routine_names.ensureUnusedCapacity(2);
        mut_self.allocated_routine_names.appendAssumeCapacity(name);
        name_owned = false;
        mut_self.allocated_routine_names.appendAssumeCapacity(entity);
        entity_owned = false;
        try mut_self.routine_entries.put(name, entry_pc);
        try mut_self.routine_entities.put(name, entity);
    }

    pub fn compile(mut_self: *Codegen, ast: *const AST) !CompiledProgram {
        mut_self.scene_defs = ast.scene_defs.items;
        mut_self.texts = ast.texts.items;
        mut_self.hearing_room = ast.hearing_room orelse false;
        mut_self.speech_mode = ast.speech orelse .log;
        try mut_self.check_text_cycles();
        // The look names borrow AST text and are checked before compile returns, so the list
        // lives only for this call.
        defer mut_self.look_uses.deinit(mut_self.allocator);
        defer mut_self.number_placeholders.deinit(mut_self.allocator);
        defer mut_self.portrait_uses.deinit(mut_self.allocator);
        defer mut_self.seen_names.deinit(mut_self.allocator);
        defer mut_self.thing_uses.deinit(mut_self.allocator);
        defer mut_self.bindings.deinit(mut_self.allocator);
        defer mut_self.relation_reads.deinit(mut_self.allocator);
        defer mut_self.relation_writes.deinit(mut_self.allocator);
        defer mut_self.timed_writes.deinit(mut_self.allocator);
        defer mut_self.cues_fired.deinit(mut_self.allocator);
        defer mut_self.unknown_marks.deinit(mut_self.allocator);
        errdefer mut_self.deinit_owned();
        // 1. Intern declared entities, scenes, cast, props, marks
        for (ast.entities.items) |name| {
            try mut_self.check_thing_name(name);
            mut_self.error_context = name;
            _ = try mut_self.intern_entity_checked(name);
        }
        for (ast.scenes.items) |name| {
            try mut_self.check_thing_name(name);
            mut_self.error_context = name;
            _ = try mut_self.intern_entity_checked(name);
        }
        for (ast.cast.items) |name| {
            try mut_self.check_thing_name(name);
            mut_self.error_context = name;
            _ = try mut_self.intern_entity_checked(name);
        }
        for (ast.props.items) |name| {
            try mut_self.check_thing_name(name);
            mut_self.error_context = name;
            _ = try mut_self.intern_entity_checked(name);
        }
        for (ast.marks.items) |name| {
            try mut_self.check_thing_name(name);
            mut_self.error_context = name;
            _ = try mut_self.intern_entity_checked(name);
        }
        for (ast.paths.items) |path| {
            try mut_self.check_thing_name(path.name);
            mut_self.error_context = path.name;
            _ = try mut_self.intern_entity_checked(path.name);
        }
        for (ast.art.parts) |pt| {
            try mut_self.check_thing_name(pt.part);
            try mut_self.check_thing_name(pt.host);
            mut_self.error_context = pt.host;
            try mut_self.check_case_twin(pt.host);
            mut_self.error_context = pt.part;
            _ = try mut_self.intern_entity_checked(pt.part);
        }

        // Register stage marks and props in SpatialSystem if present
        if (mut_self.spatial) |sp| {
            if (ast.scene_defs.items.len > 0) {
                for (ast.scene_defs.items) |*sc_def| {
                    try mut_self.check_thing_name(sc_def.name);
                    try mut_self.check_case_twin(sc_def.name);
                    const sent = mut_self.world.lookup_entity(sc_def.name) orelse try mut_self.intern_entity_checked(sc_def.name);
                    // A room block places the scene's things in art pixels and may replace the
                    // default chain of walkways (P47-11, D-199); without one, the layout is
                    // D-100's row, unchanged.
                    const room: ?parser_mod.RoomDecl = for (ast.rooms) |r| {
                        if (std.mem.eql(u8, r.scene, sc_def.name)) break r;
                    } else null;
                    const chained = if (room) |r| r.walkways.len == 0 else true;
                    // A layer's no-go colours (P60-02, D-279): a walkway whose line crosses
                    // one is left out of the graph, so walks route around it.
                    var no_go_buf: [image_mod.MAX_LAYER_RULES]image_mod.Colour = undefined;
                    var no_go_len: usize = 0;
                    var no_go_image: ?*const image_mod.Image = null;
                    for (ast.art.layers) |lb| if (std.mem.eql(u8, lb.scene, sc_def.name)) {
                        no_go_image = &ast.art.images[lb.image];
                        for (lb.rules) |rule| if (rule.kind == .no_go) {
                            no_go_buf[no_go_len] = rule.colour;
                            no_go_len += 1;
                        };
                    };
                    const no_go = no_go_buf[0..no_go_len];
                    var prev_wp: ?u16 = null;
                    var first_wp: ?u16 = null;
                    for (sc_def.marks.items, 0..) |mname, idx| {
                        try mut_self.check_thing_name(mname);
                        try mut_self.check_case_twin(mname);
                        const fallback: spatial_mod.Point2D = .{ .x = stage_x(idx, sc_def.marks.items.len), .y = 0 };
                        const at: spatial_mod.Point2D = if (room) |r| room_point(r, mname, false) orelse fallback else fallback;
                        var found = false;
                        for (sp.graph.waypoints.items) |wp| {
                            if (std.mem.eql(u8, wp.name, mname)) {
                                found = true;
                                prev_wp = wp.id;
                                break;
                            }
                        }
                        if (!found) {
                            const wp_id = try sp.graph.add_waypoint(sent, at.x, at.y, mname);
                            if (prev_wp) |p| {
                                if (chained and !crosses_no_go(sp, no_go_image, no_go, p, wp_id)) sp.graph.connect(p, wp_id, null) catch {};
                            }
                            prev_wp = wp_id;
                        }
                        if (idx == 0) first_wp = prev_wp;
                    }
                    if (room) |r| for (r.walkways) |w| {
                        const a = sp.graph.find_waypoint_in_room(sent, w.a) orelse continue;
                        const b = sp.graph.find_waypoint_in_room(sent, w.b) orelse continue;
                        if (crosses_no_go(sp, no_go_image, no_go, a, b)) continue;
                        sp.graph.connect(a, b, null) catch {};
                    };

                    for (sc_def.props.items, 0..) |pname, idx| {
                        try mut_self.check_thing_name(pname);
                        const pent = mut_self.world.lookup_entity(pname) orelse try mut_self.intern_entity_checked(pname);
                        const at: spatial_mod.Point2D = if (room) |r| room_point(r, pname, true).? else .{ .x = 10 + stage_x(idx, sc_def.props.items.len), .y = -6 };
                        sp.add_hotspot(pent, sent, at, 10, pname, pname) catch {};
                    }

                    if (room) |r| for (r.exits) |e| {
                        const a = mut_self.chunk.allocator;
                        const scene_name = try a.dupe(u8, sc_def.name);
                        errdefer a.free(scene_name);
                        const mark = try a.dupe(u8, e.mark);
                        errdefer a.free(mark);
                        const to_scene = try a.dupe(u8, e.to_scene);
                        errdefer a.free(to_scene);
                        const to_mark = try a.dupe(u8, e.to_mark);
                        errdefer a.free(to_mark);
                        try mut_self.exits.append(a, .{ .scene = scene_name, .mark = mark, .to_scene = to_scene, .to_mark = to_mark });
                    };

                    // A cast member starts on the first mark of the first scene that lists it
                    // (D-065). A scene without marks has nowhere to put anyone.
                    if (first_wp) |start| {
                        for (sc_def.cast.items) |cname| {
                            try mut_self.check_thing_name(cname);
                            const cent = mut_self.world.lookup_entity(cname) orelse try mut_self.intern_entity_checked(cname);
                            const seen = for (mut_self.cast.items) |c| {
                                if (c.actor.to_int() == cent.to_int()) break true;
                            } else false;
                            if (!seen) try mut_self.cast.append(mut_self.allocator, .{ .actor = cent, .mark = start });
                        }
                    }
                }
                // A room block's `start` lines move an actor's start to their mark (D-215).
                for (ast.rooms) |room| for (room.starts) |st| {
                    const sent = mut_self.world.lookup_entity(room.scene) orelse continue;
                    const actor = mut_self.world.lookup_entity(st.actor) orelse continue;
                    const wp = sp.graph.find_waypoint_in_room(sent, st.mark) orelse continue;
                    for (mut_self.cast.items) |*c| {
                        if (c.actor == actor) {
                            c.mark = wp;
                            break;
                        }
                    } else try mut_self.cast.append(mut_self.allocator, .{ .actor = actor, .mark = wp });
                };
            } else {
                const sent = if (ast.scenes.items.len > 0)
                    mut_self.world.lookup_entity(ast.scenes.items[0]) orelse try mut_self.world.intern_entity(ast.scenes.items[0])
                else
                    try mut_self.world.intern_entity("DefaultScene");

                var prev_wp: ?u16 = null;
                for (ast.marks.items, 0..) |mname, idx| {
                    const wx: i32 = stage_x(idx, ast.marks.items.len);
                    var found = false;
                    for (sp.graph.waypoints.items) |wp| {
                        if (std.mem.eql(u8, wp.name, mname)) {
                            found = true;
                            prev_wp = wp.id;
                            break;
                        }
                    }
                    if (!found) {
                        const wp_id = try sp.graph.add_waypoint(sent, wx, 0, mname);
                        if (prev_wp) |p| {
                            sp.graph.connect(p, wp_id, null) catch {};
                        }
                        prev_wp = wp_id;
                    }
                }

                for (ast.props.items, 0..) |pname, idx| {
                    const pent = mut_self.world.lookup_entity(pname) orelse try mut_self.world.intern_entity(pname);
                    const px: i32 = 10 + stage_x(idx, ast.props.items.len);
                    sp.add_hotspot(pent, sent, .{ .x = px, .y = -6 }, 10, pname, pname) catch {};
                }
            }
        }

        for (ast.societies.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.societies.append(try mut_self.compile_society(decl));
        }
        for (ast.duels.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.duels.append(try mut_self.compile_duel(decl));
        }
        for (ast.degradations.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.degradations.append(try mut_self.compile_degradation(decl));
        }
        for (ast.grids.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.grids.append(try mut_self.compile_grid(decl));
        }
        for (ast.agendas.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.agendas.append(try mut_self.compile_agenda(decl));
        }
        try agency_mod.validate_all(mut_self.agendas.items);
        for (ast.goals.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.goals.append(try mut_self.compile_goal(decl, ast.scene_defs.items));
        }
        try hint_mod.validate_all(mut_self.goals.items);
        for (ast.spellbooks.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.spellbooks.append(try mut_self.compile_spellbook(decl));
        }
        try spell_mod.validate_all(mut_self.spellbooks.items);
        for (ast.decisions.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.decisions.append(try mut_self.compile_decision(decl));
        }
        try decision_mod.validate_all(mut_self.decisions.items);
        for (ast.red_lines.items) |decl| {
            mut_self.error_context = decl.actor;
            const options = try mut_self.allocator.alloc(EntityId, decl.options.len);
            errdefer mut_self.allocator.free(options);
            for (decl.options, 0..) |name, i| options[i] = try mut_self.intern_entity_checked(name);
            mut_self.red_lines.append(.{ .red_lines = .{
                .actor = try mut_self.intern_entity_checked(decl.actor),
                .options = options,
            } }) catch |err| {
                return err;
            };
            // Validating each prefix points the diagnostic at the declaration that broke it:
            // every check only gets stricter as red lines are added.
            decision_mod.validate_red_lines(mut_self.decisions.items, mut_self.red_lines.items) catch return error.InvalidRedLine;
        }
        for (ast.commands.items) |decl| {
            mut_self.error_context = decl.text;
            try mut_self.commands.append(try mut_self.compile_command(decl));
        }
        for (ast.aliases.items) |decl| {
            mut_self.error_context = decl.entity;
            try mut_self.aliases.append(try mut_self.compile_alias(decl));
        }
        for (ast.fm_patches.items) |decl| {
            var owned = try mml.FmPatchDecl.dupe(mut_self.allocator, decl);
            mut_self.fm_patches.append(owned) catch |err| {
                owned.deinit_owned(mut_self.allocator);
                return err;
            };
        }
        for (ast.sid_patches.items) |decl| {
            var owned = try mml.SidPatchDecl.dupe(mut_self.allocator, decl);
            mut_self.sid_patches.append(owned) catch |err| {
                owned.deinit_owned(mut_self.allocator);
                return err;
            };
        }
        for (ast.scores.items) |decl| {
            try mut_self.check_thing_name(decl.name);
            mut_self.error_context = decl.name;
            try mut_self.check_case_twin(decl.name);
            var owned = try mml.ScoreDecl.dupe(mut_self.allocator, decl);
            // The parser checked the marks; a failure here is out of memory.
            var diag = mml.Diagnostic{};
            var part: usize = 0;
            owned.clock = owned.build_clock(mut_self.allocator, &diag, &part) catch |err| {
                owned.deinit_owned(mut_self.allocator);
                return switch (err) {
                    error.OutOfMemory => error.OutOfMemory,
                    error.InvalidScore => error.InvalidScoreConfig,
                };
            };
            mut_self.scores.append(owned) catch |err| {
                owned.deinit_owned(mut_self.allocator);
                return err;
            };
        }

        // 2. Intern declared relations
        mut_self.script_relations = ast.relations.items;
        for (ast.relations.items) |rel| {
            try mut_self.check_relation_name(rel.name);
            try mut_self.check_thing_name(rel.name);
            try mut_self.check_case_twin(rel.name);
            mut_self.error_context = rel.name;
            const declared = if (std.mem.eql(u8, rel.name, LOOKS_RELATION))
                try mut_self.world.intern_relation_kind(rel.name, .property, .entity)
            else
                try mut_self.world.intern_relation(
                    rel.name,
                    if (rel.is_property) .property else .set,
                );
            // A range (P74-06, D-357) makes a number property whose every write clamps. A
            // second declaration with another range is refused, as a second axis range is.
            if (rel.range) |range| {
                try mut_self.world.declare_object_kind(declared, .number);
                mut_self.world.range_relation(declared, range.min, range.max) catch return error.InvalidValueBound;
            }
            if (rel.kept) try mut_self.world.keep_relation(declared);
            // A name a later engine release adopted stays the script's own (D-180).
            if (reserved_mod.newer_than_language(mut_self.engine_relations, rel.name)) |entry| {
                mut_self.world.claim_relation(declared);
                const message = try std.fmt.allocPrint(mut_self.allocator, "BeSpoke {d}.{d} also uses '{s}'; this game keeps its own, and the engine's '{s}' is off for it", .{ entry.since.major, entry.since.minor, rel.name, rel.name });
                try mut_self.warnings.append(mut_self.allocator, .{ .context = rel.name, .message = message });
            }
        }
        // Kept relations live in a named store (P74-09, D-360), and the opening cannot write
        // them: a top-level `remember` would run again over the player's kept facts each time
        // a run starts. Reset Data is `forget` lines in a handler.
        if (ast.profile == null) for (ast.relations.items) |rel| if (rel.kept) {
            mut_self.error_context = rel.name;
            return error.KeptNeedsProfile;
        };
        for (ast.initial_stmts.items) |stmt| switch (stmt) {
            .remember => |rem| if (mut_self.world.is_kept_name(rem.relation)) {
                mut_self.error_context = rem.relation;
                return error.KeptInOpening;
            },
            else => {},
        };
        // Axes are interned before any statement, so a `remember` on one meets a bounded
        // property wherever it appears (P45-01, D-144). An axis may not reuse a declared
        // relation's name: the two declarations would disagree on what the value slot means.
        for (ast.axes.items) |decl| {
            try mut_self.check_relation_name(decl.name);
            try mut_self.check_thing_name(decl.name);
            try mut_self.check_case_twin(decl.name);
            for (decl.poles) |pole| {
                try mut_self.check_thing_name(pole);
                try mut_self.check_case_twin(pole);
            }
            mut_self.error_context = decl.name;
            for (ast.relations.items) |rel| {
                if (std.mem.eql(u8, rel.name, decl.name)) return error.InvalidAxis;
            }
            var axis = try value_mod.declare(mut_self.world, decl.name, decl.poles);
            if (decl.drift_step) |step| axis.drift_step = step;
            try mut_self.axes.append(axis);
        }
        value_mod.validate_all(mut_self.world, mut_self.axes.items) catch return error.InvalidAxis;
        // Dilemmas weigh declared axes, so they compile once the axes are bounded (P45-03).
        for (ast.dilemmas.items) |decl| {
            mut_self.error_context = decl.name;
            try mut_self.dilemmas.append(try mut_self.compile_dilemma(decl));
            dilemma_mod.validate_all(mut_self.world, mut_self.dilemmas.items, mut_self.decisions.items, mut_self.red_lines.items) catch return error.InvalidDilemma;
        }
        if (ast.paths.items.len > 0) {
            _ = try mut_self.world.intern_relation("PathActive", .property);
        }
        // Music relations (P28-03, D-062): interned before any statement so `PlayingScore` is a
        // property (one score at a time) even where a rule mentions it first.
        if (ast.scores.items.len > 0) {
            _ = try mut_self.world.intern_relation_kind(mml.PLAYING_RELATION, .property, .entity);
            _ = try mut_self.world.intern_relation_kind(mml.SCENE_RELATION, .set, .entity);
            _ = try mut_self.world.intern_entity(mml.MUSIC_ENTITY);
            // A score with marks: its marks are things a `MusicAt` handler names, and the
            // clock's facts have their relations from the start (P63-02, D-300).
            for (mut_self.scores.items) |score| {
                if (!score.clock.has_marks()) continue;
                _ = try music_clock.relations(mut_self.world);
                for (score.clock.marks) |m| _ = try mut_self.intern_entity_checked(m);
            }
            // Jumps (P63-03, D-302): marks to indexes, the guard's fact to world ids. A one-place
            // fact matches whatever it stores; a two-place fact its object or value.
            for (ast.scores.items, mut_self.scores.items) |decl, *score| {
                if (decl.jumps.len == 0) continue;
                mut_self.error_context = decl.name;
                _ = try mut_self.world.intern_relation_kind(music_clock.ARMED_RELATION, .property, .number);
                const jumps = try mut_self.allocator.alloc(mml.ClockJump, decl.jumps.len);
                score.clock.jumps = jumps;
                for (decl.jumps, jumps) |j, *out| {
                    const from = score.clock.mark_index(j.from) orelse return error.InvalidScoreConfig;
                    // A jump into another score names its mark there (P63-05, D-304).
                    var into: ?u16 = null;
                    var into_clock = &score.clock;
                    if (j.score) |name| {
                        const k = for (mut_self.scores.items, 0..) |other, k| {
                            if (std.mem.eql(u8, other.name, name)) break k;
                        } else return error.InvalidScoreConfig;
                        into = @intCast(k);
                        into_clock = &mut_self.scores.items[k].clock;
                    }
                    const to = into_clock.mark_index(j.to) orelse return error.InvalidScoreConfig;
                    const rel = try mut_self.resolve_relation(j.relation);
                    if (j.args.len > 1) try mut_self.note_object_kind(j.relation, j.args[1]);
                    out.* = .{
                        .from = @intCast(from),
                        .to = @intCast(to),
                        .score = into,
                        .negated = j.negated,
                        .subject = (try mut_self.intern_entity_checked(j.args[0])).to_int(),
                        .relation = rel.to_int(),
                        .object = if (j.args.len > 1) try mut_self.fact_value(j.relation, j.args[1]) else null,
                    };
                }
            }
            // Fade lines (P63-06, D-305): each guard's fact to world ids, as a jump's.
            for (ast.scores.items, mut_self.scores.items) |decl, *score| {
                if (decl.fades.len == 0) continue;
                mut_self.error_context = decl.name;
                const fades = try mut_self.allocator.alloc(mml.ClockFade, decl.fades.len);
                score.clock.fades = fades;
                for (decl.fades, fades) |f, *out| {
                    const rel = try mut_self.resolve_relation(f.relation);
                    if (f.args.len > 1) try mut_self.note_object_kind(f.relation, f.args[1]);
                    out.* = .{
                        .param = f.param,
                        .target = f.target,
                        .beats = f.beats,
                        .negated = f.negated,
                        .subject = (try mut_self.intern_entity_checked(f.args[0])).to_int(),
                        .relation = rel.to_int(),
                        .object = if (f.args.len > 1) try mut_self.fact_value(f.relation, f.args[1]) else null,
                    };
                }
            }
            // Layers (P63-04, D-303): each guarded part's fact to world ids, as a jump's.
            for (ast.scores.items, mut_self.scores.items) |decl, *score| {
                for (decl.layers, &score.clock.layers) |maybe, *out| {
                    const l = maybe orelse continue;
                    mut_self.error_context = decl.name;
                    _ = try mut_self.world.intern_relation_kind(music_clock.LAYERS_RELATION, .property, .number);
                    const rel = try mut_self.resolve_relation(l.relation);
                    if (l.args.len > 1) try mut_self.note_object_kind(l.relation, l.args[1]);
                    out.* = .{
                        .negated = l.negated,
                        .subject = (try mut_self.intern_entity_checked(l.args[0])).to_int(),
                        .relation = rel.to_int(),
                        .object = if (l.args.len > 1) try mut_self.fact_value(l.relation, l.args[1]) else null,
                        .fade = l.fade,
                    };
                }
            }
        }

        // 2b. Build the draft note table; a declared reverse becomes its own entry (D-029)
        var drafts = std.array_list.Managed(CompiledDraft).init(mut_self.allocator);
        errdefer drafts.deinit();
        for (ast.drafts.items) |d| {
            mut_self.error_context = d.name;
            const ent = try mut_self.intern_entity_checked(d.name);
            const inv: ?EntityId = if (d.reverse_name) |rn| try mut_self.intern_entity_checked(rn) else null;
            if (d.is_random) {
                try drafts.append(.{
                    .entity = ent,
                    .notes = .{ .C, .C, .C, .C },
                    .inverse = inv,
                    .kind = .random,
                    .rule = d.rule,
                });
                if (inv) |ie| {
                    try drafts.append(.{
                        .entity = ie,
                        .notes = .{ .C, .C, .C, .C },
                        .inverse = ent,
                        .kind = .random_reverse,
                    });
                }
            } else {
                try drafts.append(.{ .entity = ent, .notes = d.notes, .inverse = inv });
                if (inv) |ie| {
                    try drafts.append(.{ .entity = ie, .notes = draft_mod.reversed(d.notes), .inverse = ent });
                }
            }
        }

        // 3. Compile initial declarative statements
        var initial_entry: ?usize = null;
        var scene_bindings: usize = 0;
        for (ast.scores.items) |decl| scene_bindings += decl.scenes.len;
        if (ast.initial_stmts.items.len > 0 or scene_bindings > 0) {
            mut_self.error_context = "";
            initial_entry = mut_self.chunk.count();
            // Scene defaults are World facts, seeded before the script's own statements, so the
            // display can pick a scene's score from World alone and saves carry the binding.
            for (ast.scores.items) |decl| {
                const score_entity = try mut_self.intern_entity_checked(decl.name);
                const scene_rel = try mut_self.world.intern_relation_kind(mml.SCENE_RELATION, .set, .entity);
                for (decl.scenes) |scene| {
                    try mut_self.chunk.emit_push_entity(try mut_self.intern_entity_checked(scene));
                    try mut_self.chunk.emit_push_relation(scene_rel);
                    try mut_self.chunk.emit_push_const(score_entity.to_int());
                    try mut_self.chunk.emit_remember(0);
                }
            }
            for (ast.initial_stmts.items) |stmt| {
                try mut_self.compile_stmt(stmt);
            }
            _ = try mut_self.chunk.emit_op(.halt);
        }

        // 4. Compile routines
        for (ast.routines.items) |routine| {
            mut_self.error_context = routine.name;
            const entry_pc = mut_self.chunk.count();
            try mut_self.register_routine(routine, entry_pc);

            for (routine.body) |stmt| {
                try mut_self.compile_stmt(stmt);
            }
            _ = try mut_self.chunk.emit_op(.halt);
        }

        // 4b. Compile path initializers and guarded path routines (P24-01). The initializer runs
        // after PathActive is asserted; a path routine checks that fact before its first body
        // instruction, so spawning an inactive route halts without touching the world.
        if (ast.paths.items.len > 0) {
            const path_active = try mut_self.world.intern_relation("PathActive", .property);
            for (ast.paths.items) |path| {
                try mut_self.check_relation_name(path.name);
                mut_self.error_context = path.name;
                const path_entity = try mut_self.world.intern_entity(path.name);
                const init_key = try std.fmt.allocPrint(mut_self.allocator, "{s}{s}", .{ PATH_ROUTINE_PREFIX, path.name });
                if (mut_self.routine_entries.contains(init_key)) return error.DuplicateRoutineName;
                try mut_self.allocated_cue_keys.append(init_key);
                try mut_self.routine_entries.put(init_key, mut_self.chunk.count());
                try mut_self.routine_entities.put(init_key, path.name);

                for (path.facts) |stmt| {
                    try mut_self.compile_stmt(stmt);
                }
                _ = try mut_self.chunk.emit_op(.halt);

                for (path.routines) |routine| {
                    mut_self.error_context = routine.name;
                    try mut_self.register_routine(routine, mut_self.chunk.count());

                    const guard_pc = try mut_self.emit_path_guard(path_entity, path_active);
                    for (routine.body) |stmt| {
                        try mut_self.compile_stmt(stmt);
                    }
                    const halt_pc = mut_self.chunk.count();
                    _ = try mut_self.chunk.emit_op(.halt);
                    try mut_self.patch_jump(guard_pc, halt_pc);
                }
            }
        }

        // 5. Compile when rules into reactive simulation rules (P8-02, D-010)
        for (ast.when_rules.items) |rule| {
            mut_self.error_context = "";
            var var_map = std.StringHashMap(u8).init(mut_self.allocator);
            defer var_map.deinit();
            var next_var: u8 = 0;

            var clauses = std.array_list.Managed(world_mod.PatternClause).init(mut_self.allocator);
            errdefer clauses.deinit();
            // Branch by branch, positive facts first, then negated ones, as in a cue guard
            // (D-271, D-349).
            const triggers = try mut_self.order_patterns(rule.trigger_patterns);
            defer mut_self.allocator.free(triggers);
            var branch_bound = std.array_list.Managed(std.StringHashMap(void)).init(mut_self.allocator);
            defer {
                for (branch_bound.items) |*m| m.deinit();
                branch_bound.deinit();
            }
            var branch_count: usize = 0;
            for (rule.trigger_patterns) |p| branch_count = @max(branch_count, @as(usize, p.group) + 1);
            for (0..branch_count) |_| try branch_bound.append(std.StringHashMap(void).init(mut_self.allocator));
            for (triggers) |pat| {
                mut_self.error_context = pat.relation;
                if (pat.negated) try mut_self.check_negated_args(pat, &branch_bound.items[pat.group]) else try note_bound(pat, &branch_bound.items[pat.group]);
                const rel = try mut_self.resolve_relation(pat.relation);
                if (rule.edge == .on_arrive) {
                    // An arrival trigger names an actor and a mark, not a fact: the object is
                    // the mark's waypoint id, matched against the motor agent (D-036).
                    const actor = try mut_self.resolve_entity(pat.args[0]);
                    const mark = mut_self.find_waypoint(pat.args[1]) orelse return error.UnknownArrivalMark;
                    try clauses.append(.{
                        .relation = rel,
                        .subject = .{ .constant = actor.to_int() },
                        .object = .{ .constant = mark },
                    });
                    continue;
                }
                const subj = try mut_self.resolve_pattern_term(pat.args[0], &var_map, &next_var);
                const obj = if (pat.args.len > 1)
                    try mut_self.resolve_object_term(pat.relation, pat.args[1], &var_map, &next_var)
                else
                    world_mod.PatternTerm{ .wildcard = {} };

                try clauses.append(.{
                    .relation = rel,
                    .subject = subj,
                    .object = obj,
                    .negated = pat.negated,
                    .group = pat.group,
                });
            }
            {
                // A variable one `or` branch leaves unbound cannot be read in the body (D-349).
                const lopsided = try mut_self.one_sided_names(&var_map, branch_bound.items);
                defer mut_self.allocator.free(lopsided);
                for (lopsided) |name| for (rule.body) |stmt| {
                    if (mentions(stmt, name)) {
                        mut_self.error_context = name;
                        return error.OrBranchVariable;
                    }
                };
            }

            // Determine target entity, priority, and compile handler body
            var target_entity: EntityId = .none;
            var priority: u16 = 50;

            for (clauses.items) |c| {
                if (mut_self.world.get_relation_meta(c.relation)) |meta| {
                    if (std.mem.indexOf(u8, meta.name, "Alert") != null or
                        std.mem.indexOf(u8, meta.name, "Theft") != null)
                    {
                        priority = 100;
                    }
                }
            }

            const entry_pc = mut_self.chunk.count();
            try mut_self.when_rule_entries.append(entry_pc);

            // A `when` body reads its bound row when rising, expiring, or `each` (D-170, D-324):
            // each trigger variable sits at its guard slot above the three unused argument
            // places, as in a cue handler (D-161). `owner_slot` stays for `when each` only; a
            // falling one-shot rule has no active row to bind, so its variables stay refused.
            var each_locals = std.StringHashMap(u8).init(mut_self.allocator);
            defer each_locals.deinit();
            var each_entity_locals = std.StringHashMap(void).init(mut_self.allocator);
            defer each_entity_locals.deinit();
            var owner_slot: ?u8 = null;
            if (rule.each or rule.edge == .rising or rule.edge == .on_expire) {
                var it = var_map.iterator();
                while (it.next()) |entry| try each_locals.put(entry.key_ptr.*, CUE_BINDING_BASE + entry.value_ptr.*);
                for (rule.trigger_patterns) |pat| {
                    if (is_variable_name(pat.args[0]) or pat.args[0][0] == '?') {
                        try each_entity_locals.put(pat.args[0], {});
                    }
                }
                if (rule.each and clauses.items.len > 0) switch (clauses.items[0].subject) {
                    .variable => |slot| owner_slot = slot,
                    else => {},
                };
                var reads = false;
                var names = each_locals.keyIterator();
                while (names.next()) |name| {
                    for (rule.body) |stmt| {
                        if (mentions(stmt, name.*)) reads = true;
                    }
                }
                if (reads) {
                    _ = try mut_self.chunk.emit_op(.bind_cue_args);
                    mut_self.locals = &each_locals;
                    mut_self.entity_locals = &each_entity_locals;
                    mut_self.binding_patterns = rule.trigger_patterns;
                }
            } else {
                mut_self.when_patterns = rule.trigger_patterns;
            }
            defer mut_self.when_patterns = null;
            defer mut_self.locals = null;
            defer mut_self.entity_locals = null;
            defer mut_self.binding_patterns = &.{};
            // A rule body that reads its row starts with its own locals; one that does not runs
            // on whatever stack its target fiber had (D-369).
            mut_self.stack_known = mut_self.locals != null;
            defer mut_self.stack_known = true;
            if (rule.body.len > 0 and rule.body[0] == .interrupt_with) {
                const iw = rule.body[0].interrupt_with;
                target_entity = try mut_self.resolve_entity(iw.entity);
                // The named target runs the body, whatever the row's first subject is.
                owner_slot = null;
                for (iw.body) |s| {
                    try mut_self.compile_stmt(s);
                }
            } else {
                if (clauses.items.len > 0) {
                    // With `or`, the body belongs to an entity only when every branch starts
                    // with that same one (D-349).
                    switch (clauses.items[0].subject) {
                        .constant => |c| {
                            target_entity = EntityId.from_int(c);
                            for (clauses.items[1..], 1..) |cl, at| {
                                if (cl.group == clauses.items[at - 1].group) continue;
                                const same = switch (cl.subject) {
                                    .constant => |other| other == c,
                                    else => false,
                                };
                                if (!same) target_entity = .none;
                            }
                        },
                        else => {},
                    }
                }
                for (rule.body) |s| {
                    try mut_self.compile_stmt(s);
                }
            }
            _ = try mut_self.chunk.emit_op(.resume_routine);

            const owned_clauses = try clauses.toOwnedSlice();
            errdefer mut_self.allocator.free(owned_clauses);
            try mut_self.reactive_rules.append(.{
                .clauses = owned_clauses,
                .target_entity = target_entity,
                .priority = priority,
                .handler_pc = entry_pc,
                .edge = rule.edge,
                .each = rule.each,
                .owner_slot = owner_slot,
            });
        }

        // 6. Compile cue handlers (P11-01, P11-02, D-013)
        // Where each compiled handler came from, so a repeated signature can name the
        // handler that already covers it (D-160).
        var handler_sources = std.AutoHashMap(usize, parser_mod.CueHandler).init(mut_self.allocator);
        defer handler_sources.deinit();
        for (ast.cue_handlers.items) |cue| {
            try mut_self.check_thing_name(cue.cue_name);
            mut_self.error_context = cue.cue_name;
            try mut_self.check_case_twin(cue.cue_name);
            for (cue.params) |param| {
                if (param.len > 0 and param[0] != '?' and param[0] != '_' and !is_variable_name(param)) {
                    try mut_self.check_case_twin(param);
                }
            }
            if (cue.params.len > MAX_CUE_PARAMS) {
                mut_self.error_context = cue.params[MAX_CUE_PARAMS];
                return error.TooManyCueParameters;
            }
            const entry_pc = mut_self.chunk.count();

            // One key per declared signature. Parameters declared as variables are stored as
            // `*`; there is no key for the bare cue name, so an unmatched cue finds nothing
            // (D-037).
            if (cue.params.len == 1) {
                const sig = try std.fmt.allocPrint(mut_self.allocator, "{s}:{s}", .{ cue.cue_name, cue_param_key(cue.params[0]) });
                try mut_self.register_cue_handler(&handler_sources, sig, cue, entry_pc);
            } else if (cue.params.len == 2) {
                const sig = try std.fmt.allocPrint(mut_self.allocator, "{s}:{s}:{s}", .{ cue.cue_name, cue_param_key(cue.params[0]), cue_param_key(cue.params[1]) });
                try mut_self.register_cue_handler(&handler_sources, sig, cue, entry_pc);
            } else if (cue.params.len == 3) {
                const k0 = cue_param_key(cue.params[0]);
                const k1 = cue_param_key(cue.params[1]);
                const k2 = cue_param_key(cue.params[2]);
                if (!std.mem.eql(u8, cue.cue_name, draft_mod.WEAVE_CUE) and !std.mem.eql(u8, k1, k2)) {
                    const partner = try std.fmt.allocPrint(mut_self.allocator, "{s}:{s}:{s}:{s}", .{ cue.cue_name, k0, k2, k1 });
                    defer mut_self.allocator.free(partner);
                    if (mut_self.has_unguarded_cue(&handler_sources, partner)) |earlier| {
                        mut_self.error_related = earlier.cue_name;
                        return error.UnreachableCueHandler;
                    }
                }
                // Uses:Actor:ItemA:ItemB; lookup also tries the two items swapped (D-013).
                const sig = try std.fmt.allocPrint(mut_self.allocator, "{s}:{s}:{s}:{s}", .{ cue.cue_name, k0, k1, k2 });
                try mut_self.register_cue_handler(&handler_sources, sig, cue, entry_pc);
            }

            // What the body may read (D-161): each variable parameter by its position, then
            // each variable only the guard binds, by its guard slot above the arguments.
            var locals = std.StringHashMap(u8).init(mut_self.allocator);
            defer locals.deinit();
            for (cue.params, 0..) |param, i| {
                if (i >= MAX_CUE_PARAMS) break;
                if (is_variable_name(param) and !locals.contains(param)) try locals.put(param, @intCast(i));
            }
            if (cue.where_patterns.len > 0) {
                try mut_self.cue_guards.append(mut_self.allocator, try mut_self.compile_cue_guard(cue, entry_pc, &locals));
            }

            // Only a body that mentions a local starts with `bind_cue_args`, so every other
            // handler compiles to the bytes it always did.
            var reads_locals = false;
            var names = locals.keyIterator();
            while (names.next()) |name| {
                for (cue.body) |stmt| {
                    if (mentions(stmt, name.*)) reads_locals = true;
                }
            }
            if (reads_locals) _ = try mut_self.chunk.emit_op(.bind_cue_args);
            mut_self.locals = if (reads_locals) &locals else null;
            defer mut_self.locals = null;
            mut_self.binding_patterns = cue.where_patterns;
            defer mut_self.binding_patterns = &.{};
            for (cue.body) |stmt| {
                try mut_self.compile_stmt(stmt);
            }
            _ = try mut_self.chunk.emit_op(.halt);
        }

        // What players read: display names and the game's phrases (P48-09, D-179). Program data
        // on the World, like value bounds; the package carries it.
        for (ast.display_names.items) |decl| {
            mut_self.error_context = decl.entity;
            try mut_self.check_case_twin(decl.entity);
            // A name for something the script never mentions is a typo, not a new thing.
            const entity = mut_self.world.lookup_entity(decl.entity) orelse return error.NameForUnknownThing;
            try mut_self.world.set_display_name(entity, decl.text);
        }
        for (ast.phrases.items) |decl| {
            const text = try text_limits.authored(mut_self.allocator, decl.text);
            defer mut_self.allocator.free(text);
            try mut_self.world.set_phrase(decl.key, text);
        }

        try mut_self.settle_number_placeholders();
        if (ast.status) |decl| try mut_self.check_status(decl.text.?);
        for (ast.scene_defs.items) |scene| if (scene.status) |decl| if (decl.text) |text| try mut_self.check_status(text);
        for (mut_self.look_uses.items) |name| {
            const known = for (ast.art.looks) |look| {
                if (std.mem.eql(u8, look.name, name)) break true;
            } else false;
            if (!known) {
                var hints = Suggestions{};
                for (ast.art.looks) |look| hints.consider(name, look.name);
                mut_self.error_context = name;
                mut_self.error_suggestion = hints.result();
                return error.UnknownLook;
            }
        }
        if (ast.art.images.len > 0 or ast.art.looks.len > 0) {
            for (mut_self.portrait_uses.items) |name| {
                const known_look = for (ast.art.looks) |look| {
                    if (std.mem.eql(u8, look.name, name)) break true;
                } else false;
                const known_img = for (ast.art.images) |img| {
                    if (std.mem.eql(u8, img.name, name)) break true;
                } else false;
                if (!known_look and !known_img) {
                    var hints = Suggestions{};
                    for (ast.art.looks) |look| hints.consider(name, look.name);
                    for (ast.art.images) |img| hints.consider(name, img.name);
                    mut_self.error_context = name;
                    mut_self.error_suggestion = hints.result();
                    return error.UnknownLook;
                }
            }
        }

        // A near program also ends at 64 KiB: past it, `compile_source_with` compiles again in
        // far mode, whose ceiling is 1 MiB (D-355).
        if (mut_self.chunk.count() > if (mut_self.far) bytecode_mod.MAX_BYTECODE_LEN else bytecode_mod.MAX_NEAR_BYTECODE_LEN) return error.BytecodeTooLarge;

        try mut_self.warn_unwritten_guards(ast);
        try mut_self.warn_branch_traps(ast);
        try mut_self.warn_names(ast);
        // Art last: nothing after it can fail, so the owned copy never needs an errdefer here
        // (P46-03, D-155). Bindings name their scene or entity by text; interning finds the
        // entity the scene, cast, or props line already made.
        // A prop's LOOK text replaces the name its hotspot was given (D-214); the parser has
        // checked every one names a scene's prop.
        if (mut_self.spatial) |sp| for (ast.look_texts.items) |lt| {
            if (mut_self.world.lookup_entity(lt.entity)) |ent| {
                const text = try text_limits.authored(mut_self.allocator, lt.text);
                defer mut_self.allocator.free(text);
                _ = try sp.set_examine_text(ent, text);
            }
        };
        for (ast.party.items) |who| {
            try mut_self.party.append(mut_self.chunk.allocator, mut_self.world.lookup_entity(who) orelse continue);
        }
        // Without a `player` line, a party's first member starts (D-222).
        const player: EntityId = if (ast.player) |p|
            mut_self.world.lookup_entity(p.entity) orelse .none
        else if (mut_self.party.items.len > 0) mut_self.party.items[0] else .none;
        for (ast.speeds.items) |sd| {
            const actor = mut_self.world.lookup_entity(sd.actor) orelse continue;
            try mut_self.speeds.append(mut_self.allocator, .{ .actor = actor, .speed = sd.speed });
        }
        for (ast.buttons.items) |bd| {
            const a = mut_self.chunk.allocator;
            const cue = try a.dupe(u8, bd.cue);
            errdefer a.free(cue);
            const label = try a.dupe(u8, bd.label);
            errdefer a.free(label);
            try mut_self.buttons.append(a, .{ .cue = cue, .label = label, .key = bd.key, .waits = bd.waits });
        }
        for (ast.verbsets.items) |vsd| {
            const a = mut_self.chunk.allocator;
            const entity = mut_self.world.lookup_entity(vsd.name) orelse try mut_self.intern_entity_checked(vsd.name);
            const name = try a.dupe(u8, vsd.name);
            errdefer a.free(name);
            const verbs = try a.alloc(command_mod.VerbDecl, vsd.verbs.len);
            var initialized: usize = 0;
            errdefer {
                for (verbs[0..initialized]) |*v| v.deinit_owned(a);
                a.free(verbs);
            }
            for (vsd.verbs, 0..) |vd, i| {
                const cue = try a.dupe(u8, vd.cue);
                errdefer a.free(cue);
                const label = try a.dupe(u8, vd.label);
                errdefer a.free(label);
                const word = try a.dupe(u8, vd.word);
                verbs[i] = .{ .cue = cue, .label = label, .word = word, .at_range = vd.at_range };
                initialized += 1;
            }
            try mut_self.verbsets.append(a, .{ .name = name, .entity = entity, .verbs = verbs });
        }
        if (ast.verbsets.items.len > 0 and mut_self.world.lookup_relation(command_mod.VERBS_RELATION) == null) {
            _ = try mut_self.world.intern_relation(command_mod.VERBS_RELATION, .set);
        }
        // The parser has checked every table names a scene's prop and a cue a verb produces.
        for (ast.responses.items) |rd| {
            // A spoken line is a handler the parser added (D-276), not a reply.
            if (rd.speaker.len > 0) continue;
            const a = mut_self.chunk.allocator;
            const entity = mut_self.world.lookup_entity(rd.entity) orelse try mut_self.intern_entity_checked(rd.entity);
            const cue = try a.dupe(u8, rd.cue);
            errdefer a.free(cue);
            const text = try text_limits.authored(a, rd.text);
            errdefer a.free(text);
            try mut_self.responses.append(a, .{ .entity = entity, .cue = cue, .text = text });
        }
        // The parser has checked every region lists scenes and is not one.
        for (ast.regions.items) |rd| {
            const a = mut_self.chunk.allocator;
            const entity = mut_self.world.lookup_entity(rd.name) orelse try mut_self.intern_entity_checked(rd.name);
            const rooms = try a.alloc(EntityId, rd.rooms.len);
            errdefer a.free(rooms);
            for (rd.rooms, rooms) |name, *slot| slot.* = mut_self.world.lookup_entity(name) orelse try mut_self.intern_entity_checked(name);
            try mut_self.regions.append(a, .{ .entity = entity, .rooms = rooms });
        }
        var branches: std.ArrayListUnmanaged(hypervisor_mod.Branch) = .empty;
        for (ast.branches.items) |bd| {
            mut_self.error_line = bd.line;
            mut_self.error_column = 1;
            if (!mut_self.scene_has_mark(bd.scene, bd.mark)) {
                mut_self.error_context = bd.mark;
                return error.UnknownMark;
            }
            var b = hypervisor_mod.Branch{
                .name = try mut_self.resolve_entity(bd.name),
                .receiver = try mut_self.resolve_entity(bd.receiver),
                .keystone = try mut_self.resolve_entity(bd.keystone),
                .scene = try mut_self.resolve_entity(bd.scene),
                .mark = try mut_self.resolve_entity(bd.mark),
                .ticks = bd.ticks,
            };
            for ([_][]const parser_mod.FactPattern{ bd.carry, bd.keep }, 0..) |patterns, which| {
                for (patterns, 0..) |pattern, i| {
                    const relation = mut_self.world.lookup_relation(pattern.relation) orelse try mut_self.world.intern_relation(pattern.relation, .set);
                    var fact = hypervisor_mod.BranchFact{ .relation = @intFromEnum(relation) };
                    const subject = pattern.args[0];
                    if (std.mem.eql(u8, subject, "_")) fact.any_subject = true else fact.subject = (try mut_self.resolve_entity(subject)).to_int();
                    if (pattern.args.len > 1) {
                        const object = pattern.args[1];
                        if (std.mem.eql(u8, object, "_")) fact.any_object = true else fact.object = try mut_self.resolve_entity_or_value(object);
                    } else fact.any_object = which == 1;
                    if (which == 0) b.carry[i] = fact else b.keep[i] = fact;
                }
                if (which == 0) b.carry_len = @intCast(patterns.len) else b.keep_len = @intCast(patterns.len);
            }
            try branches.append(mut_self.chunk.allocator, b);
        }
        var spell_prop: EntityId = .none;
        for (ast.spellbooks.items) |book| if (book.at) |prop| {
            spell_prop = mut_self.world.lookup_entity(prop) orelse try mut_self.intern_entity_checked(prop);
        };
        const art = try mut_self.compile_art(&ast.art);
        // A script that only reads `Faces` still needs the eight direction entities the engine
        // writes (D-281), interned now so a tick never adds one. One that declared its own
        // `Faces` keeps it whole (D-180).
        if (mut_self.world.lookup_relation(facing_mod.FACES_RELATION) != null and reserved_mod.engine_may_use(mut_self.world, facing_mod.FACES_RELATION)) try facing_mod.intern(mut_self.world);
        // Every walk in a room with a floor routes over it (D-287).
        if (mut_self.spatial) |sp| try sp.set_floors(&art);
        var status_lines: std.ArrayListUnmanaged(status_mod.Line) = .empty;
        if (ast.status) |decl| try status_lines.append(mut_self.chunk.allocator, .{ .scene = try mut_self.chunk.allocator.dupe(u8, ""), .text = try mut_self.chunk.allocator.dupe(u8, decl.text.?) });
        for (ast.scene_defs.items) |scene| if (scene.status) |decl| try status_lines.append(mut_self.chunk.allocator, .{
            .scene = try mut_self.chunk.allocator.dupe(u8, scene.name),
            .text = if (decl.text) |t| try mut_self.chunk.allocator.dupe(u8, t) else null,
        });
        var profile_buf: [parser_mod.MAX_PROFILE_KEY]u8 = undefined;
        var profile_len: u8 = 0;
        if (ast.profile) |p| {
            @memcpy(profile_buf[0..p.text.len], p.text);
            profile_len = @intCast(p.text.len);
        }
        return CompiledProgram{
            .player = player,
            .player_unseen = player != .none and if (ast.player) |p| std.mem.eql(u8, p.text, "unseen") else false,
            .spell_prop = spell_prop,
            .branches = branches,
            .speeds = mut_self.speeds,
            .buttons = mut_self.buttons,
            .verbsets = mut_self.verbsets,
            .responses = mut_self.responses,
            .regions = mut_self.regions,
            .party = mut_self.party,
            .chunk = mut_self.chunk,
            .routine_entries = mut_self.routine_entries,
            .routine_entities = mut_self.routine_entities,
            .when_rule_entries = mut_self.when_rule_entries,
            .cue_handler_entries = mut_self.cue_handler_entries,
            .allocated_cue_keys = mut_self.allocated_cue_keys,
            .allocated_routine_names = mut_self.allocated_routine_names,
            .reactive_rules = mut_self.reactive_rules,
            .initial_entry = initial_entry,
            .drafts = drafts,
            .societies = mut_self.societies,
            .duels = mut_self.duels,
            .degradations = mut_self.degradations,
            .grids = mut_self.grids,
            .agendas = mut_self.agendas,
            .goals = mut_self.goals,
            .spellbooks = mut_self.spellbooks,
            .decisions = mut_self.decisions,
            .axes = mut_self.axes,
            .red_lines = mut_self.red_lines,
            .dilemmas = mut_self.dilemmas,
            .commands = mut_self.commands,
            .aliases = mut_self.aliases,
            .scores = mut_self.scores,
            .fm_patches = mut_self.fm_patches,
            .sid_patches = mut_self.sid_patches,
            .cast = mut_self.cast,
            .cue_guards = mut_self.cue_guards,
            .cue_handler_chain = mut_self.cue_handler_chain,
            .save_version = ast.save_version orelse 1,
            .rewinds_reroll = ast.rewinds_reroll,
            .turn_clock = ast.turn_clock orelse false,
            .speech = ast.speech orelse .log,
            .cards_centred = ast.cards_centred orelse false,
            .log_fades = ast.log_fades orelse ((ast.speech orelse .log) == .log),
            .title = if (ast.title) |t| try mut_self.chunk.allocator.dupe(u8, t) else null,
            .status_lines = status_lines,
            .profile_key_buf = profile_buf,
            .profile_key_len = profile_len,
            .fingerprint = fold_exits(program_fingerprint(mut_self.chunk.code.items, mut_self.world), mut_self.exits.items),
            .exits = mut_self.exits,
            .art = art,
        };
    }

    /// Relations the engine reads or writes itself, so a script may test one it never writes
    /// (P73-04): the author-facing table (D-180), the world model's (D-057), the hand's, and the
    /// art's and party's. A test keeps this in step with the modules' constants.
    pub fn engine_relation(name: []const u8) bool {
        for (reserved_mod.AUTHOR_FACING) |entry| if (std.mem.eql(u8, entry.name, name)) return true;
        for (command_mod.HOLD_RELATIONS) |r| if (std.mem.eql(u8, r, name)) return true;
        const others = [_][]const u8{
            command_mod.CLOSED_RELATION,       command_mod.CONTAINS_RELATION,    command_mod.DARK_RELATION,
            command_mod.HUD_HIDDEN_RELATION,   command_mod.LIGHT_SOURCE_RELATION, command_mod.LIT_RELATION,
            command_mod.LOCATION_RELATION,     command_mod.LOCKED_RELATION,      command_mod.ON_RELATION,
            command_mod.OPENABLE_RELATION,     command_mod.SUPPORTER_RELATION,   command_mod.SUPPORTS_RELATION,
            command_mod.SWITCHABLE_RELATION,   command_mod.TRANSPARENT_RELATION, command_mod.USABLE_RELATION,
            command_mod.VERBS_RELATION,        command_mod.VISIBLE_FROM_RELATION, command_mod.WEARABLE_RELATION,
            command_mod.WORN_RELATION,         image_mod.SHADED_RELATION,        image_mod.PALETTE_RELATION,
            walk_area_mod.AREA_SHUT_RELATION,  parser_mod.ARRIVES_RELATION,      "InParty",
        };
        for (others) |r| if (std.mem.eql(u8, r, name)) return true;
        return false;
    }

    /// Warns about a name that does nothing (P73-04). D-111 keeps implicit names legal, so these
    /// warn and never refuse. Two kinds always warn, being wrong whatever was meant: a relation a
    /// condition reads that neither the script nor the engine writes, and a walk to a name no
    /// scene has as a mark. Two warn only beside a name one edit away, because an unknown one may
    /// be meant: an undeclared thing (an off-stage speaker is one), and a handler for a cue
    /// nothing in the script fires (the engine fires cues of its own from many places).
    fn warn_names(self: *Codegen, ast: *const parser_mod.AST) !void {
        // Relations read and never written. A society or degradation writes relations its
        // declaration names at run time, so `written_relations` gives up on those scripts.
        if (try written_relations(self.allocator, ast)) |w| {
            var written = w;
            defer written.deinit();
            var reads = self.relation_reads.map.iterator();
            reads: while (reads.next()) |kv| {
                const name = kv.key_ptr.*;
                if (written.contains(name) or self.relation_writes.contains(name) or engine_relation(name)) continue;
                for (ast.relations.items) |r| if (std.mem.eql(u8, r.name, name)) continue :reads;
                var hints = Suggestions{};
                for (ast.relations.items) |r| hints.consider(name, r.name);
                var it = self.relation_writes.map.iterator();
                while (it.next()) |o| hints.consider(name, o.key_ptr.*);
                try self.warn_name(kv.value_ptr.first, hints.result(), &.{ "nothing in the script or the engine writes '", name, "', so this condition never changes" });
            }
        }

        // Walks to a name that is no mark.
        var marks = self.unknown_marks.map.iterator();
        while (marks.next()) |kv| {
            var hints = Suggestions{};
            if (self.spatial) |sp| for (sp.graph.waypoints.items) |wp| hints.consider(kv.key_ptr.*, wp.name);
            try self.warn_name(kv.value_ptr.first, hints.result(), &.{ "no scene has a mark '", kv.key_ptr.*, "', so this walk goes to the first mark" });
        }

        // Undeclared things one edit from a declared one.
        var declared = std.StringHashMap(void).init(self.allocator);
        defer declared.deinit();
        for ([_][]const []const u8{ ast.entities.items, ast.cast.items, ast.props.items, ast.marks.items, ast.scenes.items, ast.party.items }) |names| {
            for (names) |n| try declared.put(n, {});
        }
        for (self.scene_defs) |sc| {
            try declared.put(sc.name, {});
            for ([_][]const []const u8{ sc.cast.items, sc.props.items, sc.marks.items }) |names| for (names) |n| try declared.put(n, {});
        }
        var things = self.thing_uses.map.iterator();
        while (things.next()) |kv| {
            const name = kv.key_ptr.*;
            if (kv.value_ptr.many or declared.contains(name) or self.unknown_marks.contains(name) or std.mem.eql(u8, name, STAGE_ENTITY)) continue;
            var hints = Suggestions{};
            var it = declared.keyIterator();
            while (it.next()) |d| hints.consider(name, d.*);
            const near = hints.result() orelse continue;
            try self.warn_name(kv.value_ptr.first, near, &.{ "'", name, "' is declared nowhere and used only here" });
        }

        // `when X forgets Y` answers only expiry (D-012), so with no timed `remember` of Y it
        // never runs; an author who meant `forget` gets the form that answers it (D-340).
        for (ast.when_rules.items) |rule| {
            if (rule.edge != .on_expire or rule.trigger_patterns.len == 0) continue;
            const pat = rule.trigger_patterns[0];
            if (self.timed_writes.contains(pat.relation) or engine_relation(pat.relation)) continue;
            // The parser stores `X forgets Y` as `Y(X, _)`; a state written with one argument
            // reads as `Y(X)`, and only such a state has a `stops being` form.
            const state = if (self.relation_writes.map.get(pat.relation)) |use| use.arity == 1 else false;
            const rest = if (pat.args.len > 1 and !state) [_][]const u8{ ", ", pat.args[1] } else [_][]const u8{ "", "" };
            const never = ") for a time, so it never expires and this rule never runs; a 'forget' does not run it, ";
            if (state and !is_variable_name(pat.args[0])) {
                try self.warn_name(pat.relation, null, &.{ "nothing remembers ", pat.relation, "(", pat.args[0], never, "and 'when ", pat.args[0], " stops being ", pat.relation, ":' does" });
            } else {
                try self.warn_name(pat.relation, null, &.{ "nothing remembers ", pat.relation, "(", pat.args[0], rest[0], rest[1], never, "so do that work where the fact is forgotten" });
            }
        }

        // Handlers for a cue nothing fires, one edit from a cue something does.
        handlers: for (ast.cue_handlers.items) |h| {
            const cue = h.cue_name;
            if (self.cues_fired.contains(cue)) continue;
            for (command_mod.DEFAULT_FRAMES) |f| if (std.mem.eql(u8, f.cue, cue)) continue :handlers;
            for (ast.commands.items) |c| if (std.mem.eql(u8, c.cue, cue)) continue :handlers;
            for (ast.buttons.items) |b| if (std.mem.eql(u8, b.cue, cue)) continue :handlers;
            for (ast.verbsets.items) |vs| for (vs.verbs) |v| if (std.mem.eql(u8, v.cue, cue)) continue :handlers;
            var hints = Suggestions{};
            for (command_mod.DEFAULT_FRAMES) |f| hints.consider(cue, f.cue);
            for (ast.commands.items) |c| hints.consider(cue, c.cue);
            for (ast.buttons.items) |b| hints.consider(cue, b.cue);
            for (ast.verbsets.items) |vs| for (vs.verbs) |v| hints.consider(cue, v.cue);
            var fired = self.cues_fired.map.iterator();
            while (fired.next()) |k| hints.consider(cue, k.key_ptr.*);
            const near = hints.result() orelse continue;
            try self.warn_name(cue, near, &.{ "nothing fires '", cue, "', so this handler never runs" });
        }
    }

    /// Adds a `warn_names` warning, ending in "did you mean" when a near name was found.
    /// The message is joined from pieces rather than formatted: each format string would add
    /// its own formatting code to every page that embeds the compiler (D-340).
    fn warn_name(self: *Codegen, context: []const u8, near: ?[]const u8, pieces: []const []const u8) !void {
        const what = try std.mem.concat(self.allocator, u8, pieces);
        defer self.allocator.free(what);
        const message = if (near) |n|
            try std.mem.concat(self.allocator, u8, &.{ what, "; did you mean '", n, "'?" })
        else
            try self.allocator.dupe(u8, what);
        try self.warnings.append(self.allocator, .{ .context = context, .message = message });
    }

    /// Warns about `if P:` directly followed by `if not P:` when the first branch can make P
    /// false (P73-02, D-336), or `if not P:` then `if P:` when it can make P true. Both branches
    /// then run, as in "You shake out the match." followed by "It isn't lit." Pairs whose first
    /// branch leaves P alone are harmless and do not warn.
    fn warn_branch_traps(self: *Codegen, ast: *const parser_mod.AST) !void {
        const Trap = struct {
            fn same(a: parser_mod.FactPattern, b: parser_mod.FactPattern) bool {
                if (!std.mem.eql(u8, a.relation, b.relation) or a.args.len != b.args.len) return false;
                for (a.args, b.args) |x, y| {
                    if (!std.mem.eql(u8, x, "_") and !std.mem.eql(u8, y, "_") and !std.mem.eql(u8, x, y)) return false;
                }
                return true;
            }
            /// True when `stmts`, at any depth, forgets (`forgets`) or remembers the fact.
            fn writes(stmts: []const parser_mod.Stmt, pat: parser_mod.FactPattern, forgets: bool) bool {
                for (stmts) |st| switch (st) {
                    .forget => |f| if (forgets and same(.{ .relation = f.relation, .args = f.args }, pat)) return true,
                    .remember => |r| if (!forgets and same(.{ .relation = r.relation, .args = r.args }, pat)) return true,
                    .loop_stmt => |b| if (writes(b, pat, forgets)) return true,
                    .if_stmt => |x| if (writes(x.body, pat, forgets) or writes(x.else_body, pat, forgets)) return true,
                    .interrupt_with => |x| if (writes(x.body, pat, forgets)) return true,
                    .choice_block => |cs| for (cs) |c| if (writes(c.body, pat, forgets)) return true,
                    else => {},
                };
                return false;
            }
            fn walk(cg: *Codegen, stmts: []const parser_mod.Stmt) !void {
                for (stmts, 0..) |st, i| {
                    switch (st) {
                        .loop_stmt => |b| try walk(cg, b),
                        .if_stmt => |x| {
                            try walk(cg, x.body);
                            try walk(cg, x.else_body);
                        },
                        .interrupt_with => |x| try walk(cg, x.body),
                        .choice_block => |cs| for (cs) |c| try walk(cg, c.body),
                        else => {},
                    }
                    if (st != .if_stmt or st.if_stmt.else_body.len > 0 or i + 1 == stmts.len) continue;
                    const next = stmts[i + 1];
                    if (next != .if_stmt) continue;
                    const first = st.if_stmt;
                    const pat, const negated = switch (first.cond) {
                        .has_fact => |p| .{ p, false },
                        .not_fact => |p| .{ p, true },
                        else => continue,
                    };
                    const opposite = switch (next.if_stmt.cond) {
                        .has_fact => |p| negated and same(p, pat),
                        .not_fact => |p| !negated and same(p, pat),
                        else => false,
                    };
                    if (!opposite or !writes(first.body, pat, !negated)) continue;
                    const label = try cg.pattern_text(pat);
                    defer cg.allocator.free(label);
                    const message = try std.fmt.allocPrint(cg.allocator, "this 'if' also runs when the 'if' above it {s} {s}, so both branches run; write 'else:' instead", .{ if (negated) "remembers" else "forgets", label });
                    try cg.warnings.append(cg.allocator, .{ .context = next.if_stmt.at, .message = message });
                }
            }
        };
        try Trap.walk(self, ast.initial_stmts.items);
        for (ast.routines.items) |r| try Trap.walk(self, r.body);
        for (ast.cue_handlers.items) |h| try Trap.walk(self, h.body);
        for (ast.when_rules.items) |r| try Trap.walk(self, r.body);
        for (ast.paths.items) |pd| for (pd.routines) |r| try Trap.walk(self, r.body);
    }

    /// Warns about a choice whose guard can never hold (P47-04, D-204): its relation is one the
    /// script declares and `written_relations` does not hold it. Such a choice is never offered
    /// (a `not` guard on it always is).
    fn warn_unwritten_guards(self: *Codegen, ast: *const parser_mod.AST) !void {
        var written = (try written_relations(self.allocator, ast)) orelse return;
        defer written.deinit();
        var declared = std.StringHashMap(void).init(self.allocator);
        defer declared.deinit();
        for (ast.relations.items) |r| try declared.put(r.name, {});
        const Check = struct {
            // A dialogue's choice appears wherever `talk` runs it (D-206): warn about it once.
            var warned: std.AutoHashMapUnmanaged(usize, void) = .empty;
            fn walk(cg: *Codegen, w: *const std.StringHashMap(void), d: *const std.StringHashMap(void), stmts: []const parser_mod.Stmt) !void {
                for (stmts) |st| switch (st) {
                    .loop_stmt => |b| try walk(cg, w, d, b),
                    .if_stmt => |x| {
                        try walk(cg, w, d, x.body);
                        try walk(cg, w, d, x.else_body);
                    },
                    .interrupt_with => |x| try walk(cg, w, d, x.body),
                    .choice_block => |cs| for (cs) |c| {
                        var buf: [9]parser_mod.FactPattern = undefined;
                        for (guard_patterns(c, &buf)) |p| {
                            if (!d.contains(p.relation) or w.contains(p.relation)) continue;
                            if ((try warned.getOrPut(cg.allocator, @intFromPtr(c.text.ptr))).found_existing) break;
                            const negated = if (c.guard) |g| g == .not_fact and std.mem.eql(u8, g.not_fact.relation, p.relation) else false;
                            const message = if (negated)
                                try std.fmt.allocPrint(cg.allocator, "choice \"{s}\" is always offered: nothing in the script remembers '{s}', so 'not {s}' always holds", .{ c.text, p.relation, p.relation })
                            else
                                try std.fmt.allocPrint(cg.allocator, "choice \"{s}\" is never offered: nothing in the script remembers '{s}', so its guard never holds", .{ c.text, p.relation });
                            try cg.warnings.append(cg.allocator, .{ .context = c.text, .message = message });
                            break;
                        }
                        try walk(cg, w, d, c.body);
                    },
                    else => {},
                };
            }
        };
        Check.warned = .empty;
        defer Check.warned.deinit(self.allocator);
        try Check.walk(self, &written, &declared, ast.initial_stmts.items);
        for (ast.routines.items) |r| try Check.walk(self, &written, &declared, r.body);
        for (ast.cue_handlers.items) |h| try Check.walk(self, &written, &declared, h.body);
        for (ast.when_rules.items) |r| try Check.walk(self, &written, &declared, r.body);
        for (ast.paths.items) |pd| for (pd.routines) |r| try Check.walk(self, &written, &declared, r.body);
    }

    fn compile_art(self: *Codegen, decl: *const parser_mod.ArtDecl) !image_mod.Art {
        if (decl.palette.len == 0 and decl.images.len == 0 and decl.areas.len == 0 and decl.parts.len == 0 and decl.cycles.len == 0 and decl.scalers.len == 0 and decl.walk_areas.len == 0 and decl.walk_tos.len == 0 and decl.shades.len == 0 and decl.palettes.len == 0 and decl.fade == 0) return .{};
        const backdrops = try self.allocator.alloc(image_mod.Backdrop, decl.backdrops.len);
        defer self.allocator.free(backdrops);
        for (decl.backdrops, backdrops) |b, *out| out.* = .{ .scene = try self.intern_entity_checked(b.scene), .image = b.image };
        const sprites = try self.allocator.alloc(image_mod.Sprite, decl.sprites.len);
        defer self.allocator.free(sprites);
        for (decl.sprites, sprites) |sp, *out| out.* = .{
            .entity = try self.intern_entity_checked(sp.target),
            .image = sp.image,
            .animations = sp.animations,
            .mirror = sp.mirror,
        };
        const areas = try self.allocator.alloc(image_mod.Area, decl.areas.len);
        defer self.allocator.free(areas);
        for (decl.areas, areas) |a, *out| out.* = .{ .entity = try self.intern_entity_checked(a.target), .x = a.x, .y = a.y, .w = a.w, .h = a.h };
        const looks = try self.allocator.alloc(image_mod.Look, decl.looks.len);
        defer self.allocator.free(looks);
        for (decl.looks, looks) |l, *out| {
            try self.check_thing_name(l.name);
            try self.check_case_twin(l.name);
            out.* = .{ .name = l.name, .image = l.image, .animations = l.animations, .mirror = l.mirror };
        }
        // A stand loop shows the way a person faces, which the engine keeps as `Faces` (D-281).
        const stands = for (decl.sprites) |sp| {
            if (has_stand_loop(sp.animations)) break true;
        } else for (decl.looks) |l| {
            if (has_stand_loop(l.animations)) break true;
        } else false;
        if (stands) try facing_mod.intern(self.world);
        const parts = try self.allocator.alloc(image_mod.Part, decl.parts.len);
        defer self.allocator.free(parts);
        for (decl.parts, parts) |pt, *out| out.* = .{ .entity = try self.intern_entity_checked(pt.part), .host = try self.intern_entity_checked(pt.host), .dx = pt.dx, .dy = pt.dy };
        // Layers (P60-02, D-279). A trigger colour interns the bookkeeping relation the host's
        // trigger step looks for, so a program with none pays nothing per tick.
        const layers = try self.allocator.alloc(image_mod.Layer, decl.layers.len);
        defer self.allocator.free(layers);
        var rule_count: usize = 0;
        for (decl.layers) |lb| rule_count += lb.rules.len;
        const rules = try self.allocator.alloc(image_mod.LayerRule, rule_count);
        defer self.allocator.free(rules);
        var next_rule: usize = 0;
        for (decl.layers, layers) |lb, *out| {
            const start = next_rule;
            for (lb.rules) |r| {
                const prop: EntityId = if (r.kind == .trigger) try self.intern_entity_checked(r.prop) else .none;
                if (r.kind == .trigger) _ = try self.world.intern_relation_kind(layers_mod.STEPPED_IN_RELATION, .property, .entity);
                rules[next_rule] = .{ .kind = r.kind, .colour = r.colour, .y = r.y, .prop = prop };
                next_rule += 1;
            }
            out.* = .{ .scene = try self.intern_entity_checked(lb.scene), .image = lb.image, .rules = rules[start..next_rule] };
        }
        // Scalers (P60-03, D-280).
        const scalers = try self.allocator.alloc(image_mod.Scaler, decl.scalers.len);
        defer self.allocator.free(scalers);
        for (decl.scalers, scalers) |sb, *out| out.* = .{ .scene = try self.intern_entity_checked(sb.scene), .far_y = sb.far_y, .far_pct = sb.far_pct, .near_y = sb.near_y, .near_pct = sb.near_pct };
        // Walk areas (P60-05, D-282); `Art.dupe` copies the corners.
        const walk_areas = try self.allocator.alloc(image_mod.WalkArea, decl.walk_areas.len);
        defer self.allocator.free(walk_areas);
        for (decl.walk_areas, walk_areas) |wb, *out| {
            const scene = try self.intern_entity_checked(wb.scene);
            out.* = .{ .scene = scene, .points = wb.points, .facing = wb.facing, .height = wb.height };
            // An area that turns people needs the `Faces` fact kept (D-281, D-297).
            if (wb.facing != null) try facing_mod.intern(self.world);
            if (wb.scale) |sc| out.scale = .{ .scene = scene, .far_y = sc.far_y, .far_pct = sc.far_pct, .near_y = sc.near_y, .near_pct = sc.near_pct };
            // A named area's entity and the relation that shuts it are interned here, so the
            // engine reads `AreaShut` without adding anything during a tick (D-297).
            if (wb.name.len > 0) {
                out.name = try self.intern_entity_checked(wb.name);
                if (self.world.lookup_relation(walk_area_mod.AREA_SHUT_RELATION) == null) _ = try self.world.intern_relation(walk_area_mod.AREA_SHUT_RELATION, .set);
            }
        }
        // Walk-to points (P62-02, D-295).
        const walk_tos = try self.allocator.alloc(image_mod.WalkTo, decl.walk_tos.len);
        defer self.allocator.free(walk_tos);
        for (decl.walk_tos, walk_tos) |wb, *out| out.* = .{ .entity = try self.intern_entity_checked(wb.prop), .at = wb.point, .facing = wb.facing };
        // Palette effects (P62-05, D-299): each name is an entity and its relation is interned
        // here, so the frame capture reads `Shaded` and `Palette` facts and the engine adds
        // nothing during a tick.
        const shades = try self.allocator.alloc(image_mod.Shade, decl.shades.len);
        defer self.allocator.free(shades);
        for (decl.shades, shades) |sb, *out| out.* = .{ .name = try self.intern_entity_checked(sb.name), .percent = sb.percent, .colours = sb.colours };
        if (decl.shades.len > 0 and self.world.lookup_relation(image_mod.SHADED_RELATION) == null) _ = try self.world.intern_relation(image_mod.SHADED_RELATION, .set);
        const palettes = try self.allocator.alloc(image_mod.AltPalette, decl.palettes.len);
        defer self.allocator.free(palettes);
        for (decl.palettes, palettes) |pb, *out| out.* = .{ .name = try self.intern_entity_checked(pb.name), .over = pb.over, .recolours = pb.recolours };
        if (decl.palettes.len > 0 and self.world.lookup_relation(image_mod.PALETTE_RELATION) == null) _ = try self.world.intern_relation(image_mod.PALETTE_RELATION, .set);
        return image_mod.Art.dupe(self.allocator, .{
            .shades = shades,
            .palettes = palettes,
            .fade = decl.fade,
            .images = decl.images,
            .backdrops = backdrops,
            .sprites = sprites,
            .areas = areas,
            .looks = looks,
            .parts = parts,
            .cycles = decl.cycles,
            .layers = layers,
            .scalers = scalers,
            .walk_areas = walk_areas,
            .walk_tos = walk_tos,
        }) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            // The parser checked everything `validate` checks, so this is a compiler fault.
            else => error.InvalidArt,
        };
    }

    /// Whether the walkway between waypoints `a` and `b` crosses a no-go colour (D-279).
    fn crosses_no_go(sp: *spatial_mod.SpatialSystem, image: ?*const image_mod.Image, colours: []const image_mod.Colour, a: u16, b: u16) bool {
        const img = image orelse return false;
        const wa = sp.graph.get_waypoint(a) orelse return false;
        const wb = sp.graph.get_waypoint(b) orelse return false;
        return layers_mod.line_crosses(img, colours, wa.pos, wb.pos);
    }

    /// Interns script text as players read it, its breaks and folds applied (P74-24, D-377).
    fn intern_shown(self: *Codegen, text: []const u8) !EntityId {
        const shown = try text_limits.authored(self.allocator, text);
        defer self.allocator.free(shown);
        return self.world.intern_entity(shown);
    }

    fn intern_shown_text(self: *Codegen, text: []const u8) ![]const u8 {
        const shown = try text_limits.authored(self.allocator, text);
        defer self.allocator.free(shown);
        return self.intern_program_text(shown);
    }

    fn intern_program_text(self: *Codegen, text_value: []const u8) ![]const u8 {
        const entity = try self.world.intern_entity(text_value);
        return self.world.get_entity_name(entity) orelse return error.InvalidProgramText;
    }

    fn check_relation_name(self: *Codegen, name: []const u8) !void {
        if (reserved_mod.is_bookkeeping(name)) {
            self.error_context = name;
            return error.ReservedBookkeepingName;
        }
    }

    fn intern_relation_text(self: *Codegen, name: []const u8) ![]const u8 {
        try self.check_relation_name(name);
        try self.check_case_twin(name);
        return self.intern_program_text(name);
    }

    fn society_member_index(self: *Codegen, decl: parser_mod.SocietyDecl, name: []const u8) !usize {
        for (decl.members, 0..) |member, index| {
            if (std.mem.eql(u8, member.name, name)) return index;
        }
        var hints = Suggestions{};
        for (decl.members) |member| hints.consider(name, member.name);
        self.error_context = name;
        self.error_suggestion = hints.result();
        return error.UnknownSocietyMember;
    }

    fn activity_from_name(self: *Codegen, name: []const u8) !society_mod.Activity {
        if (std.meta.stringToEnum(society_mod.Activity, name)) |activity| return activity;
        self.error_context = name;
        var hints = Suggestions{};
        for (std.meta.fieldNames(society_mod.Activity)) |candidate| hints.consider(name, candidate);
        self.error_suggestion = hints.result();
        return error.UnknownSocietyActivity;
    }

    fn society_waypoint(self: *Codegen, name: []const u8) !spatial_mod.WaypointId {
        const spatial = self.spatial orelse return error.SocietyNeedsSpatialSystem;
        return spatial.graph.find_waypoint(name) orelse {
            self.note_unknown_waypoint(name);
            return error.UnknownSocietyPlace;
        };
    }

    fn note_unknown_waypoint(self: *Codegen, name: []const u8) void {
        self.error_context = name;
        const sp = self.spatial orelse return;
        var hints = Suggestions{};
        for (sp.graph.waypoints.items) |wp| hints.consider(name, wp.name);
        self.error_suggestion = hints.result();
    }

    fn compile_society(self: *Codegen, decl: parser_mod.SocietyDecl) !society_mod.Declaration {
        const needs = try self.allocator.alloc(society_mod.Need, decl.needs.len);
        errdefer self.allocator.free(needs);
        for (decl.needs, 0..) |source, i| {
            const worse: society_mod.Worse = if (std.mem.eql(u8, source.worse, "high")) .high else if (std.mem.eql(u8, source.worse, "low")) .low else return error.InvalidSocietyWorse;
            needs[i] = .{
                .name = try self.intern_program_text(source.name),
                .worse = worse,
                .max = source.max,
                .rate = source.rate,
                .resting_rate = source.resting_rate,
                .seek = source.seek,
                .satisfy = switch (source.satisfy) {
                    .trade => |trade| .{ .trade = .{
                        .provider = if (trade.provider) |name| try self.society_member_index(decl, name) else null,
                        .price = trade.price,
                        .relief = trade.relief,
                        .floor = trade.floor,
                        .critical = trade.critical,
                        .theft_relief = trade.theft_relief,
                        .theft_floor = trade.theft_floor,
                        .item = try self.intern_program_text(trade.item),
                    } },
                    .stay => |stay| .{ .stay = .{
                        .at = try self.society_waypoint(stay.at),
                        .restore = stay.restore,
                        .until = stay.until,
                        .activity = try self.activity_from_name(stay.activity),
                        .unaware = stay.unaware,
                        .state = try self.intern_relation_text(stay.state),
                        .verb = try self.intern_program_text(stay.verb),
                    } },
                },
            };
        }

        const members = try self.allocator.alloc(society_mod.Member, decl.members.len);
        var built_members: usize = 0;
        errdefer {
            for (members[0..built_members]) |member| {
                self.allocator.free(member.needs);
                self.allocator.free(member.routine.stops);
                self.allocator.free(member.owns);
                self.allocator.free(member.carries);
            }
            self.allocator.free(members);
        }
        for (decl.members, 0..) |source, i| {
            if (source.needs.len != decl.needs.len) return error.InvalidSocietyMemberNeeds;
            const member_needs = try self.allocator.alloc(society_mod.MemberNeed, source.needs.len);
            errdefer self.allocator.free(member_needs);
            for (source.needs, 0..) |member_need, ni| {
                if (!std.mem.eql(u8, member_need.name, decl.needs[ni].name)) return error.InvalidSocietyMemberNeeds;
                member_needs[ni] = .{
                    .value = member_need.value,
                    .rate = member_need.rate,
                    .provider = if (member_need.provider) |provider| try self.society_member_index(decl, provider) else null,
                };
            }
            const stops = try self.allocator.alloc(spatial_mod.WaypointId, source.stops.len);
            errdefer self.allocator.free(stops);
            for (source.stops, 0..) |stop, si| stops[si] = try self.society_waypoint(stop);
            const owns = try self.allocator.alloc(EntityId, source.owns.len);
            errdefer self.allocator.free(owns);
            for (source.owns, 0..) |item, oi| owns[oi] = try self.intern_entity_checked(item);
            const carries = try self.allocator.alloc(EntityId, source.carries.len);
            errdefer self.allocator.free(carries);
            for (source.carries, 0..) |item, ci| carries[ci] = try self.intern_entity_checked(item);
            members[i] = .{
                .entity = try self.intern_entity_checked(source.name),
                .needs = member_needs,
                .gold = source.gold,
                .idle = try self.activity_from_name(source.idle),
                .routine = .{
                    .activity = if (source.routine_activity) |activity| try self.activity_from_name(activity) else null,
                    .stops = stops,
                    .period = source.period,
                    .work = if (source.work) |work| .{
                        .at = try self.society_waypoint(work.at),
                        .every = work.every,
                        .earn = work.earn,
                        .restock = work.restock,
                    } else null,
                },
                .merchant = if (source.merchant) |merchant| .{
                    .post = try self.society_waypoint(merchant.post),
                    .goods = try self.intern_entity_checked(merchant.goods),
                } else null,
                .broadcaster = source.broadcaster,
                .enforcer = source.enforcer,
                .owns = owns,
                .carries = carries,
            };
            built_members += 1;
        }

        const friends = try self.allocator.alloc(society_mod.FriendLink, decl.friends.len);
        errdefer self.allocator.free(friends);
        for (decl.friends, 0..) |friend, i| friends[i] = .{
            .a = try self.intern_entity_checked(friend[0]),
            .b = try self.intern_entity_checked(friend[1]),
        };
        const relation_names = decl.relations;
        return .{ .config = .{
            .needs = needs,
            .members = members,
            .enforcer = if (decl.enforcer) |name| try self.society_member_index(decl, name) else null,
            .holding = if (decl.holding) |place| try self.society_waypoint(place) else null,
            .gathering = try self.society_waypoint(decl.gathering),
            .flight = .{ .to = try self.society_waypoint(decl.flight_to), .then = if (decl.flight_then) |place| try self.society_waypoint(place) else null, .every = decl.flight_every },
            .radii = .{ .witness = decl.radii[0], .culprit = decl.radii[1], .rumor = decl.radii[2], .arrest = decl.radii[3] },
            .witness_grudge_ticks = decl.grudge_ticks[0],
            .rumor_grudge_ticks = decl.grudge_ticks[1],
            .warrant_priority = decl.warrant_priority,
            .currency_unit = try self.intern_program_text(decl.currency_unit),
            .relations = .{
                .currency = try self.intern_relation_text(relation_names[0]),
                .activity = try self.intern_relation_text(relation_names[1]),
                .tending = try self.intern_relation_text(relation_names[2]),
                .friend = try self.intern_relation_text(relation_names[3]),
                .rival = try self.intern_relation_text(relation_names[4]),
                .grudge = try self.intern_relation_text(relation_names[5]),
                .owns = try self.intern_relation_text(relation_names[6]),
                .carries = try self.intern_relation_text(relation_names[7]),
                .stolen_from = try self.intern_relation_text(relation_names[8]),
                .crime_scene = try self.intern_relation_text(relation_names[9]),
                .witnessed = try self.intern_relation_text(relation_names[10]),
                .knows_rumor = try self.intern_relation_text(relation_names[11]),
                .warrant_for = try self.intern_relation_text(relation_names[12]),
                .arrested = try self.intern_relation_text(relation_names[13]),
            },
            .friends = friends,
        } };
    }

    fn compile_duel(self: *Codegen, decl: parser_mod.DuelDecl) !duel_mod.Declaration {
        const pairs = try self.allocator.alloc(duel_mod.Pair, decl.pairs.len);
        var built_pairs: usize = 0;
        errdefer {
            for (pairs[0..built_pairs]) |pair| self.allocator.free(pair.variants);
            self.allocator.free(pairs);
        }
        for (decl.pairs, 0..) |source, i| {
            const variants = try self.allocator.alloc([]const u8, source.variants.len);
            errdefer self.allocator.free(variants);
            for (source.variants, 0..) |variant, vi| variants[vi] = try self.intern_shown_text(variant);
            pairs[i] = .{
                .name = try self.intern_program_text(source.name),
                .challenge = try self.intern_shown_text(source.challenge),
                .reply = try self.intern_shown_text(source.reply),
                .variants = variants,
            };
            built_pairs += 1;
        }
        const fallbacks = try self.allocator.alloc([]const u8, decl.fallbacks.len);
        errdefer self.allocator.free(fallbacks);
        for (decl.fallbacks, 0..) |line, i| fallbacks[i] = try self.intern_shown_text(line);
        const stages = try self.allocator.alloc(duel_mod.Stage, decl.fatigue_stages.len);
        errdefer self.allocator.free(stages);
        for (decl.fatigue_stages, 0..) |source, i| stages[i] = .{
            .relation = try self.intern_relation_text(source.relation),
            .at = source.at,
            .ttl = source.ttl,
            .label = try self.intern_program_text(source.label),
        };
        const tiers = try self.allocator.alloc(duel_mod.TierAssignment, decl.tiers.len);
        errdefer self.allocator.free(tiers);
        for (decl.tiers, 0..) |source, i| tiers[i] = .{ .opponent = try self.intern_entity_checked(source.opponent), .tier = source.tier };
        // The deal and the stumped lines (D-226).
        const deal = try self.allocator.alloc(world_mod.EntityId, decl.deal.len);
        errdefer self.allocator.free(deal);
        for (decl.deal, 0..) |who, i| deal[i] = try self.intern_entity_checked(who);
        const stumped = try self.allocator.alloc(duel_mod.Stumped, decl.stumped.len);
        var built_stumped: usize = 0;
        errdefer {
            for (stumped[0..built_stumped]) |st| self.allocator.free(st.lines);
            self.allocator.free(stumped);
        }
        for (decl.stumped, 0..) |source, i| {
            const lines = try self.allocator.alloc([]const u8, source.lines.len);
            errdefer self.allocator.free(lines);
            for (source.lines, 0..) |line, li| lines[li] = try self.intern_shown_text(line);
            stumped[i] = .{ .fighter = try self.intern_entity_checked(source.fighter), .lines = lines };
            built_stumped += 1;
        }
        const r = decl.relations;
        return .{
            .config = .{
                .pairs = pairs,
                .fallbacks = fallbacks,
                .win_at = decl.win_at,
                .relations = .{
                    .heard = try self.intern_relation_text(r[0]),
                    .mastered = try self.intern_relation_text(r[1]),
                    .counters = try self.intern_relation_text(r[2]),
                    .variant_of = try self.intern_relation_text(r[3]),
                    .tier = try self.intern_relation_text(r[4]),
                    .advantage = try self.intern_relation_text(r[5]),
                    .wins = try self.intern_relation_text(r[6]),
                },
            },
            .fatigue = .{
                .stages = stages,
                .count_relation = try self.intern_relation_text(decl.fatigue_count_relation),
                .calm_label = try self.intern_program_text(decl.fatigue_calm_label),
            },
            .tiers = tiers,
            .deal = deal,
            .stumped = stumped,
        };
    }

    /// Expands attribute rectangles into the sparse initial layout and, when compiling into a
    /// SpatialSystem, registers the overlay and moves placed marks to their cell centres. Marks
    /// keep their graph edges, whose costs follow the new positions; packages carry placement
    /// in the existing waypoint table.
    fn compile_grid(self: *Codegen, decl: parser_mod.GridDecl) !grid_mod.Declaration {
        try self.check_thing_name(decl.name);
        try self.check_thing_name(decl.room);
        const grid = grid_mod.Grid{
            .entity = try self.intern_entity_checked(decl.name),
            .room = try self.intern_entity_checked(decl.room),
            .width = @intCast(decl.width),
            .height = @intCast(decl.height),
            .cell_size = decl.cell_size,
            .origin_x = decl.origin_x,
            .origin_y = decl.origin_y,
        };
        var cells = std.array_list.Managed(grid_mod.InitialCell).init(self.allocator);
        errdefer cells.deinit();
        for (decl.rects) |rect| {
            const attribute = grid_mod.Attribute.from_name(rect.attribute) orelse return error.UnknownGridAttribute;
            var y = rect.y;
            while (y < rect.y + rect.height) : (y += 1) {
                var x = rect.x;
                while (x < rect.x + rect.width) : (x += 1) {
                    const index = try grid.index_of(.{ .x = @intCast(x), .y = @intCast(y) });
                    // Overlapping rectangles name the same cell twice; keep one row.
                    var seen = false;
                    for (cells.items) |prior| {
                        if (prior.index == index and prior.attribute == attribute) seen = true;
                    }
                    if (!seen) try cells.append(.{ .index = index, .attribute = attribute });
                }
            }
        }
        const declaration = grid_mod.Declaration{ .grid = grid, .cells = try cells.toOwnedSlice(), .rules = .{
            .burn_ticks = decl.burn_ticks,
            .spread_ticks = decl.spread_ticks,
            .dissipate_ticks = decl.dissipate_ticks,
            .flow_ticks = decl.flow_ticks,
        } };
        errdefer self.allocator.free(declaration.cells);
        try declaration.validate();

        if (self.spatial) |sp| {
            try sp.add_grid(grid);
            for (decl.places) |place| {
                const id = self.find_waypoint(place.mark) orelse {
                    self.note_unknown_waypoint(place.mark);
                    return error.UnknownGridMark;
                };
                const wp = sp.graph.get_waypoint(id).?;
                if (wp.room != grid.room) {
                    self.error_context = place.mark;
                    return error.GridMarkOutsideRoom;
                }
                const center = grid.cell_center(.{ .x = @intCast(place.x), .y = @intCast(place.y) });
                try sp.graph.move_waypoint(id, .{ .x = center.x, .y = center.y - @as(i32, @intCast(place.up)) });
            }
        }
        return declaration;
    }

    fn compile_command(self: *Codegen, decl: parser_mod.CommandDecl) !command_mod.CommandDecl {
        try self.check_case_twin(decl.cue);
        const cue = try self.allocator.dupe(u8, decl.cue);
        errdefer self.allocator.free(cue);
        const text = try self.allocator.dupe(u8, decl.text);
        errdefer self.allocator.free(text);
        const owned = command_mod.CommandDecl{ .cue = cue, .text = text };
        _ = try owned.frame();
        return owned;
    }

    /// Phrases are stored lowercase so typed words, which the tokenizer lowercases, match them.
    fn compile_alias(self: *Codegen, decl: parser_mod.AliasDecl) !command_mod.AliasDecl {
        const phrases = try self.allocator.alloc([]const u8, decl.phrases.len);
        var made: usize = 0;
        errdefer {
            for (phrases[0..made]) |p| self.allocator.free(p);
            self.allocator.free(phrases);
        }
        for (decl.phrases, 0..) |phrase, i| {
            const lower = try self.allocator.alloc(u8, phrase.len);
            for (phrase, 0..) |ch, j| lower[j] = std.ascii.toLower(ch);
            phrases[i] = lower;
            made += 1;
        }
        const alias = command_mod.AliasDecl{ .entity = try self.intern_entity_checked(decl.entity), .phrases = phrases };
        try alias.validate();
        return alias;
    }

    fn compile_agenda(self: *Codegen, decl: parser_mod.AgendaDecl) !agency_mod.Declaration {
        try self.check_thing_name(decl.name);
        try self.check_thing_name(decl.actor);
        try self.check_thing_name(decl.target);
        const clauses = try self.allocator.alloc(agency_mod.Clause, decl.clauses.len);
        errdefer self.allocator.free(clauses);
        for (decl.clauses, 0..) |source, i| {
            const args = source.pattern.args;
            if (args.len > 1 and !std.mem.eql(u8, args[1], "_")) try self.note_object_kind(source.pattern.relation, args[1]);
            clauses[i] = .{
                .relation = try self.intern_relation_text(source.pattern.relation),
                .subject = try self.agenda_term(args[0]),
                .object = if (args.len > 1) try self.agenda_term(args[1]) else null,
                .negated = source.negated,
            };
        }
        const agenda = agency_mod.Agenda{
            .entity = try self.intern_entity_checked(decl.name),
            .actor = try self.intern_entity_checked(decl.actor),
            .target = try self.intern_entity_checked(decl.target),
            .priority = decl.priority,
            .cooldown_ticks = decl.cooldown_ticks,
            .once = decl.once,
            .clauses = clauses,
        };
        try agency_mod.validate(agenda);
        return .{ .agenda = agenda };
    }

    fn agenda_term(self: *Codegen, name: []const u8) !?world_mod.EntityId {
        if (std.mem.eql(u8, name, "_")) return null;
        return try self.resolve_entity(name);
    }

    fn compile_goal(self: *Codegen, decl: parser_mod.GoalDecl, scenes: []const parser_mod.SceneDef) !hint_mod.Declaration {
        try self.check_thing_name(decl.name);
        const needs = try self.allocator.alloc(hint_mod.Need, decl.needs.len);
        var built: usize = 0;
        errdefer {
            for (needs[0..built]) |need| {
                for (need.hints) |hint| self.allocator.free(hint.text);
                self.allocator.free(need.hints);
                self.allocator.free(need.after);
            }
            self.allocator.free(needs);
        }
        for (decl.needs, 0..) |source, i| {
            needs[i] = try self.compile_need(source, scenes);
            built += 1;
        }
        return .{ .goal = .{
            .entity = try self.intern_entity_checked(decl.name),
            .needs = needs,
        } };
    }

    fn compile_need(self: *Codegen, source: parser_mod.GoalNeedDecl, scenes: []const parser_mod.SceneDef) !hint_mod.Need {
        try self.check_thing_name(source.name);
        if (source.room) |room| try self.check_thing_name(room);
        const args = source.pattern.args;
        if (args.len > 1 and !std.mem.eql(u8, args[1], "_")) try self.note_object_kind(source.pattern.relation, args[1]);
        const after = try self.allocator.alloc(EntityId, source.after.len);
        errdefer self.allocator.free(after);
        for (source.after, 0..) |name, j| after[j] = try self.intern_entity_checked(name);
        const hints = try self.allocator.alloc(hint_mod.Authored, source.hints.len);
        var made: usize = 0;
        errdefer {
            for (hints[0..made]) |hint| self.allocator.free(hint.text);
            self.allocator.free(hints);
        }
        for (source.hints, 0..) |hint, j| {
            const tier = hint_mod.Tier.fromInt(hint.tier) orelse {
                self.error_context = source.name;
                return error.InvalidGoal;
            };
            hints[j] = .{ .tier = tier, .text = try text_limits.authored(self.allocator, hint.text) };
            made += 1;
        }
        return .{
            .entity = try self.intern_entity_checked(source.name),
            .relation = try self.intern_relation_text(source.pattern.relation),
            .subject = try self.agenda_term(args[0]),
            .object = if (args.len > 1) try self.agenda_term(args[1]) else null,
            .after = after,
            .room = try self.goal_room(source, scenes),
            .hints = hints,
        };
    }

    /// A need names its room, or inherits the scene that declares the prop or mark it names.
    /// A proof whose rooms are finer than its scenes declares `room` explicitly.
    fn goal_room(self: *Codegen, source: parser_mod.GoalNeedDecl, scenes: []const parser_mod.SceneDef) !EntityId {
        if (source.room) |room| return try self.intern_entity_checked(room);
        const named = if (source.pattern.args.len > 1) source.pattern.args[1] else source.pattern.args[0];
        for (scenes) |scene| {
            for (scene.props.items) |prop| {
                if (std.mem.eql(u8, prop, named)) return try self.intern_entity_checked(scene.name);
            }
            for (scene.marks.items) |mark| {
                if (std.mem.eql(u8, mark, named)) return try self.intern_entity_checked(scene.name);
            }
        }
        var suggestions = Suggestions{};
        for (scenes) |scene| suggestions.consider(named, scene.name);
        self.error_context = named;
        self.error_suggestion = suggestions.result();
        return error.UnknownHintRoom;
    }

    /// Turns a parsed book into program data: words in declaration order carry their tier, and
    /// each spell row carries the entities its three words name (P44-04).
    fn compile_spellbook(self: *Codegen, decl: parser_mod.SpellbookDecl) !spell_mod.Declaration {
        try self.check_thing_name(decl.name);
        const words = try self.allocator.alloc(spell_mod.Word, decl.words.len);
        errdefer self.allocator.free(words);
        var tiers = [3]u16{ 0, 0, 0 };
        for (decl.words, 0..) |source, i| {
            const slot = source.kind.index();
            tiers[slot] += 1;
            words[i] = .{
                .entity = try self.intern_entity_checked(source.name),
                .kind = source.kind,
                .tier = tiers[slot],
            };
        }
        const spells = try self.allocator.alloc(spell_mod.Spell, decl.spells.len);
        errdefer self.allocator.free(spells);
        for (decl.spells, 0..) |source, i| {
            spells[i] = .{
                .entity = try self.intern_entity_checked(source.name),
                .words = .{
                    try self.intern_entity_checked(source.power),
                    try self.intern_entity_checked(source.element),
                    try self.intern_entity_checked(source.form),
                },
            };
        }
        const declaration = spell_mod.Declaration{ .book = .{
            .entity = try self.intern_entity_checked(decl.name),
            .words = words,
            .spells = spells,
        } };
        spell_mod.validate(declaration) catch return error.InvalidSpellbook;
        return declaration;
    }

    /// Turns a parsed decision into program data: trigger lines, then options in declaration
    /// order, which breaks score ties (P44-05).
    fn compile_decision(self: *Codegen, decl: parser_mod.DecisionDecl) !decision_mod.Declaration {
        try self.check_thing_name(decl.name);
        try self.check_thing_name(decl.actor);
        try self.check_thing_name(decl.cue);
        const clauses = try self.allocator.alloc(decision_mod.Clause, decl.clauses.len);
        errdefer self.allocator.free(clauses);
        for (decl.clauses, 0..) |source, i| clauses[i] = try self.compile_clause(source.pattern, source.negated);

        const options = try self.allocator.alloc(decision_mod.Option, decl.options.len);
        var built: usize = 0;
        errdefer {
            for (options[0..built]) |option| self.allocator.free(option.picks);
            self.allocator.free(options);
        }
        for (decl.options, 0..) |source, i| {
            const picks = try self.allocator.alloc(decision_mod.Pick, source.picks.len);
            errdefer self.allocator.free(picks);
            for (source.picks, 0..) |line, pi| picks[pi] = .{
                .points = line.points,
                .clause = try self.compile_clause(line.pattern, line.negated),
            };
            options[i] = .{ .entity = try self.intern_entity_checked(source.name), .picks = picks };
            built += 1;
        }

        const decision = decision_mod.Decision{
            .entity = try self.intern_entity_checked(decl.name),
            .actor = try self.intern_entity_checked(decl.actor),
            .cue = try self.intern_entity_checked(decl.cue),
            .clauses = clauses,
            .options = options,
        };
        decision_mod.validate(decision) catch return error.InvalidDecision;
        return .{ .decision = decision };
    }

    /// Turns a parsed dilemma into program data. Both axes must be declared, and no tier may act
    /// on its actor's red lines; each refusal names the source text that caused it.
    fn compile_dilemma(self: *Codegen, decl: parser_mod.DilemmaDecl) !dilemma_mod.Declaration {
        try self.check_thing_name(decl.name);
        try self.check_thing_name(decl.actor);
        try self.check_thing_name(decl.cue);
        var axes: [2]world_mod.RelationKind = undefined;
        for ([_][]const u8{ decl.axis, decl.counter }, 0..) |name, i| {
            const rel = self.world.lookup_relation(name);
            if (rel == null or self.world.axis_bound(rel.?) == null) {
                self.error_context = name;
                return error.UnknownDilemmaAxis;
            }
            axes[i] = rel.?;
        }
        const actor = try self.intern_entity_checked(decl.actor);
        var responses: [dilemma_mod.TIER_COUNT]dilemma_mod.Response = undefined;
        for (decl.responses, 0..) |source, i| {
            const action = try self.intern_entity_checked(source.action);
            if (decision_mod.vetoed(self.red_lines.items, actor, action)) {
                self.error_context = source.action;
                return error.DilemmaCrossesRedLine;
            }
            responses[i] = .{ .line = try self.intern_shown(source.line), .action = action };
        }
        const clauses = try self.allocator.alloc(decision_mod.Clause, decl.clauses.len);
        errdefer self.allocator.free(clauses);
        for (decl.clauses, 0..) |source, i| clauses[i] = try self.compile_clause(source.pattern, source.negated);
        const leans = try self.allocator.alloc(dilemma_mod.Lean, decl.leans.len);
        errdefer self.allocator.free(leans);
        for (decl.leans, 0..) |source, i| {
            const magnitude: i32 = @intCast(source.points);
            leans[i] = .{
                .points = if (std.mem.eql(u8, source.toward, decl.axis)) magnitude else -magnitude,
                .clause = try self.compile_clause(source.pattern, source.negated),
            };
        }
        // A drift line may move any declared axis, not only the two the dilemma weighs: an
        // outcome of a mercy dilemma can change a character's loyalty (D-148).
        const drifts = try self.allocator.alloc(dilemma_mod.Drift, decl.drifts.len);
        errdefer self.allocator.free(drifts);
        for (decl.drifts, 0..) |source, i| {
            const rel = self.world.lookup_relation(source.axis);
            if (rel == null or self.world.axis_bound(rel.?) == null) {
                self.error_context = source.axis;
                return error.UnknownDilemmaAxis;
            }
            const rels = try dilemma_mod.drift_relations(self.world, rel.?);
            const magnitude: i32 = @intCast(source.points);
            drifts[i] = .{
                .axis = rel.?,
                .points = if (source.away) -magnitude else magnitude,
                .clause = try self.compile_clause(source.pattern, source.negated),
                .accumulator = rels.accumulator,
                .spent = rels.spent,
                .step = value_mod.drift_step_of(self.axes.items, rel.?),
            };
        }
        // An appeal names the value appealed to, which may be any declared axis, and leans
        // toward one of the two weighed axes, which the parser has checked; an appeal toward the
        // counter-axis lowers the delta (D-149, amended by D-150).
        const appeals = try self.allocator.alloc(dilemma_mod.Appeal, decl.appeals.len);
        errdefer self.allocator.free(appeals);
        for (decl.appeals, 0..) |source, i| {
            const rel = self.world.lookup_relation(source.axis);
            if (rel == null or self.world.axis_bound(rel.?) == null) {
                self.error_context = source.axis;
                return error.UnknownDilemmaAxis;
            }
            const toward_axis = std.mem.eql(u8, source.toward, decl.axis);
            const magnitude: i32 = @intCast(source.points);
            appeals[i] = .{
                .axis = rel.?,
                .entity = try self.intern_entity_checked(source.axis),
                .points = if (toward_axis) magnitude else -magnitude,
            };
            _ = try value_mod.known_value(self.world, rel.?, actor);
        }
        // The values an appeal or a hint can name for this actor exist from the start, so a
        // script can write `remember Knows(Player, "Mercy of Oswin")` (D-149).
        for (axes) |axis| _ = try value_mod.known_value(self.world, axis, actor);
        return .{ .dilemma = .{
            .entity = try self.intern_entity_checked(decl.name),
            .actor = actor,
            .cue = try self.intern_entity_checked(decl.cue),
            .clauses = clauses,
            .axis = axes[0],
            .counter = axes[1],
            .leans = leans,
            .drifts = drifts,
            .appeals = appeals,
            .responses = responses,
            .strong_at = if (decl.tiers) |t| t[0] else dilemma_mod.DEFAULT_STRONG_AT,
            .moderate_at = if (decl.tiers) |t| t[1] else dilemma_mod.DEFAULT_MODERATE_AT,
            .drift_cap = decl.drift_cap orelse dilemma_mod.DEFAULT_DRIFT_CAP,
        } };
    }

    fn compile_clause(self: *Codegen, pattern: parser_mod.FactPattern, negated: bool) !decision_mod.Clause {
        if (pattern.args.len > 1 and !std.mem.eql(u8, pattern.args[1], "_")) try self.note_object_kind(pattern.relation, pattern.args[1]);
        return .{
            .relation = try self.intern_relation_text(pattern.relation),
            .subject = try self.agenda_term(pattern.args[0]),
            .object = if (pattern.args.len > 1) try self.agenda_term(pattern.args[1]) else null,
            .negated = negated,
        };
    }

    fn compile_degradation(self: *Codegen, decl: parser_mod.DegradationDecl) !container_mod.Declaration {
        const stages = try self.allocator.alloc(container_mod.Stage, decl.stages.len);
        errdefer self.allocator.free(stages);
        for (decl.stages, 0..) |source, i| stages[i] = .{
            .entity = try self.intern_entity_checked(source.name),
            .duration_ticks = source.duration_ticks,
        };
        const vessels = try self.allocator.alloc(container_mod.Vessel, decl.vessels.len);
        errdefer self.allocator.free(vessels);
        for (decl.vessels, 0..) |source, i| {
            var initial_stage: ?usize = null;
            for (decl.stages, 0..) |stage, si| if (std.mem.eql(u8, stage.name, source.initial_stage)) {
                initial_stage = si;
                break;
            };
            vessels[i] = .{
                .entity = try self.intern_entity_checked(source.name),
                .capacity = source.capacity,
                .initial_volume = source.initial_volume,
                .initial_stage = initial_stage orelse {
                    self.error_context = source.initial_stage;
                    var hints = Suggestions{};
                    for (decl.stages) |stage| hints.consider(source.initial_stage, stage.name);
                    self.error_suggestion = hints.result();
                    return error.UnknownDegradationStage;
                },
            };
        }
        const r = decl.relations;
        const config = container_mod.Config{
            .substance = try self.intern_entity_checked(decl.substance),
            .stages = stages,
            .vessels = vessels,
            .spill_per_moving_tick = decl.spill_per_moving_tick,
            .relations = .{
                .contains = try self.intern_relation_text(r[0]),
                .volume = try self.intern_relation_text(r[1]),
                .stage = try self.intern_relation_text(r[2]),
                .exposure = try self.intern_relation_text(r[3]),
                .failed_at = try self.intern_relation_text(r[4]),
            },
        };
        try container_mod.validate(config);
        return .{ .config = config };
    }

fn check_pc_u16(pc: usize) error{BytecodeTooLarge}!u16 {
    if (pc > bytecode_mod.MAX_NEAR_BYTECODE_LEN) return error.BytecodeTooLarge;
    return @intCast(pc);
}

/// The far twin of a near opcode with an absolute or relative target (P74-04, D-355).
fn far_twin(op: Opcode) Opcode {
    return switch (op) {
        .jump => .jump_far,
        .jump_if_false => .jump_if_false_far,
        .wait_until => .wait_until_far,
        .wait_until_jumps => .wait_until_jumps_far,
        .interrupt => .interrupt_far,
        .choices_end => .choices_end_far,
        else => unreachable,
    };
}

fn check_jump_i16(from_end: usize, to_pc: usize) error{JumpOffsetTooLarge}!i16 {
    const diff = @as(isize, @intCast(to_pc)) - @as(isize, @intCast(from_end));
    if (diff <= std.math.minInt(i16) or diff > std.math.maxInt(i16)) return error.JumpOffsetTooLarge;
    return @intCast(diff);
}

fn check_loop_u16(span: usize) error{JumpOffsetTooLarge}!u16 {
    if (span > std.math.maxInt(u16)) return error.JumpOffsetTooLarge;
    return @intCast(span);
}

    /// Emits a forward jump with a zero offset for `patch_jump`: far in a far program, except
    /// inside a wait condition, whose evaluator reads near jumps only (D-355).
    fn emit_jump(self: *Codegen, op: Opcode) !usize {
        if (self.far and !self.in_condition) {
            const pc = try self.chunk.emit_op(far_twin(op));
            try self.chunk.emit_u32(0);
            return pc;
        }
        const pc = try self.chunk.emit_op(op);
        try self.chunk.emit_i16(0);
        return pc;
    }

    /// Points the jump `emit_jump` wrote at `pc` to `to_pc`, reading its width from its opcode.
    /// A near jump that cannot reach fails with `JumpOffsetTooLarge`, which in a near program
    /// makes `compile_source_with` compile the whole program again in far mode.
    fn patch_jump(self: *Codegen, pc: usize, to_pc: usize) !void {
        const code = self.chunk.code.items;
        const op: Opcode = @enumFromInt(code[pc]);
        if (op == .jump_far or op == .jump_if_false_far) {
            const diff: i32 = @intCast(@as(i64, @intCast(to_pc)) - @as(i64, @intCast(pc + 5)));
            std.mem.writeInt(i32, code[pc + 1 ..][0..4], diff, .little);
            return;
        }
        std.mem.writeInt(i16, code[pc + 1 ..][0..2], try check_jump_i16(pc + 3, to_pc), .little);
    }

    /// Emits an opcode with an absolute target: the near form's u16, or the far twin's u32.
    fn emit_target(self: *Codegen, op: Opcode, target: usize) !void {
        if (self.far) {
            _ = try self.chunk.emit_op(far_twin(op));
            try self.chunk.emit_u32(@intCast(target));
        } else {
            _ = try self.chunk.emit_op(op);
            try self.chunk.emit_u16(try check_pc_u16(target));
        }
    }

    /// Writes an absolute target at `at`, in the width the program's mode emitted.
    fn patch_target(self: *Codegen, at: usize, target: usize) !void {
        const code = self.chunk.code.items;
        if (self.far) {
            std.mem.writeInt(u32, code[at..][0..4], @intCast(target), .little);
        } else {
            std.mem.writeInt(u16, code[at..][0..2], try check_pc_u16(target), .little);
        }
    }

    /// Emits `PathActive(path)` followed by a forward jump that a path routine patches to its
    /// trailing halt. The difficulty is the guard, not the body: inactive routes must not run.
    fn emit_path_guard(self: *Codegen, path_entity: EntityId, path_active: RelationKind) !usize {
        try self.chunk.emit_push_entity(path_entity);
        try self.chunk.emit_push_relation(path_active);
        _ = try self.chunk.emit_op(.query_has);
        try self.chunk.emit_u8(0x03);
        const jump_pc = try self.emit_jump(.jump_if_false);
        return jump_pc;
    }

    fn compile_stmt(self: *Codegen, stmt: Stmt) !void {
        switch (stmt) {
            // The parser puts a prompt directly before its choice set; the set emits it once
            // it has begun, since beginning a set clears the last one's prompt (D-367).
            .choice_prompt => |p| self.pending_prompt = .{ .heading = p.heading, .body = p.body, .line = p.line },
            // The parser replaces every `talk` with its dialogue's lines (D-206); one left here
            // would be a parser bug, refused rather than compiled to nothing.
            .talk => return error.UnexpandedTalk,
            .bind => |b| try self.bindings.append(self.allocator, .{ .params = b.params, .args = b.args }),
            .unbind => _ = self.bindings.pop(),
            .remember => |rem| {
                try self.relation_writes.note(self.allocator, rem.relation);
                if (rem.ttl_ticks > 0) try self.timed_writes.note(self.allocator, rem.relation);
                if (self.relation_writes.map.getPtr(rem.relation)) |use| use.arity = @intCast(@min(rem.args.len, 255));
                const subj = try self.entity_arg(rem.args[0]);
                const rel = try self.resolve_relation(rem.relation);
                // A look named outright must exist; checked once the art is read (D-181).
                if (std.mem.eql(u8, rem.relation, LOOKS_RELATION) and rem.args.len > 1 and self.local_index(rem.args[1]) == null)
                    try self.look_uses.append(self.allocator, rem.args[1]);
                if (std.mem.eql(u8, rem.relation, PORTRAIT_RELATION) and reserved_mod.engine_may_use(self.world, PORTRAIT_RELATION) and rem.args.len > 1 and self.local_index(rem.args[1]) == null)
                    try self.portrait_uses.append(self.allocator, rem.args[1]);
                if (rem.args.len > 1) try self.note_object_kind(rem.relation, rem.args[1]);
                const obj_local = if (rem.args.len > 1) self.local_index(rem.args[1]) else null;
                const obj = if (obj_local == null) try self.fact_object(rem.relation, rem.args) else 0;

                try self.emit_entity_arg(rem.args[0], subj);
                try self.chunk.emit_push_relation(rel);
                if (obj_local) |index| try self.chunk.emit_push_local(index) else try self.chunk.emit_push_const(obj);
                try self.chunk.emit_remember(rem.ttl_ticks);
                if (height_mod.is_height_relation(rem.relation) and reserved_mod.engine_may_use(self.world, rem.relation)) {
                    // A height past the range is a value the drawing cannot show (D-309).
                    if (obj_local == null and obj > height_mod.limit(rem.relation)) {
                        self.error_context = rem.args[1];
                        return error.InvalidHeight;
                    }
                    // A thing stands at one height: raising it forgets its lowering, and the
                    // reverse, so the two facts never disagree.
                    const other = height_mod.opposite(rem.relation);
                    const other_rel = try self.resolve_relation(other);
                    try self.emit_entity_arg(rem.args[0], subj);
                    try self.chunk.emit_push_relation(other_rel);
                    _ = try self.chunk.emit_op(.forget);
                    try self.chunk.emit_u8(0);
                }
            },
            .adjust => |adj| {
                // `raise`/`lower` (P74-07, D-358): subject, relation, amount, scale, then `adjust`.
                const rel = try self.number_target(adj.target);
                var flags: u8 = if (adj.lower) bytecode_mod.ADJUST_LOWER else 0;
                try self.emit_entity_arg(adj.target.args[0], try self.entity_arg(adj.target.args[0]));
                try self.chunk.emit_push_relation(rel);
                if (try self.emit_number_term(adj.amount)) flags |= bytecode_mod.ADJUST_AMOUNT_SIGNED;
                if (adj.scale) |scale| {
                    if (try self.emit_number_term(scale)) flags |= bytecode_mod.ADJUST_SCALE_SIGNED;
                } else try self.chunk.emit_push_const(1);
                try self.chunk.emit_adjust(flags, adj.divisor);
            },
            .roll_into => |roll| {
                // Existing opcodes only (P74-07, D-358): `roll_dice` then `remember`, which
                // clamps through the relation's bound. A span `A to B` rolls 1d(B - A + 1) and
                // adds A - 1 with the wrapping `add`, which is exact modulo 2^32 for a signed
                // span as for an unsigned one.
                const rel = try self.number_target(roll.target);
                try self.emit_entity_arg(roll.target.args[0], try self.entity_arg(roll.target.args[0]));
                try self.chunk.emit_push_relation(rel);
                if (roll.low.len == 0) {
                    try self.chunk.emit_roll_dice(roll.count, roll.sides);
                } else {
                    const low = try self.span_bound(roll.target.relation, roll.low);
                    const high = try self.span_bound(roll.target.relation, roll.high);
                    if (high < low or high - low + 1 > 255) {
                        self.error_context = roll.high;
                        return error.InvalidRollSpan;
                    }
                    try self.chunk.emit_roll_dice(1, @intCast(high - low + 1));
                    try self.chunk.emit_push_const(@bitCast(@as(i32, @truncate(low - 1))));
                    _ = try self.chunk.emit_op(.add);
                }
                try self.chunk.emit_remember(0);
            },
            .pick_into => |p| try self.compile_pick(p),
            .forget_subject => |fs| {
                // P74-22 (D-371): one `forget Rel(S)` per relation the script declares, kept
                // ones included, so the line needs no new opcode. A 1.0 engine relation a script
                // also names (`Looks`, `Knows`, ...) stays, since the engine shares it (D-180).
                const subj = try self.entity_arg(fs.subject);
                for (self.script_relations) |decl| {
                    if (is_engine_relation(decl.name)) continue;
                    try self.emit_entity_arg(fs.subject, subj);
                    try self.chunk.emit_push_relation(try self.resolve_relation(decl.name));
                    _ = try self.chunk.emit_op(.forget);
                    try self.chunk.emit_u8(0);
                }
            },
            .ask => |a| {
                // `ask` (P74-10, D-362): subject, relation, and the prompt as a `say` renders
                // it, then `ask`, which narrates the prompt itself when the ask opens, so a
                // second ask that waits for the first does not speak early.
                const rel = try self.text_target(a.target);
                _ = try self.entity_arg(a.asked);
                try self.emit_entity_arg(a.target.args[0], try self.entity_arg(a.target.args[0]));
                try self.chunk.emit_push_relation(rel);
                var leaves: usize = 0;
                self.say_origin = a.prompt;
                try self.emit_line(a.prompt, &leaves);
                _ = try self.chunk.emit_op(.ask);
            },
            .forget => |fg| {
                // `_` as the subject means every subject (P74-02, D-354). It once resolved to an
                // entity named `_`, so `forget Rel(_, X)` checked and forgot nothing.
                if (std.mem.eql(u8, fg.args[0], "_")) {
                    const rel = try self.resolve_relation(fg.relation);
                    const has_obj = fg.args.len > 1 and !std.mem.eql(u8, fg.args[1], "_");
                    try self.chunk.emit_push_relation(rel);
                    if (has_obj) {
                        try self.note_object_kind(fg.relation, fg.args[1]);
                        if (self.local_index(fg.args[1])) |index| {
                            try self.chunk.emit_push_local(index);
                        } else {
                            try self.chunk.emit_push_const(try self.fact_value(fg.relation, fg.args[1]));
                        }
                    }
                    _ = try self.chunk.emit_op(.forget_any);
                    try self.chunk.emit_u8(if (has_obj) 1 else 0);
                    return;
                }
                const subj = try self.entity_arg(fg.args[0]);
                const rel = try self.resolve_relation(fg.relation);
                const has_obj = fg.args.len > 1 and !std.mem.eql(u8, fg.args[1], "_");
                if (has_obj) try self.note_object_kind(fg.relation, fg.args[1]);

                try self.emit_entity_arg(fg.args[0], subj);
                try self.chunk.emit_push_relation(rel);
                if (has_obj) {
                    if (self.local_index(fg.args[1])) |index| {
                        try self.chunk.emit_push_local(index);
                    } else {
                        const obj = try self.fact_value(fg.relation, fg.args[1]);
                        try self.chunk.emit_push_const(obj);
                    }
                }
                _ = try self.chunk.emit_op(.forget);
                try self.chunk.emit_u8(if (has_obj) 1 else 0);
            },
            .walk => |w| {
                const ent = try self.entity_arg(w.entity);
                // `walk X to <Scene> at <Mark>` crosses to another scene (D-218); a target that is
                // a mark's name is an ordinary walk, so a mark named with "at" still works.
                var scene_name: ?[]const u8 = null;
                var mark_name = w.target;
                if (w.mark) |m| {
                    scene_name = w.target;
                    mark_name = m;
                } else if (!self.is_waypoint(w.target)) {
                    if (std.mem.lastIndexOf(u8, w.target, " at ")) |cut| {
                        if (self.is_scene(w.target[0..cut])) {
                            scene_name = w.target[0..cut];
                            mark_name = w.target[cut + 4 ..];
                        }
                    }
                }
                const wp_id: u16 = if (scene_name) |sn| blk: {
                    if (!self.scene_has_mark(sn, mark_name)) {
                        self.error_context = mark_name;
                        self.error_line = w.line;
                        self.error_column = w.col;
                        return error.UnknownMark;
                    }
                    const sp = self.spatial orelse break :blk 1;
                    const scene_ent = try self.resolve_entity(sn);
                    break :blk sp.graph.find_waypoint_in_room(scene_ent, mark_name) orelse 1;
                } else try self.resolve_waypoint(w.target);
                try self.emit_entity_arg(w.entity, ent);
                try self.chunk.emit_push_const(wp_id);
                _ = try self.chunk.emit_op(.walk_to);
            },
            .walk_through => |w| {
                // To the door, a pause so the player sees the walker reach it, out at the
                // door's far mark, then on (D-342): the four lines this stands for, compiled
                // as they were written, so no opcode changes.
                var found: ?spatial_mod.Exit = null;
                for (self.exits.items) |e| {
                    if (!std.mem.eql(u8, e.mark, w.door)) continue;
                    if (found != null) {
                        self.error_context = w.door;
                        self.error_line = w.line;
                        self.error_column = w.col;
                        return error.AmbiguousDoor;
                    }
                    found = e;
                }
                const exit = found orelse {
                    self.error_context = w.door;
                    self.error_line = w.line;
                    self.error_column = w.col;
                    var hints = Suggestions{};
                    for (self.exits.items) |e| hints.consider(w.door, e.mark);
                    self.error_suggestion = hints.result();
                    return error.UnknownDoor;
                };
                if (w.then) |mark| if (!self.scene_has_mark(exit.to_scene, mark)) {
                    self.error_context = mark;
                    self.error_line = w.line;
                    self.error_column = w.col;
                    return error.UnknownMark;
                };
                try self.compile_stmt(.{ .walk = .{ .entity = w.entity, .target = exit.scene, .mark = exit.mark, .line = w.line, .col = w.col } });
                try self.compile_stmt(.{ .wait_ticks = .{ .ticks = DOOR_PAUSE_TICKS, .line = w.line } });
                try self.compile_stmt(.{ .walk = .{ .entity = w.entity, .target = exit.to_scene, .mark = exit.to_mark, .line = w.line, .col = w.col } });
                if (w.then) |mark| try self.compile_stmt(.{ .walk = .{ .entity = w.entity, .target = exit.to_scene, .mark = mark, .line = w.line, .col = w.col } });
            },
            .face => |f| {
                // A `face` line turns the actor by writing `Faces` (P60-04, D-281).
                try facing_mod.intern(self.world);
                const ent = try self.entity_arg(f.entity);
                const target_id = try self.entity_arg(f.target);
                // Emit peripheral cue for face direction
                try self.emit_entity_arg(f.entity, ent);
                try self.emit_entity_arg(f.target, target_id);
                _ = try self.chunk.emit_op(.emit_cue);
                try self.chunk.emit_u16(1); // cue 1 = face
                try self.chunk.emit_u8(2); // 2 args
            },
            .wait_ticks => |w| {
                try self.chunk.emit_wait_ticks(w.ticks);
            },
            .wait_until => |expr| {
                // Emit condition block inline, with a jump over it
                const jump_over_pc = try self.emit_jump(.jump);

                const cond_start_pc = self.chunk.count();
                {
                    // The condition evaluator reads near jumps only, so `and` and `or` stay
                    // near here even in a far program (D-355).
                    const saved = self.in_condition;
                    self.in_condition = true;
                    defer self.in_condition = saved;
                    try self.compile_expr(expr);
                }
                _ = try self.chunk.emit_op(.ret);

                // Patch jump over
                const jump_dest = self.chunk.count();
                try self.patch_jump(jump_over_pc, jump_dest);

                // Emit wait_until pointing to cond_start_pc. A condition that lowers to jumps
                // takes its own opcode, which a reader whose evaluator cannot follow them
                // refuses instead of waiting forever (D-335).
                try self.emit_target(if (needs_jumps(expr)) .wait_until_jumps else .wait_until, cond_start_pc);
            },
            .loop_stmt => |stmts| {
                const loop_start_pc = self.chunk.count();
                for (stmts) |s| {
                    try self.compile_stmt(s);
                }
                const loop_end_pc = self.chunk.count();
                if (self.far) {
                    _ = try self.chunk.emit_op(.loop_far);
                    try self.chunk.emit_u32(@intCast((loop_end_pc + 5) - loop_start_pc));
                } else {
                    const back_offset = try check_loop_u16((loop_end_pc + 3) - loop_start_pc);
                    _ = try self.chunk.emit_op(.loop);
                    try self.chunk.emit_u16(back_offset);
                }
            },
            .if_stmt => |ifs| {
                try self.compile_expr(ifs.cond);
                const jump_false_pc = try self.emit_jump(.jump_if_false);

                for (ifs.body) |s| {
                    try self.compile_stmt(s);
                }

                // With an `else:` (D-271) the true branch jumps over it, and a false condition
                // lands at its start; without one the code is as before.
                var jump_end_pc: ?usize = null;
                if (ifs.else_body.len > 0) {
                    jump_end_pc = try self.emit_jump(.jump);
                }
                const dest_pc = self.chunk.count();
                try self.patch_jump(jump_false_pc, dest_pc);
                if (jump_end_pc) |jp| {
                    for (ifs.else_body) |s| try self.compile_stmt(s);
                    try self.patch_jump(jp, self.chunk.count());
                }
            },
            .interrupt_with => |iw| {
                const target = try self.entity_arg(iw.entity);

                // Jump over the interrupt handler in linear execution
                const jump_over_pc = try self.emit_jump(.jump);

                const handler_pc = self.chunk.count();
                {
                    const saved_locals = self.locals;
                    const saved_entity_locals = self.entity_locals;
                    const saved_known = self.stack_known;
                    self.locals = null;
                    self.entity_locals = null;
                    self.stack_known = false;
                    defer {
                        self.locals = saved_locals;
                        self.entity_locals = saved_entity_locals;
                        self.stack_known = saved_known;
                    }
                    for (iw.body) |s| {
                        try self.compile_stmt(s);
                    }
                }
                _ = try self.chunk.emit_op(.resume_routine);

                // Patch jump over
                const dest_pc = self.chunk.count();
                try self.patch_jump(jump_over_pc, dest_pc);

                // Emit interrupt opcode
                try self.emit_entity_arg(iw.entity, target);
                try self.emit_target(.interrupt, handler_pc);
            },
            .say => |s| {
                const speaker = try self.entity_arg(s.speaker);
                try self.emit_entity_arg(s.speaker, speaker);
                // A line with `{count ...}` or `{param}` is rendered as it is said (D-227);
                // one naming a `text` block branches on its rows first (D-338).
                var leaves: usize = 0;
                self.say_origin = s.text;
                self.line_limit = self.say_limit(std.mem.eql(u8, s.speaker, parser_mod.STAGE_SPEAKER));
                self.line_surface = if (self.line_limit == text_limits.BALLOON_TEXT) "a speech balloon" else if (self.line_limit == text_limits.BOX_TEXT) "a message box" else "the message log";
                self.line_rows = if (self.line_limit == text_limits.BALLOON_TEXT) text_limits.BALLOON_ROWS else if (self.line_limit == text_limits.BOX_TEXT) text_limits.BOX_ROWS else 0;
                defer self.line_limit = 0;
                try self.emit_line(s.text, &leaves);
                // Under `hearing: room` a third argument asks the VM to drop the line when its
                // speaker stands in another room (D-343); a reader that predates it shows it.
                const overheard = self.hearing_room and !s.dialogue;
                if (overheard) try self.chunk.emit_push_const(1);
                _ = try self.chunk.emit_op(.emit_cue);
                try self.chunk.emit_u16(2); // cue 2 = say
                try self.chunk.emit_u8(if (overheard) 3 else 2); // speaker, text, and the flag
            },
            .animate => |a| {
                const target_id = try self.entity_arg(a.target);
                const clip_id = try self.world.intern_entity(a.clip);
                try self.emit_entity_arg(a.target, target_id);
                try self.chunk.emit_push_entity(clip_id);
                _ = try self.chunk.emit_op(.emit_cue);
                try self.chunk.emit_u16(if (a.is_stop) 4 else 3); // cue 3 = animate, cue 4 = stop animate
                try self.chunk.emit_u8(2); // 2 args (target, clip)
            },
            .transition_scene => |ts| {
                // `at Mark` after a quoted scene arrives as `mark`; after an unquoted one the
                // words are in the name, so a name that is not a scene is split at its last
                // " at " when the part before is one (D-214).
                var scene_name = ts.target_scene;
                var mark_name = ts.mark;
                if (mark_name == null and !self.is_scene(scene_name)) {
                    if (std.mem.lastIndexOf(u8, scene_name, " at ")) |cut| {
                        if (self.is_scene(scene_name[0..cut])) {
                            mark_name = scene_name[cut + 4 ..];
                            scene_name = scene_name[0..cut];
                        }
                    }
                }
                const scene_ent = try self.resolve_entity(scene_name);
                if (mark_name) |m| {
                    if (!self.scene_has_mark(scene_name, m)) {
                        self.error_context = m;
                        self.error_line = ts.line;
                        self.error_column = ts.col;
                        return error.UnknownMark;
                    }
                    try self.chunk.emit_transition_scene_at(scene_ent, try self.resolve_entity(m));
                } else try self.chunk.emit_transition_scene(scene_ent);
            },
            .music_fade => |f| {
                // An order the world's music clock takes on its next step (P63-06, D-305).
                const music = try self.world.intern_entity(mml.MUSIC_ENTITY);
                const rel = try music_clock.fade_relation(self.world, f.param, .order);
                try self.chunk.emit_push_entity(music);
                try self.chunk.emit_push_relation(rel);
                try self.chunk.emit_push_const(music_clock.pack_order(f.target, f.beats));
                try self.chunk.emit_remember(0);
            },
            .camera => |c| {
                // An order the camera takes on its next step (P64-02, D-308): what, then whom.
                const camera = try self.world.intern_entity(camera_mod.CAMERA_ENTITY);
                try self.chunk.emit_push_entity(camera);
                try self.chunk.emit_push_relation(try self.world.intern_relation_kind(camera_mod.ON_RELATION, .property, .entity));
                try self.chunk.emit_push_const((try self.resolve_entity(c.target)).to_int());
                try self.chunk.emit_remember(0);
                try self.chunk.emit_push_entity(camera);
                try self.chunk.emit_push_relation(try self.world.intern_relation_kind(camera_mod.ORDER_RELATION, .property, .number));
                try self.chunk.emit_push_const(camera_mod.pack_order(c.order, c.ticks));
                try self.chunk.emit_remember(0);
            },
            .shake => |sh| {
                // An order the shake takes on its next step (P64-04, D-310).
                const camera = try shake_mod.intern(self.world);
                try self.chunk.emit_push_entity(camera);
                try self.chunk.emit_push_relation(self.world.lookup_relation(shake_mod.ORDER_RELATION).?);
                try self.chunk.emit_push_const(shake_mod.pack_order(sh.ticks, sh.strength));
                try self.chunk.emit_remember(0);
            },
            .play_score => |name| {
                // `PlayingScore` is a property of `Music`, so playing replaces the previous
                // override and `stop score` removes it, returning to the scene default.
                const music = try self.world.intern_entity(mml.MUSIC_ENTITY);
                const rel = try self.world.intern_relation_kind(mml.PLAYING_RELATION, .property, .entity);
                try self.chunk.emit_push_entity(music);
                try self.chunk.emit_push_relation(rel);
                if (name) |score| {
                    try self.chunk.emit_push_const((try self.resolve_entity(score)).to_int());
                    try self.chunk.emit_remember(0);
                } else {
                    _ = try self.chunk.emit_op(.forget);
                    try self.chunk.emit_u8(0);
                }
            },
            .choice_block => |choices| {
                // A choice set emits a pruned option table first, then one body per eligible
                // choice. The VM stores the table as World facts and suspends; selection
                // resumes the fiber at the chosen body. Bodies jump past the whole set.
                // Each offer's body-pc operand, with the choice whose body it names.
                const BodyRef = struct { at: usize, choice: usize };
                var offer_pcs = std.array_list.Managed(BodyRef).init(self.allocator);
                defer offer_pcs.deinit();
                const expansions = try self.allocator.alloc(?Expansion, choices.len);
                defer self.allocator.free(expansions);
                try self.plan_expansions(choices, expansions);
                var body_pcs = std.array_list.Managed(usize).init(self.allocator);
                defer body_pcs.deinit();
                var body_jumps = std.array_list.Managed(usize).init(self.allocator);
                defer body_jumps.deinit();

                _ = try self.chunk.emit_op(.choices_begin);
                if (self.pending_prompt) |p| {
                    self.pending_prompt = null;
                    try self.emit_prompt(p.heading, p.body);
                }

                for (choices, 0..) |choice, source_index| {
                    if (source_index >= dialogue_lifecycle.MAX_CHOICES) {
                        self.error_context = choice.text;
                        return error.DialogueTooLarge;
                    }
                    const source_index_u8: u8 = @intCast(source_index);
                    const filled = text_limits.has_placeholder(choice.text);
                    if (!filled) try self.warn_long_text(choice.text, choice.text, text_limits.CHOICE_TEXT, text_limits.CHOICE_ROWS, "a choice");
                    const text_id = try self.intern_shown(choice.text);
                    const expansion = expansions[source_index];
                    const FailureJump = struct { jump_pc: usize, failure_text: EntityId };
                    var failures = std.array_list.Managed(FailureJump).init(self.allocator);
                    defer failures.deinit();

                    if (choice.guard) |guard| {
                        try self.compile_expr(guard);
                        const pc = try self.emit_jump(.jump_if_false);
                        try failures.append(.{ .jump_pc = pc, .failure_text = try self.guard_failure_text(guard) });
                    }
                    for (choice.where_patterns, 0..) |pattern, p| {
                        if (expansion) |e| if (e.pattern == p) continue;
                        try self.compile_expr(.{ .has_fact = pattern });
                        const pc = try self.emit_jump(.jump_if_false);
                        try failures.append(.{ .jump_pc = pc, .failure_text = try self.guard_failure_text(.{ .has_fact = pattern }) });
                    }

                    if (expansion) |e| {
                        try self.emit_expansion(choice, e, source_index, &offer_pcs);
                    } else if (filled) {
                        // A choice whose text names values is filled in as the set opens (D-369).
                        try self.emit_choice_text(choice.text);
                        try offer_pcs.append(.{ .at = try self.emit_offer_text(source_index_u8, false), .choice = source_index });
                    } else {
                        const offer_pc = if (self.far) far: {
                            const pc = try self.chunk.emit_op(.offer_choice_inspected_far);
                            try self.chunk.emit_u32(text_id.to_int());
                            try self.chunk.emit_u32(0);
                            try self.chunk.emit_u8(source_index_u8);
                            break :far pc;
                        } else try self.chunk.emit_offer_choice_inspected(text_id, 0, source_index_u8);
                        try offer_pcs.append(.{ .at = offer_pc + 5, .choice = source_index });
                    }
                    const success_jump = try self.emit_jump(.jump);

                    var rejection_exits = std.array_list.Managed(usize).init(self.allocator);
                    defer rejection_exits.deinit();
                    for (failures.items) |failure| {
                        const reject_pc = self.chunk.count();
                        try self.patch_jump(failure.jump_pc, reject_pc);
                        try self.chunk.emit_reject_choice(text_id, source_index_u8, failure.failure_text);
                        const exit_pc = try self.emit_jump(.jump);
                        try rejection_exits.append(exit_pc);
                    }

                    const after_choice = self.chunk.count();
                    try self.patch_jump(success_jump, after_choice);
                    for (rejection_exits.items) |exit_pc| {
                        try self.patch_jump(exit_pc, after_choice);
                    }
                }

                const choices_end_pc = self.chunk.count();
                try self.emit_target(.choices_end, 0);

                for (choices, 0..) |choice, i| {
                    try body_pcs.append(self.chunk.count());
                    if (expansions[i]) |e| {
                        // The VM pushed the match as the choice was taken (D-369); the body
                        // reads it as a local and drops it at the end.
                        var map = try self.bound_locals(e.variable);
                        defer map.deinit();
                        const saved = self.locals;
                        const saved_patterns = self.binding_patterns;
                        const patterns = try self.with_binding(choice.where_patterns[e.pattern]);
                        defer self.allocator.free(patterns);
                        self.locals = &map;
                        self.binding_patterns = patterns;
                        self.bound_depth += 1;
                        try self.push_choice_var(e.variable);
                        defer {
                            self.locals = saved;
                            self.binding_patterns = saved_patterns;
                            self.bound_depth -= 1;
                            self.choice_var_count -= 1;
                        }
                        for (choice.body) |s| try self.compile_stmt(s);
                        _ = try self.chunk.emit_op(.pop);
                    } else {
                        for (choice.body) |s| try self.compile_stmt(s);
                    }
                    const jump_pc = try self.emit_jump(.jump);
                    try body_jumps.append(jump_pc);
                }

                const end_pc = self.chunk.count();
                try self.patch_target(choices_end_pc + 1, end_pc);
                for (offer_pcs.items) |ref| try self.patch_target(ref.at, body_pcs.items[ref.choice]);
                for (body_jumps.items) |jump_pc| {
                    try self.patch_jump(jump_pc, end_pc);
                }
            },
            .resume_stmt => {
                _ = try self.chunk.emit_op(.resume_routine);
            },
            .stop_routine => {
                _ = try self.chunk.emit_op(.halt);
            },
            // `hands off`/`hands on` and `game over` write engine bookkeeping on the stage's
            // `Scene` entity with the ordinary fact opcodes, so a 1.5 engine loads the package
            // and only lacks the lock (D-274, D-275).
            .hands => |off| try self.emit_stage_flag(HANDS_OFF_RELATION, off),
            .mover => |m| try self.compile_mover(m),
            .game_over => |text| {
                try self.compile_stmt(.{ .say = .{ .speaker = STAGE_ENTITY, .text = text } });
                try self.emit_stage_flag(HANDS_OFF_RELATION, false);
                try self.emit_stage_flag(GAME_OVER_RELATION, true);
                _ = try self.chunk.emit_op(.halt);
            },
            .watch_scene => |scene| try self.chunk.emit_named(.watch, if (scene) |name| try self.resolve_entity(name) else .none),
            .open_branch => |ob| try self.chunk.emit_named(.open_branch, try self.resolve_entity(ob.name)),
            .place_thing => |pt| {
                if (!self.scene_has_mark(pt.scene, pt.mark)) {
                    self.error_context = pt.mark;
                    self.error_line = pt.line;
                    self.error_column = pt.col;
                    return error.UnknownMark;
                }
                try self.chunk.emit_place(try self.resolve_entity(pt.thing), try self.resolve_entity(pt.scene), try self.resolve_entity(pt.mark));
            },
            .start_duel => |sd| {
                const player = try self.entity_arg(sd.player);
                const foe = try self.entity_arg(sd.foe);
                try self.emit_entity_arg(sd.player, player);
                try self.emit_entity_arg(sd.foe, foe);
                _ = try self.chunk.emit_op(.start_duel);
            },
            .choose_path => |cp| try self.chunk.emit_named(.choose_path, try self.world.intern_entity(cp.name)),
            .start_routine => |sr| try self.chunk.emit_named(.start_routine, try self.world.intern_entity(sr.name)),
            .pour => |transfer| {
                try self.emit_entity_arg(transfer.source, try self.entity_arg(transfer.source));
                try self.emit_entity_arg(transfer.target, try self.entity_arg(transfer.target));
                _ = try self.chunk.emit_op(.pour);
            },
            .fire => |fr| {
                try self.cues_fired.note(self.allocator, fr.cue);
                // The cue's name travels as an interned entity, as choice text does (D-223).
                var ents: [3]?EntityId = .{ null, null, null };
                for (fr.args, 0..) |arg, i| ents[i] = try self.entity_arg(arg);
                for (fr.args, 0..) |arg, i| try self.emit_entity_arg(arg, ents[i]);
                const cue = try self.world.intern_entity(fr.cue);
                try self.chunk.emit_fire_cue(cue, @intCast(fr.args.len));
            },
            .act => |ac| {
                try self.cues_fired.note(self.allocator, ac.cue);
                // Walk over as a click does (D-092), then fire and wait for the cue's tick
                // (P64-05, D-311). LOOK acts from where the actor stands.
                var ents: [3]?EntityId = .{ null, null, null };
                for (ac.args, 0..) |arg, i| ents[i] = try self.entity_arg(arg);
                var skip_pc: ?usize = null;
                if (!std.mem.eql(u8, ac.cue, "LooksAt")) {
                    for (0..2) |_| {
                        try self.emit_entity_arg(ac.args[0], ents[0]);
                        try self.emit_entity_arg(ac.args[1], ents[1]);
                    }
                    _ = try self.chunk.emit_op(.approach);
                    _ = try self.chunk.emit_op(.arrived_to_act);
                    skip_pc = try self.emit_jump(.jump_if_false);
                }
                for (ac.args, 0..) |arg, i| try self.emit_entity_arg(arg, ents[i]);
                try self.chunk.emit_fire_cue(try self.world.intern_entity(ac.cue), @intCast(ac.args.len));
                try self.chunk.emit_wait_ticks(1);
                if (skip_pc) |jp| {
                    try self.patch_jump(jp, self.chunk.count());
                }
            },
            .weave => |wv| {
                const draft_ent = try self.resolve_entity(wv.draft);
                const target_ent = try self.resolve_entity(wv.target);
                try self.chunk.emit_weave(draft_ent, target_ent);
            },
            .echo_draft => |draft_name| {
                const draft_ent = try self.resolve_entity(draft_name);
                try self.chunk.emit_echo_draft(draft_ent);
            },
            .echo_notes => |notes| {
                var raw: [draft_mod.DRAFT_LEN]u8 = undefined;
                for (notes, 0..) |n, i| raw[i] = @intFromEnum(n);
                try self.chunk.emit_echo_notes(raw);
            },
        }
    }

    /// Interns a stable explanation of the condition that pruned a dialogue branch (P27-02).
    fn guard_failure_text(self: *Codegen, expr: Expr) !EntityId {
        const text = switch (expr) {
            .near => |n| try std.fmt.allocPrint(self.allocator, "{s} is {s}near {s}", .{ n.a, if (n.negated) "not " else "", n.b }),
            .has_fact => |pat| if (pat.args.len > 1)
                try std.fmt.allocPrint(self.allocator, "missing {s}({s}, {s})", .{ pat.relation, pat.args[0], pat.args[1] })
            else
                try std.fmt.allocPrint(self.allocator, "missing {s}({s})", .{ pat.relation, pat.args[0] }),
            .not_fact => |pat| if (pat.args.len > 1)
                try std.fmt.allocPrint(self.allocator, "blocked by {s}({s}, {s})", .{ pat.relation, pat.args[0], pat.args[1] })
            else
                try std.fmt.allocPrint(self.allocator, "blocked by {s}({s})", .{ pat.relation, pat.args[0] }),
            .roll_gte => |roll| try std.fmt.allocPrint(self.allocator, "failed {d}d{d} >= {d}", .{ roll.count, roll.sides, roll.threshold }),
            .count_at_least => |c| blk: {
                const label = try self.pattern_text(c.pattern);
                defer self.allocator.free(label);
                break :blk try std.fmt.allocPrint(self.allocator, "needs {d} of {s}", .{ c.threshold, label });
            },
            .points_at_least => |c| blk: {
                const label = try self.pattern_text(c.pattern);
                defer self.allocator.free(label);
                break :blk try std.fmt.allocPrint(self.allocator, "needs {d} points of {s}", .{ c.threshold, label });
            },
            .compare => |c| blk: {
                const label = try self.pattern_text(c.pattern);
                defer self.allocator.free(label);
                const right = if (c.right) |r| try self.pattern_text(r) else try self.allocator.dupe(u8, c.value);
                defer self.allocator.free(right);
                break :blk try std.fmt.allocPrint(self.allocator, "needs {s} {s} {s}", .{ label, compare_symbol(c.op), right });
            },
            // A compound guard names itself whole: which part failed is not recorded (D-335).
            .all_of, .any_of, .not_group => blk: {
                var buf = std.array_list.Managed(u8).init(self.allocator);
                defer buf.deinit();
                try buf.appendSlice("failed ");
                try self.condition_text(&buf, expr);
                break :blk try self.allocator.dupe(u8, buf.items);
            },
        };
        defer self.allocator.free(text);
        return self.world.intern_entity(text);
    }

    /// Emits the arguments a fact query pops, and returns its wildcard mask: bit 0 subject,
    /// bit 1 relation, bit 2 object. The relation is always pushed. Aggregates treat `_` in
    /// the subject slot as a wildcard; ordinary conditions keep their historical binding.
    fn emit_pattern_args(self: *Codegen, pat: FactPattern, wildcard_subject: bool) !u8 {
        var mask: u8 = 0x02; // bit 1 (rel)
        if (!wildcard_subject or !std.mem.eql(u8, pat.args[0], "_")) {
            try self.emit_entity_arg(pat.args[0], try self.entity_arg(pat.args[0]));
            mask |= 0x01;
        }
        try self.chunk.emit_push_relation(try self.resolve_relation(pat.relation));
        if (pat.args.len > 1 and !std.mem.eql(u8, pat.args[1], "_")) {
            try self.note_object_kind(pat.relation, pat.args[1]);
            if (self.local_index(pat.args[1])) |index| {
                try self.chunk.emit_push_local(index);
            } else {
                try self.chunk.emit_push_const(try self.fact_value(pat.relation, pat.args[1]));
            }
            mask |= 0x04;
        }
        return mask;
    }

    fn pattern_text(self: *Codegen, pat: FactPattern) ![]u8 {
        return if (pat.args.len > 1)
            std.fmt.allocPrint(self.allocator, "{s}({s}, {s})", .{ pat.relation, pat.args[0], pat.args[1] })
        else
            std.fmt.allocPrint(self.allocator, "{s}({s})", .{ pat.relation, pat.args[0] });
    }

    fn compile_expr(self: *Codegen, expr: Expr) !void {
        switch (expr) {
            .near => |n| {
                const a = try self.entity_arg(n.a);
                const b = try self.entity_arg(n.b);
                try self.emit_entity_arg(n.a, a);
                try self.emit_entity_arg(n.b, b);
                _ = try self.chunk.emit_op(.query_near);
                if (n.negated) _ = try self.chunk.emit_op(.not);
            },
            .roll_gte => |r| {
                try self.chunk.emit_roll_dice(r.count, r.sides);
                try self.chunk.emit_push_const(r.threshold);
                _ = try self.chunk.emit_op(.gte);
            },
            .has_fact => |pat| {
                try self.relation_reads.note(self.allocator, pat.relation);
                const mask = try self.emit_pattern_args(pat, false);
                _ = try self.chunk.emit_op(.query_has);
                try self.chunk.emit_u8(mask);
            },
            .not_fact => |pat| {
                try self.relation_reads.note(self.allocator, pat.relation);
                const mask = try self.emit_pattern_args(pat, false);
                _ = try self.chunk.emit_op(.query_has);
                try self.chunk.emit_u8(mask);
                _ = try self.chunk.emit_op(.not);
            },
            .count_at_least => |c| {
                try self.relation_reads.note(self.allocator, c.pattern.relation);
                const mask = try self.emit_pattern_args(c.pattern, true);
                try self.chunk.emit_query_aggregate(.query_count, mask, c.threshold);
            },
            .points_at_least => |c| {
                const rel = try self.resolve_relation(c.pattern.relation);
                self.world.declare_object_kind(rel, .number) catch |err| {
                    self.error_context = c.pattern.relation;
                    return err;
                };
                const mask = try self.emit_pattern_args(c.pattern, true);
                try self.chunk.emit_query_aggregate(.query_points, mask, c.threshold);
            },
            // A comparison reads one property's value (P73-12, D-350). It is false when the
            // subject has none, whatever the operator, so `<=` never holds for a missing value.
            // An axis stores its values as two's complement, so it compares signed.
            .compare => |c| {
                try self.compared_property(c.pattern.relation);
                const signed = self.signed_value(c.pattern.relation);
                // A property on the right (P74-08, D-359): both sides' subject and relation,
                // each read signed or unsigned by its own bound.
                if (c.right) |right| {
                    try self.compared_property(right.relation);
                    _ = try self.emit_pattern_args(c.pattern, false);
                    _ = try self.emit_pattern_args(right, false);
                    try self.chunk.emit_query_compare_property(@intFromEnum(c.op), signed, self.signed_value(right.relation));
                    return;
                }
                const value = try self.fact_value(c.pattern.relation, c.value);
                const mask = try self.emit_pattern_args(c.pattern, false);
                try self.chunk.emit_query_compare(mask, @intFromEnum(c.op), signed, value);
            },
            // Compound conditions (P73-01, D-335) lower to jumps over opcodes every 1.x engine
            // reads, so a package that uses them loads in an older 1.x engine. Parts run left
            // to right; the first that decides the result skips the rest and pushes it.
            .all_of, .any_of => |parts| {
                const any = expr == .any_of;
                var exits = std.array_list.Managed(usize).init(self.allocator);
                defer exits.deinit();
                for (parts[0 .. parts.len - 1]) |part| {
                    try self.compile_expr(part);
                    // `jump_if_false` pops the value: for `or`, negate first so a true part jumps.
                    if (any) _ = try self.chunk.emit_op(.not);
                    try exits.append(try self.emit_jump(.jump_if_false));
                }
                try self.compile_expr(parts[parts.len - 1]);
                const done_pc = try self.emit_jump(.jump);
                const decided_pc = self.chunk.count();
                for (exits.items) |pc| {
                    try self.patch_jump(pc, decided_pc);
                }
                try self.chunk.emit_push_const(@intFromBool(any));
                try self.patch_jump(done_pc, self.chunk.count());
            },
            .not_group => |inner| {
                try self.compile_expr(inner.*);
                _ = try self.chunk.emit_op(.not);
            },
        }
    }

    /// A condition as the script writes it, for a pruned choice's explanation (D-335).
    fn condition_text(self: *Codegen, out: *std.array_list.Managed(u8), expr: Expr) !void {
        switch (expr) {
            .all_of, .any_of => |parts| for (parts, 0..) |part, i| {
                if (i > 0) try out.appendSlice(if (expr == .all_of) " and " else " or ");
                const group = part == .all_of or part == .any_of;
                if (group) try out.append('(');
                try self.condition_text(out, part);
                if (group) try out.append(')');
            },
            .not_group => |inner| {
                try out.appendSlice("not (");
                try self.condition_text(out, inner.*);
                try out.append(')');
            },
            .has_fact, .not_fact => |pat| {
                if (expr == .not_fact) try out.appendSlice("not ");
                const label = try self.pattern_text(pat);
                defer self.allocator.free(label);
                try out.appendSlice(label);
            },
            .count_at_least => |c| {
                const label = try self.pattern_text(c.pattern);
                defer self.allocator.free(label);
                try out.print("{d} of {s}", .{ c.threshold, label });
            },
            .points_at_least => |c| {
                const label = try self.pattern_text(c.pattern);
                defer self.allocator.free(label);
                try out.print("{d} points of {s}", .{ c.threshold, label });
            },
            .compare => |c| {
                const label = try self.pattern_text(c.pattern);
                defer self.allocator.free(label);
                const right = if (c.right) |r| try self.pattern_text(r) else try self.allocator.dupe(u8, c.value);
                defer self.allocator.free(right);
                try out.print("{s} {s} {s}", .{ label, compare_symbol(c.op), right });
            },
            .roll_gte => |r| try out.print("roll {d}d{d} >= {d}", .{ r.count, r.sides, r.threshold }),
            .near => |n| try out.print("{s} is {s}near {s}", .{ n.a, if (n.negated) "not " else "", n.b }),
        }
    }

    /// The most lines one `say` may expand to through its `text` blocks (D-338), which bounds
    /// the code a line compiles to. `check_text_cycles` makes sure the expansion ends.
    const MAX_TEXT_LEAVES: usize = 64;

    /// Refuses a `text` block that names itself, directly or through other blocks' rows (D-338),
    /// so writing rows into a line always ends.
    fn check_text_cycles(self: *Codegen) !void {
        const Walk = struct {
            fn reaches(cg: *const Codegen, from: parser_mod.TextDecl, goal: []const u8, depth: usize) bool {
                // A loop that does not pass through `goal` is reported at a block inside it, when
                // the outer loop reaches that block; here the walk just stops.
                if (depth > cg.texts.len) return false;
                for (from.rows) |row| {
                    var i: usize = 0;
                    while (std.mem.indexOfScalarPos(u8, row.text, i, '{')) |open| {
                        const close = std.mem.indexOfScalarPos(u8, row.text, open, '}') orelse break;
                        i = close + 1;
                        const inner = std.mem.trim(u8, row.text[open + 1 .. close], " ");
                        const next = cg.text_block(inner) orelse continue;
                        if (std.mem.eql(u8, next.name, goal) or reaches(cg, next, goal, depth + 1)) return true;
                    }
                }
                return false;
            }
        };
        for (self.texts) |t| {
            if (Walk.reaches(self, t, t.name, 0)) {
                self.error_context = t.name;
                return error.TextNamesItself;
            }
        }
    }

    /// The `text` block a `{...}` names (D-338). A block's name is capitalised and a handler's
    /// parameter is not (D-161), so the two never collide.
    fn text_block(self: *const Codegen, inner: []const u8) ?parser_mod.TextDecl {
        for (self.texts) |t| if (std.mem.eql(u8, t.name, inner)) return t;
        return null;
    }

    /// Pushes a `say` line as it will be said (D-338). The first `{Name}` naming a `text` block
    /// branches on the block's rows, in order: each condition that holds writes its row's words
    /// into the line, and with none, the `else:` row's, or nothing. Each written line goes on
    /// through this function, so a row may name values or another block. A line naming no
    /// block is a plain line or a D-227 template. Choosing in code keeps the text out of the
    /// value slots, whose display-name reading and length would change the words, and needs no
    /// new opcode, so an older 1.x engine runs the program.
    /// The errors a function can return, so `emit_line`, which calls itself, names a concrete
    /// set: an `anyerror` would widen `compile`'s, which the P40-01 message test reads.
    fn ErrorsOf(comptime f: anytype) type {
        return @typeInfo(@typeInfo(@TypeOf(f)).@"fn".return_type.?).error_union.error_set;
    }
    const EmitLineError = ErrorsOf(compile_expr) || ErrorsOf(emit_text_template) || std.mem.Allocator.Error || error{TooManyTextLines};

    fn emit_line(self: *Codegen, text: []const u8, leaves: *usize) EmitLineError!void {
        var i: usize = 0;
        while (std.mem.indexOfScalarPos(u8, text, i, '{')) |open| {
            const close = std.mem.indexOfScalarPos(u8, text, open, '}') orelse break;
            const inner = std.mem.trim(u8, text[open + 1 .. close], " ");
            const block = self.text_block(inner) orelse {
                i = close + 1;
                continue;
            };
            var ends = std.array_list.Managed(usize).init(self.allocator);
            defer ends.deinit();
            var has_else = false;
            for (block.rows) |row| {
                const line = try std.mem.concat(self.allocator, u8, &.{ text[0..open], row.text, text[close + 1 ..] });
                defer self.allocator.free(line);
                const cond = row.cond orelse {
                    has_else = true;
                    try self.emit_line(line, leaves);
                    break;
                };
                try self.compile_expr(cond);
                const skip = try self.emit_jump(.jump_if_false);
                try self.emit_line(line, leaves);
                try ends.append(try self.emit_jump(.jump));
                try self.patch_jump(skip, self.chunk.count());
            }
            if (!has_else) {
                const line = try std.mem.concat(self.allocator, u8, &.{ text[0..open], text[close + 1 ..] });
                defer self.allocator.free(line);
                try self.emit_line(line, leaves);
            }
            const end = self.chunk.count();
            for (ends.items) |pc| {
                try self.patch_jump(pc, end);
            }
            return;
        }
        leaves.* += 1;
        if (leaves.* > MAX_TEXT_LEAVES) {
            self.error_context = self.say_origin;
            return error.TooManyTextLines;
        }
        if (self.line_limit > 0) try self.warn_long_text(self.say_origin, text, self.line_limit, self.line_rows, self.line_surface);
        if (std.mem.indexOfScalar(u8, text, '{') != null) {
            try self.emit_text_template(text);
        } else {
            try self.chunk.emit_push_entity(try self.intern_shown(text));
        }
    }

    /// The match a choice lists (P74-20, D-369): its `where` pattern, the variable that pattern
    /// binds, and the slice of matches it offers.
    const Expansion = struct {
        pattern: usize,
        variable: []const u8,
        /// True when the variable is the pattern's object, `Rel(S, v)`; else its subject.
        object: bool,
        /// The other argument, or null for `Rel(v)`.
        fixed: ?[]const u8,
        take: u8,
    };

    /// Finds each choice's expansion and checks the set fits nine offers. A `where` argument
    /// that is a lowercase name no local binds is the choice's variable: one pattern may name
    /// one, and `from` and `take` need one. A listed choice without `take` offers what the set
    /// leaves; only one may leave it out.
    fn plan_expansions(self: *Codegen, choices: []const parser_mod.DialogueChoice, out: []?Expansion) !void {
        var fixed_offers: usize = 0;
        var open_take: ?usize = null;
        for (choices, 0..) |choice, i| {
            out[i] = null;
            for (choice.where_patterns, 0..) |pat, p| {
                var variable: ?[]const u8 = null;
                var at: usize = 0;
                for (pat.args, 0..) |arg, a| {
                    if (!is_variable_name(arg) or self.local_index(arg) != null) continue;
                    if (variable != null or out[i] != null) {
                        self.error_context = arg;
                        return error.ChoiceEachPattern;
                    }
                    variable = arg;
                    at = a;
                }
                const v = variable orelse continue;
                if (!self.stack_known) {
                    self.error_context = v;
                    return error.ChoiceEachHere;
                }
                out[i] = .{
                    .pattern = p,
                    .variable = v,
                    .object = at == 1,
                    .fixed = if (pat.args.len == 2) pat.args[1 - at] else null,
                    .take = choice.take orelse 0,
                };
            }
            if (out[i] == null) {
                if (choice.from != null or choice.take != null) {
                    self.error_context = choice.text;
                    return error.ChoiceWindowWithoutMatch;
                }
                fixed_offers += 1;
            } else if (choice.take) |t| {
                fixed_offers += t;
            } else {
                if (open_take != null) {
                    self.error_context = choice.text;
                    return error.ChoiceEachTake;
                }
                open_take = i;
            }
        }
        if (fixed_offers > dialogue_lifecycle.MAX_CHOICES or (open_take != null and fixed_offers >= dialogue_lifecycle.MAX_CHOICES)) {
            self.error_context = choices[0].text;
            return error.DialogueTooLarge;
        }
        if (open_take) |i| out[i].?.take = @intCast(dialogue_lifecycle.MAX_CHOICES - fixed_offers);
    }

    /// Whether the local `name` at `index` is bound by a pattern, so it may hold a number:
    /// a guard's or trigger's binding (P74-03), or a listed choice's variable (D-369). Below
    /// `CUE_BINDING_BASE` a handler's slots are its cue arguments, which are things.
    fn pattern_bound(self: *const Codegen, name: []const u8, index: u8) bool {
        if (index >= CUE_BINDING_BASE) return true;
        for (self.choice_vars[0..self.choice_var_count]) |v| if (std.mem.eql(u8, v, name)) return true;
        return false;
    }

    fn push_choice_var(self: *Codegen, name: []const u8) !void {
        if (self.choice_var_count == self.choice_vars.len) return error.NestingTooDeep;
        self.choice_vars[self.choice_var_count] = name;
        self.choice_var_count += 1;
    }

    /// A copy of the locals with `variable` in the next slot: above a handler's eleven bound
    /// places when it has them (D-161), above the routine's empty stack otherwise, and above
    /// each enclosing expanded choice's slot (D-369).
    fn bound_locals(self: *Codegen, variable: []const u8) !std.StringHashMap(u8) {
        var map = if (self.locals) |l| try l.clone() else std.StringHashMap(u8).init(self.allocator);
        errdefer map.deinit();
        const base: u8 = if (self.locals != null) bytecode_mod.CUE_LOCAL_SLOTS else 0;
        try map.put(variable, base + self.bound_depth);
        return map;
    }

    /// The patterns that bind the code being compiled, plus `pattern`, so `{v}` reads the
    /// listed match as a number or a thing by its relation (P74-03).
    fn with_binding(self: *Codegen, pattern: parser_mod.FactPattern) ![]const parser_mod.FactPattern {
        const out = try self.allocator.alloc(parser_mod.FactPattern, self.binding_patterns.len + 1);
        @memcpy(out[0..self.binding_patterns.len], self.binding_patterns);
        out[self.binding_patterns.len] = pattern;
        return out;
    }

    /// Up to `take` offers of one listed choice (D-369). Each asks for the nth match from
    /// `from` in declaration order (`query_nth`), stops at the first missing one, fills the text
    /// with the match bound, and offers it with the match beneath the text.
    fn emit_expansion(self: *Codegen, choice: parser_mod.DialogueChoice, e: Expansion, source_index: usize, offers: anytype) !void {
        const pat = choice.where_patterns[e.pattern];
        const rel = try self.resolve_relation(pat.relation);
        try self.relation_reads.note(self.allocator, pat.relation);
        var map = try self.bound_locals(e.variable);
        defer map.deinit();
        const patterns = try self.with_binding(pat);
        defer self.allocator.free(patterns);
        var exhausted = std.array_list.Managed(usize).init(self.allocator);
        defer exhausted.deinit();
        for (0..e.take) |k| {
            if (e.fixed) |name| {
                if (self.local_index(name)) |slot| try self.chunk.emit_push_local(slot) else try self.chunk.emit_push_entity(try self.resolve_entity(name));
            }
            try self.chunk.emit_push_const(@intCast(k));
            if (choice.from) |from| {
                _ = try self.emit_number_term(from);
                _ = try self.chunk.emit_op(.add);
            }
            _ = try self.chunk.emit_op(.query_nth);
            try self.chunk.emit_u16(rel.to_int());
            try self.chunk.emit_u8(@as(u8, if (e.object) 1 else 0) | @as(u8, if (e.fixed == null) 2 else 0));
            _ = try self.chunk.emit_op(.dup);
            try exhausted.append(try self.emit_jump(.jump_if_false));
            const saved = self.locals;
            const saved_patterns = self.binding_patterns;
            self.locals = &map;
            self.binding_patterns = patterns;
            try self.push_choice_var(e.variable);
            defer {
                self.locals = saved;
                self.binding_patterns = saved_patterns;
                self.choice_var_count -= 1;
            }
            try self.emit_choice_text(choice.text);
            try offers.append(.{ .at = try self.emit_offer_text(@intCast(source_index), true), .choice = source_index });
        }
        const done = try self.emit_jump(.jump);
        const pop_pc = self.chunk.count();
        for (exhausted.items) |pc| try self.patch_jump(pc, pop_pc);
        _ = try self.chunk.emit_op(.pop);
        try self.patch_jump(done, self.chunk.count());
    }

    /// `pick v where Rel(...) [weighted by W(v)] into Rel(S)` (P74-21, D-370): pushes the
    /// target's subject and relation, then the pattern's other argument (a thing, a local, or a
    /// property's value), then `pick_into`, which draws among the matches in declaration order.
    fn compile_pick(self: *Codegen, p: @FieldType(parser_mod.Stmt, "pick_into")) !void {
        self.error_context = p.variable;
        if (!is_variable_name(p.variable) or self.local_index(p.variable) != null) return error.PickVariable;
        const pat = p.pattern;
        var at: ?usize = null;
        for (pat.args, 0..) |arg, i| if (std.mem.eql(u8, arg, p.variable)) {
            if (at != null) return error.PickPattern;
            at = i;
        };
        self.error_context = pat.relation;
        if (pat.args.len > 2 or at == null) return error.PickPattern;
        const fixed: ?[]const u8 = if (pat.args.len == 2) pat.args[1 - at.?] else null;
        if (fixed) |name| if (p.read == null and (std.mem.eql(u8, name, "_") or (is_variable_name(name) and self.local_index(name) == null))) {
            self.error_context = name;
            return error.PickPattern;
        };
        const rel = try self.resolve_relation(pat.relation);
        try self.relation_reads.note(self.allocator, pat.relation);

        // The target: one subject, a property, and not kept, since a kept fact outlives the
        // rewind that replays the draw (D-360).
        const target = p.target;
        self.error_context = target.relation;
        if (target.args.len != 1 or std.mem.eql(u8, target.args[0], "_")) return error.PickTarget;
        const target_rel = try self.resolve_relation(target.relation);
        const is_property = if (self.world.get_relation_meta(target_rel)) |meta| meta.rel_type == .property else false;
        if (!is_property) return error.PickTarget;
        if (self.world.is_kept_name(target.relation)) return error.PickIntoKept;
        try self.relation_writes.note(self.allocator, target.relation);
        if (at.? == 0) try self.world.declare_object_kind(target_rel, .entity) else try self.world.declare_object_kind(target_rel, self.world.object_kind(rel));

        var flags: u8 = 0;
        if (at.? == 1) flags |= bytecode_mod.PICK_OBJECT;
        if (fixed == null) flags |= bytecode_mod.PICK_NO_FIXED;
        var weight_rel: u16 = 0;
        if (p.weight) |w| {
            self.error_context = w.relation;
            if (w.args.len != 1 or !std.mem.eql(u8, w.args[0], p.variable)) return error.PickWeight;
            weight_rel = (try self.number_property(w.relation)).to_int();
            try self.relation_reads.note(self.allocator, w.relation);
            flags |= bytecode_mod.PICK_WEIGHTED;
            if (self.signed_value(w.relation)) flags |= bytecode_mod.PICK_WEIGHT_SIGNED;
        }

        try self.emit_entity_arg(target.args[0], try self.entity_arg(target.args[0]));
        try self.chunk.emit_push_relation(target_rel);
        if (p.read) |r| {
            self.error_context = r.relation;
            if (r.args.len != 1 or std.mem.eql(u8, r.args[0], "_")) return error.PickRead;
            const read_rel = try self.resolve_relation(r.relation);
            const read_property = if (self.world.get_relation_meta(read_rel)) |meta| meta.rel_type == .property else false;
            if (!read_property) return error.PickRead;
            try self.relation_reads.note(self.allocator, r.relation);
            _ = try self.emit_pattern_args(r, false);
            _ = try self.chunk.emit_op(.query_property);
        } else if (fixed) |name| {
            try self.emit_entity_arg(name, try self.entity_arg(name));
        }
        _ = try self.chunk.emit_op(.pick_into);
        try self.chunk.emit_u16(rel.to_int());
        try self.chunk.emit_u8(flags);
        try self.chunk.emit_u16(weight_rel);
    }

    /// Pushes a choice's filled-in text, as a `say` line is filled in (D-227, D-356), warning
    /// once past what the panel shows (D-366).
    fn emit_choice_text(self: *Codegen, text: []const u8) !void {
        defer self.line_limit = 0;
        var leaves: usize = 0;
        self.say_origin = text;
        self.line_limit = text_limits.CHOICE_TEXT;
        self.line_surface = "a choice";
        self.line_rows = text_limits.CHOICE_ROWS;
        try self.emit_line(text, &leaves);
    }

    /// Emits `offer_choice_text` (or its far twin) with a body pc to patch; returns where the
    /// body pc sits.
    fn emit_offer_text(self: *Codegen, source_index: u8, bound: bool) !usize {
        const op: Opcode = if (self.far) .offer_choice_text_far else .offer_choice_text;
        const at = (try self.chunk.emit_op(op)) + 1;
        if (self.far) try self.chunk.emit_u32(0) else try self.chunk.emit_u16(0);
        try self.chunk.emit_u8(source_index);
        try self.chunk.emit_u8(@intFromBool(bound));
        return at;
    }

    /// Pushes a prompt's heading (when there is one) and body, each filled in as a `say` line
    /// is (D-227, D-338, D-356), then `choice_prompt` (P74-18, D-367). Each warns past the
    /// panel's room for it (D-366).
    fn emit_prompt(self: *Codegen, heading: ?[]const u8, body: []const u8) !void {
        defer self.line_limit = 0;
        if (heading) |h| {
            var leaves: usize = 0;
            self.say_origin = h;
            self.line_limit = text_limits.PROMPT_HEADING;
            self.line_surface = "a prompt's heading";
            self.line_rows = text_limits.HEADING_ROWS;
            try self.emit_line(h, &leaves);
        }
        var leaves: usize = 0;
        self.say_origin = body;
        self.line_limit = text_limits.PROMPT_TEXT;
        self.line_surface = "a prompt";
        self.line_rows = text_limits.BOX_ROWS;
        try self.emit_line(body, &leaves);
        _ = try self.chunk.emit_op(.choice_prompt);
        try self.chunk.emit_u8(if (heading != null) 1 else 0);
    }

    /// The bytes a line shows where the script's `speech:` style puts it (D-332, D-366): the log
    /// under `speech: log`, a balloon for a speaker's line under `speech: above`, and a message
    /// box otherwise, which is also where `speech: above` puts narration.
    fn say_limit(self: *const Codegen, narration: bool) usize {
        return switch (self.speech_mode) {
            .log => text_limits.LOG_LINE,
            .above => if (narration) text_limits.BOX_TEXT else text_limits.BALLOON_TEXT,
            else => text_limits.BOX_TEXT,
        };
    }

    /// Warns once per source line when the literal text of `text` (outside its placeholders)
    /// passes `limit`, the bytes its surface shows; at run time the rest is cut and the line
    /// ends in "..." (P74-17, D-366). A warning, not an error: a long line still plays.
    fn warn_long_text(self: *Codegen, origin: []const u8, text: []const u8, limit: usize, rows: usize, surface: []const u8) !void {
        const shown = try text_limits.authored(self.allocator, text);
        defer self.allocator.free(shown);
        const len = text_limits.literal_len(shown);
        // A balloon and a heading drop empty rows (P74-24, D-377); the rest show them.
        const lines = text_limits.break_rows(shown, rows > text_limits.BALLOON_ROWS);
        const too_tall = rows > 0 and lines > rows;
        if (len <= limit and !too_tall) return;
        for (self.warnings.items) |w| if (w.context.ptr == origin.ptr) return;
        const message = if (len <= limit)
            try std.fmt.allocPrint(self.allocator, "this text breaks into {d} rows and {s} shows {d}; the rest is cut and ends in '...'", .{ lines, surface, rows })
        else
            try std.fmt.allocPrint(self.allocator, "this text is {d} bytes and {s} shows {d}; the rest is cut and ends in '...'", .{ len, surface, limit });
        try self.warnings.append(self.allocator, .{ .context = origin, .message = message });
    }

    /// Pushes the values a `say` text names and emits `format_text` (D-227). `{count Rel(a, b)}`
    /// counts the facts a pattern matches (`_` matches anything; a handler's parameter stands
    /// for its value); `{name}` is a parameter, said by its display name. The template keeps the
    /// text with each placeholder written `{}`.
    fn emit_text_template(self: *Codegen, text: []const u8) !void {
        var template = std.array_list.Managed(u8).init(self.allocator);
        defer template.deinit();
        var count: u8 = 0;
        var kinds: u8 = 0;
        var pending_numbers = std.array_list.Managed(NumberPlaceholder).init(self.allocator);
        defer pending_numbers.deinit();
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            if (text[i] != '{') {
                try template.append(text[i]);
                continue;
            }
            const close = std.mem.indexOfScalarPos(u8, text, i, '}') orelse {
                self.error_context = text;
                return error.UnknownPlaceholder;
            };
            const inner = std.mem.trim(u8, text[i + 1 .. close], " ");
            if (count == bytecode_mod.MAX_TEXT_VALUES) {
                self.error_context = text;
                return error.TooManyPlaceholders;
            }
            if (std.mem.startsWith(u8, inner, "count ")) {
                const pat = try self.text_pattern(std.mem.trim(u8, inner["count ".len..], " "));
                defer self.allocator.free(pat.args);
                const mask = try self.emit_pattern_args(pat, true);
                _ = try self.chunk.emit_op(.count_facts);
                try self.chunk.emit_u8(mask);
            } else if (std.mem.indexOfScalar(u8, inner, '(') != null) {
                try self.emit_fact_placeholder(inner);
                kinds |= @as(u8, 1) << @intCast(count);
            } else if (self.local_index(inner)) |index| {
                try self.chunk.emit_push_local(index);
                kinds |= @as(u8, 1) << @intCast(count);
                // A variable a guard or trigger binds as an object may hold a number. Its bit was
                // always "entity", so `{n}` bound by `Gold(Hero, n)` printed the entity whose id
                // was n (P74-03). Which it is waits until every relation's kind is known, except
                // a signed one, rendered here as text (D-372).
                if (self.pattern_bound(inner, index)) {
                    if (self.object_binding(self.unbind(inner))) |relation| {
                        if (self.signed_value(relation)) {
                            _ = try self.chunk.emit_op(.format_signed);
                        } else try pending_numbers.append(.{ .relation = relation, .bit = count, .context = inner });
                    }
                }
            } else if (!std.mem.eql(u8, self.unbind(inner), inner)) {
                // A dialogue parameter bound to a thing (D-344): said by its display name.
                try self.chunk.emit_push_entity(try self.resolve_entity(inner));
                kinds |= @as(u8, 1) << @intCast(count);
            } else {
                self.error_context = inner;
                return error.UnknownPlaceholder;
            }
            try template.appendSlice("{}");
            count += 1;
            i = close;
        }
        try self.chunk.emit_format_text(try self.intern_shown(template.items), count, kinds);
        // The kinds byte is the last one `format_text` wrote.
        for (pending_numbers.items) |pending| {
            var placed = pending;
            placed.kinds_at = self.chunk.count() - 1;
            try self.number_placeholders.append(self.allocator, placed);
        }
    }

    /// Pushes `{Rel(S)}` as text, an entity the outer `format_text` says by name (P74-05,
    /// D-356). A property's value is rendered by a one-value `format_text` whose kinds byte is
    /// settled once the relation's object kind is known; a subject with no value pushes `?`.
    /// Existing opcodes only, so a 1.x reader runs it: `format_text` has no spare bit to mark
    /// a missing number, and query_property reads a missing value as 0.
    /// A side of a comparison (D-350, D-359): a property, fixed as numbers, read by the rule.
    fn compared_property(self: *Codegen, relation: []const u8) !void {
        const rel = try self.resolve_relation(relation);
        const is_property = if (self.world.get_relation_meta(rel)) |meta| meta.rel_type == .property else false;
        self.error_context = relation;
        if (!is_property) return error.ComparisonNeedsProperty;
        try self.world.declare_object_kind(rel, .number);
        try self.relation_reads.note(self.allocator, relation);
    }

    /// The relation `raise`, `lower`, or `roll ... into` writes (P74-07, D-358): a number
    /// property and one named subject, never `_`.
    fn number_target(self: *Codegen, target: FactPattern) !RelationKind {
        if (target.args.len != 1 or std.mem.eql(u8, target.args[0], "_")) {
            self.error_context = target.relation;
            return error.NumberTargetSubject;
        }
        try self.relation_writes.note(self.allocator, target.relation);
        return self.number_property(target.relation);
    }

    /// The property an `ask` answers into (P74-10, D-362): one subject, a property relation,
    /// holding things, since the answer is an entity named `#text:<answer>`. A set relation, a
    /// number property, a range, or an axis is refused.
    fn text_target(self: *Codegen, target: FactPattern) !RelationKind {
        self.error_context = target.relation;
        if (target.args.len != 1 or std.mem.eql(u8, target.args[0], "_")) return error.AskTargetSubject;
        try self.relation_writes.note(self.allocator, target.relation);
        const rel = try self.resolve_relation(target.relation);
        const is_property = if (self.world.get_relation_meta(rel)) |meta| meta.rel_type == .property else false;
        if (!is_property or self.bounded(target.relation)) return error.AskNeedsTextProperty;
        try self.world.declare_object_kind(rel, .entity);
        return rel;
    }

    /// A property that holds numbers, fixed so here; a set relation or one that holds things
    /// is refused.
    fn number_property(self: *Codegen, relation: []const u8) !RelationKind {
        const rel = try self.resolve_relation(relation);
        const is_property = if (self.world.get_relation_meta(rel)) |meta| meta.rel_type == .property else false;
        self.error_context = relation;
        if (!is_property) return error.NumberNeedsProperty;
        try self.world.declare_object_kind(rel, .number);
        return rel;
    }

    /// Pushes a `raise`/`lower` amount or scale: a literal, or a property's value (0 when the
    /// subject has none, as `query_property` reads it). True when the value is signed.
    fn emit_number_term(self: *Codegen, term: parser_mod.NumberTerm) !bool {
        switch (term) {
            .literal => |text| {
                if (text.len > 0 and text[0] == '-') {
                    self.error_context = text;
                    return error.NegativeAmount;
                }
                const value = std.fmt.parseInt(u32, text, 10) catch {
                    self.error_context = text;
                    return error.Overflow;
                };
                try self.chunk.emit_push_const(value);
                return false;
            },
            .fact => |pat| {
                if (pat.args.len != 1 or std.mem.eql(u8, pat.args[0], "_")) {
                    self.error_context = pat.relation;
                    return error.NumberTargetSubject;
                }
                _ = try self.number_property(pat.relation);
                try self.relation_reads.note(self.allocator, pat.relation);
                _ = try self.emit_pattern_args(pat, false);
                _ = try self.chunk.emit_op(.query_property);
                return self.signed_value(pat.relation);
            },
        }
    }

    /// One end of `roll A to B into Rel(S)`: a whole number the relation can hold (D-357).
    fn span_bound(self: *Codegen, relation: []const u8, text: []const u8) !i64 {
        self.error_context = text;
        const value = std.fmt.parseInt(i64, text, 10) catch return error.Overflow;
        if (self.bound_of(relation)) |bound| {
            if (value < bound.min or value > bound.max) return if (bound.axis) error.InvalidAxisValue else error.ValueOutOfRange;
        } else if (value < 0) {
            return error.NegativeValueOutsideAxis;
        } else if (value > std.math.maxInt(u32)) return error.Overflow;
        return value;
    }

    fn emit_fact_placeholder(self: *Codegen, inner: []const u8) !void {
        const pat = try self.text_pattern(inner);
        defer self.allocator.free(pat.args);
        if (pat.args.len != 1 or std.mem.eql(u8, pat.args[0], "_")) {
            self.error_context = inner;
            return error.FactPlaceholderSubject;
        }
        const rel = try self.resolve_relation(pat.relation);
        const is_property = if (self.world.get_relation_meta(rel)) |meta| meta.rel_type == .property else false;
        if (!is_property) {
            self.error_context = pat.relation;
            return error.PlaceholderNeedsProperty;
        }
        try self.relation_reads.note(self.allocator, pat.relation);
        _ = try self.emit_pattern_args(pat, false);
        _ = try self.chunk.emit_op(.query_has);
        try self.chunk.emit_u8(0x03);
        const missing = try self.emit_jump(.jump_if_false);
        _ = try self.emit_pattern_args(pat, false);
        _ = try self.chunk.emit_op(.query_property);
        // A range below 0 or an axis is known from its declaration, before any body, so a
        // signed value is rendered here; others wait for the relation's kind (D-372).
        if (self.signed_value(pat.relation)) {
            _ = try self.chunk.emit_op(.format_signed);
        } else {
            try self.chunk.emit_format_text(try self.world.intern_entity("{}"), 1, 0);
            try self.number_placeholders.append(self.allocator, .{ .relation = pat.relation, .bit = 0, .context = inner, .kinds_at = self.chunk.count() - 1, .fact = true });
        }
        const done = try self.emit_jump(.jump);
        try self.patch_jump(missing, self.chunk.count());
        try self.chunk.emit_push_entity(try self.world.intern_entity("?"));
        try self.patch_jump(done, self.chunk.count());
    }

    /// The relation whose object position binds `name` in the patterns of the body being
    /// compiled, or null when it binds only as a subject or not at all (P74-03).
    fn object_binding(self: *const Codegen, name: []const u8) ?[]const u8 {
        for (self.binding_patterns) |pat| {
            if (pat.args.len == 2 and std.mem.eql(u8, pat.args[1], name) and !std.mem.eql(u8, pat.args[0], name)) return pat.relation;
        }
        return null;
    }

    /// Clears the entity bit of each `{v}` whose binding relation holds numbers (P74-03). Runs
    /// after every body is compiled, since a relation's object kind is fixed by any write or
    /// test in the script (D-178), which may come after the say line.
    fn settle_number_placeholders(self: *Codegen) !void {
        for (self.number_placeholders.items) |pending| {
            const rel = self.world.lookup_relation(pending.relation) orelse continue;
            if (pending.fact) {
                // A fact placeholder renders a number unless the relation holds things. A
                // signed relation never waits here: it renders through `format_signed` (D-372).
                if (self.world.object_kind(rel) == .entity) self.chunk.code.items[pending.kinds_at] |= 1;
                continue;
            }
            if (self.world.object_kind(rel) != .number) continue;
            self.chunk.code.items[pending.kinds_at] &= ~(@as(u8, 1) << @intCast(pending.bit));
        }
    }

    /// `Rel(a, b)` inside a `{count ...}`, as a fact pattern of one or two arguments.
    fn text_pattern(self: *Codegen, source: []const u8) !FactPattern {
        const open = std.mem.indexOfScalar(u8, source, '(') orelse {
            self.error_context = source;
            return error.UnknownPlaceholder;
        };
        if (source.len == 0 or source[source.len - 1] != ')') {
            self.error_context = source;
            return error.UnknownPlaceholder;
        }
        const relation = std.mem.trim(u8, source[0..open], " ");
        var args = std.array_list.Managed([]const u8).init(self.allocator);
        defer args.deinit();
        var it = std.mem.splitScalar(u8, source[open + 1 .. source.len - 1], ',');
        while (it.next()) |arg| try args.append(std.mem.trim(u8, arg, " "));
        if (relation.len == 0 or args.items.len == 0 or args.items.len > 2) {
            self.error_context = source;
            return error.UnknownPlaceholder;
        }
        if (self.world.lookup_relation(relation) == null) {
            self.error_context = relation;
            return error.UnknownPlaceholder;
        }
        // The pattern's strings must outlive this call: the program keeps no copy, but
        // `emit_pattern_args` reads them now and keeps only ids.
        return .{ .relation = relation, .args = try self.allocator.dupe([]const u8, args.items) };
    }

    /// True when some scene declares a mark of this name, so `walk X to <name>` is an ordinary
    /// walk even when the name holds " at " (D-218).
    fn is_waypoint(self: *const Codegen, name: []const u8) bool {
        const sp = self.spatial orelse return false;
        for (sp.graph.waypoints.items) |wp| if (std.mem.eql(u8, wp.name, name)) return true;
        return false;
    }

    /// A name of a thing used as a constant. A lowercase name is a variable (D-161): one this
    /// body can read is refused here, where no value can stand in for it; any other is not
    /// bound at all, and the help offers the capitalised name the author probably meant.
    fn is_scene(self: *const Codegen, name: []const u8) bool {
        for (self.scene_defs) |sc| if (std.mem.eql(u8, sc.name, name)) return true;
        return false;
    }

    fn scene_has_mark(self: *const Codegen, scene: []const u8, mark: []const u8) bool {
        for (self.scene_defs) |sc| {
            if (!std.mem.eql(u8, sc.name, scene)) continue;
            for (sc.marks.items) |m| if (std.mem.eql(u8, m, mark)) return true;
        }
        return false;
    }

    fn resolve_entity(self: *Codegen, given: []const u8) !EntityId {
        const name = self.unbind(given);
        if (is_variable_name(name)) {
            self.error_context = name;
            if (self.local_index(name) != null) return error.VariableNotAllowedHere;
            if (self.when_patterns) |patterns| {
                for (patterns) |pat| {
                    for (pat.args) |arg| {
                        if (std.mem.eql(u8, arg, name)) return error.WhenBodyVariable;
                    }
                }
            }
            self.suggest_capitalised(name);
            return error.UnboundVariable;
        }
        if (!reserved_mod.is_bookkeeping(name)) {
            try self.check_case_twin(name);
            try self.thing_uses.note(self.allocator, name);
        }
        return try self.world.intern_entity(name);
    }

    /// A declared thing's name must start with a capital letter (D-161).
    fn check_thing_name(self: *Codegen, name: []const u8) !void {
        if (name.len == 0 or !std.ascii.isLower(name[0])) return;
        self.error_context = name;
        self.suggest_capitalised(name);
        return error.LowercaseName;
    }

    fn suggest_capitalised(self: *Codegen, name: []const u8) void {
        if (name.len > self.suggestion_buf.len) return;
        @memcpy(self.suggestion_buf[0..name.len], name);
        self.suggestion_buf[0] = std.ascii.toUpper(name[0]);
        self.error_suggestion = self.suggestion_buf[0..name.len];
    }

    fn suggest_existing(self: *Codegen, existing: []const u8) void {
        if (existing.len > self.suggestion_buf.len) return;
        @memcpy(self.suggestion_buf[0..existing.len], existing);
        self.error_suggestion = self.suggestion_buf[0..existing.len];
    }

    /// Refuse names that differ from an already declared name only in ASCII case (D-177).
    fn check_case_twin(self: *Codegen, name: []const u8) !void {
        if (name.len == 0) return;
        if (try self.seen_names.check_or_add(self.allocator, name)) |existing| {
            self.error_context = name;
            self.suggest_existing(existing);
            return error.CaseTwinName;
        }
    }

    fn check_case_twin_at(self: *Codegen, name: []const u8, line: u32, col: u32) !void {
        if (name.len == 0) return;
        if (try self.seen_names.check_or_add(self.allocator, name)) |existing| {
            self.error_line = line;
            self.error_column = col;
            self.suggest_existing(existing);
            return error.CaseTwinName;
        }
    }

    fn intern_entity_checked(self: *Codegen, name: []const u8) !EntityId {
        if (!reserved_mod.is_bookkeeping(name)) {
            try self.check_case_twin(name);
            try self.thing_uses.note(self.allocator, name);
        }
        return try self.world.intern_entity(name);
    }

    fn local_index(self: *const Codegen, name: []const u8) ?u8 {
        const locals = self.locals orelse return null;
        return locals.get(self.unbind(name));
    }

    /// The name a dialogue parameter stands for (D-344): each dialogue being compiled, innermost
    /// first, maps a parameter to the value its `talk` gave, which may itself be a parameter of
    /// the dialogue around it. A name no dialogue binds is itself.
    fn unbind(self: *const Codegen, name: []const u8) []const u8 {
        var out = name;
        var i = self.bindings.items.len;
        while (i > 0) {
            i -= 1;
            const b = self.bindings.items[i];
            for (b.params, b.args) |p, a| if (std.mem.eql(u8, p, out)) {
                out = a;
                break;
            };
        }
        return out;
    }

    /// Pushes an entity argument: a handler local when the name is one (D-161), else the
    /// named entity.
    fn emit_entity_arg(self: *Codegen, name: []const u8, entity: ?EntityId) !void {
        if (self.local_index(name)) |index| return self.chunk.emit_push_local(index);
        try self.chunk.emit_push_entity(entity.?);
    }

    /// Resolves an entity argument unless it is a handler local, which is read at run time.
    /// Resolution order decides entity ids, so callers resolve before pushing, as before.
    fn entity_arg(self: *Codegen, name: []const u8) !?EntityId {
        if (self.local_index(name) != null) return null;
        return try self.resolve_entity(name);
    }

    /// A mover statement (P60-01, D-278): forgets the actor's mover facts, then, unless it is
    /// `stop`, remembers the one it names. They are bookkeeping (D-164), so saves carry them,
    /// and they compile to the ordinary fact opcodes, so a package needs no new section.
    fn compile_mover(self: *Codegen, m: anytype) !void {
        const actor = try self.entity_arg(m.entity);
        const target: ?EntityId = if (m.kind == .follow or m.kind == .chase) try self.entity_arg(m.target) else null;
        const wanders = try self.world.intern_relation(mover_mod.WANDERS_RELATION, .set);
        const follows = try self.world.intern_relation_kind(mover_mod.FOLLOWS_RELATION, .property, .entity);
        const chases = try self.world.intern_relation_kind(mover_mod.CHASES_RELATION, .property, .entity);
        for ([_]RelationKind{ wanders, follows, chases }) |rel| {
            try self.emit_entity_arg(m.entity, actor);
            try self.chunk.emit_push_relation(rel);
            _ = try self.chunk.emit_op(.forget);
            try self.chunk.emit_u8(0);
        }
        switch (m.kind) {
            .stop => {},
            .wander => {
                try self.emit_entity_arg(m.entity, actor);
                try self.chunk.emit_push_relation(wanders);
                try self.chunk.emit_push_const(0);
                try self.chunk.emit_remember(0);
            },
            .follow, .chase => {
                try self.emit_entity_arg(m.entity, actor);
                try self.chunk.emit_push_relation(if (m.kind == .follow) follows else chases);
                try self.emit_entity_arg(m.target, target);
                try self.chunk.emit_remember(0);
            },
        }
    }

    fn emit_stage_flag(self: *Codegen, relation: []const u8, on: bool) !void {
        const rel = try self.world.intern_relation(relation, .set);
        try self.chunk.emit_push_entity(try self.world.intern_entity(STAGE_ENTITY));
        try self.chunk.emit_push_relation(rel);
        if (on) {
            try self.chunk.emit_push_const(0);
            try self.chunk.emit_remember(0);
        } else {
            _ = try self.chunk.emit_op(.forget);
            try self.chunk.emit_u8(0);
        }
    }

    fn resolve_relation(self: *Codegen, name: []const u8) !RelationKind {
        try self.check_relation_name(name);
        try self.check_thing_name(name);
        try self.check_case_twin(name);
        // `Looks(Thing, Look)` is a reserved property: a thing shows one look (D-181).
        if (std.mem.eql(u8, name, LOOKS_RELATION)) return try self.world.intern_relation_kind(name, .property, .entity);
        // `Portrait(Speaker, Art)` holds one close-up look or image unless claimed by the script (D-330).
        if (std.mem.eql(u8, name, PORTRAIT_RELATION) and reserved_mod.engine_may_use(self.world, name))
            return try self.world.intern_relation_kind(name, .property, .entity);
        // `Raised` and `Lowered` each hold one height in art pixels (D-309), unless the script
        // declared its own (D-180).
        if (height_mod.is_height_relation(name) and reserved_mod.engine_may_use(self.world, name))
            return try self.world.intern_relation_kind(name, .property, .number);
        return try self.world.intern_relation(name, .set);
    }

    /// The value slot a `remember` writes. A fact on an axis needs a character and a value;
    /// any other one-argument fact is a state and stores nothing.
    fn fact_object(self: *Codegen, relation: []const u8, args: []const []const u8) !u32 {
        if (args.len > 1) return self.fact_value(relation, args[1]);
        if (self.bound_of(relation)) |bound| {
            self.error_context = relation;
            return if (bound.axis) error.InvalidAxisValue else error.ValueOutOfRange;
        }
        return 0;
    }

    /// Fixes `relation`'s object kind from one written object (P48-08, D-178): a number,
    /// `true`, `false`, or an axis value makes it a number relation, and an entity name or a cue
    /// parameter an entity relation. A variable a guard or trigger binds, and `_`, say nothing.
    /// A relation used both ways is refused at the use that disagrees.
    fn note_object_kind(self: *Codegen, relation: []const u8, arg: []const u8) !void {
        if (arg.len == 0 or std.mem.eql(u8, arg, "_")) return;
        const kind: world_mod.ObjectKind = blk: {
            if (self.bounded(relation)) break :blk .number;
            if (self.local_index(arg)) |index| {
                if (!self.pattern_bound(arg, index) or (self.entity_locals != null and self.entity_locals.?.contains(arg))) break :blk .entity;
                return;
            }
            if (std.mem.eql(u8, arg, "true") or std.mem.eql(u8, arg, "false")) break :blk .number;
            const all_digits = blk_dig: {
                const digits = if (arg[0] == '-') arg[1..] else arg;
                if (digits.len == 0) break :blk_dig false;
                for (digits) |ch| if (!std.ascii.isDigit(ch)) break :blk_dig false;
                break :blk_dig true;
            };
            if (all_digits) break :blk .number;
            if (is_variable_name(arg) or arg[0] == '?') return;
            break :blk .entity;
        };
        const rel = try self.resolve_relation(relation);
        self.world.declare_object_kind(rel, kind) catch |err| {
            self.error_context = arg;
            return err;
        };
    }

    /// Whether `relation` has an axis's or a declared range's bound (D-144, D-357).
    fn bounded(self: *Codegen, relation: []const u8) bool {
        return self.bound_of(relation) != null;
    }

    /// Checks a `status:` template (P74-19, D-368). Each placeholder is `{Rel(Subject)}` on a
    /// property and a declared thing, read as P74-05's are. The widest the line can fill is its
    /// literal columns plus each value's widest: a ranged number's widest bound, an unranged
    /// number's ten digits. Past `STATUS_COLUMNS` it is refused; a thing's or a text's name has
    /// no known width, so such a line warns instead, and run time cuts it with "...".
    fn check_status(self: *Codegen, text: []const u8) !void {
        var widest: usize = 0;
        var unknown = false;
        var i: usize = 0;
        while (i < text.len) {
            const step = @min(std.unicode.utf8ByteSequenceLength(text[i]) catch 1, text.len - i);
            if (text[i] == '{') {
                const close = std.mem.indexOfScalarPos(u8, text, i, '}') orelse {
                    self.error_context = text;
                    return error.StatusPlaceholder;
                };
                const inner = text[i + 1 .. close];
                const names = status_mod.fact_names(inner) orelse {
                    self.error_context = inner;
                    return error.StatusPlaceholder;
                };
                const rel = self.world.lookup_relation(names.relation) orelse {
                    self.error_context = names.relation;
                    return error.StatusRelation;
                };
                if ((self.world.get_relation_meta(rel) orelse return error.StatusRelation).rel_type != .property) {
                    self.error_context = names.relation;
                    return error.PlaceholderNeedsProperty;
                }
                if (self.world.lookup_entity(names.subject) == null) {
                    self.error_context = names.subject;
                    return error.StatusSubject;
                }
                try self.relation_reads.note(self.allocator, names.relation);
                if (self.world.object_kind(rel) == .entity) {
                    unknown = true;
                } else if (self.bound_of(names.relation)) |bound| {
                    // A negative end prints its minus sign (D-372).
                    widest += @max(digit_count(bound.min) + @intFromBool(bound.min < 0), digit_count(bound.max));
                } else widest += 10;
                i = close + 1;
                continue;
            }
            widest += 1;
            i += step;
        }
        if (widest > text_limits.STATUS_COLUMNS) {
            self.error_context = text;
            return error.StatusTooWide;
        }
        if (unknown) {
            const message = try std.fmt.allocPrint(self.allocator, "this status line names a thing, whose width is not known until it shows; past {d} columns it is cut and ends in '...'", .{text_limits.STATUS_COLUMNS});
            try self.warnings.append(self.allocator, .{ .context = text, .message = message });
        }
    }

    fn digit_count(value: i64) usize {
        var n: u64 = @abs(value);
        var count: usize = 1;
        while (n >= 10) : (n /= 10) count += 1;
        return count;
    }

    fn bound_of(self: *Codegen, relation: []const u8) ?world_mod.ValueBound {
        const rel = self.world.lookup_relation(relation) orelse return null;
        return self.world.value_bound(rel);
    }

    /// Whether `relation` stores two's complement values: an axis, or a range below 0. Such a
    /// value cannot be printed until P74-23, and compares signed.
    fn signed_value(self: *Codegen, relation: []const u8) bool {
        const bound = self.bound_of(relation) orelse return false;
        return bound.signed();
    }

    /// The object of a fact written or tested with a literal. On an axis it must be a whole
    /// number from -10 to +10, stored as two's complement; a literal outside the range is a
    /// compile error rather than a clamp, since the author wrote a value the axis cannot hold
    /// (D-144). Elsewhere it is an entity or an unsigned value, as before.
    fn fact_value(self: *Codegen, relation: []const u8, arg: []const u8) !u32 {
        if (self.bound_of(relation)) |bound| {
            if (bound.axis) {
                return value_mod.encode_literal(arg) orelse {
                    self.error_context = arg;
                    return error.InvalidAxisValue;
                };
            }
            // A declared range (D-357): a literal outside it is the author's mistake and is
            // refused, as an axis's is; values computed at run time clamp instead.
            const value = std.fmt.parseInt(i64, arg, 10) catch {
                self.error_context = arg;
                return error.ValueOutOfRange;
            };
            if (value < bound.min or value > bound.max) {
                self.error_context = arg;
                return error.ValueOutOfRange;
            }
            return if (bound.signed()) @bitCast(@as(i32, @intCast(value))) else @intCast(value);
        }
        return self.resolve_entity_or_value(arg);
    }

    fn resolve_entity_or_value(self: *Codegen, name: []const u8) !u32 {
        if (std.mem.eql(u8, name, "true")) return 1;
        if (std.mem.eql(u8, name, "false")) return 0;
        // Only an axis value may be negative; elsewhere `-3` would become an entity name.
        if (name.len > 1 and name[0] == '-' and std.ascii.isDigit(name[1])) {
            self.error_context = name;
            return error.NegativeValueOutsideAxis;
        }
        if (std.fmt.parseInt(u32, name, 10)) |val| {
            return val;
        } else |err| {
            if (err == error.Overflow) {
                self.error_context = name;
                return error.Overflow;
            }
            const ent = try self.resolve_entity(name);
            return ent.to_int();
        }
    }

    /// Compiles a cue handler's `where` guard into join clauses (Q-006, D-072). Variable
    /// parameters take the first variable slots, in parameter order, before any variable that
    /// appears only in the guard, so dispatch can bind them to the cue's arguments. A guard
    /// pattern names a state (one argument) or a fact (two); the join has eight slots in all.
    fn compile_cue_guard(self: *Codegen, cue: parser_mod.CueHandler, entry_pc: usize, locals: *std.StringHashMap(u8)) !CueGuard {
        if (cue.params.len > MAX_CUE_PARAMS) {
            self.error_context = cue.params[MAX_CUE_PARAMS];
            return error.TooManyCueParameters;
        }
        var var_map = std.StringHashMap(u8).init(self.allocator);
        defer var_map.deinit();
        var next_var: u8 = 0;
        var guard = CueGuard{ .handler_pc = entry_pc, .clauses = &.{} };
        for (cue.params, 0..) |param, i| {
            if (std.mem.eql(u8, cue_param_key(param), CUE_WILDCARD) and !std.mem.eql(u8, param, "_")) {
                if (var_map.get(param)) |slot| {
                    guard.param_slots[i] = slot;
                } else {
                    try var_map.put(param, next_var);
                    guard.param_slots[i] = next_var;
                    next_var += 1;
                }
            }
        }

        const clauses = try self.allocator.alloc(world_mod.PatternClause, cue.where_patterns.len);
        errdefer self.allocator.free(clauses);
        // Branch by branch, positive facts first, then negated ones (D-271, D-349): a negated
        // fact tests the bindings the cue and the positive facts made, so it must come after
        // them whatever order it was written in, and it may not bind a variable of its own
        // (there is no fact to read it from).
        const ordered = try self.order_patterns(cue.where_patterns);
        defer self.allocator.free(ordered);
        var branch_count: usize = 0;
        for (cue.where_patterns) |p| branch_count = @max(branch_count, @as(usize, p.group) + 1);
        var branch_bound = std.array_list.Managed(std.StringHashMap(void)).init(self.allocator);
        defer {
            for (branch_bound.items) |*m| m.deinit();
            branch_bound.deinit();
        }
        for (0..@max(branch_count, 1)) |_| {
            var seeded = std.StringHashMap(void).init(self.allocator);
            var seed = var_map.keyIterator();
            while (seed.next()) |name| try seeded.put(name.*, {});
            try branch_bound.append(seeded);
        }
        for (ordered, clauses) |pattern, *clause| {
            self.error_context = pattern.relation;
            if (pattern.args.len == 0 or pattern.args.len > 2) return error.InvalidCueGuardPattern;
            if (pattern.negated) try self.check_negated_args(pattern, &branch_bound.items[pattern.group]) else try note_bound(pattern, &branch_bound.items[pattern.group]);
            clause.* = .{
                .negated = pattern.negated,
                .group = pattern.group,
                .relation = try self.resolve_relation(pattern.relation),
                .subject = try self.resolve_pattern_term(pattern.args[0], &var_map, &next_var),
                .object = if (pattern.args.len == 2)
                    try self.resolve_object_term(pattern.relation, pattern.args[1], &var_map, &next_var)
                else
                    .{ .wildcard = {} },
            };
            // `VariableBindings` holds eight slots; a ninth variable could never bind.
            if (next_var > 8) return error.TooManyCueGuardVariables;
        }
        {
            const lopsided = try self.one_sided_names(&var_map, branch_bound.items);
            defer self.allocator.free(lopsided);
            for (lopsided) |name| for (cue.body) |stmt| {
                if (mentions(stmt, name)) {
                    self.error_context = name;
                    return error.OrBranchVariable;
                }
            };
        }
        guard.clauses = clauses;
        // A variable only the guard names (`loot`) is read from its binding (D-161).
        var bound = var_map.iterator();
        while (bound.next()) |entry| {
            if (!locals.contains(entry.key_ptr.*)) try locals.put(entry.key_ptr.*, CUE_BINDING_BASE + entry.value_ptr.*);
        }
        self.error_context = cue.cue_name;
        return guard;
    }

    /// A negated fact binds nothing (D-271), so every variable it names must already be bound
    /// by the cue's arguments or a positive fact of its own `or` branch (D-349); `_` stands for
    /// any value.
    fn check_negated_args(self: *Codegen, pattern: parser_mod.FactPattern, bound: *const std.StringHashMap(void)) !void {
        for (pattern.args) |arg| {
            if ((arg.len > 0 and arg[0] == '?') or is_variable_name(arg)) {
                if (!bound.contains(arg)) {
                    self.error_context = arg;
                    return error.NegatedGuardUnboundVariable;
                }
            }
        }
    }

    /// Patterns in clause order (P73-11, D-349, D-271): branch by branch, each branch's positive
    /// facts before its negated ones, since a negated fact tests the bindings the positive facts
    /// made. The parser numbers branches from 0 in written order, so a branch's patterns end up
    /// contiguous, which the matcher relies on. The caller frees the slice.
    fn order_patterns(self: *Codegen, patterns: []const parser_mod.FactPattern) ![]parser_mod.FactPattern {
        const out = try self.allocator.alloc(parser_mod.FactPattern, patterns.len);
        var at: usize = 0;
        var group: u8 = 0;
        while (at < patterns.len) : (group += 1) {
            for ([_]bool{ false, true }) |negated| {
                for (patterns) |p| if (p.group == group and p.negated == negated) {
                    out[at] = p;
                    at += 1;
                };
            }
        }
        return out;
    }

    /// Notes a positive pattern's variables as bound within its branch.
    fn note_bound(pattern: parser_mod.FactPattern, bound: *std.StringHashMap(void)) !void {
        for (pattern.args) |arg| {
            if ((arg.len > 0 and arg[0] == '?') or is_variable_name(arg)) try bound.put(arg, {});
        }
    }

    /// The variable names some `or` branch leaves unbound (P73-11, D-349): a name in the join
    /// that one branch's positive facts do not bind. Reading one in a body would be a silent
    /// wrong entity for the branch that lacks it, so the caller refuses a body that names one.
    /// Cue parameters sit in every branch's set. The caller frees the slice.
    fn one_sided_names(self: *Codegen, var_map: *const std.StringHashMap(u8), per_branch: []const std.StringHashMap(void)) ![]const []const u8 {
        var out = std.array_list.Managed([]const u8).init(self.allocator);
        errdefer out.deinit();
        if (per_branch.len < 2) return out.toOwnedSlice();
        var it = var_map.keyIterator();
        while (it.next()) |name| {
            for (per_branch) |bound| if (!bound.contains(name.*)) {
                try out.append(name.*);
                break;
            };
        }
        return out.toOwnedSlice();
    }

    /// A pattern's object term: an axis literal is encoded and range-checked like a written one;
    /// a variable or wildcard is unchanged.
    fn resolve_object_term(
        self: *Codegen,
        relation: []const u8,
        arg: []const u8,
        var_map: *std.StringHashMap(u8),
        next_var: *u8,
    ) !world_mod.PatternTerm {
        try self.note_object_kind(relation, arg);
        const literal = arg.len > 0 and (std.ascii.isDigit(arg[0]) or arg[0] == '-');
        if (literal and self.bounded(relation)) return .{ .constant = try self.fact_value(relation, arg) };
        return self.resolve_pattern_term(arg, var_map, next_var);
    }

    fn resolve_pattern_term(
        self: *Codegen,
        arg: []const u8,
        var_map: *std.StringHashMap(u8),
        next_var: *u8,
    ) !world_mod.PatternTerm {
        if (std.mem.eql(u8, arg, "_")) {
            return .{ .wildcard = {} };
        }
        if (std.mem.eql(u8, arg, "true")) return .{ .constant = 1 };
        if (std.mem.eql(u8, arg, "false")) return .{ .constant = 0 };
        if (arg.len > 0 and (arg[0] == '?' or is_variable_name(arg))) {
            if (var_map.get(arg)) |v_idx| {
                return .{ .variable = v_idx };
            }
            if (next_var.* >= 8) {
                self.error_context = arg;
                return error.TooManyCueGuardVariables;
            }
            const v_idx = next_var.*;
            next_var.* += 1;
            try var_map.put(arg, v_idx);
            return .{ .variable = v_idx };
        }
        if (arg.len > 1 and arg[0] == '-' and std.ascii.isDigit(arg[1])) {
            self.error_context = arg;
            return error.NegativeValueOutsideAxis;
        }
        if (std.fmt.parseInt(u32, arg, 10)) |num| {
            return .{ .constant = num };
        } else |err| {
            if (err == error.Overflow) {
                self.error_context = arg;
                return error.Overflow;
            }
            const ent = try self.resolve_entity(arg);
            return .{ .constant = ent.to_int() };
        }
    }

    fn find_waypoint(self: *Codegen, name: []const u8) ?u16 {
        const sp = self.spatial orelse return null;
        for (sp.graph.waypoints.items) |wp| {
            if (std.mem.eql(u8, wp.name, name)) return wp.id;
        }
        return null;
    }

    fn resolve_waypoint(self: *Codegen, name: []const u8) !u16 {
        if (is_variable_name(name)) {
            self.error_context = name;
            if (self.local_index(name) != null) return error.VariableNotAllowedHere;
            if (self.when_patterns) |patterns| {
                for (patterns) |pat| {
                    for (pat.args) |arg| {
                        if (std.mem.eql(u8, arg, name)) return error.WhenBodyVariable;
                    }
                }
            }
            self.suggest_capitalised(name);
            return error.UnboundVariable;
        }
        if (!reserved_mod.is_bookkeeping(name)) try self.check_case_twin(name);
        if (self.spatial) |sp| {
            for (sp.graph.waypoints.items) |wp| {
                if (std.mem.eql(u8, wp.name, name)) {
                    return wp.id;
                }
            }
        }
        // No scene has the mark, so the walk goes to the first one; `warn_names` says so.
        if (self.spatial != null) try self.unknown_marks.note(self.allocator, name);
        return 1; // default to first waypoint if spatial not configured
    }
};

/// Where the `idx`th of `count` marks (or props, offset by 10) sits along a scene: 20 units
/// apart from 0, which keeps three within the 1280x720 stage. More than three are spread over
/// the same 40 units instead, since a fourth at 60 would fall off the right edge (D-100).
/// Where a room block puts `name` (D-199): its art-pixel position snapped to the world, or
/// null for a mark a grid's `place` line positions instead (D-201), which the grid moves once
/// it is compiled. The parser has checked that every other mark and prop is placed.
fn room_point(room: parser_mod.RoomDecl, name: []const u8, prop: bool) ?spatial_mod.Point2D {
    for (room.places) |p| if (p.prop == prop and std.mem.eql(u8, p.name, name)) return spatial_mod.art_to_world(p.x, p.y);
    return null;
}

pub fn stage_x(idx: usize, count: usize) i32 {
    const i: i32 = @intCast(idx);
    if (count <= 3) return i * 20;
    return @divTrunc(i * 40, @as(i32, @intCast(count - 1)));
}

test "D-100: marks and props stay on the stage however many a scene lists" {
    try std.testing.expectEqual(@as(i32, 40), stage_x(2, 3));
    try std.testing.expectEqual(@as(i32, 40), stage_x(4, 5));
    try std.testing.expectEqual(@as(i32, 20), stage_x(2, 5));
    for (4..12) |n| {
        for (0..n) |k| try std.testing.expect(stage_x(k, n) <= 40);
    }
}

test "P4-03: end-to-end compilation from source text to bytecode chunk" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Guard, Cheese
        \\relation Carries(holder, item)
        \\remember Carries(Guard, Cheese)
        \\
        \\routine Patrol(Guard):
        \\  wait 10 ticks
        \\  remember Carries(Guard, Cheese)
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();

    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();

    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    try testing.expect(compiled.chunk.count() > 10);
    try testing.expect(compiled.routine_entries.contains("Patrol"));

    // Execute the compiled chunk on the VM to verify runtime execution
    var vm = vm_mod.VM.init(alloc, &world, &compiled.chunk);
    defer vm.deinit();

    _ = try vm.spawn_routine(try world.intern_entity("Guard"), 0);
    _ = try vm.step_tick();

    try testing.expect(world.has_fact(
        try world.intern_entity("Guard"),
        try world.intern_relation("Carries", .set),
        (try world.intern_entity("Cheese")).to_int(),
    ));
}

test "P7-02: codegen compiles verb declarations and say statements into cue emitters" {
    const testing = std.testing;
    const source =
        \\entity Guard
        \\verb TalkTo(speaker, target):
        \\  say speaker: "Greetings traveler!"
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();

    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();

    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    try testing.expect(compiled.cue_handler_entries.contains("TalkTo:*:*"));
    try testing.expect(!compiled.cue_handler_entries.contains("TalkTo"));
}

test "P8-02: codegen compiles multi-clause when rules into reactive rules executed on VM" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Guard, Bard, Cheese
        \\relation Carries(holder, item)
        \\relation CharmedBy(listener, musician)
        \\
        \\routine StandWatch(Guard):
        \\  wait 20 ticks
        \\
        \\when Carries(Guard, Cheese) and CharmedBy(Guard, Bard):
        \\  interrupt Guard with:
        \\    wait 5 ticks
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();

    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();

    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    try testing.expectEqual(@as(usize, 1), compiled.reactive_rules.items.len);
    const rule = compiled.reactive_rules.items[0];
    try testing.expectEqual(@as(usize, 2), rule.clauses.len);

    // Verify VM loads and evaluates compiled reactive rules
    var vm = vm_mod.VM.init(alloc, &world, &compiled.chunk);
    defer vm.deinit();
    try vm.load_compiled_rules(&compiled);

    const guard = try world.intern_entity("Guard");
    const bard = try world.intern_entity("Bard");
    const cheese = try world.intern_entity("Cheese");
    const carries = try world.intern_relation("Carries", .set);
    const charmed = try world.intern_relation("CharmedBy", .set);

    _ = try vm.spawn_routine(guard, compiled.routine_entries.get("StandWatch").?);

    // Tick 1: Guard starts StandWatch. Only carries cheese, not charmed -> rule does not fire
    try world.remember(guard, carries, cheese.to_int(), 0);
    _ = try vm.step_tick();
    try testing.expectEqual(@as(usize, 0), vm.fibers.items[0].interrupt_stack.items.len);

    // Bard charms Guard -> both clauses match -> reactive rule edge-triggers interrupt!
    try world.remember(guard, charmed, bard.to_int(), 10);
    _ = try vm.step_tick();
    try testing.expectEqual(@as(usize, 1), vm.fibers.items[0].interrupt_stack.items.len);
}

test "P11-01 / P11-02: codegen compiles 3-parameter item-combining cues with commutative matching" {
    const testing = std.testing;
    const source =
        \\entity Hero, Honey, FurTape, FakeBeard
        \\relation Carries(holder, item)
        \\
        \\on cue Uses(Hero, Honey, FurTape):
        \\  remember Carries(Hero, FakeBeard)
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();

    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();

    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    // 1. Both permutations match the exact same handler PC (D-013)
    const pc1 = compiled.find_cue_handler("Uses", "Hero", "Honey", "FurTape");
    const pc2 = compiled.find_cue_handler("Uses", "Hero", "FurTape", "Honey");
    try testing.expect(pc1 != null);
    try testing.expect(pc2 != null);
    try testing.expectEqual(pc1.?, pc2.?);

    // 2. Non-matching pair returns fallback or null
    const pc3 = compiled.find_cue_handler("Uses", "Hero", "Honey", "NonExistent");
    _ = pc3;
    // Since fallback "Uses" is registered for base cue name, check specific signature
    try testing.expect(compiled.cue_handler_entries.get("Uses:Hero:Honey:NonExistent") == null);
}

test "P12-01: codegen compiles multi-scene transitions and registers scoped marks" {
    const testing = std.testing;
    const source =
        \\scene: Tavern
        \\cast: Hero
        \\props: HearthProp
        \\marks: Counter, Door
        \\
        \\scene: Wine Cellar
        \\cast: Guard
        \\props: KegProp
        \\marks: KegMark, Hatch
        \\
        \\routine EnterCellar(Hero):
        \\  transition to scene: Wine Cellar
        \\  wait 10 ticks
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();

    var spatial = spatial_mod.SpatialSystem.init(alloc);
    defer spatial.deinit();

    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();

    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    var codegen = Codegen.init(alloc, &world, &spatial);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    // Verify scene entities interned
    const tavern_id = world.lookup_entity("Tavern").?;
    const cellar_id = world.lookup_entity("Wine Cellar").?;

    // Verify waypoints scoped to their respective rooms
    try testing.expectEqual(@as(usize, 2), spatial.graph.count_waypoints_in_room(tavern_id));
    try testing.expectEqual(@as(usize, 2), spatial.graph.count_waypoints_in_room(cellar_id));

    // Verify props scoped to their respective rooms
    try testing.expectEqual(@as(usize, 1), spatial.count_hotspots_in_room(tavern_id));
    try testing.expectEqual(@as(usize, 1), spatial.count_hotspots_in_room(cellar_id));

    // Verify routine compiled and contains transition_scene opcode (0x44)
    const pc = compiled.routine_entries.get("EnterCellar").?;
    const op_byte = compiled.chunk.code.items[pc];
    try testing.expectEqual(@as(u8, @backingInt(Opcode.transition_scene)), op_byte);
    const target_scene_val = std.mem.readInt(u32, compiled.chunk.code.items[pc + 1 ..][0..4], .little);
    try testing.expectEqual(cellar_id.to_int(), target_scene_val);
}

test "P22-01: weaving by notes, reversed notes, in-script weaves, and fizzles end to end" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Player, Brazier, Stone
        \\relation Lit(thing, by)
        \\draft Kindle(C, E, G, E) reverse Douse
        \\draft Mend(D, A, A, D)
        \\
        \\on cue Weave(Player, Kindle, Brazier):
        \\  remember Lit(Brazier, Player)
        \\
        \\on cue Weave(Player, Douse, Brazier):
        \\  forget Lit(Brazier, _)
        \\
        \\routine Ritual(Player):
        \\  wait 1 ticks
        \\  weave Kindle on Brazier
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();
    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();
    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    // Kindle, Douse (declared reverse), Mend (palindrome, no reverse)
    try testing.expectEqual(@as(usize, 3), compiled.drafts.items.len);

    var vm = vm_mod.VM.init(alloc, &world, &compiled.chunk);
    defer vm.deinit();

    const player = world.lookup_entity("Player").?;
    const brazier = world.lookup_entity("Brazier").?;
    const stone = world.lookup_entity("Stone").?;
    const kindle = world.lookup_entity("Kindle").?;
    const lit = world.lookup_relation("Lit").?;

    // Forward notes resolve to Kindle and run its handler.
    try testing.expect((try vm.weave_notes(&compiled, player, .{ .C, .E, .G, .E }, brazier)) != null);
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(brazier, lit, player.to_int()));

    // Reversed notes resolve to Douse: the complementary effect.
    try testing.expect((try vm.weave_notes(&compiled, player, .{ .E, .G, .E, .C }, brazier)) != null);
    _ = try vm.step_tick();
    try testing.expect(!world.has_fact(brazier, lit, null));

    // Unknown notes, a draft with no handler, and a handler-less target all fizzle.
    vm.emitted_cues.clearRetainingCapacity();
    try testing.expect((try vm.weave_notes(&compiled, player, .{ .C, .C, .C, .C }, brazier)) == null);
    try testing.expect((try vm.weave_notes(&compiled, player, .{ .D, .A, .A, .D }, brazier)) == null);
    try testing.expect((try vm.weave_draft(&compiled, player, kindle, stone)) == null);
    // A non-draft entity never reaches a handler, even if one were keyed on its name.
    try testing.expect((try vm.weave_draft(&compiled, player, brazier, brazier)) == null);
    const fizzle_id: u16 = @intCast(world.lookup_entity(draft_mod.WEAVE_FIZZLED_CUE).?.to_int() & 0xFFFF);
    try testing.expectEqual(@as(usize, 4), vm.emitted_cues.items.len);
    for (vm.emitted_cues.items) |c| try testing.expectEqual(fizzle_id, c.cue_id);
    try testing.expect(!world.has_fact(stone, lit, null));

    // In-script weave queues for host re-dispatch instead of running mid-tick.
    _ = try vm.spawn_routine(player, compiled.routine_entries.get("Ritual").?);
    _ = try vm.step_tick(); // wait 1 tick
    _ = try vm.step_tick(); // executes weave opcode
    try testing.expectEqual(@as(usize, 1), vm.pending_weaves.items.len);
    try testing.expectEqual(kindle, vm.pending_weaves.items[0].draft);
    try testing.expectEqual(player, vm.pending_weaves.items[0].caster);
    try testing.expect(!world.has_fact(brazier, lit, null));

    try testing.expectEqual(@as(usize, 1), try vm.dispatch_pending_weaves(&compiled));
    try testing.expectEqual(@as(usize, 0), vm.pending_weaves.items.len);
    _ = try vm.step_tick(); // handler fiber runs
    try testing.expect(world.has_fact(brazier, lit, player.to_int()));
}

test "P69-01: C5 octave notes compile, reverse, and weave end to end" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Maren, Prism
        \\relation Glowing(target)
        \\draft Ascend(C, E, G, C5) reverse Descend
        \\on cue Weave(Maren, Ascend, Prism):
        \\  remember Glowing(Prism)
        \\on cue Weave(Maren, Descend, Prism):
        \\  forget Glowing(Prism)
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var world = try World.init(allocator, 1024 * 1024);
    defer world.deinit();
    var lexer = lexer_mod.Lexer.init(allocator, source);
    defer lexer.deinit();
    var parser = try parser_mod.Parser.init(allocator, &lexer);
    const ast = try parser.parse_program();
    var codegen = Codegen.init(allocator, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    try testing.expect(draft_mod.uses_eighth_note(compiled.drafts.items));
    try testing.expectEqual(@as(usize, 2), compiled.drafts.items.len);

    var vm = vm_mod.VM.init(allocator, &world, &compiled.chunk);
    defer vm.deinit();
    const player = world.lookup_entity("Maren").?;
    const prism = world.lookup_entity("Prism").?;
    const glowing = world.lookup_relation("Glowing").?;

    try testing.expect((try vm.weave_notes(&compiled, player, .{ .C, .E, .G, .C5 }, prism)) != null);
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(prism, glowing, null));

    try testing.expect((try vm.weave_notes(&compiled, player, .{ .C5, .G, .E, .C }, prism)) != null);
    _ = try vm.step_tick();
    try testing.expect(!world.has_fact(prism, glowing, null));
}

test "P69-02: echo draft and literal notes compile and queue pending echoes on VM" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const compiler = @import("../compiler.zig");
    const script =
        \\scene Nave:
        \\  cast: Maren
        \\  props: Bell
        \\draft Ascend(C, E, G, C5) reverse Descend
        \\on cue Uses(Maren, Bell):
        \\  echo Ascend
        \\  echo Descend
        \\  echo(D, F, A, C5)
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(alloc, &world, null, script);
    defer compiled.deinit();

    var vm = vm_mod.VM.init(alloc, &world, &compiled.chunk);
    defer vm.deinit();
    const player = world.lookup_entity("Maren").?;
    const bell = world.lookup_entity("Bell").?;
    const ascend = world.lookup_entity("Ascend").?;
    const descend = world.lookup_entity("Descend").?;

    _ = (try vm.fire_cue(&compiled, "Uses", player, bell, null)).?;
    _ = try vm.step_tick();
    try testing.expectEqual(@as(usize, 3), vm.pending_echoes.items.len);
    try testing.expectEqual(vm_mod.PendingEcho{ .draft = ascend }, vm.pending_echoes.items[0]);
    try testing.expectEqual(vm_mod.PendingEcho{ .draft = descend }, vm.pending_echoes.items[1]);
    try testing.expectEqual(vm_mod.PendingEcho{ .notes = .{ 1, 3, 5, 7 } }, vm.pending_echoes.items[2]);

    // Unconsumed echoes do not accumulate into the following tick.
    _ = try vm.step_tick();
    try testing.expectEqual(@as(usize, 0), vm.pending_echoes.items.len);
}

test "P22-01: saving with undispatched weaves is refused" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = vm_mod.VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const p = try world.intern_entity("Player");
    try vm.pending_weaves.append(.{ .caster = p, .draft = p, .target = p });

    var buf = std.array_list.Managed(u8).init(testing.allocator);
    defer buf.deinit();
    var lw1 = ListWriter.init(&buf);
    try testing.expectError(
        error.PendingWeavesNotDispatched,
        save_mod.write_save_state(testing.allocator, &lw1.writer, &world, null, &vm, .{}),
    );
}

test "P32-28: Option C predicate presence for states without synthetic true entity" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Hero, Flags
        \\scene: Beach
        \\
        \\Tampered is a state.
        \\
        \\now Flags are Tampered
        \\
        \\routine Check(Hero):
        \\  if Flags are Tampered:
        \\    now Flags are not Tampered
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();

    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();

    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    // 1. Verify entity "true" was never interned (D-043, Option C)
    try testing.expect(world.lookup_entity("true") == null);

    const flags = try world.intern_entity("Flags");
    const tampered = try world.intern_relation("Tampered", .set);
    const hero = try world.intern_entity("Hero");

    var vm = vm_mod.VM.init(alloc, &world, &compiled.chunk);
    defer vm.deinit();

    // 2. Execute initial declarative statements (`now Flags are Tampered`)
    if (compiled.initial_entry) |init_pc| {
        _ = try vm.spawn_routine(hero, init_pc);
        _ = try vm.step_tick();
    }

    // Initial statement remembered with object_or_value = 0
    try testing.expect(world.has_fact(flags, tampered, null));
    try testing.expect(world.has_fact(flags, tampered, 0));

    // 3. Execute routine Check on VM to test `if Flags are Tampered:` and `now Flags are not Tampered`
    const entry_pc = compiled.routine_entries.get("Check").?;
    _ = try vm.spawn_routine(hero, entry_pc);
    _ = try vm.step_tick();

    // 4. Verify "now Flags are not Tampered" cleared the state
    try testing.expect(!world.has_fact(flags, tampered, null));

    // 5. Verify host asserting with object_or_value = 0 is immediately recognized
    try world.remember(flags, tampered, 0, 0);
    try testing.expect(world.has_fact(flags, tampered, null));
}

test "P32-30: a scripted choice set suspends, prunes, and resumes at the chosen body" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const dialogue_mod = @import("../dialogue.zig");
    const source =
        \\entity Actor, Host, Coin
        \\relation Carries(holder, item)
        \\
        \\on cue Talk(Actor, Host):
        \\  say Host: "Choose."
        \\  choice "Always":
        \\    say Host: "Always body."
        \\  choice "Only with coin" if Carries(Actor, Coin):
        \\    say Host: "Coin body."
        \\  choice "Without coin" if not Carries(Actor, Coin):
        \\    say Host: "No coin body."
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();
    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();
    var codegen = Codegen.init(alloc, &world, null);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    const actor = try world.intern_entity("Actor");
    const host = try world.intern_entity("Host");
    var vm = vm_mod.VM.init(alloc, &world, &compiled.chunk);
    defer vm.deinit();

    try vm.set_dialogue_speaker(actor, host);
    _ = try vm.fire_cue(&compiled, "Talk", actor, host, null);
    _ = try vm.step_tick();

    const open = vm.dialogue_view().?;
    try testing.expectEqual(@as(usize, 2), open.count);
    try testing.expectEqualStrings("Always", open.text(0));
    try testing.expectEqualStrings("Without coin", open.text(1));
    try testing.expectEqual(host, open.display_speaker);
    try testing.expectEqual(@as(usize, 3), open.branch_count);
    try testing.expect(open.branch(0).active);
    try testing.expect(!open.branch(1).active);
    try testing.expectEqualStrings("Only with coin", open.branch(1).text);
    try testing.expectEqualStrings("missing Carries(Actor, Coin)", open.branch(1).failure);
    try testing.expect(open.branch(2).active);
    try testing.expectEqualStrings("Choose.", world.get_entity_name(EntityId.from_int(vm.emitted_cues.items[0].args[1])).?);

    const selection = (try vm.choose(1)).?;
    try testing.expect(selection.is_scripted());
    _ = try vm.step_tick();
    try testing.expect(vm.dialogue_view() == null);

    var found = false;
    for (vm.emitted_cues.items) |cue| {
        if (world.get_entity_name(EntityId.from_int(cue.args[1]))) |text| {
            if (std.mem.eql(u8, text, "No coin body.")) found = true;
        }
    }
    try testing.expect(found);

    // The same set with the guard true offers the other variant, and a world snapshot carries
    // the open set because every option is a fact (P32-30).
    const coin = try world.intern_entity("Coin");
    try world.remember(actor, try world.intern_relation("Carries", .set), coin.to_int(), 0);
    try vm.set_dialogue_speaker(actor, host);
    _ = try vm.fire_cue(&compiled, "Talk", actor, host, null);
    _ = try vm.step_tick();
    const with_coin = vm.dialogue_view().?;
    try testing.expectEqualStrings("Only with coin", with_coin.text(1));
    try testing.expect(with_coin.branch(1).active);
    try testing.expect(!with_coin.branch(2).active);
    try testing.expectEqualStrings("blocked by Carries(Actor, Coin)", with_coin.branch(2).failure);

    var snap = std.array_list.Managed(u8).init(alloc);
    defer snap.deinit();
    var lw2 = ListWriter.init(&snap);
    try world.save_state(&lw2.writer);
    var stream: std.Io.Reader = .fixed(snap.items);
    try world.restore_state(&stream);
    try testing.expectEqualStrings("Only with coin", vm.dialogue_view().?.text(1));
    try testing.expectEqualStrings("blocked by Carries(Actor, Coin)", vm.dialogue_view().?.branch(2).failure);

    const coin_selection = (try vm.choose(1)).?;
    try testing.expectEqual(@as(u32, 1), coin_selection.index);
    _ = try vm.step_tick();
    try testing.expect(vm.dialogue_view() == null);

    const generated = [_]dialogue_mod.Choice{
        .{ .text = "Parry high.", .action = 11 },
        .{ .text = "Parry low.", .action = 12 },
    };
    _ = try vm.open_generated_dialogue(host, "Choose a guard.", &generated);
    const generated_view = vm.dialogue_view().?;
    try testing.expectEqualStrings("Choose a guard.", generated_view.prompt);
    try testing.expectEqual(@as(u32, 12), generated_view.action(1));
    try testing.expectEqual(@as(usize, 2), generated_view.branch_count);
    try testing.expect(generated_view.branch(0).active);
    const generated_selection = (try vm.choose(1)).?;
    try testing.expect(!generated_selection.is_scripted());
    try testing.expectEqual(@as(u32, 12), generated_selection.action);
}

test "P32-22/P32-24: society and duel declarations compile into executable program data" {
    const testing = std.testing;
    const source =
        \\scene: Test Square
        \\cast: Alice, Merchant, Rival
        \\marks: Home, Market, Square
        \\
        \\society TestSociety:
        \\  need Hunger high 100 1 0 50 trade Merchant 2 20 0 80 30 0 "a meal"
        \\  member Alice 5 working:
        \\    need Hunger 10 none Merchant
        \\    routine working 2 Home, Square
        \\  member Merchant 10 working:
        \\    need Hunger 10 none Merchant
        \\    routine working 2 Market
        \\    merchant Market Goods
        \\    owns Goods
        \\    carries Goods
        \\  gathering Square
        \\  flight Home none 4
        \\  friend Alice Merchant
        \\
        \\duel TestDuel:
        \\  pair Riddle:
        \\    challenge "What speaks without a mouth?"
        \\    reply "An echo."
        \\    variant 1 "Voiceless, I answer."
        \\  fallback "I do not know."
        \\  win 3
        \\  tier Rival 1
        \\  fatigue Inquiries "calm":
        \\    stage AnnoyedWith 2 10 "annoyed"
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var world = try World.init(alloc, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(alloc);
    defer spatial.deinit();
    var lexer = lexer_mod.Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try parser_mod.Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();
    var codegen = Codegen.init(alloc, &world, &spatial);
    var compiled = try codegen.compile(&ast);
    defer compiled.deinit();

    try testing.expectEqual(@as(usize, 1), compiled.societies.items.len);
    var society = try society_mod.Society.init(&world, compiled.societies.items[0].config);
    try testing.expectEqual(@as(usize, 0), society.need_index("Hunger").?);
    const alice = world.lookup_entity("Alice").?;
    try testing.expectEqual(@as(u32, 10), society.get_need(&world, alice, 0));

    try testing.expectEqual(@as(usize, 1), compiled.duels.items.len);
    const duel_decl = &compiled.duels.items[0];
    var duel = try duel_mod.Duel.init(&world, duel_decl.config);
    try duel_decl.apply_tiers(&duel);
    const rival = world.lookup_entity("Rival").?;
    try testing.expectEqual(@as(u32, 1), world.get_property(rival, duel.tier_rel).?);
    var fatigue = try duel_mod.InquiryFatigue.init(&world, duel_decl.fatigue);
    try testing.expectEqual(@as(?usize, null), try fatigue.record(alice, rival));
}

test "P25-01: grid declarations compile into overlays, layouts, and placed marks" {
    const testing = std.testing;
    const host = @import("../host.zig");
    const grid_mod_t = @import("../grid.zig");
    const source =
        \\scene: Great Hall
        \\marks: HallDoor, HallHearth, HallStair
        \\
        \\grid HallFloor in "Great Hall":
        \\  size 4 3
        \\  cell 20
        \\  flammable 1 0 2 2
        \\  flammable 2 1
        \\  liquid 0 2
        \\  blocking 3 0
        \\  place HallDoor 0 0
        \\  place HallStair 3 0
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try @import("../compiler.zig").compile_source(testing.allocator, &world, &spatial, source);
    defer compiled.deinit();

    try testing.expectEqual(@as(usize, 1), compiled.grids.items.len);
    const declaration = compiled.grids.items[0];
    // The 2x2 rectangle and the overlapping single cell expand to four flammable rows.
    try testing.expectEqual(@as(usize, 6), declaration.cells.len);
    const room = world.lookup_entity("Great Hall").?;
    const grid = spatial.grid_in_room(room).?;
    try testing.expectEqual(world.lookup_entity("HallFloor").?, grid.entity);

    // Placed marks sit at cell centres; the unplaced hearth keeps its compiler position.
    const door = spatial.graph.find_waypoint("HallDoor").?;
    const stair = spatial.graph.find_waypoint("HallStair").?;
    try testing.expectEqual(GridCellT{ .x = 0, .y = 0 }, spatial.waypoint_cell(door).?.cell);
    try testing.expectEqual(GridCellT{ .x = 3, .y = 0 }, spatial.waypoint_cell(stair).?.cell);
    try testing.expectEqual(@as(i32, 70), spatial.graph.get_waypoint(stair).?.pos.x);

    try host.initialize_subsystems(&world, &compiled);
    try testing.expect(grid_mod_t.has_attribute(&world, grid, .{ .x = 2, .y = 1 }, .flammable));
    try testing.expect(grid_mod_t.has_attribute(&world, grid, .{ .x = 0, .y = 2 }, .liquid));
    try testing.expect(!grid_mod_t.has_attribute(&world, grid, .{ .x = 0, .y = 0 }, .flammable));
    try testing.expect(spatial.waypoint_blocked(&world, stair));
    try testing.expect(!spatial.waypoint_blocked(&world, door));

    // Seeding is idempotent: a cleared cell stays cleared through re-initialisation.
    try grid_mod_t.set_attribute(&world, grid, .{ .x = 3, .y = 0 }, .blocking, false);
    try host.initialize_subsystems(&world, &compiled);
    try testing.expect(!spatial.waypoint_blocked(&world, stair));
}

const GridCellT = @import("../grid.zig").Cell;

test "P25-01: grid declarations reject malformed and out-of-range layouts" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const bad = [_][]const u8{
        "grid G in Room:\n  cell 10\n",
        "grid G in Room:\n  size 2 2\n",
        "grid G in Room:\n  size 2 2\n  cell 10\n  flammable 1 1 2 1\n",
        "grid G in Room:\n  size 2 2\n  cell 10\n  place Somewhere 2 0\n",
        "grid G in Room:\n  size 2 2\n  cell 10\n  wet 0 0\n",
        "grid G in Room:\n  size 65 64\n  cell 10\n",
        "grid G in Room:\n  size 1 1\n  cell 10\ngrid H in Room:\n  size 1 1\n  cell 10\n",
    };
    for (bad) |source| {
        const result = compiler.check_source(testing.allocator, source);
        try testing.expect(result.diagnostic() != null);
    }

    // A placed mark must exist and belong to the grid's room.
    const misplaced =
        \\scene: Yard
        \\marks: YardGate
        \\
        \\scene: Keep
        \\marks: KeepDoor
        \\
        \\grid KeepFloor in Keep:
        \\  size 2 2
        \\  cell 10
        \\  place YardGate 0 0
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    try testing.expectError(error.GridMarkOutsideRoom, compiler.compile_source(testing.allocator, &world, &spatial, misplaced));
}

test "P33-01: agenda declarations compile and reject malformed agendas" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\agenda WarnOff:
        \\  actor Keeper
        \\  target Hero
        \\  priority 3
        \\  once
        \\  requires Investigated(Hero, Shed)
        \\  unless Warned(_)
        \\agenda Gossip:
        \\  actor Maid
        \\  target Hero
        \\  requires Seen(Hero)
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.agendas.items.len);
    const warn = compiled.agendas.items[0].agenda;
    try testing.expect(warn.once and warn.priority == 3);
    try testing.expectEqual(world.lookup_entity("Shed").?, warn.clauses[0].object.?);
    try testing.expect(warn.clauses[1].subject == null and warn.clauses[1].negated);
    try testing.expectEqualStrings("Gossip", world.get_entity_name(compiled.agendas.items[1].agenda.entity).?);

    const bad = [_][]const u8{
        "agenda A:\n  target Hero\n  requires Seen(Hero)\n",
        "agenda A:\n  actor Keeper\n  requires Seen(Hero)\n",
        "agenda A:\n  actor Keeper\n  target Hero\n",
        "agenda A:\n  actor Hero\n  target Hero\n  requires Seen(Hero)\n",
        "agenda A:\n  actor Keeper\n  target Hero\n  requires Seen(Hero, Shed, Barn)\n",
        "agenda A:\n  actor Keeper\n  target Hero\n  wants Seen(Hero)\n",
        "agenda A:\n  actor K\n  target H\n  requires S(H)\nagenda A:\n  actor K\n  target H\n  requires S(H)\n",
    };
    for (bad) |source| try testing.expect(compiler.check_source(testing.allocator, source).diagnostic() != null);
}

test "P26-01: command and alias declarations compile and reject malformed ones" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\command Pours: "pour <thing> into <thing>"
        \\command Takes: "take <thing>"
        \\alias ExposureSlip: "Plate Slip", "receipt"
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.commands.items.len);
    const pour = try compiled.commands.items[0].frame();
    try testing.expectEqualStrings("Pours", pour.cue);
    try testing.expectEqual(@as(usize, 2), pour.slots());
    try testing.expectEqual(@as(usize, 1), compiled.aliases.items.len);
    const alias = compiled.aliases.items[0];
    try testing.expectEqual(world.lookup_entity("ExposureSlip").?, alias.entity);
    try testing.expectEqualStrings("plate slip", alias.phrases[0]); // stored lowercase

    const bad = [_][]const u8{
        "command Pours: \"<thing> into <thing>\"\n",
        "command Pours: \"give <thing> <thing>\"\n",
        "command Pours: pour\n",
        "alias Slip: \"\"\n",
        "alias Slip:\n",
    };
    for (bad) |source| try testing.expect(compiler.check_source(testing.allocator, source).diagnostic() != null);
}

test "P23-01: degradation declarations compile into executable container profiles" {
    const testing = std.testing;
    const source =
        \\degradation TestProfile:
        \\  substance TestReagent
        \\  stage Sound 3
        \\  stage Etched 2
        \\  stage Failed 0
        \\  vessel TestVial 8 5 Sound
        \\  spill 2
        \\  relations HoldsReagent ReagentVolume VialState ReagentExposure VialFailedAt
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try @import("../compiler.zig").compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();

    try testing.expectEqual(@as(usize, 1), compiled.degradations.items.len);
    const declaration = &compiled.degradations.items[0];
    try testing.expectEqual(@as(u32, 2), declaration.config.spill_per_moving_tick);
    const system = try container_mod.ContainerSystem.init(&world, declaration.config);
    const vial = world.lookup_entity("TestVial").?;
    try testing.expectEqual(world.lookup_entity("Sound").?.to_int(), world.get_property(vial, system.rel.stage).?);
    try testing.expectEqual(@as(u32, 5), world.get_property(vial, system.rel.volume).?);
    try testing.expectEqualStrings("VialState", world.get_relation_meta(system.rel.stage).?.name);
}

test "P24-01: selecting a path asserts its facts and mutes inactive routines" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Hero
        \\relation ChosenWits(flag)
        \\relation ChosenFists(flag)
        \\relation WitsSolved(flag)
        \\relation FistsSolved(flag)
        \\path Wits:
        \\  remember ChosenWits(Hero)
        \\  routine WitsPlan(Hero):
        \\    remember WitsSolved(Hero)
        \\path Fists:
        \\  remember ChosenFists(Hero)
        \\  routine FistsPlan(Hero):
        \\    remember FistsSolved(Hero)
    ;

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try @import("../compiler.zig").compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();

    try testing.expect(compiled.find_path("Wits") != null);
    try testing.expect(compiled.find_path("Fists") != null);

    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();

    const selected = try vm.select_path(&compiled, "Wits");
    try testing.expect(selected != null);
    _ = try vm.step_tick(); // Run the path's fact initializer.

    const hero = world.lookup_entity("Hero").?;
    const wits = world.lookup_entity("Wits").?;
    const path_active = world.lookup_relation("PathActive").?;
    const chosen_wits = world.lookup_relation("ChosenWits").?;
    try testing.expect(world.has_fact(wits, path_active, null));
    try testing.expect(world.has_fact(hero, chosen_wits, null));

    _ = try vm.spawn_routine(hero, compiled.routine_entries.get("WitsPlan").?);
    _ = try vm.spawn_routine(hero, compiled.routine_entries.get("FistsPlan").?);
    _ = try vm.step_tick();

    const wits_solved = world.lookup_relation("WitsSolved").?;
    const fists_solved = world.lookup_relation("FistsSolved").?;
    try testing.expect(world.has_fact(hero, wits_solved, null));
    try testing.expect(!world.has_fact(hero, fists_solved, null));

    // Paths are final (D-103): another path is refused, the same one again is a no-op.
    try testing.expectError(error.PathAlreadyChosen, vm.select_path(&compiled, "Fists"));
    try testing.expect((try vm.select_path(&compiled, "Wits")) == null);
    try testing.expect(!world.has_fact(world.lookup_entity("Fists").?, path_active, null));
}

test "P24-02: active path mutates obstacle facts and prunes rival dialogue choices" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const source =
        \\entity Hero, Host, BackAlley, SafeRoute
        \\relation WaypointBlocked(mark)
        \\relation Trapped(actor)
        \\path Wits:
        \\  remember WaypointBlocked(BackAlley)
        \\  remember Trapped(Hero)
        \\path Fists:
        \\  remember WaypointBlocked(SafeRoute)
        \\on cue Talk(Hero, Host):
        \\  choice "Study the ledger" if PathActive(Wits):
        \\    say Host: "The ledger is open."
        \\  choice "Break the lock" if PathActive(Fists):
        \\    say Host: "The lock gives way."
        \\  choice "Leave":
        \\    say Host: "Later."
    ;

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try @import("../compiler.zig").compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();

    const hero = world.lookup_entity("Hero").?;
    const host = world.lookup_entity("Host").?;
    const back_alley = world.lookup_entity("BackAlley").?;
    const wits = world.lookup_entity("Wits").?;
    const blocked = world.lookup_relation("WaypointBlocked").?;
    const trapped = world.lookup_relation("Trapped").?;
    const path_active = world.lookup_relation("PathActive").?;

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const portal = try world.intern_entity("Portal");
    const room = EntityId.from_int(1);
    const back_alley_wp = try spatial.graph.add_waypoint(room, 0, 0, "BackAlley");
    try spatial.register_portal(portal, room, back_alley_wp);
    try spatial.register_entity(hero, back_alley_wp, 2);
    try testing.expect(spatial.can_access_portal(&world, hero));

    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try vm.set_dialogue_speaker(hero, host);

    _ = try vm.select_path(&compiled, "Wits");
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(wits, path_active, null));
    try testing.expect(world.has_fact(back_alley, blocked, null));
    try testing.expect(world.has_fact(hero, trapped, null));
    try testing.expect(!spatial.can_access_portal(&world, hero));

    _ = try vm.fire_cue(&compiled, "Talk", hero, host, null);
    _ = try vm.step_tick();

    const open = vm.dialogue_view().?;
    try testing.expectEqual(@as(usize, 2), open.count);
    try testing.expectEqualStrings("Study the ledger", open.text(0));
    try testing.expectEqualStrings("Leave", open.text(1));

    _ = world.forget(hero, trapped, null);
    try testing.expect(spatial.can_access_portal(&world, hero));
}

test "P28-03: score declarations compile, seed scene facts, and play and stop by World facts" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const host = @import("../host.zig");
    const display = @import("../display.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\score Calm:
        \\  lead "t96 o5 l8 c e g e"
        \\  bass "o3 c2 g2"
        \\  drums "k4 h4"
        \\  scene Gatehouse
        \\score Chase: "t160 o5 l16 L c d e d"
        \\transition to scene Gatehouse
        \\routine Watch(Warden):
        \\  wait 2 ticks
        \\  play score Chase
        \\  wait 2 ticks
        \\  transition to scene Rampart
        \\  wait 2 ticks
        \\  stop score
        \\  wait 2 ticks
        \\  transition to scene Gatehouse
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.scores.items.len);
    const calm = compiled.scores.items[0];
    try testing.expectEqualStrings("Calm", calm.name);
    try testing.expectEqualStrings("o3 c2 g2", calm.parts[1]);
    try testing.expectEqualStrings("", calm.parts[2]);
    try testing.expectEqualStrings("Gatehouse", calm.scenes[0]);
    // The one-line form is a lead-only score with no scenes.
    try testing.expectEqualStrings("t160 o5 l16 L c d e d", compiled.scores.items[1].parts[0]);
    try testing.expectEqual(@as(usize, 0), compiled.scores.items[1].scenes.len);
    // `PlayingScore` is a property, so a second `play score` replaces the first.
    try testing.expectEqual(world_mod.RelationType.property, world.get_relation_meta(world.lookup_relation("#PlayingScore").?).?.rel_type);

    var vm = @import("../vm.zig").VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try host.run_initial_statements(&world, &vm, &compiled);
    const calm_id = world.lookup_entity("Calm").?;
    const chase_id = world.lookup_entity("Chase").?;
    try testing.expectEqual(@as(?EntityId, calm_id), display.current_score_entity(&world, vm.current_scene));

    const warden = try world.intern_entity("Warden");
    _ = try vm.spawn_routine(warden, compiled.routine_entries.get("Watch").?);
    var snapshot = std.array_list.Managed(u8).init(testing.allocator);
    defer snapshot.deinit();
    var seen = std.array_list.Managed(?EntityId).init(testing.allocator);
    defer seen.deinit();
    for (0..12) |t| {
        _ = try host.tick(&vm, &compiled);
        const now = display.current_score_entity(&world, vm.current_scene);
        if (seen.items.len == 0 or seen.items[seen.items.len - 1] != now) try seen.append(now);
        var lw3 = ListWriter.init(&snapshot);
        if (t == 3) try world.save_state(&lw3.writer);
    }
    // Calm, then the Chase override, which persists into the Rampart (no scene score there);
    // `stop score` in the Rampart leaves silence, and the Gatehouse brings Calm back.
    try testing.expectEqualSlices(?EntityId, &.{ calm_id, chase_id, null, calm_id }, seen.items);

    // A rewind restores the override along with the rest of the World.
    var stream: std.Io.Reader = .fixed(snapshot.items);
    try world.restore_state(&stream);
    try testing.expectEqual(@as(?EntityId, chase_id), display.current_score_entity(&world, vm.current_scene));
}

test "P28-03: score errors name the script position, the part, and the rule broken" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const Case = struct { source: []const u8, line: u32, column: u32, message: []const u8 };
    const cases = [_]Case{
        // `x` is MML column 4; the string's quote is at script column 8, so `x` is at 12.
        .{ .source = "score A:\n  lead \"c4 x\"\n", .line = 2, .column = 12, .message = "score 'A' lead: unknown MML command" },
        .{ .source = "score A: \"o4 k\"\n", .line = 1, .column = 14, .message = "score 'A' lead: drum letters k, s, and h belong on a percussion track" },
        .{ .source = "score A:\n  drums \"c4\"\n", .line = 2, .column = 10, .message = "score 'A' drums: a percussion track plays k, s, and h, not notes" },
        .{ .source = "score A:\n  tune \"c\"\n", .line = 2, .column = 3, .message = "unknown score directive 'tune'; use lead, bass, chords, drums, scene, jump, fade, or leave at mark" },
        .{ .source = "score A:\n  lead \"c\"\n  lead \"d\"\n", .line = 3, .column = 3, .message = "score 'A' declares lead twice" },
        .{ .source = "score A:\n  bass c\n", .line = 2, .column = 8, .message = "score 'A' bass needs an MML string" },
        .{ .source = "score A: \"c\"\nscore A: \"d\"\n", .line = 3, .column = 1, .message = "score 'A' is declared twice" },
        .{ .source = "score A:\n  scene Hall\nscore B:\n  scene Hall\n", .line = 5, .column = 1, .message = "scene 'Hall' already plays score 'A'" },
        .{ .source = "routine R(X):\n  play score Missing\n", .line = 2, .column = 14, .message = "play of undeclared score 'Missing'" },
        // Marks (P63-02, D-300): one time in every part, never inside a repeat.
        .{ .source = "score A:\n  lead \"c2 !Turn c2\"\n  bass \"c4 !Turn c2\"\n", .line = 3, .column = 12, .message = "score 'A' bass: a mark falls at one time in every part" },
        .{ .source = "score A: \"[c !A]2\"\n", .line = 1, .column = 14, .message = "score 'A' lead: a mark cannot sit inside a repeat" },
        // Jumps (P63-03, D-302): between the score's own marks, guarded by named things.
        .{ .source = "score A:\n  lead \"c !X c\"\n  jump X to Y while Lit(Lamp)\n", .line = 3, .column = 3, .message = "score 'A' jumps by 'Y', which is not one of its marks" },
        .{ .source = "score A:\n  lead \"c !X c\"\n  jump X to X while Lit(lamp)\n", .line = 3, .column = 3, .message = "score 'A' jump guards with a fact of named things, not 'lamp'" },
        // Layers (P63-04, D-303): a score with marks, a fade of at most 64 beats.
        .{ .source = "score A:\n  lead \"c c\" while Lit(Lamp)\n", .line = 2, .column = 14, .message = "score 'A' has a layer but no mark for it to change at" },
        .{ .source = "score A:\n  lead \"!X c\" while Lit(Lamp) fade 65\n", .line = 2, .column = 15, .message = "score 'A' lead fades over at most 64 beats" },
        .{ .source = "score A:\n  lead \"!X c\" while Lit(lamp)\n", .line = 2, .column = 15, .message = "score 'A' layer guards with a fact of named things, not 'lamp'" },
        // Score changes (P63-05, D-304): a mark to leave at, and a mark of the score jumped into.
        .{ .source = "score A:\n  lead \"c c\"\n  leave at mark\n", .line = 3, .column = 3, .message = "score 'A' leaves at a mark but has none" },
        .{ .source = "score A:\n  lead \"c !X c\"\n  jump X to B Y while Lit(Lamp)\n", .line = 3, .column = 3, .message = "score 'A' jumps into undeclared score 'B'" },
        .{ .source = "score A:\n  lead \"c !X c\"\n  jump X to B Y while Lit(Lamp)\nscore B:\n  lead \"c !Z c\"\n", .line = 3, .column = 3, .message = "score 'A' jumps to 'Y', which is not a mark of score 'B'" },
        // Fades (P63-06, D-305): a mark to start at, and targets in range.
        .{ .source = "score A:\n  lead \"c c\"\n  fade drums to 20 while Lit(Lamp)\n", .line = 3, .column = 3, .message = "score 'A' has a fade line but no mark for it to start at" },
        .{ .source = "score A:\n  lead \"c !X c\"\n  fade tempo to 500 while Lit(Lamp)\n", .line = 3, .column = 3, .message = "fade tempo goes to 25 to 400 percent" },
        .{ .source = "score A:\n  lead \"c !X c\"\n  fade pitch to 2 while Lit(Lamp)\n", .line = 3, .column = 3, .message = "fade moves lead, bass, chords, drums, tempo, or transpose, not 'pitch'" },
        .{ .source = "routine R(X):\n  fade music transpose to 30\n", .line = 2, .column = 3, .message = "fade transpose goes to -24 to 24 semitones" },
        .{ .source = "routine R(X):\n  fade music lead to 50 over 65\n", .line = 2, .column = 3, .message = "fade lead takes at most 64 beats" },
    };
    for (cases) |case| {
        const res = compiler.check_source(testing.allocator, case.source);
        const d = res.diagnostic() orelse {
            std.debug.print("expected an error for: {s}\n", .{case.source});
            return error.TestExpectedError;
        };
        try testing.expectEqualStrings(case.message, d.message);
        try testing.expectEqual(case.line, d.line);
        try testing.expectEqual(case.column, d.column);
    }
    // `stop animate` still parses beside `stop score`.
    try testing.expect(compiler.check_source(testing.allocator, "score A: \"c\"\nroutine R(X):\n  stop score\n  stop animate Sway\n  play score A\n").is_valid);
}

test "P38-01: documented core statements parse and compile" {
    const testing = std.testing;
    const source =
        \\scene: Audit Room
        \\cast: Hero
        \\props: Key
        \\marks: Door
        \\entity Ready, Calm, Wave
        \\relation Carries(holder, item)
        \\relation Seen(who)
        \\property Mood(who, value)
        \\draft Signal(C, D, E, F) reverse Silence
        \\score Audit: "t120 o4 l4 L c"
        \\routine Audit(Hero):
        \\  remember Carries(Hero, Key) for 2 ticks
        \\  forget Carries(Hero, Key)
        \\  now Hero is Ready
        \\  Hero is not Ready
        \\  walk Hero to Door
        \\  face Hero towards Door
        \\  wait 1 ticks
        \\  wait until not Seen(Hero)
        \\  if Carries[Hero, Key]:
        \\    say Hero to Key: "Found it."
        \\  if roll 1d6 >= 1:
        \\    animate(Hero, Wave)
        \\  interrupt Hero with:
        \\    animate Wave
        \\    stop animate Wave
        \\    resume previous action
        \\  choice "Continue":
        \\    weave Signal on Door
        \\  play score Audit
        \\  stop score
        \\  transition to scene: Audit Room
        \\during Crowd:
        \\  loop:
        \\    wait 1 ticks
        \\    done
    ;

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try @import("../compiler.zig").compile_source(testing.allocator, &world, &spatial, source);
    defer compiled.deinit();

    try testing.expect(compiled.routine_entries.contains("Audit"));
    try testing.expect(compiled.routine_entries.contains("Crowd"));
    try testing.expectEqual(@as(usize, 1), compiled.scores.items.len);
}

test "P44-01: goal declarations compile and reject malformed goals" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Hero, TelescopeLog
        \\relation Carries(holder, item)
        \\relation Read(who, item)
        \\scene: PlateArchive
        \\props: ExposureSlip
        \\marks: Archive
        \\goal RecoverThePlate:
        \\  need TakeTheSlip:
        \\    met Carries(Hero, ExposureSlip)
        \\    hint 2 "Your notebook names the slip."
        \\  need ReadTheLog after TakeTheSlip:
        \\    met Read(Hero, TelescopeLog)
        \\    room Archive
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.goals.items.len);
    const goal = compiled.goals.items[0].goal;
    try testing.expectEqualStrings("RecoverThePlate", world.get_entity_name(goal.entity).?);
    try testing.expectEqual(@as(usize, 2), goal.needs.len);
    const take = goal.needs[0];
    try testing.expectEqualStrings("TakeTheSlip", world.get_entity_name(take.entity).?);
    try testing.expectEqualStrings("Carries", take.relation);
    try testing.expectEqual(world.lookup_entity("Hero").?, take.subject.?);
    try testing.expectEqual(world.lookup_entity("ExposureSlip").?, take.object.?);
    // No `room` line: the scene that declares the prop sets the room.
    try testing.expectEqualStrings("PlateArchive", world.get_entity_name(take.room.?).?);
    try testing.expectEqual(@as(usize, 1), take.hints.len);
    try testing.expectEqual(hint_mod.Tier.thing, take.hints[0].tier);
    try testing.expectEqualStrings("Your notebook names the slip.", take.hints[0].text);
    try testing.expectEqual(@as(usize, 1), goal.needs[1].after.len);
    try testing.expectEqual(take.entity, goal.needs[1].after[0]);
    try testing.expectEqualStrings("Archive", world.get_entity_name(goal.needs[1].room.?).?);

    const bad = [_][]const u8{
        "goal G:\n  need A:\n    room Shed\n",
        "goal G:\n  need A:\n    met Seen(Hero)\n    room Shed\n  need A:\n    met Seen(Hero)\n    room Shed\n",
        "goal G:\n  need A:\n    met Seen(Hero)\n    room Shed\n    hint 0 \"no\"\n",
        "goal G:\n  need A:\n    met Seen(Hero)\n    room Shed\n    hint 2 \"one\"\n    hint 2 \"two\"\n",
        "goal G:\n  need A:\n    met Seen(Hero)\n    room Shed\n    wants X\n",
        "goal G:\n  need A after B:\n    met Seen(Hero)\n    room Shed\n",
        "goal G:\n  need A after B:\n    met Seen(Hero)\n    room Shed\n  need B after A:\n    met Seen(Shed)\n    room Shed\n",
    };
    for (bad) |source| try testing.expect(compiler.check_source(testing.allocator, source).diagnostic() != null);
}

test "P44-02: count and points conditions compile and read the fact table" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const compiler = @import("../compiler.zig");
    const source =
        \\entity Hero
        \\relation Clue(clue, points)
        \\relation SawEnough(who)
        \\relation WeighedEnough(who)
        \\relation Wrong(who)
        \\routine Audit(Hero):
        \\  if 2 of Clue(_):
        \\    remember SawEnough(Hero)
        \\  if 6 points of Clue(_):
        \\    remember WeighedEnough(Hero)
        \\  if 1 of Clue(Missing):
        \\    remember Wrong(Hero)
    ;

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();

    const clue = world.lookup_relation("Clue").?;
    try world.remember(try world.intern_entity("Diary"), clue, 3, 0);
    try world.remember(try world.intern_entity("Ledger"), clue, 4, 0);

    const hero = world.lookup_entity("Hero").?;
    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(hero, compiled.routine_entries.get("Audit").?);
    _ = try vm.step_tick();

    try testing.expect(world.has_fact(hero, world.lookup_relation("SawEnough").?, null));
    try testing.expect(world.has_fact(hero, world.lookup_relation("WeighedEnough").?, null));
    try testing.expect(!world.has_fact(hero, world.lookup_relation("Wrong").?, null));

    const bad = [_][]const u8{
        "entity Hero\nrelation Clue(clue, points)\nroutine A(Hero):\n  if 2 Clue(_):\n    wait 1 ticks\n",
        "entity Hero\nrelation Clue(clue, points)\nroutine A(Hero):\n  if 2 of Clue():\n    wait 1 ticks\n",
        "entity Hero\nrelation Clue(clue, points)\nroutine A(Hero):\n  if 2 points Clue(_):\n    wait 1 ticks\n",
        "entity Hero\nrelation Clue(clue, points)\nroutine A(Hero):\n  if 2 of Clue(Hero, _, Extra):\n    wait 1 ticks\n",
    };
    for (bad) |text| try testing.expect(compiler.check_source(testing.allocator, text).diagnostic() != null);
}

test "P44-04: a spellbook compiles into tiered words and a resolvable spell" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Maren
        \\spellbook Grimoire:
        \\  power Spark, Forge
        \\  element Ember, Water
        \\  form Bolt, Ward
        \\  spell Kindle: Forge, Ember, Bolt
        \\  spell Quench: Spark, Water, Ward
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.spellbooks.items.len);
    const book = &compiled.spellbooks.items[0].book;
    try testing.expectEqualStrings("Grimoire", world.get_entity_name(book.entity).?);
    try testing.expectEqual(@as(usize, 6), book.words.len);
    try testing.expectEqual(spell_mod.Kind.element, book.words[2].kind);
    try testing.expectEqual(@as(u16, 1), book.words[2].tier);
    try testing.expectEqual(@as(u16, 2), book.words[3].tier);
    const forge = world.lookup_entity("Forge").?;
    const ember = world.lookup_entity("Ember").?;
    const bolt = world.lookup_entity("Bolt").?;
    const kindle = world.lookup_entity("Kindle").?;
    try testing.expectEqual(kindle, spell_mod.resolve(book, forge, ember, bolt).?.entity);
    try testing.expectEqual(kindle, spell_mod.named(book, kindle).?.entity);
    // Words are entities, so a handler or a typed line can name one.
    try testing.expectEqualStrings("Ward", world.get_entity_name(book.words[5].entity).?);
}

test "P44-05: a decision compiles into trigger lines and scored options" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Maren
        \\relation Turn(who)
        \\relation SuitLed(suit)
        \\relation High(card)
        \\decision LeadAtTable:
        \\  actor Maren
        \\  fires CardPlayed
        \\  requires Turn(Maren)
        \\  option SaltTwo:
        \\    picks 4 when SuitLed(Salt)
        \\    drops 2 when High(SaltThree)
        \\  option ReedOne:
        \\    picks 1 when SuitLed(Reed)
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.decisions.items.len);
    const decision = &compiled.decisions.items[0].decision;
    try testing.expectEqualStrings("LeadAtTable", world.get_entity_name(decision.entity).?);
    try testing.expectEqualStrings("Maren", world.get_entity_name(decision.actor).?);
    try testing.expectEqualStrings("CardPlayed", world.get_entity_name(decision.cue).?);
    try testing.expectEqual(@as(usize, 1), decision.clauses.len);
    try testing.expectEqualStrings("Turn", decision.clauses[0].relation);
    try testing.expectEqual(world.lookup_entity("Maren").?, decision.clauses[0].subject.?);
    try testing.expect(decision.clauses[0].object == null);
    try testing.expectEqual(@as(usize, 2), decision.options.len);
    try testing.expectEqual(@as(usize, 2), decision.options[0].picks.len);
    try testing.expectEqual(@as(i32, 4), decision.options[0].picks[0].points);
    try testing.expectEqualStrings("SuitLed", decision.options[0].picks[0].clause.relation);
    try testing.expectEqual(@as(i32, -2), decision.options[0].picks[1].points);
    try testing.expectEqualStrings("High", decision.options[0].picks[1].clause.relation);
    try testing.expectEqual(world.lookup_entity("SaltThree").?, decision.options[0].picks[1].clause.subject.?);
    try testing.expectEqualStrings("ReedOne", world.get_entity_name(decision.options[1].entity).?);
}

test "P45-01: an author-declared axis compiles into a bounded property with signed values" {
    const testing = std.testing;
    const vm_mod = @import("../vm.zig");
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    // Neither axis name is known to the engine: the script alone declares them.
    var compiled = try compiler.compile_source(testing.allocator, &world, null,
        \\entity Oswin, Ines
        \\axis Justice between Cruelty and Leniency
        \\axis Candour between Bluntness and "Flattering Lies"
        \\remember Justice(Oswin, 8)
        \\remember Candour(Oswin, -3)
        \\remember Justice(Ines, -10)
        \\routine Soften(Oswin):
        \\  remember Justice(Oswin, 2)
        \\  if Candour(Oswin, -3):
        \\    remember Candour(Oswin, 10)
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.axes.items.len);
    const justice = compiled.axes.items[0];
    const candour = compiled.axes.items[1];
    try testing.expectEqualStrings("Justice", world.get_relation_meta(justice.relation).?.name);
    try testing.expectEqual(world_mod.RelationType.property, world.get_relation_meta(candour.relation).?.rel_type);
    try testing.expectEqualStrings("Bluntness", world.get_entity_name(candour.poles[0]).?);
    try testing.expectEqualStrings("Flattering Lies", world.get_entity_name(candour.poles[1]).?);

    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    const oswin = world.lookup_entity("Oswin").?;
    const ines = world.lookup_entity("Ines").?;
    _ = try vm.spawn_routine(oswin, compiled.initial_entry.?);
    _ = try vm.step_tick();
    try testing.expectEqual(@as(i32, 8), value_mod.value_of(&world, oswin, justice).?);
    try testing.expectEqual(@as(i32, -3), value_mod.value_of(&world, oswin, candour).?);
    try testing.expectEqual(@as(i32, -10), value_mod.value_of(&world, ines, justice).?);

    // A later write overwrites the one row (D-007), and a negative literal in a condition
    // matches the stored value.
    _ = try vm.spawn_routine(oswin, compiled.routine_entries.get("Soften").?);
    _ = try vm.step_tick();
    try testing.expectEqual(@as(i32, 2), value_mod.value_of(&world, oswin, justice).?);
    try testing.expectEqual(@as(i32, 10), value_mod.value_of(&world, oswin, candour).?);
    var rows: usize = 0;
    const slice = world.facts.slice();
    for (slice.items(.subject)[0..world.facts.len], slice.items(.relation)[0..world.facts.len]) |subject, relation| {
        if (subject == oswin and (relation == justice.relation or relation == candour.relation)) rows += 1;
    }
    try testing.expectEqual(@as(usize, 2), rows);
}

test "P45-01: axis declarations and values are range-checked at compile time" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const cases = [_]struct { source: []const u8, message: []const u8, line: u32, column: u32 }{
        .{ .source = "axis Mercy between Vengeance and Leniency\nremember Mercy(Oswin, 11)", .message = "a value on an axis needs a character and a whole number from -10 to +10", .line = 2, .column = 23 },
        .{ .source = "axis Mercy between Vengeance and Leniency\nremember Mercy(Oswin, -11)", .message = "a value on an axis needs a character and a whole number from -10 to +10", .line = 2, .column = 23 },
        .{ .source = "axis Mercy between Vengeance and Leniency\nremember Mercy(Oswin, Kindly)", .message = "a value on an axis needs a character and a whole number from -10 to +10", .line = 2, .column = 23 },
        .{ .source = "axis Mercy between Vengeance and Leniency\nremember Mercy(Oswin)", .message = "a value on an axis needs a character and a whole number from -10 to +10", .line = 2, .column = 10 },
        .{ .source = "axis Mercy between Vengeance and Leniency\nroutine Judge(Oswin):\n  if Mercy(Oswin, 12):\n    wait 1 ticks", .message = "a value on an axis needs a character and a whole number from -10 to +10", .line = 3, .column = 19 },
        .{ .source = "axis Mercy between Vengeance and Leniency\nwhen Mercy(Oswin, 40):\n  remember Pardoned(Oswin)", .message = "a value on an axis needs a character and a whole number from -10 to +10", .line = 2, .column = 19 },
        .{ .source = "property Mood(who, value)\nremember Mood(Oswin, -3)", .message = "only a value on a declared axis may be negative", .line = 2, .column = 22 },
        .{ .source = "property Mercy(who, value)\naxis Mercy between Vengeance and Leniency", .message = "invalid axis; its name is already a relation, or the script declares too many axes", .line = 2, .column = 6 },
        .{ .source = "axis Mercy between Vengeance and Leniency\naxis Mercy between Spite and Softness", .message = "axis 'Mercy' is declared twice", .line = 2, .column = 38 },
        .{ .source = "axis Mercy from Vengeance to Leniency", .message = "axis 'Mercy' expects 'between <Pole> and <Pole>'", .line = 1, .column = 17 },
        .{ .source = "axis Mercy between Vengeance or Leniency", .message = "axis 'Mercy' expects 'and' between its two poles", .line = 1, .column = 30 },
        .{ .source = "axis Mercy between Vengeance and Vengeance", .message = "axis 'Mercy' names 'Vengeance' as both poles", .line = 1, .column = 43 },
    };
    for (cases) |case| {
        const result = compiler.check_source(testing.allocator, case.source);
        errdefer std.debug.print("diagnostic source:\n{s}\ngot: {s} at {d}:{d}\n", .{ case.source, result.message(), result.line, result.column });
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
        try testing.expectEqual(case.column, result.column);
    }
    // The ends of the range are values an axis holds.
    try testing.expect(compiler.check_source(testing.allocator, "axis Mercy between Vengeance and Leniency\nremember Mercy(A, 10)\nremember Mercy(B, -10)\nremember Mercy(C, 0)").is_valid);
}

test "P45-02: red lines compile per character and are checked against its decisions" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const decision =
        \\decision Judge:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  option Execute:
        \\    picks 9 when Stole(Thief)
        \\  option BurnGranary:
        \\    picks 4 when Stole(Thief)
        \\  option Pardon:
        \\    picks 2 when Hungry(Thief)
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, null, decision ++
        \\red lines Oswin: Execute, BurnGranary
    );
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.red_lines.items.len);
    const set = compiled.red_lines.items[0].red_lines;
    try testing.expectEqualStrings("Oswin", world.get_entity_name(set.actor).?);
    try testing.expectEqual(@as(usize, 2), set.options.len);
    try testing.expectEqualStrings("BurnGranary", world.get_entity_name(set.options[1]).?);

    const cases = [_]struct { source: []const u8, message: []const u8, line: u32 }{
        .{ .source = decision ++ "red lines Oswin: Exectue", .message = "invalid red lines; each must name an option a decision offers that character, and a decision needs one option left", .line = 11 },
        .{ .source = decision ++ "red lines Ines: Execute", .message = "invalid red lines; each must name an option a decision offers that character, and a decision needs one option left", .line = 11 },
        .{ .source = decision ++ "red lines Oswin: Execute, BurnGranary, Pardon", .message = "invalid red lines; each must name an option a decision offers that character, and a decision needs one option left", .line = 11 },
        .{ .source = decision ++ "red lines Oswin: Execute\nred lines Oswin: Pardon", .message = "red lines for 'Oswin' are declared twice", .line = 12 },
        .{ .source = decision ++ "red lines Oswin:", .message = "red lines for 'Oswin' name no option", .line = 11 },
        .{ .source = decision ++ "red lines Oswin Execute", .message = "red lines for 'Oswin Execute' expect ':' and the options it never takes", .line = 11 },
    };
    for (cases) |case| {
        const result = compiler.check_source(testing.allocator, case.source);
        errdefer std.debug.print("diagnostic source:\n{s}\ngot: {s} at {d}:{d}\n", .{ case.source, result.message(), result.line, result.column });
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
    }
}

test "P45-03: a dilemma compiles its axes, leans, and five tiers, and refuses a gap" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const axes =
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Indulgence
        \\
    ;
    const head =
        \\dilemma StolenBread:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  leans 3 toward Justice when Criminal(Thief)
        \\  leans 4 toward Mercy unless Fed(Town)
        \\
    ;
    const tiers =
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Show me why." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  strong Mercy: "Let him go." -> Pardon
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, null, axes ++ head ++ tiers);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.dilemmas.items.len);
    const d = compiled.dilemmas.items[0].dilemma;
    try testing.expectEqualStrings("Justice", world.get_relation_meta(d.axis).?.name);
    try testing.expectEqualStrings("Mercy", world.get_relation_meta(d.counter).?.name);
    try testing.expectEqual(@as(i32, 3), d.leans[0].points);
    try testing.expectEqual(@as(i32, -4), d.leans[1].points);
    try testing.expect(d.leans[1].clause.negated);
    try testing.expectEqualStrings("Hang", world.get_entity_name(d.responses[0].action).?);
    try testing.expectEqualStrings("Show me why.", world.get_entity_name(d.responses[2].line).?);
    try testing.expectEqualStrings("Pardon", world.get_entity_name(d.responses[4].action).?);

    // Tier lines may come in any order; the compiler orders them by axis.
    var reordered = try compiler.compile_source(testing.allocator, &world, null, axes ++ head ++
        \\  strong Mercy: "Let him go." -> Pardon
        \\  neutral: "Show me why." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  strong Justice: "The law is the law." -> Hang
    );
    defer reordered.deinit();
    try testing.expectEqualStrings("Fine", world.get_entity_name(reordered.dilemmas.items[0].dilemma.responses[3].action).?);

    const no_strong_mercy =
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Show me why." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
    ;
    const cases = [_]struct { source: []const u8, message: []const u8, line: u32 }{
        .{ .source = axes ++ head ++ no_strong_mercy, .message = "dilemma 'StolenBread' has no line for the strong Mercy tier", .line = 3 },
        .{ .source = axes ++ head ++ tiers ++ "  neutral: \"Again.\" -> Wait\n", .message = "dilemma 'StolenBread' gives the neutral tier twice", .line = 15 },
        .{ .source = axes ++ head ++ "  leans 3 toward Greed when Rich(Thief)\n" ++ tiers, .message = "dilemma 'StolenBread' leans toward 'Greed', which it does not weigh", .line = 10 },
        .{ .source = axes ++ head ++ "  leans 11 toward Justice when Rich(Thief)\n" ++ tiers, .message = "dilemma 'StolenBread' leans more than 10 or less than 1; use 1 to 10", .line = 10 },
        .{ .source = "axis Justice between Cruelty and Leniency\n" ++ head ++ tiers, .message = "a dilemma weighs an axis that no 'axis' line declares", .line = 6 },
        .{ .source = axes ++ "red lines Oswin: Hang\ndecision Gallows:\n  actor Oswin\n  fires Hanged\n  requires Accused(Thief)\n  option Hang:\n    picks 1 when Accused(Thief)\n  option Spare:\n    picks 1 when Accused(Thief)\n" ++ head ++ tiers, .message = "this action is on the actor's red lines, so no tier may take it", .line = 19 },
    };
    for (cases) |case| {
        const result = compiler.check_source(testing.allocator, case.source);
        errdefer std.debug.print("diagnostic source:\n{s}\ngot: {s} at {d}:{d}\n", .{ case.source, result.message(), result.line, result.column });
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
    }
}

test "P45-04: drift lines compile to signed points on a declared axis" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const head =
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Indulgence
        \\axis Loyalty between Servility and Treachery
        \\dilemma StolenBread:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\
    ;
    const tiers =
        \\  strong Justice: "a" -> Hang
        \\  moderate Justice: "b" -> Jail
        \\  neutral: "c" -> Wait
        \\  moderate Mercy: "d" -> Fine
        \\  strong Mercy: "e" -> Pardon
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, null, head ++
        "  drifts 3 toward Mercy when Repaid(Thief)\n  drifts 4 away from Loyalty unless Paid(Guard)\n" ++ tiers);
    defer compiled.deinit();
    const drifts = compiled.dilemmas.items[0].dilemma.drifts;
    try testing.expectEqual(@as(usize, 2), drifts.len);
    try testing.expectEqual(@as(i32, 3), drifts[0].points);
    try testing.expectEqual(@as(i32, -4), drifts[1].points);
    try testing.expect(drifts[1].clause.negated);
    try testing.expectEqualStrings("Loyalty", world.get_relation_meta(drifts[1].axis).?.name);
    try testing.expectEqualStrings("#Mercy drift", world.get_relation_meta(drifts[0].accumulator).?.name);
    try testing.expectEqualStrings("#Loyalty drift steps", world.get_relation_meta(drifts[1].spent).?.name);

    const cases = [_]struct { source: []const u8, message: []const u8, line: u32 }{
        .{ .source = head ++ "  drifts 3 toward Greed when Rich(Thief)\n" ++ tiers, .message = "a dilemma weighs an axis that no 'axis' line declares", .line = 9 },
        .{ .source = head ++ "  drifts 11 toward Mercy when Rich(Thief)\n" ++ tiers, .message = "dilemma 'StolenBread' drifts more than 10 or less than 1; use 1 to 10", .line = 9 },
        .{ .source = head ++ "  drifts 3 towards Mercy when Rich(Thief)\n" ++ tiers, .message = "dilemma 'StolenBread' expects 'drifts <N> toward <Axis>' or 'drifts <N> away from <Axis>'", .line = 9 },
        .{ .source = head ++ "  drifts 3 toward Mercy if Rich(Thief)\n" ++ tiers, .message = "dilemma 'StolenBread' needs 'when' or 'unless' after the axis 'Mercy'", .line = 9 },
    };
    for (cases) |case| {
        const result = compiler.check_source(testing.allocator, case.source);
        errdefer std.debug.print("diagnostic source:\n{s}\ngot: {s} at {d}:{d}\n", .{ case.source, result.message(), result.line, result.column });
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
    }
}

test "P45-05: appeal lines compile toward a weighed axis and refuse any other" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const head =
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Indulgence
        \\axis Loyalty between Servility and Treachery
        \\dilemma StolenBread:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\
    ;
    const tiers =
        \\  strong Justice: "a" -> Hang
        \\  moderate Justice: "b" -> Jail
        \\  neutral: "c" -> Wait
        \\  moderate Mercy: "d" -> Fine
        \\  strong Mercy: "e" -> Pardon
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, null, head ++ "  appeals 4 to Mercy\n  appeals 2 to Justice\n" ++ tiers);
    defer compiled.deinit();
    const appeals = compiled.dilemmas.items[0].dilemma.appeals;
    try testing.expectEqual(@as(usize, 2), appeals.len);
    try testing.expectEqual(@as(i32, -4), appeals[0].points);
    try testing.expectEqual(@as(i32, 2), appeals[1].points);
    try testing.expectEqualStrings("Mercy", world.get_entity_name(appeals[0].entity).?);
    // The values a player can learn about the actor exist as entities from the start.
    try testing.expect(world.lookup_entity("Mercy of Oswin") != null);
    try testing.expect(world.lookup_entity("Justice of Oswin") != null);

    const cases = [_]struct { source: []const u8, message: []const u8, line: u32 }{
        .{ .source = head ++ "  appeals 4 to Loyalty\n" ++ tiers, .message = "dilemma 'StolenBread' appeals toward 'Loyalty', which it does not weigh; add 'toward <Axis>' naming a weighed axis", .line = 9 },
        .{ .source = head ++ "  appeals 4 to Mercy\n  appeals 3 to Mercy\n" ++ tiers, .message = "dilemma 'StolenBread' declares an appeal to 'Mercy' twice", .line = 10 },
        .{ .source = head ++ "  appeals 11 to Mercy\n" ++ tiers, .message = "dilemma 'StolenBread' appeals more than 10 or less than 1; use 1 to 10", .line = 9 },
        .{ .source = head ++ "  appeals 4 toward Mercy\n" ++ tiers, .message = "dilemma 'StolenBread' expects 'appeals <N> to <Axis>'", .line = 9 },
    };
    for (cases) |case| {
        const result = compiler.check_source(testing.allocator, case.source);
        errdefer std.debug.print("diagnostic source:\n{s}\ngot: {s} at {d}:{d}\n", .{ case.source, result.message(), result.line, result.column });
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
    }
}

test "D-150: an appeal to an unweighed value names the weighed axis it moves" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const head =
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Indulgence
        \\axis Loyalty between Servility and Treachery
        \\dilemma StolenBread:
        \\  actor Oswin
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  appeals 4 to Mercy
        \\
    ;
    const tiers =
        \\  strong Justice: "a" -> Flog
        \\  moderate Justice: "b" -> Jail
        \\  neutral: "c" -> Wait
        \\  moderate Mercy: "d" -> Pardon
        \\  strong Mercy: "e" -> OpenStore
        \\
    ;
    var compiled = try compiler.compile_source(testing.allocator, &world, null, head ++ "  appeals 8 to Loyalty toward Mercy\n" ++ tiers);
    defer compiled.deinit();
    const appeals = compiled.dilemmas.items[0].dilemma.appeals;
    try testing.expectEqual(@as(usize, 2), appeals.len);
    try testing.expectEqualStrings("Loyalty", world.get_relation_meta(appeals[1].axis).?.name);
    try testing.expectEqual(@as(i32, -8), appeals[1].points);
    try testing.expect(world.lookup_entity("Loyalty of Oswin") != null);

    const twice = compiler.check_source(testing.allocator, head ++ "  appeals 8 to Loyalty toward Mercy\n  appeals 2 to Loyalty toward Justice\n" ++ tiers);
    try testing.expectEqualStrings("dilemma 'StolenBread' declares an appeal to 'Loyalty' twice", twice.message());
    const undeclared = compiler.check_source(testing.allocator, head ++ "  appeals 8 to Greed toward Mercy\n" ++ tiers);
    try testing.expectEqualStrings("a dilemma weighs an axis that no 'axis' line declares", undeclared.message());
}

test "P48-23: true and false encode as numbers 1 and 0 and are not pattern variables" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const vm_mod = @import("../vm.zig");
    const source =
        \\save version 1
        \\entity Hero, Lamp
        \\property Lit(thing, flag)
        \\relation Wrong(who)
        \\relation Right(who)
        \\remember Lit(Lamp, false)
        \\when Lit(Lamp, true):
        \\  remember Wrong(Hero)
        \\when Lit(Lamp, false):
        \\  remember Right(Hero)
        \\
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();

    // `true` and `false` never intern as entities and tag `Lit` as `.number`.
    try testing.expect(world.lookup_entity("true") == null);
    try testing.expect(world.lookup_entity("false") == null);
    const lit = world.lookup_relation("Lit").?;
    try testing.expectEqual(world_mod.ObjectKind.number, world.object_kind(lit));

    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try vm.load_compiled_rules(&compiled);
    if (compiled.initial_entry) |init_pc| _ = try vm.spawn_routine(world.lookup_entity("Hero").?, init_pc);
    try vm.step_tick();
    try vm.step_tick();

    const hero = world.lookup_entity("Hero").?;
    const lamp = world.lookup_entity("Lamp").?;
    try testing.expectEqual(@as(?u32, 0), world.get_property(lamp, lit));
    try testing.expect(!world.has_fact(hero, world.lookup_relation("Wrong").?, null));
    try testing.expect(world.has_fact(hero, world.lookup_relation("Right").?, null));

    // Cross-build save load with shifted entity IDs keeps `false` (0) and `true` (1) intact.
    try world.remember(lamp, lit, 1, 0);
    var saved = std.array_list.Managed(u8).init(testing.allocator);
    defer saved.deinit();
    var lw = ListWriter.init(&saved);
    _ = try save_mod.write_save_state(testing.allocator, &lw.writer, &world, null, &vm, .{ .program = .{ .fingerprint = 10, .save_version = 1 } });

    var shifted = try World.init(testing.allocator, 1024 * 1024);
    defer shifted.deinit();
    _ = try shifted.intern_entity("ExtraFirst");
    var compiled2 = try compiler.compile_source(testing.allocator, &shifted, null, source);
    defer compiled2.deinit();
    var vm2 = vm_mod.VM.init(testing.allocator, &shifted, &compiled2.chunk);
    defer vm2.deinit();
    try vm2.load_compiled_rules(&compiled2);
    var stream: std.Io.Reader = .fixed(saved.items);
    _ = try save_mod.read_save_state_for(testing.allocator, &stream, &shifted, null, &vm2, .{ .fingerprint = 20, .save_version = 1 });
    try testing.expectEqual(@as(?u32, 1), shifted.get_property(shifted.lookup_entity("Lamp").?, shifted.lookup_relation("Lit").?));
}

test "P48-25: interrupt bodies reject caller cue locals while resolving interrupt targets from locals" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    // Using a cue local inside `interrupt target with:` body is refused at compile time.
    const bad =
        \\entity Hero, Sentry
        \\routine Patrol(Sentry):
        \\  wait 10 ticks
        \\on cue Distract(Hero, victim):
        \\  interrupt victim with:
        \\    remember Saw(victim, Hero)
    ;
    const res = compiler.check_source(testing.allocator, bad);
    try testing.expect(!res.is_valid);
    try testing.expectEqualStrings("UnboundVariable", res.kind_name);

    // Resolving `victim` as the interrupt target without reading cue locals inside the body succeeds.
    const good =
        \\entity Hero, Sentry
        \\routine Patrol(Sentry):
        \\  wait 10 ticks
        \\on cue Distract(Hero, victim):
        \\  interrupt victim with:
        \\    remember Alert(Hero)
    ;
    try testing.expect(compiler.check_source(testing.allocator, good).is_valid);
}

test "P48-25: ordered cues preserve swapped-target order, 3-param wildcards, 4-param check, and Weave guards" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const vm_mod = @import("../vm.zig");

    // 1. Unguarded 4-parameter cue returns TooManyCueParameters.
    const too_many =
        \\entity Hero, A, B, C
        \\on cue Uses(Hero, A, B, C):
        \\  remember Done(Hero)
    ;
    const too_many_res = compiler.check_source(testing.allocator, too_many);
    try testing.expect(!too_many_res.is_valid);
    try testing.expectEqualStrings("TooManyCueParameters", too_many_res.kind_name);

    // 2. Unguarded commutative partner returns UnreachableCueHandler.
    const dup_swap =
        \\entity Hero, Oil, Lamp
        \\on cue Uses(Hero, Oil, Lamp):
        \\  remember First(Hero)
        \\on cue Uses(Hero, Lamp, Oil):
        \\  remember Second(Hero)
    ;
    const dup_res = compiler.check_source(testing.allocator, dup_swap);
    try testing.expect(!dup_res.is_valid);
    try testing.expectEqualStrings("UnreachableCueHandler", dup_res.kind_name);

    // 3. Guarded swapped-target handler in source order runs first when fired swapped, and
    //    3-param wildcard `Uses(who, Lamp, fuel)` matches.
    const src =
        \\entity Hero, Scout, Oil, Lamp, Flint
        \\relation Full(x)
        \\relation First(x)
        \\relation Swapped(x)
        \\relation Wild(x)
        \\on cue Uses(Scout, Oil, Lamp) where Full(Oil):
        \\  remember First(Scout)
        \\on cue Uses(Scout, Lamp, Oil):
        \\  remember Swapped(Scout)
        \\on cue Uses(who, Lamp, fuel):
        \\  remember Wild(who)
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null, src);
    defer compiled.deinit();
    const scout = world.lookup_entity("Scout").?;
    const hero = world.lookup_entity("Hero").?;
    const oil = world.lookup_entity("Oil").?;
    const lamp = world.lookup_entity("Lamp").?;
    const flint = world.lookup_entity("Flint").?;
    const full = world.lookup_relation("Full").?;
    try world.remember(oil, full, 0, 0);

    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    _ = try vm.fire_cue(&compiled, "Uses", scout, lamp, oil);
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(scout, world.lookup_relation("First").?, null));
    try testing.expect(!world.has_fact(scout, world.lookup_relation("Swapped").?, null));

    _ = world.forget(oil, full, null);
    _ = try vm.fire_cue(&compiled, "Uses", scout, lamp, oil);
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(scout, world.lookup_relation("Swapped").?, null));

    _ = try vm.fire_cue(&compiled, "Uses", hero, lamp, flint);
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(hero, world.lookup_relation("Wild").?, null));

    // 4. Weave honours `where` guards, `cue_handler_chain` fallthrough, guard bindings, and
    //    never swaps draft and target.
    const weave_src =
        \\entity Caster, Ember, Target, Stone
        \\draft Ember(C, E, G, E)
        \\relation Primed(x, y)
        \\relation GuardedRan(x)
        \\relation BoundItem(x, y)
        \\relation FallbackRan(x)
        \\on cue Weave(Caster, Ember, target) where Primed(target, fuel):
        \\  remember GuardedRan(target)
        \\  remember BoundItem(Caster, fuel)
        \\on cue Weave(Caster, Ember, target):
        \\  remember FallbackRan(target)
    ;
    var w2 = try World.init(testing.allocator, 256 * 1024);
    defer w2.deinit();
    var c2 = try compiler.compile_source(testing.allocator, &w2, null, weave_src);
    defer c2.deinit();
    var vm2 = vm_mod.VM.init(testing.allocator, &w2, &c2.chunk);
    defer vm2.deinit();
    const caster = w2.lookup_entity("Caster").?;
    const ember = w2.lookup_entity("Ember").?;
    const target_e = w2.lookup_entity("Target").?;
    const stone = w2.lookup_entity("Stone").?;

    // Guard false -> falls through along chain to unguarded Weave handler.
    try testing.expect((try vm2.weave_draft(&c2, caster, ember, target_e)) != null);
    _ = try vm2.step_tick();
    try testing.expect(w2.has_fact(target_e, w2.lookup_relation("FallbackRan").?, null));
    try testing.expect(!w2.has_fact(target_e, w2.lookup_relation("GuardedRan").?, null));

    // Guard true -> runs guarded handler with `target` and guard-bound `fuel`.
    try w2.remember(target_e, w2.lookup_relation("Primed").?, stone.to_int(), 0);
    try testing.expect((try vm2.weave_draft(&c2, caster, ember, target_e)) != null);
    _ = try vm2.step_tick();
    try testing.expect(w2.has_fact(target_e, w2.lookup_relation("GuardedRan").?, null));
    try testing.expect(w2.has_fact(caster, w2.lookup_relation("BoundItem").?, stone.to_int()));

    // Non-commutative: draft in target slot must fizzle.
    try testing.expect((try vm2.weave_draft(&c2, caster, target_e, ember)) == null);
}

test "P48-25: object kind classification, D-161 declarations/walk checks, and part display names" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");

    // 1. "2nd Floor" is `.entity` (not `.number`), and u32 overflow returns Overflow.
    const floor_src =
        \\entity Hero, Hall
        \\relation InZone(who, zone)
        \\remember InZone(Hero, "2nd Floor")
        \\remember InZone(Hero, Hall)
    ;
    var w1 = try World.init(testing.allocator, 256 * 1024);
    defer w1.deinit();
    var c1 = try compiler.compile_source(testing.allocator, &w1, null, floor_src);
    defer c1.deinit();
    try testing.expectEqual(world_mod.ObjectKind.entity, w1.object_kind(w1.lookup_relation("InZone").?));

    const ovf = compiler.check_source(testing.allocator, "entity Hero\nremember Gold(Hero, 9999999999)\n");
    try testing.expect(!ovf.is_valid);
    try testing.expectEqualStrings("Overflow", ovf.kind_name);

    // 2. `points of` tags relation as `.number` and catches entity mix.
    const points_mix = compiler.check_source(testing.allocator,
        \\entity Hero, Gem
        \\remember Clue(Hero, Gem)
        \\routine Audit(Hero):
        \\  if 6 points of Clue(_):
        \\    wait 1 ticks
    );
    try testing.expect(!points_mix.is_valid);
    try testing.expectEqualStrings("MixedRelationObject", points_mix.kind_name);

    // 3. `when each` subject local tags relation as `.entity`; `relation Looks` keeps `.property`.
    const each_and_looks =
        \\scene Yard:
        \\  cast: Hero, Guard
        \\  props: Lamp
        \\  marks: Gate
        \\relation Looks(thing, appearance)
        \\palette:
        \\  "." transparent
        \\image Sheet:
        \\  "."
        \\look Dark: Sheet
        \\look Bright: Sheet
        \\remember Looks(Lamp, Dark)
        \\remember Looks(Lamp, Bright)
        \\when each Holds(who, _):
        \\  remember Saw(Guard, who)
    ;
    var w2 = try World.init(testing.allocator, 256 * 1024);
    defer w2.deinit();
    var sp2 = spatial_mod.SpatialSystem.init(testing.allocator);
    defer sp2.deinit();
    var c2 = try compiler.compile_source(testing.allocator, &w2, &sp2, each_and_looks);
    defer c2.deinit();
    try testing.expectEqual(world_mod.ObjectKind.entity, w2.object_kind(w2.lookup_relation("Saw").?));
    const looks_rel = w2.lookup_relation("Looks").?;
    try testing.expectEqual(world_mod.RelationType.property, w2.get_relation_meta(looks_rel).?.rel_type);

    // 4. `walk` rejects cue local (`VariableNotAllowedHere`) and unbound lowercase (`UnboundVariable`);
    //    lowercase declarations and subsystem variables are rejected cleanly; `part`-only entity
    //    accepts `name`.
    const walk_local = compiler.check_source(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\on cue Goes(Hero, spot):
        \\  walk Hero to spot
    );
    try testing.expectEqualStrings("VariableNotAllowedHere", walk_local.kind_name);

    const walk_typo = compiler.check_source(testing.allocator,
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate
        \\routine Go(Hero):
        \\  walk Hero to gate
    );
    try testing.expectEqualStrings("UnboundVariable", walk_typo.kind_name);

    const lower_rel = compiler.check_source(testing.allocator, "entity Hero, Lamp\nremember lit(Lamp)\n");
    try testing.expectEqualStrings("LowercaseName", lower_rel.kind_name);

    const part_name_ok =
        \\scene Belfry:
        \\  props: Bell
        \\  marks: Steps
        \\palette:
        \\  "." transparent
        \\image Sheet:
        \\  "."
        \\sprite Bell: Sheet
        \\part Clapper of Bell at 0 -1
        \\name Clapper: "brass clapper"
    ;
    var w3 = try World.init(testing.allocator, 256 * 1024);
    defer w3.deinit();
    var sp3 = spatial_mod.SpatialSystem.init(testing.allocator);
    defer sp3.deinit();
    var c3 = try compiler.compile_source(testing.allocator, &w3, &sp3, part_name_ok);
    defer c3.deinit();
    try testing.expectEqualStrings("brass clapper", w3.display_text(w3.lookup_entity("Clapper").?).?);
}

test "P68-01 / D-319: verbset compiles, interns Verbs and set entities, and rejects invalid declarations" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const script =
        \\scene Reef:
        \\  cast: Hero
        \\  props: Anchor
        \\  marks: Bottom
        \\entity Verbset
        \\verbset Drowning:
        \\  verb Swims: "SWIM" word "Swim to"
        \\  verb Breathes: "BREATHE" at range
        \\remember Verbs(Drowning)
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();

    try testing.expectEqual(@as(usize, 1), compiled.verbsets.items.len);
    const vs = compiled.verbsets.items[0];
    try testing.expectEqualStrings("Drowning", vs.name);
    try testing.expectEqual(world.lookup_entity("Drowning").?, vs.entity);
    try testing.expect(world.lookup_relation(command_mod.VERBS_RELATION) != null);
    try testing.expectEqual(@as(usize, 2), vs.verbs.len);
    try testing.expectEqualStrings("Swims", vs.verbs[0].cue);
    try testing.expectEqualStrings("SWIM", vs.verbs[0].label);
    try testing.expectEqualStrings("Swim to", vs.verbs[0].word);
    try testing.expect(!vs.verbs[0].at_range);
    try testing.expectEqualStrings("Breathes", vs.verbs[1].cue);
    try testing.expectEqualStrings("BREATHE", vs.verbs[1].label);
    try testing.expectEqualStrings("BREATHE", vs.verbs[1].word);
    try testing.expect(vs.verbs[1].at_range);

    const bad_cases = [_][]const u8{
        "verbset drowning:\n  verb Swims: \"SWIM\"\n",
        "verbset Drowning:\n  verb swims: \"SWIM\"\n",
        "verbset Drowning:\n  verb Swims: \"TOOLONGLABEL1\"\n",
        "verbset Drowning:\n  verb Swims: \"SWIM\"\n  verb Swims: \"HOLD\"\n",
        "verbset Drowning:\n  verb A: \"A\"\n  verb B: \"B\"\n  verb C: \"C\"\n  verb D: \"D\"\n  verb E: \"E\"\n  verb F: \"F\"\n",
        "verbset A:\n  verb One: \"ONE\"\nverbset A:\n  verb Two: \"TWO\"\n",
    };
    for (bad_cases) |bad| {
        const res = compiler.check_source(testing.allocator, bad);
        try testing.expect(!res.is_valid);
    }
}

test "P68-05: dialogue blocks run wait, animate, act, fire, and shake screen mid-conversation" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const host_mod = @import("../host.zig");
    const script =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\  marks: Spot
        \\
        \\room Quay:
        \\  mark Spot at 100 150
        \\  start Hero at Spot
        \\  start Guide at Spot
        \\
        \\relation Chimed(who)
        \\relation Greeted(a, b)
        \\
        \\on cue Chime(who):
        \\  remember Chimed(who)
        \\
        \\on cue Greets(a, b):
        \\  remember Greeted(a, b)
        \\
        \\dialogue SpinWheel:
        \\  speaker Guide
        \\  say "Hold still."
        \\  animate(Hero, Wave)
        \\  shake screen for 2 ticks strength 3
        \\  fire Chime(Hero)
        \\  act Greets(Hero, Guide)
        \\  wait 1 ticks
        \\  say "Right on cue."
        \\  choice "Spin again.":
        \\    wait 1 ticks
        \\    fire Chime(Guide)
        \\    say "There it goes."
        \\
        \\on cue TalksTo(Hero, Guide):
        \\  talk SpinWheel
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();
    var vm = try host_mod.init_vm(testing.allocator, &world, &spatial, &compiled);
    defer vm.deinit();
    _ = try host_mod.start_script(&world, &spatial, &vm, &compiled);
    const hero = world.lookup_entity("Hero").?;
    const guide = world.lookup_entity("Guide").?;
    const chimed = world.lookup_relation("Chimed").?;
    const greeted = world.lookup_relation("Greeted").?;
    var speech_buf: [1024]u8 = undefined;
    var speech = host_mod.SpeechLog.init(&speech_buf);

    // Tick 1 fires TalksTo: executes pre-wait lines (`say`, `animate`, `shake`, `fire`, `act`)
    // and pauses on `act`'s 1-tick wait before `wait 1 ticks`.
    _ = try vm.fire_cue(&compiled, "TalksTo", hero, guide, null);
    _ = try host_mod.tick(&vm, &compiled);
    speech.collect(&world, &vm);
    try testing.expect(std.mem.indexOf(u8, speech.message() orelse "", "Hold still.") != null);
    try testing.expect(std.mem.indexOf(u8, speech.message() orelse "", "Right on cue.") == null);
    try testing.expect(vm.dialogue_view() == null);
    try testing.expectEqual(@as(u32, 2), shake_mod.state_of(&world).left);
    try testing.expectEqual(@as(u32, 3), shake_mod.state_of(&world).strength);

    var saw_animate = false;
    for (vm.emitted_cues.items) |cue| {
        if (cue.cue_id == 3 and cue.args[0] == hero.to_int() and cue.args[1] == world.lookup_entity("Wave").?.to_int()) {
            saw_animate = true;
        }
    }
    try testing.expect(saw_animate);

    // Tick 2: fired Chime & Greets handlers complete, and dialogue advances into `wait 1 ticks`.
    _ = try host_mod.tick(&vm, &compiled);
    speech.collect(&world, &vm);
    try testing.expect(world.has_fact(hero, chimed, 0));
    try testing.expect(world.has_fact(hero, greeted, guide.to_int()));
    try testing.expect(std.mem.indexOf(u8, speech.message() orelse "", "Right on cue.") == null);

    // Tick 3: `wait 1 ticks` finishes, speaking "Right on cue." and opening the choice.
    _ = try host_mod.tick(&vm, &compiled);
    speech.collect(&world, &vm);
    try testing.expect(std.mem.indexOf(u8, speech.message() orelse "", "Right on cue.") != null);
    try testing.expectEqualStrings("Spin again.", vm.dialogue_view().?.text(0));

    // Selecting the choice pauses on its nested `wait 1 ticks`, then executes `fire Chime(Guide)` and `say`.
    _ = (try vm.choose(0)).?;
    _ = try host_mod.tick(&vm, &compiled);
    speech.collect(&world, &vm);
    try testing.expect(std.mem.indexOf(u8, speech.message() orelse "", "There it goes.") == null);
    _ = try host_mod.tick(&vm, &compiled);
    speech.collect(&world, &vm);
    try testing.expect(std.mem.indexOf(u8, speech.message() orelse "", "There it goes.") != null);
    _ = try host_mod.tick(&vm, &compiled);
    try testing.expect(world.has_fact(guide, chimed, 0));
}

test "P67-01 / D-324: one-shot when binds first matching row in name order across package and save" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const host_mod = @import("../host.zig");
    const package_mod = @import("../package.zig");
    const script =
        \\scene Hall:
        \\  cast: Zed, Ada, Ben
        \\  marks: Door
        \\entity Coin
        \\relation Holds(who, thing)
        \\relation First(who)
        \\relation Lit(who)
        \\relation Dark(who)
        \\
        \\remember Holds(Zed, Coin)
        \\remember Holds(Ada, Coin)
        \\remember Lit(Ada) for 2 ticks
        \\
        \\when Holds(who, Coin):
        \\  remember First(who)
        \\
        \\when who forgets Lit:
        \\  remember Dark(who)
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();

    var pkg_bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg_bytes.deinit();
    var pkg_writer = ListWriter.init(&pkg_bytes);
    try package_mod.save_package(testing.allocator, &pkg_writer.writer, &compiled, &world, &spatial);

    var w2 = try World.init(testing.allocator, 256 * 1024);
    defer w2.deinit();
    var sp2 = spatial_mod.SpatialSystem.init(testing.allocator);
    defer sp2.deinit();
    var pkg_reader: std.Io.Reader = .fixed(pkg_bytes.items);
    var loaded = try package_mod.load_package(testing.allocator, &pkg_reader, &w2, &sp2);
    defer loaded.deinit();

    var vm = try host_mod.init_vm(testing.allocator, &w2, &sp2, &loaded);
    defer vm.deinit();
    _ = try host_mod.start_script(&w2, &sp2, &vm, &loaded);

    const zed = w2.lookup_entity("Zed").?;
    const ada = w2.lookup_entity("Ada").?;
    const ben = w2.lookup_entity("Ben").?;
    const coin = w2.lookup_entity("Coin").?;
    const holds = w2.lookup_relation("Holds").?;
    const first = w2.lookup_relation("First").?;
    const dark = w2.lookup_relation("Dark").?;

    // Tick 1: rising edge binds Ada (before Zed alphabetically) once.
    _ = try host_mod.tick(&vm, &loaded);
    try testing.expect(w2.has_fact(ada, first, 0));
    try testing.expect(!w2.has_fact(zed, first, 0));
    try testing.expect(!w2.has_fact(ada, dark, 0));

    // Save & restore while active; adding Ben while rule stays active must not re-fire.
    var sav_bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer sav_bytes.deinit();
    var sav_writer = ListWriter.init(&sav_bytes);
    _ = try save_mod.write_save_state(testing.allocator, &sav_writer.writer, &w2, &sp2, &vm, .{});

    var w3 = try World.init(testing.allocator, 256 * 1024);
    defer w3.deinit();
    var sp3 = spatial_mod.SpatialSystem.init(testing.allocator);
    defer sp3.deinit();
    var pkg_reader2: std.Io.Reader = .fixed(pkg_bytes.items);
    var loaded2 = try package_mod.load_package(testing.allocator, &pkg_reader2, &w3, &sp3);
    defer loaded2.deinit();
    var vm2 = try host_mod.init_vm(testing.allocator, &w3, &sp3, &loaded2);
    defer vm2.deinit();
    var sav_reader: std.Io.Reader = .fixed(sav_bytes.items);
    _ = try save_mod.read_save_state(testing.allocator, &sav_reader, &w3, &sp3, &vm2);

    try w3.remember(ben, holds, coin.to_int(), 0);
    // Tick 2: Lit(Ada) expires and binds Ada; Holds(Ben, Coin) does not re-fire active rising rule.
    _ = try host_mod.tick(&vm2, &loaded2);
    try testing.expect(!w3.has_fact(ben, first, 0));
    try testing.expect(w3.has_fact(ada, dark, 0));

    // Clearing all Holds rows disarms the rule, then adding Ben fires once for Ben.
    _ = w3.forget(zed, holds, coin.to_int());
    _ = w3.forget(ada, holds, coin.to_int());
    _ = w3.forget(ben, holds, coin.to_int());
    _ = try host_mod.tick(&vm2, &loaded2);
    try w3.remember(ben, holds, coin.to_int(), 0);
    _ = try host_mod.tick(&vm2, &loaded2);
    try testing.expect(w3.has_fact(ben, first, 0));
}

test "P67-02 / D-325: when each falling and expiry edges preserve rows across package and save" {
    const testing = std.testing;
    const compiler = @import("../compiler.zig");
    const host_mod = @import("../host.zig");
    const package_mod = @import("../package.zig");
    const script =
        \\scene Hall:
        \\  cast: Zed, Ada, Ben
        \\  marks: Door
        \\relation Lit(who)
        \\relation Temp(who)
        \\relation Fallen(who)
        \\relation Expired(who)
        \\property LastFallen(place, who)
        \\property LastExpired(place, who)
        \\
        \\remember Lit(Zed)
        \\remember Lit(Ada)
        \\remember Temp(Zed) for 3 ticks
        \\remember Temp(Ada) for 3 ticks
        \\remember Temp(Ben)
        \\
        \\when each who stops being Lit:
        \\  remember Fallen(who)
        \\  remember LastFallen(Hall, who)
        \\
        \\when each who forgets Temp:
        \\  remember Expired(who)
        \\  remember LastExpired(Hall, who)
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = spatial_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();

    var pkg_bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer pkg_bytes.deinit();
    var pkg_writer = ListWriter.init(&pkg_bytes);
    try package_mod.save_package(testing.allocator, &pkg_writer.writer, &compiled, &world, &spatial);

    var w2 = try World.init(testing.allocator, 256 * 1024);
    defer w2.deinit();
    var sp2 = spatial_mod.SpatialSystem.init(testing.allocator);
    defer sp2.deinit();
    var pkg_reader: std.Io.Reader = .fixed(pkg_bytes.items);
    var loaded = try package_mod.load_package(testing.allocator, &pkg_reader, &w2, &sp2);
    defer loaded.deinit();

    var vm = try host_mod.init_vm(testing.allocator, &w2, &sp2, &loaded);
    defer vm.deinit();
    _ = try host_mod.start_script(&w2, &sp2, &vm, &loaded);

    const zed = w2.lookup_entity("Zed").?;
    const ada = w2.lookup_entity("Ada").?;
    const ben = w2.lookup_entity("Ben").?;
    const hall = w2.lookup_entity("Hall").?;
    const lit = w2.lookup_relation("Lit").?;
    const temp = w2.lookup_relation("Temp").?;
    const fallen = w2.lookup_relation("Fallen").?;
    const expired_rel = w2.lookup_relation("Expired").?;
    const last_fallen = w2.lookup_relation("LastFallen").?;
    const last_expired = w2.lookup_relation("LastExpired").?;

    // Tick 1 seeds `rows` for the falling `when each` rule without firing.
    _ = try host_mod.tick(&vm, &loaded);
    try testing.expect(!w2.has_fact(ada, fallen, 0));
    try testing.expect(!w2.has_fact(zed, fallen, 0));

    // Save after Tick 1, restore into fresh VM: `rows` retains Zed & Ada so stopping fires cleanly.
    var sav_bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer sav_bytes.deinit();
    var sav_writer = ListWriter.init(&sav_bytes);
    _ = try save_mod.write_save_state(testing.allocator, &sav_writer.writer, &w2, &sp2, &vm, .{});

    var w3 = try World.init(testing.allocator, 256 * 1024);
    defer w3.deinit();
    var sp3 = spatial_mod.SpatialSystem.init(testing.allocator);
    defer sp3.deinit();
    var pkg_reader2: std.Io.Reader = .fixed(pkg_bytes.items);
    var loaded2 = try package_mod.load_package(testing.allocator, &pkg_reader2, &w3, &sp3);
    defer loaded2.deinit();
    var vm2 = try host_mod.init_vm(testing.allocator, &w3, &sp3, &loaded2);
    defer vm2.deinit();
    var sav_reader: std.Io.Reader = .fixed(sav_bytes.items);
    _ = try save_mod.read_save_state(testing.allocator, &sav_reader, &w3, &sp3, &vm2);

    _ = w3.forget(zed, lit, 0);
    _ = w3.forget(ada, lit, 0);
    _ = w3.forget(ben, temp, 0);
    // Tick 2: Lit falls for both Ada and Zed (Ada first, Zed second -> LastFallen = Zed).
    _ = try host_mod.tick(&vm2, &loaded2);
    try testing.expect(w3.has_fact(ada, fallen, 0));
    try testing.expect(w3.has_fact(zed, fallen, 0));
    try testing.expectEqual(zed.to_int(), w3.get_property(hall, last_fallen).?);

    // Tick 3: Temp expires for Ada and Zed (explicit forget on Ben must not fire expiry).
    _ = try host_mod.tick(&vm2, &loaded2);
    try testing.expect(w3.has_fact(ada, expired_rel, 0));
    try testing.expect(w3.has_fact(zed, expired_rel, 0));
    try testing.expect(!w3.has_fact(ben, expired_rel, 0));
    try testing.expectEqual(zed.to_int(), w3.get_property(hall, last_expired).?);
}

/// A stand loop or a talk loop with a direction needs the way a person faces; a plain `talk`
/// plays whichever way, so it keeps no `Faces` (D-281, D-298).
fn has_stand_loop(animations: [image_mod.ANIM_COUNT][]const image_mod.Step) bool {
    for (animations[@intFromEnum(image_mod.Anim.stand_up)..image_mod.DIRS_ANIM_END]) |steps| if (steps.len > 0) return true;
    for (animations[@intFromEnum(image_mod.Anim.talk_up)..]) |steps| if (steps.len > 0) return true;
    return false;
}

test "P73-04: every relation an engine module names is one a script may read unwritten" {
    // The modules' own constants, read at compile time, so a relation added to one of them
    // cannot slip past `engine_relation` and make a script that reads it warn.
    const modules = .{
        @import("../command.zig"),  @import("../image.zig"),    @import("../walk_area.zig"),
        @import("parser.zig"),      @import("../host.zig"),     @import("../vm.zig"),
        @import("../facing.zig"),   @import("../height.zig"),   @import("../draft.zig"),
        @import("../display.zig"),  @import("../agency.zig"),   @import("../decision.zig"),
        @import("../dilemma.zig"),  @import("../hint.zig"),     @import("../spell.zig"),
    };
    @setEvalBranchQuota(100_000);
    var checked: usize = 0;
    inline for (modules) |module| {
        inline for (comptime std.meta.declarations(module)) |name| {
            if (comptime !std.mem.endsWith(u8, name, "_RELATION")) continue;
            const value = @field(module, name);
            if (comptime @TypeOf(value) != *const [value.len:0]u8) continue;
            if (value[0] == '#') continue;
            if (!Codegen.engine_relation(value)) std.debug.print("engine_relation misses {s}\n", .{value});
            try std.testing.expect(Codegen.engine_relation(value));
            checked += 1;
        }
    }
    try std.testing.expect(checked >= 30);
}
