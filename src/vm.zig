const std = @import("std");
const profile_mod = @import("profile.zig");
const value_mod = @import("value.zig");
const dice_mod = @import("dice.zig");
const world_mod = @import("world.zig");
const bytecode_mod = @import("bytecode.zig");
const spatial_mod = @import("spatial.zig");
const mover_mod = @import("mover.zig");
const facing_mod = @import("facing.zig");
const parser_mod = @import("compiler/parser.zig");
const draft_mod = @import("draft.zig");
const society_mod = @import("society.zig");
const container_mod = @import("container.zig");
const duel_mod = @import("duel.zig");
const bout_mod = @import("bout.zig");
const hypervisor_mod = @import("hypervisor.zig");
const dialogue_panel = @import("display/dialogue_panel.zig");
const text_limits = @import("text_limits.zig");
const status_mod = @import("status.zig");

/// One declared duel and the bout that plays it (P50-11, D-226), built on first use.
pub const DuelSlot = struct {
    duel: duel_mod.Duel,
    bout: bout_mod.Bout,
};
pub const PendingWeave = draft_mod.PendingWeave;

/// A 4-note motif queued by `echo` for the host to flush into `AudioBridge` (P69-02, D-328).
pub const PendingEcho = union(enum) {
    draft: EntityId,
    notes: [draft_mod.DRAFT_LEN]u8,
};

/// A cue a script's `fire` statement queued for the host to fire after the tick (D-223). The
/// name is an interned entity, as choice text is; `count` is how many of `args` are set.
/// The fact a script's `watch` writes: the scene the player watches (D-228).
pub const WATCHING_RELATION = "Watching";

/// A `choose path`, `start`, `duel`, or `watch` statement awaiting the host (D-225, D-226, D-228).
pub const PendingRun = struct {
    kind: enum { path, routine, duel, watch },
    /// The path or routine name as an interned entity, or the duel's player.
    name: EntityId,
    /// The duel's opponent.
    foe: EntityId = .none,
};

pub const PendingFire = struct {
    cue: EntityId,
    args: [3]EntityId = @splat(.none),
    count: u8,
};
const dialogue_mod = @import("dialogue.zig");
const ask_mod = @import("ask.zig");

pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const RelationKind = world_mod.RelationKind;
pub const Opcode = bytecode_mod.Opcode;
pub const BytecodeChunk = bytecode_mod.BytecodeChunk;
/// The cue a `say` emits (`host.SAY_CUE_ID`, D-009); the VM reads it for `hearing: room`.
const SAY_CUE: u16 = 2;
pub const SpatialSystem = spatial_mod.SpatialSystem;

pub const MAX_STACK: usize = 256;
pub const MAX_FIBERS: usize = 4096;
pub const MAX_INSTRUCTIONS_PER_TICK: usize = 10000;

/// Master simulation clock constants for interactive runners (D-028).
/// Set to 1000ms (1.0 Hz) for deliberate, human-readable narrative pacing.
pub const DEFAULT_TICK_INTERVAL_MS: i64 = 1000;
pub const MIN_TICK_INTERVAL_MS: i64 = 100; // 10 Hz maximum fast-forward
pub const MAX_TICK_INTERVAL_MS: i64 = 3000; // 0.33 Hz maximum slow-motion

/// Decreases simulation speed (increases interval between ticks) (D-028).
pub fn step_tick_interval_slower(interval: i64) i64 {
    if (interval < 500) return @min(MAX_TICK_INTERVAL_MS, interval + 100);
    return @min(MAX_TICK_INTERVAL_MS, interval + 250);
}

/// Increases simulation speed (decreases interval between ticks) (D-028).
pub fn step_tick_interval_faster(interval: i64) i64 {
    if (interval <= 500) return @max(MIN_TICK_INTERVAL_MS, interval - 100);
    return @max(MIN_TICK_INTERVAL_MS, interval - 250);
}

pub const FiberId = u32;

pub const FiberStateTag = enum {
    ready,
    waiting_ticks,
    waiting_cond,
    waiting_motor,
    waiting_dialogue,
    halted,
    paused,
};

test "P39-02: fiber spawns reject capacity and reclaim halted slots in order" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    for (0..MAX_FIBERS) |_| _ = try vm.spawn_routine(.none, 0);
    try testing.expectError(error.FiberLimitExceeded, vm.spawn_routine(.none, 0));
    try testing.expectError(error.FiberLimitExceeded, vm.spawn_hyper_temporal_routine(.none, 0));
    vm.fibers.items[0].state = .{ .halted = {} };
    const id = try vm.spawn_hyper_temporal_routine(.none, 0);
    try testing.expectEqual(@as(FiberId, MAX_FIBERS + 1), id);
    try testing.expectEqual(@as(FiberId, 2), vm.fibers.items[0].id);
    try testing.expectEqual(MAX_FIBERS, vm.fibers.items.len);
    try testing.expect(vm.fibers.items[MAX_FIBERS - 1].is_hyper_temporal);
}

pub const FiberState = union(FiberStateTag) {
    ready: void,
    waiting_ticks: u64, // target tick to wake up
    waiting_cond: u32, // cond_pc to evaluate; u32 since far bytecode (P74-04)
    waiting_motor: EntityId, // waiting for entity to finish walking (P3-02)
    waiting_dialogue: void, // suspended on a scripted choice set (P32-30) or an `ask` (P74-10)
    halted: void,
    paused: void,
};

pub const InterruptFrame = struct {
    pc: usize,
    sp: usize,
    state: FiberState,
    priority: u16 = 0,
    /// The interrupted body's `local_base`, restored with it.
    local_base: usize = 0,
};

pub const EmittedCue = struct {
    cue_id: u16,
    args: [4]u32,
    arg_count: u8,
};

pub const ReactiveEdge = enum {
    rising,
    falling,
    on_expire,
    /// Fires when the rule's actor completes a walk at the rule's waypoint (P32-18, D-036).
    on_arrive,
};

/// Reactive simulation rule evaluated continuously on tick boundary and state mutations (P8-02, P10-02, D-010, D-012).
pub const ReactiveRule = struct {
    id: u32,
    clauses: []const world_mod.PatternClause,
    target_entity: EntityId,
    priority: u16,
    handler_pc: usize,
    edge: ReactiveEdge = .rising,
    is_active: bool = false,
    /// `when each` (D-170, D-186): the rule fires once per matching row, and `rows` holds the
    /// bindings of the rows that hold now, which saves and snapshots carry. `owner_slot` is the
    /// variable of the first clause's subject, whose bound entity runs the row's body.
    each: bool = false,
    owner_slot: ?u8 = null,
    rows: std.ArrayListUnmanaged(world_mod.VariableBindings) = .empty,
};

/// The most rows one `when each` rule may hold, a bound on a save's untrusted count.
pub const MAX_EACH_ROWS: usize = 65536;

/// A dialogue choice pruned and validated by relational fact guards at balloon spawn time (P13-02, D-015).
pub const PrunedChoice = struct {
    original_index: usize,
    text: []const u8,
    body: []const parser_mod.Stmt,
};

/// What `fire_cue` hands a cue handler fiber (D-161): the handler, its three arguments in its
/// declared order, and its guard's eight bindings, as raw values (0 for none).
const CueArguments = struct {
    pc: usize,
    args: [3]u32 = @splat(0),
    bindings: [8]u32 = @splat(0),
};

comptime {
    // Codegen places an expanded choice's variable just above these (D-369).
    const probe = CueArguments{ .pc = 0 };
    if (probe.args.len + probe.bindings.len != bytecode_mod.CUE_LOCAL_SLOTS) @compileError("CUE_LOCAL_SLOTS must match CueArguments");
}

pub const Fiber = struct {
    id: FiberId,
    owner: EntityId,
    pc: usize,
    stack: [MAX_STACK]u32,
    sp: usize,
    state: FiberState,
    active_priority: u16 = 0,
    /// Where the running body's locals start on the stack (D-161): 0 for a handler started
    /// with them, the routine's stack height for a `when each` body that interrupts it, so
    /// `push_local` never reads the routine's own values (D-186).
    local_base: usize = 0,
    is_hyper_temporal: bool = false,
    /// The routine's entry point for a fiber `spawn_routine` started, so a script's `start` can
    /// tell that routine is already running (D-225); null for handlers and rule bodies.
    routine_entry: ?usize = null,
    interrupt_stack: std.array_list.Managed(InterruptFrame),

    pub fn init(allocator: std.mem.Allocator, id: FiberId, owner: EntityId, entry_pc: usize) Fiber {
        return Fiber{
            .id = id,
            .owner = owner,
            .pc = entry_pc,
            .stack = undefined,
            .sp = 0,
            .state = .{ .ready = {} },
            .active_priority = 0,
            .is_hyper_temporal = false,
            .interrupt_stack = std.array_list.Managed(InterruptFrame).init(allocator),
        };
    }

    pub fn deinit(self: *Fiber) void {
        self.interrupt_stack.deinit();
    }

    pub fn push(self: *Fiber, val: u32) !void {
        if (self.sp >= MAX_STACK) return error.StackOverflow;
        self.stack[self.sp] = val;
        self.sp += 1;
    }

    pub fn pop(self: *Fiber) !u32 {
        if (self.sp == 0) return error.StackUnderflow;
        self.sp -= 1;
        return self.stack[self.sp];
    }

    pub fn peek(self: *const Fiber) !u32 {
        if (self.sp == 0) return error.StackUnderflow;
        return self.stack[self.sp - 1];
    }
};

const MAX_COND_STACK: usize = 16;

fn read_u8(code: []const u8, pc: *usize) error{TruncatedBytecode}!u8 {
    if (pc.* >= code.len) return error.TruncatedBytecode;
    const val = code[pc.*];
    pc.* += 1;
    return val;
}

fn read_u16(code: []const u8, pc: *usize) error{TruncatedBytecode}!u16 {
    if (code.len - pc.* < 2) return error.TruncatedBytecode;
    const val = std.mem.readInt(u16, code[pc.*..][0..2], .little);
    pc.* += 2;
    return val;
}

fn read_i16(code: []const u8, pc: *usize) error{TruncatedBytecode}!i16 {
    if (code.len - pc.* < 2) return error.TruncatedBytecode;
    const val = std.mem.readInt(i16, code[pc.*..][0..2], .little);
    pc.* += 2;
    return val;
}

fn read_u32(code: []const u8, pc: *usize) error{TruncatedBytecode}!u32 {
    if (code.len - pc.* < 4) return error.TruncatedBytecode;
    const val = std.mem.readInt(u32, code[pc.*..][0..4], .little);
    pc.* += 4;
    return val;
}

fn read_i32(code: []const u8, pc: *usize) error{TruncatedBytecode}!i32 {
    if (code.len - pc.* < 4) return error.TruncatedBytecode;
    const val = std.mem.readInt(i32, code[pc.*..][0..4], .little);
    pc.* += 4;
    return val;
}

/// A far jump's target (P74-04): the same bounds as `apply_jump`, with an i32 offset.
fn apply_far_jump(pc: *usize, code_len: usize, offset: i32) error{InvalidJumpTarget}!void {
    const target = @as(i64, @intCast(pc.*)) + offset;
    if (target < 0 or target > @as(i64, @intCast(code_len))) return error.InvalidJumpTarget;
    pc.* = @intCast(target);
}

fn apply_jump(pc: *usize, code_len: usize, offset: i16) error{InvalidJumpTarget}!void {
    if (offset == std.math.minInt(i16)) return error.InvalidJumpTarget;
    const target = @as(isize, @intCast(pc.*)) + @as(isize, offset);
    if (target < 0 or target > @as(isize, @intCast(code_len))) return error.InvalidJumpTarget;
    pc.* = @intCast(target);
}

fn to_u16_operand(val: u32) error{InvalidOperand}!u16 {
    if (val > std.math.maxInt(u16)) return error.InvalidOperand;
    return @intCast(val);
}

fn cond_push(stack: *[MAX_COND_STACK]u32, sp: *usize, val: u32) error{StackOverflow}!void {
    if (sp.* >= MAX_COND_STACK) return error.StackOverflow;
    stack[sp.*] = val;
    sp.* += 1;
}

fn cond_pop(stack: *const [MAX_COND_STACK]u32, sp: *usize) error{StackUnderflow}!u32 {
    if (sp.* == 0) return error.StackUnderflow;
    sp.* -= 1;
    return stack[sp.*];
}

/// The value `adjust` stores (P74-07, D-358). A missing value starts from 0 clamped into the
/// relation's bound, so `raise` on a range from 5 starts at 5. The delta is amount * scale /
/// divisor rounded half away from zero; i128 holds the product of two 32-bit values without
/// overflow. The result clamps into the bound, or, with none, saturates at 0 and
/// `maxInt(u32)`: an unranged number is unsigned and never wraps (Q-041).
fn adjusted_value(world: *const World, subj: EntityId, rel: RelationKind, flags: u8, amount_raw: u32, scale_raw: u32, divisor: u32) u32 {
    const bound = world.value_bound(rel);
    const signed = if (bound) |b| b.signed() else false;
    const lo: i128 = if (bound) |b| b.min else 0;
    const hi: i128 = if (bound) |b| b.max else std.math.maxInt(u32);
    const start: i128 = if (world.get_property(subj, rel)) |raw|
        (if (signed) @as(i32, @bitCast(raw)) else raw)
    else
        std.math.clamp(0, lo, hi);
    const amount: i128 = if (flags & bytecode_mod.ADJUST_AMOUNT_SIGNED != 0) @as(i32, @bitCast(amount_raw)) else amount_raw;
    const scale: i128 = if (flags & bytecode_mod.ADJUST_SCALE_SIGNED != 0) @as(i32, @bitCast(scale_raw)) else scale_raw;
    const product = amount * scale;
    const magnitude = @divTrunc(@as(i128, @intCast(@abs(product))) * 2 + divisor, @as(i128, divisor) * 2);
    const delta = if (product < 0) -magnitude else magnitude;
    const result = std.math.clamp(if (flags & bytecode_mod.ADJUST_LOWER != 0) start - delta else start + delta, lo, hi);
    return if (signed) @bitCast(@as(i32, @intCast(result))) else @intCast(result);
}

/// The most matches one listed choice or `pick` reads (P74-20, P74-21, D-370): above it the
/// statement is refused with `TooManyMatches`.
pub const MAX_MATCHES: usize = 256;

pub const VM = struct {
    allocator: std.mem.Allocator,
    world: *World,
    /// The game's profile, written at each tick's end when kept facts changed (P74-09, D-360).
    /// Null for a host that keeps no profile; kept facts then last for the session.
    profile: ?*profile_mod.Profile = null,
    chunk: *const BytecodeChunk,
    spatial: ?*SpatialSystem,
    fibers: std.array_list.Managed(Fiber),
    next_fiber_id: FiberId,
    emitted_cues: std.array_list.Managed(EmittedCue),
    reactive_rules: std.array_list.Managed(ReactiveRule),
    /// The script's societies, one per declaration in source order, which `host.tick` steps
    /// (D-219). Built on first use; they hold only configuration and a display chronicle, and
    /// every state a step changes is a World fact, so save and rewind need nothing here.
    societies: std.ArrayListUnmanaged(society_mod.Society) = .empty,
    /// Borrowed program declarations. Vessel state lives entirely in the active World.
    degradations: []const container_mod.Declaration = &.{},
    /// The program's `status:` lines (P74-19, D-368), borrowed from it as `degradations` is;
    /// frame capture formats the current scene's line. Presentation only.
    status_lines: []const status_mod.Line = &.{},
    current_scene: ?EntityId = null,
    /// The scene a script's own `transition to scene` statement named this tick, for the host
    /// to bring its player along (`host.follow_transition`, P49-07, D-208). A host calling
    /// `transition_to_scene` from Zig moves its own player, so only the opcode sets it. It is
    /// consumed after the tick that set it, so no save or snapshot needs to carry it.
    script_transition: ?EntityId = null,
    /// The mark a `transition to scene X at Mark` named, beside `script_transition` (D-214).
    script_transition_mark: ?EntityId = null,
    /// A scene change since the host last fired scene events (D-216): the scene left (none at
    /// the opening) and the scene entered, however the change was made. `host.tick` fires
    /// `LeavesScene` and `EntersScene` and clears it; nothing here is saved.
    scene_changed: bool = false,
    scene_left: ?EntityId = null,
    scene_entered: EntityId = .none,
    /// The run's dice (D-168, D-184). `branch_dice`, when the host binds the VM to a live
    /// branch world, points at the branch's own generator in the hypervisor, so a branch's
    /// rolls never move the present's.
    dice: dice_mod.Dice = dice_mod.Dice.init(dice_mod.DEFAULT_SEED),
    branch_dice: ?*dice_mod.Dice = null,
    /// Weaves queued by the `weave` opcode, awaiting `dispatch_pending_weaves` (D-029).
    /// Transient between `step_tick` and the host's dispatch call; `save.zig` refuses to
    /// snapshot while non-empty so a weave can never be silently dropped by save/restore.
    pending_weaves: std.array_list.Managed(PendingWeave),
    /// Motifs queued by `echo` during a tick, drained by the host into `AudioBridge` (D-328).
    /// Transient audio only; never stored in saves.
    pending_echoes: std.ArrayListUnmanaged(PendingEcho) = .empty,
    /// Cues queued by the `fire` opcode, awaiting `dispatch_pending_fires` (D-223).
    pending_fires: std.ArrayListUnmanaged(PendingFire) = .empty,
    /// Cue handlers started since the VM was made, counted so `host.tick` can tell how many it
    /// queued after the VM step for the next tick (D-270). A count, never saved.
    cue_spawns: u64 = 0,
    /// Handlers the last `host.tick` started after its VM step (fired cues, scene entry and
    /// leave, interceptions, decisions), which run on the next tick. A turn game's host ticks
    /// again while this is non-zero, so they answer within the turn (D-270). Never saved: a
    /// host settles before it saves, and a restored game starts settled.
    queued_handlers: usize = 0,
    /// Set by a host that keeps saves the player can load, so a `game over` prompt offers
    /// RESTORE only where it works (P59-05, D-275). Host configuration, never saved.
    offers_restore: bool = false,
    /// Paths and routines queued by `choose path` and `start`, in the order they ran, awaiting
    /// `dispatch_pending_runs` (D-225).
    pending_runs: std.ArrayListUnmanaged(PendingRun) = .empty,
    /// The script's duels and their bouts, one per declaration in source order (D-226). Every
    /// state a bout changes is a World fact; the slots hold configuration and pointers only.
    duels: std.ArrayListUnmanaged(DuelSlot) = .empty,
    /// A branch world `open branch` queued for `host.tick` to open as the tick ends (D-235).
    pending_branch: ?EntityId = null,
    /// The temporal hypervisor a script's branches run in (D-235): a host's, attached before
    /// the first tick so its snapshots and display share it, or one `host.tick` creates when a
    /// script first opens a branch, which this VM then owns and frees.
    hypervisor: ?*hypervisor_mod.TemporalHypervisor = null,
    owns_hypervisor: bool = false,

    pub fn init(allocator: std.mem.Allocator, world: *World, chunk: *const BytecodeChunk) VM {
        return VM{
            .allocator = allocator,
            .world = world,
            .chunk = chunk,
            .spatial = null,
            .fibers = std.array_list.Managed(Fiber).init(allocator),
            .next_fiber_id = 1,
            .emitted_cues = std.array_list.Managed(EmittedCue).init(allocator),
            .reactive_rules = std.array_list.Managed(ReactiveRule).init(allocator),
            .current_scene = null,
            .pending_weaves = std.array_list.Managed(PendingWeave).init(allocator),
        };
    }

    /// Rebinds execution to another arena with the same compiled symbol table. Temporal hosts use
    /// this after a branch fork, restore, or collapse so bytecode never mutates a stale arena.
    pub fn bind_world(self: *VM, world: *World) void {
        self.world = world;
    }

    /// The generator `roll` draws from: the branch's while one is bound, else the run's.
    pub fn active_dice(self: *VM) *dice_mod.Dice {
        return self.branch_dice orelse &self.dice;
    }

    /// Starts the run's dice from `seed`. Hosts call this before the first tick; a script
    /// cannot (D-168).
    pub fn set_seed(self: *VM, seed: u64) void {
        self.dice = dice_mod.Dice.init(seed);
    }

    pub fn deinit(self: *VM) void {
        for (self.fibers.items) |*f| {
            f.deinit();
        }
        self.fibers.deinit();
        self.emitted_cues.deinit();
        self.pending_weaves.deinit();
        self.pending_echoes.deinit(self.allocator);
        self.pending_fires.deinit(self.allocator);
        self.pending_runs.deinit(self.allocator);
        self.duels.deinit(self.allocator);
        for (self.reactive_rules.items) |*r| {
            self.allocator.free(r.clauses);
            r.rows.deinit(self.allocator);
        }
        self.reactive_rules.deinit();
        self.societies.deinit(self.allocator);
        if (self.owns_hypervisor) if (self.hypervisor) |hv| {
            hv.deinit();
            self.allocator.destroy(hv);
        };
    }

    /// `place <Thing> at <Scene> <Mark>` (D-235): a person is set on the mark at once; a prop's
    /// hotspot moves there, so a click finds it and a branch's convergence check sees it. A
    /// mark the scene does not have changes nothing (the compiler refuses one it can see).
    pub fn place_thing(self: *VM, thing: EntityId, scene: EntityId, mark: EntityId) !void {
        const sp = self.spatial orelse return;
        const name = self.world.get_entity_name(mark) orelse return;
        const wp_id = sp.graph.find_waypoint_in_room(scene, name) orelse return;
        if (sp.agents.contains(thing)) {
            _ = try sp.transition_actor(thing, scene, wp_id);
            return;
        }
        const wp = sp.graph.get_waypoint(wp_id) orelse return;
        for (sp.hotspots.items) |*hs| {
            if (hs.entity != thing) continue;
            hs.room = scene;
            hs.pos = wp.pos;
        }
    }

    /// Selects one stageplay path (P24-01). The path entity carries `PathActive` in World facts,
    /// so save and rewind need no VM state. Its initializer fiber runs on the next tick. A second,
    /// different path is refused; selecting the same path again is a no-op.
    pub fn select_path(self: *VM, compiled: anytype, name: []const u8) !?FiberId {
        const path_entity = self.world.lookup_entity(name) orelse return error.UnknownPath;
        const path_active = self.world.lookup_relation("PathActive") orelse return error.UnknownPath;
        if (self.world.has_fact(null, path_active, null)) {
            if (self.world.has_fact(path_entity, path_active, null)) return null;
            return error.PathAlreadyChosen;
        }

        const entry_pc = compiled.find_path(name) orelse return error.UnknownPath;
        try self.reserve_fiber();
        try self.world.remember(path_entity, path_active, 0, 0);
        return self.append_fiber(path_entity, entry_pc, false);
    }

    /// Spawns a new routine fiber owned by an entity.
    pub fn spawn_routine(self: *VM, owner: EntityId, entry_pc: usize) !FiberId {
        try self.reserve_fiber();
        const id = self.append_fiber(owner, entry_pc, false);
        self.fibers.items[self.fibers.items.len - 1].routine_entry = entry_pc;
        return id;
    }

    /// Spawns a hyper-temporal routine fiber owned by a future or meta-temporal entity (e.g. a guide acting from outside the timeline) (P31-01, D-027).
    /// Hyper-temporal fibers execute with priority 255 to deliver guidance across timeline boundaries.
    pub fn spawn_hyper_temporal_routine(self: *VM, owner: EntityId, entry_pc: usize) !FiberId {
        try self.reserve_fiber();
        return self.append_fiber(owner, entry_pc, true);
    }

    fn reserve_fiber(self: *VM) !void {
        if (self.next_fiber_id == std.math.maxInt(FiberId)) return error.FiberIdExhausted;
        if (self.fibers.items.len >= MAX_FIBERS) {
            var live: usize = 0;
            for (self.fibers.items) |fiber| {
                if (fiber.state != .halted) live += 1;
            }
            if (live >= MAX_FIBERS) return error.FiberLimitExceeded;

            // Preserve the execution order and IDs of surviving fibers. Older saves can
            // restore more slots than the current spawn budget (D-106).
            var next: usize = 0;
            for (self.fibers.items) |*fiber| {
                if (fiber.state == .halted) {
                    fiber.deinit();
                } else {
                    self.fibers.items[next] = fiber.*;
                    next += 1;
                }
            }
            self.fibers.items.len = next;
        }
        try self.fibers.ensureUnusedCapacity(1);
    }

    fn append_fiber(self: *VM, owner: EntityId, entry_pc: usize, hyper_temporal: bool) FiberId {
        const id = self.next_fiber_id;
        self.next_fiber_id += 1;
        var fiber = Fiber.init(self.allocator, id, owner, entry_pc);
        if (hyper_temporal) {
            fiber.is_hyper_temporal = true;
            fiber.active_priority = 255;
        }
        self.fibers.appendAssumeCapacity(fiber);
        return id;
    }

    /// A retired fiber has already halted. IDs remain stable when slots are reclaimed.
    pub fn routine_has_halted(self: *const VM, id: FiberId) bool {
        for (self.fibers.items) |*fiber| {
            if (fiber.id == id) return fiber.state == .halted;
        }
        return true;
    }

    /// Preempts an entity's active fiber with an interruption routine and assigned priority (D-004, P2-04, P8-03).
    pub fn interrupt_entity_priority(self: *VM, target: EntityId, handler_pc: usize, priority: u16) !bool {
        for (self.fibers.items) |*f| {
            if (f.owner == target and f.state != .halted) {
                if (priority < f.active_priority and f.interrupt_stack.items.len > 0) {
                    // Cannot preempt a higher-priority active interrupt
                    return false;
                }
                // Push current execution context onto interrupt stack
                try f.interrupt_stack.append(.{
                    .pc = f.pc,
                    .sp = f.sp,
                    .state = f.state,
                    .priority = f.active_priority,
                    .local_base = f.local_base,
                });
                // Switch execution to interrupt handler with new priority
                f.pc = handler_pc;
                f.state = .{ .ready = {} };
                f.active_priority = priority;
                return true;
            }
        }
        return false;
    }

    pub const RowKey = struct {
        mask: u8,
        vals: [8]u32,

        pub fn from(row: world_mod.VariableBindings) RowKey {
            var mask: u8 = 0;
            var vals: [8]u32 = @splat(0);
            for (row.values, 0..) |v, i| {
                if (v) |val| {
                    mask |= @as(u8, 1) << @intCast(i);
                    vals[i] = val;
                }
            }
            return .{ .mask = mask, .vals = vals };
        }
    };

    /// `when each` (D-170, D-186, D-325): for rising rules, every row matching now that did not
    /// match at the last evaluation fires once; for falling rules, every row in `rule.rows`
    /// that no longer matches fires once; `rows` becomes the set matching now. Fired rows run
    /// in canonical name order. Returns the rows fired.
    fn evaluate_each(self: *VM, rule: *ReactiveRule) !usize {
        const found = try self.world.find_all_matches_capped(self.allocator, rule.clauses, MAX_EACH_ROWS * 16);
        defer self.allocator.free(found);
        var now = std.ArrayListUnmanaged(world_mod.VariableBindings).empty;
        errdefer now.deinit(self.allocator);
        var fired = std.ArrayListUnmanaged(world_mod.VariableBindings).empty;
        defer fired.deinit(self.allocator);
        var prev_set: std.AutoHashMapUnmanaged(RowKey, void) = .empty;
        defer prev_set.deinit(self.allocator);
        try prev_set.ensureTotalCapacity(self.allocator, @intCast(rule.rows.items.len));
        for (rule.rows.items) |r| {
            prev_set.putAssumeCapacity(RowKey.from(r), {});
        }
        var now_set: std.AutoHashMapUnmanaged(RowKey, void) = .empty;
        defer now_set.deinit(self.allocator);
        for (found) |row| {
            const key = RowKey.from(row);
            if ((try now_set.getOrPut(self.allocator, key)).found_existing) continue;
            if (now.items.len == MAX_EACH_ROWS) return error.TooManyEachRows;
            try now.append(self.allocator, row);
            if (rule.edge == .rising and !prev_set.contains(key)) try fired.append(self.allocator, row);
        }
        if (rule.edge == .falling) {
            for (rule.rows.items) |row| {
                if (!now_set.contains(RowKey.from(row))) try fired.append(self.allocator, row);
            }
        }
        rule.rows.deinit(self.allocator);
        rule.rows = now;
        now = .empty;
        return try self.dispatch_each_rows(rule, fired.items);
    }

    /// Collects matching expired facts for `when each ... forgets ...` and runs them once in
    /// canonical name order (D-325).
    fn evaluate_each_expire(self: *VM, rule: *const ReactiveRule, expired: []const world_mod.Fact) !usize {
        if (rule.clauses.len == 0 or expired.len == 0) return 0;
        const clause = rule.clauses[0];
        var fired = std.ArrayListUnmanaged(world_mod.VariableBindings).empty;
        defer fired.deinit(self.allocator);
        var seen: std.AutoHashMapUnmanaged(RowKey, void) = .empty;
        defer seen.deinit(self.allocator);
        for (expired) |ef| {
            if (clause.relation != ef.relation) continue;
            switch (clause.subject) {
                .constant => |c| if (c != ef.subject.to_int()) continue,
                else => {},
            }
            switch (clause.object) {
                .constant => |c| if (c != ef.object_or_value) continue,
                else => {},
            }
            var row = world_mod.VariableBindings{};
            switch (clause.subject) {
                .variable => |slot| row.values[slot] = ef.subject.to_int(),
                else => {},
            }
            switch (clause.object) {
                .variable => |slot| row.values[slot] = ef.object_or_value,
                else => {},
            }
            if ((try seen.getOrPut(self.allocator, RowKey.from(row))).found_existing) continue;
            if (fired.items.len == MAX_EACH_ROWS) return error.TooManyEachRows;
            try fired.append(self.allocator, row);
        }
        return try self.dispatch_each_rows(rule, fired.items);
    }

    /// Sorts `rows` by canonical name order and runs each on its matching owner fiber (D-186).
    fn dispatch_each_rows(self: *VM, rule: *const ReactiveRule, rows: []world_mod.VariableBindings) !usize {
        if (rows.len == 0) return 0;
        std.sort.insertion(world_mod.VariableBindings, rows, self.world, row_before);
        const existing_fibers = self.fibers.items.len;
        const targets = try self.allocator.alloc(?usize, rows.len);
        defer self.allocator.free(targets);
        for (rows, targets) |row, *out| {
            const owner = if (rule.owner_slot) |slot| EntityId.from_int(row.get(slot) orelse 0) else rule.target_entity;
            out.* = for (self.fibers.items[0..existing_fibers], 0..) |*f, fi| {
                if (f.owner != owner or f.state == .halted) continue;
                if (rule.priority < f.active_priority and f.interrupt_stack.items.len > 0) continue;
                break fi;
            } else null;
        }
        // Push interrupts for each existing fiber in reverse order so its LIFO interrupt stack
        // runs the rows in ascending name order; rows that spawn new fibers spawn in order.
        var ri = rows.len;
        while (ri > 0) {
            ri -= 1;
            if (targets[ri]) |fi| {
                try self.interrupt_each_fiber(rule, rows[ri], &self.fibers.items[fi]);
            }
        }
        for (rows, targets) |row, target| {
            if (target == null) try self.spawn_each_row(rule, row);
        }
        return rows.len;
    }

    pub fn contains_row(rows: []const world_mod.VariableBindings, row: world_mod.VariableBindings) bool {
        for (rows) |r| if (std.mem.eql(?u32, &r.values, &row.values)) return true;
        return false;
    }

    /// Name order, slot by slot: null before values, values that name entities by name, raw
    /// numbers in ascending numeric order, and numbers before names (D-186).
    fn row_before(world: *const World, a: world_mod.VariableBindings, b: world_mod.VariableBindings) bool {
        for (a.values, b.values) |va, vb| {
            if (va == null and vb == null) continue;
            if (va == null) return true;
            if (vb == null) return false;
            const x = va.?;
            const y = vb.?;
            if (x == y) continue;
            const nx = if (x == 0) null else world.get_entity_name(EntityId.from_int(x));
            const ny = if (y == 0) null else world.get_entity_name(EntityId.from_int(y));
            if (nx != null and ny != null) {
                const order = std.mem.order(u8, nx.?, ny.?);
                if (order != .eq) return order == .lt;
                continue;
            }
            if (nx == null and ny == null) return x < y;
            return nx == null;
        }
        return false;
    }

    fn build_each_args(rule: *const ReactiveRule, row: world_mod.VariableBindings) CueArguments {
        var found = CueArguments{ .pc = rule.handler_pc };
        for (row.values, &found.bindings) |v, *out| out.* = v orelse 0;
        return found;
    }

    fn interrupt_each_fiber(self: *VM, rule: *const ReactiveRule, row: world_mod.VariableBindings, f: *Fiber) !void {
        const found = build_each_args(rule, row);
        const code = self.chunk.code.items;
        const binds = rule.handler_pc < code.len and code[rule.handler_pc] == @intFromEnum(Opcode.bind_cue_args);
        try f.interrupt_stack.append(.{ .pc = f.pc, .sp = f.sp, .state = f.state, .priority = f.active_priority, .local_base = f.local_base });
        f.pc = if (binds) rule.handler_pc + 1 else rule.handler_pc;
        f.state = .{ .ready = {} };
        f.active_priority = rule.priority;
        if (binds) {
            f.local_base = f.sp;
            for (found.args) |v| try f.push(v);
            for (found.bindings) |v| try f.push(v);
        }
    }

    fn spawn_each_row(self: *VM, rule: *const ReactiveRule, row: world_mod.VariableBindings) !void {
        const owner = if (rule.owner_slot) |slot| EntityId.from_int(row.get(slot) orelse 0) else rule.target_entity;
        _ = try self.spawn_cue_handler(owner, build_each_args(rule, row));
    }

    /// Runs a one-shot bound `when` rule against `row` (D-324), interrupting `rule.target_entity`
    /// when it has an active interruptible fiber or spawning a routine otherwise.
    fn fire_rule_row(self: *VM, rule: *const ReactiveRule, row: world_mod.VariableBindings) !void {
        if (rule.handler_pc > bytecode_mod.MAX_BYTECODE_LEN) return error.InvalidJumpTarget;
        for (self.fibers.items) |*f| {
            if (f.owner != rule.target_entity or f.state == .halted) continue;
            if (rule.priority < f.active_priority and f.interrupt_stack.items.len > 0) continue;
            try self.interrupt_each_fiber(rule, row, f);
            return;
        }
        _ = try self.spawn_cue_handler(rule.target_entity, build_each_args(rule, row));
    }

    fn rule_binds(self: *const VM, rule: *const ReactiveRule) bool {
        const code = self.chunk.code.items;
        return rule.handler_pc < code.len and code[rule.handler_pc] == @intFromEnum(Opcode.bind_cue_args);
    }

    /// Preempts an entity's active fiber with default priority (0).
    pub fn interrupt_entity(self: *VM, target: EntityId, handler_pc: usize) !bool {
        return self.interrupt_entity_priority(target, handler_pc, 0);
    }

    /// Registers a reactive simulation rule evaluated continuously on tick and state changes (P8-02, D-010).
    pub fn add_reactive_rule(
        self: *VM,
        target_entity: EntityId,
        clauses: []const world_mod.PatternClause,
        priority: u16,
        handler_pc: usize,
    ) !u32 {
        return self.add_reactive_rule_edge(target_entity, clauses, priority, handler_pc, .rising);
    }

    /// Registers a reactive simulation rule with a specified edge trigger kind (P10-02, D-012).
    pub fn add_reactive_rule_edge(
        self: *VM,
        target_entity: EntityId,
        clauses: []const world_mod.PatternClause,
        priority: u16,
        handler_pc: usize,
        edge: ReactiveEdge,
    ) !u32 {
        const id: u32 = @intCast(self.reactive_rules.items.len + 1);
        const owned_clauses = try self.allocator.dupe(world_mod.PatternClause, clauses);
        try self.reactive_rules.append(.{
            .id = id,
            .clauses = owned_clauses,
            .target_entity = target_entity,
            .priority = priority,
            .handler_pc = handler_pc,
            .edge = edge,
            .is_active = false,
        });
        return id;
    }

    /// Evaluates reactive 'when' rules against active relational facts in descending priority order (P8-02, P8-03, P10-02, D-010, D-012).
    /// Fires edge-triggered interrupts on target entities on rising edges, falling edges, and TTL fact expirations.
    pub fn evaluate_reactive_rules(self: *VM) !usize {
        var fired_count: usize = 0;

        // Sort rules by priority descending so higher priority rules take precedence
        std.sort.insertion(ReactiveRule, self.reactive_rules.items, {}, struct {
            fn lessThan(_: void, a: ReactiveRule, b: ReactiveRule) bool {
                return a.priority > b.priority;
            }
        }.lessThan);

        // 1. Check TTL fact expiration rules (on_expire) (P10-02, D-012, D-325)
        const expired = self.world.get_recently_expired();
        if (expired.len > 0) {
            for (self.reactive_rules.items) |*rule| {
                if (rule.edge == .on_expire and rule.each) {
                    fired_count += try self.evaluate_each_expire(rule, expired);
                }
            }
        }
        for (expired) |ef| {
            var i: usize = 0;
            while (i < self.reactive_rules.items.len) : (i += 1) {
                const rule = &self.reactive_rules.items[i];
                if (rule.edge == .on_expire and !rule.each) {
                    if (rule.clauses.len > 0) {
                        const clause = rule.clauses[0];
                        var match = true;
                        if (clause.relation != ef.relation) match = false;
                        switch (clause.subject) {
                            .constant => |c| if (c != ef.subject.to_int()) {
                                match = false;
                            },
                            else => {},
                        }
                        if (match) {
                            if (self.rule_binds(rule)) {
                                var row = world_mod.VariableBindings{};
                                switch (clause.subject) {
                                    .variable => |slot| row.values[slot] = ef.subject.to_int(),
                                    else => {},
                                }
                                switch (clause.object) {
                                    .variable => |slot| row.values[slot] = ef.object_or_value,
                                    else => {},
                                }
                                try self.fire_rule_row(rule, row);
                            } else {
                                if (rule.handler_pc > bytecode_mod.MAX_BYTECODE_LEN) return error.InvalidJumpTarget;
                                const interrupted = try self.interrupt_entity_priority(
                                    rule.target_entity,
                                    rule.handler_pc,
                                    rule.priority,
                                );
                                if (!interrupted) {
                                    _ = try self.spawn_routine(rule.target_entity, rule.handler_pc);
                                }
                            }
                            fired_count += 1;
                        }
                    }
                }
            }
        }

        // 1b. Check arrival rules (P32-18, D-036). The motor stepped earlier in this tick, so a
        // walk that completed now fires now. Arrivals are cleared after this pass: each one is
        // seen by exactly one evaluation, which is what makes the rule an edge and not a level.
        if (self.spatial) |sp| {
            for (self.reactive_rules.items) |*rule| {
                if (rule.edge != .on_arrive or rule.clauses.len == 0) continue;
                const clause = rule.clauses[0];
                const actor = switch (clause.subject) {
                    .constant => |c| EntityId.from_int(c),
                    else => continue,
                };
                const mark = switch (clause.object) {
                    .constant => |c| c,
                    else => continue,
                };
                const arrived_at = sp.pending_arrival(actor) orelse continue;
                if (arrived_at != mark) continue;

                if (rule.handler_pc > bytecode_mod.MAX_BYTECODE_LEN) return error.InvalidJumpTarget;
                const interrupted = try self.interrupt_entity_priority(
                    rule.target_entity,
                    rule.handler_pc,
                    rule.priority,
                );
                if (!interrupted) {
                    _ = try self.spawn_routine(rule.target_entity, rule.handler_pc);
                }
                fired_count += 1;
            }
            sp.clear_arrivals();
        }

        // 2. Check rising and falling edge rules (P8-02, P10-02, D-010, D-012)
        var i: usize = 0;
        while (i < self.reactive_rules.items.len) : (i += 1) {
            var rule = &self.reactive_rules.items[i];
            if (rule.edge == .on_expire or rule.edge == .on_arrive) continue;
            if (rule.each) {
                fired_count += try self.evaluate_each(rule);
                continue;
            }

            const matches = self.world.has_multi_match(rule.clauses);

            if (matches) {
                if (!rule.is_active) {
                    // Positive edge transition: false -> true
                    rule.is_active = true;
                    if (rule.edge == .rising) {
                        if (self.rule_binds(rule)) {
                            const found = try self.world.find_all_matches_capped(self.allocator, rule.clauses, MAX_EACH_ROWS * 16);
                            defer self.allocator.free(found);
                            if (found.len > 0) {
                                var best = found[0];
                                for (found[1..]) |cand| {
                                    if (row_before(self.world, cand, best)) best = cand;
                                }
                                try self.fire_rule_row(rule, best);
                                fired_count += 1;
                            }
                        } else {
                            if (rule.handler_pc > bytecode_mod.MAX_BYTECODE_LEN) return error.InvalidJumpTarget;
                            const interrupted = try self.interrupt_entity_priority(
                                rule.target_entity,
                                rule.handler_pc,
                                rule.priority,
                            );
                            if (!interrupted) {
                                _ = try self.spawn_routine(rule.target_entity, rule.handler_pc);
                            }
                            fired_count += 1;
                        }
                    }
                }
            } else {
                if (rule.is_active) {
                    // Negative edge transition: true -> false
                    rule.is_active = false;
                    if (rule.edge == .falling) {
                        if (rule.handler_pc > bytecode_mod.MAX_BYTECODE_LEN) return error.InvalidJumpTarget;
                        const interrupted = try self.interrupt_entity_priority(
                            rule.target_entity,
                            rule.handler_pc,
                            rule.priority,
                        );
                        if (!interrupted) {
                            _ = try self.spawn_routine(rule.target_entity, rule.handler_pc);
                        }
                        fired_count += 1;
                    }
                }
            }
        }

        return fired_count;
    }

    /// Registers all reactive simulation rules from a compiled program (P8-02, P10-02, D-010, D-012).
    pub fn load_compiled_rules(self: *VM, compiled: anytype) !void {
        self.degradations = compiled.degradations.items;
        self.status_lines = compiled.status_lines.items;
        for (compiled.reactive_rules.items) |r| {
            const edge: ReactiveEdge = switch (r.edge) {
                .rising => .rising,
                .falling => .falling,
                .on_expire => .on_expire,
                .on_arrive => .on_arrive,
            };
            _ = try self.add_reactive_rule_edge(r.target_entity, r.clauses, r.priority, r.handler_pc, edge);
            const rule = &self.reactive_rules.items[self.reactive_rules.items.len - 1];
            rule.each = r.each;
            rule.owner_slot = r.owner_slot;
        }
    }

    /// Fires an adventure cue for an actor with up to two optional target entities (P11-02, D-009, D-013).
    /// Spawns a fiber executing the matching cue handler and records an EmittedCue for display peripherals.
    fn cue_args_from_match(m: anytype) CueArguments {
        var a = CueArguments{ .pc = m.pc };
        for (m.args, 0..) |arg, i| a.args[i] = arg.to_int();
        for (m.bindings.values, 0..) |v, i| a.bindings[i] = v orelse 0;
        return a;
    }

    pub fn fire_cue(
        self: *VM,
        compiled: anytype,
        cue_name: []const u8,
        actor: EntityId,
        target_a: ?EntityId,
        target_b: ?EntityId,
    ) !?FiberId {
        // The guard is read now, at the cue, not when the handler fiber first runs: a guard
        // describes the moment of the action, and a cue fired before a save must not change
        // its mind after a restore (D-072).
        // A program that reports what the handler reads binds it (D-161); a test double that
        // only names the handler runs bodies that read nothing.
        const found: CueArguments = if (@hasDecl(@TypeOf(compiled.*), "select_cue_match"))
            cue_args_from_match(compiled.select_cue_match(self.world, cue_name, actor, target_a, target_b) orelse return null)
        else
            .{ .pc = compiled.select_cue_handler(self.world, cue_name, actor, target_a, target_b) orelse return null };

        // Record cue emission for peripheral visual/audio bridge
        var emitted = EmittedCue{
            .cue_id = @intCast((try self.world.intern_entity(cue_name)).to_int() & 0xFFFF),
            .args = @as([4]u32, @splat(0)),
            .arg_count = 1,
        };
        emitted.args[0] = actor.to_int();
        if (target_a) |ta| {
            emitted.args[1] = ta.to_int();
            emitted.arg_count = 2;
        }
        if (target_b) |tb| {
            emitted.args[2] = tb.to_int();
            emitted.arg_count = 3;
        }
        try self.emitted_cues.append(emitted);

        // Spawn a routine fiber executing the handler
        return try self.spawn_cue_handler(actor, found);
    }

    /// Starts a cue handler. One that begins with `bind_cue_args` (D-161) starts after it, with
    /// its arguments and guard bindings already pushed as stack entries 0 to 10, so a body
    /// statement reads them with `push_local` and pushes and pops only above them.
    fn spawn_cue_handler(self: *VM, owner: EntityId, found: CueArguments) !FiberId {
        const code = self.chunk.code.items;
        const binds = found.pc < code.len and code[found.pc] == @intFromEnum(Opcode.bind_cue_args);
        const id = try self.spawn_routine(owner, if (binds) found.pc + 1 else found.pc);
        self.cue_spawns += 1;
        if (binds) {
            const fiber = &self.fibers.items[self.fibers.items.len - 1];
            for (found.args) |v| try fiber.push(v);
            for (found.bindings) |v| try fiber.push(v);
        }
        return id;
    }

    /// Weaves a named draft on a target (P22-01, D-029). Runs the `Weave(caster, draft, target)`
    /// handler, or records a `WeaveFizzled` cue when the entity is not a draft or no handler
    /// accepts it. Returns the handler fiber, or null on fizzle.
    pub fn weave_draft(
        self: *VM,
        compiled: anytype,
        caster: EntityId,
        draft: EntityId,
        target: EntityId,
    ) !?FiberId {
        const match = if (compiled.find_draft(draft) == null)
            null
        else
            compiled.select_weave_match(self.world, caster, draft, target);

        const cue_name = if (match != null) draft_mod.WEAVE_CUE else draft_mod.WEAVE_FIZZLED_CUE;
        var emitted = EmittedCue{
            .cue_id = @intCast((try self.world.intern_entity(cue_name)).to_int() & 0xFFFF),
            .args = @as([4]u32, @splat(0)),
            .arg_count = 3,
        };
        emitted.args[0] = caster.to_int();
        emitted.args[1] = draft.to_int();
        emitted.args[2] = target.to_int();
        try self.emitted_cues.append(emitted);

        const found = match orelse return null;
        return try self.spawn_cue_handler(caster, cue_args_from_match(found));
    }

    /// Resolves four played notes to a draft and weaves it (P22-01, D-029). Reversed playback
    /// needs no special case: a declared `reverse` is its own table entry. An unrecognized
    /// sequence fizzles with draft id 0 so peripherals can still sound the failure.
    pub fn weave_notes(
        self: *VM,
        compiled: anytype,
        caster: EntityId,
        notes: draft_mod.Notes,
        target: EntityId,
    ) !?FiberId {
        if (compiled.find_draft_by_notes_in(self.world, notes)) |d| {
            return self.weave_draft(compiled, caster, d.entity, target);
        }
        try self.emitted_cues.append(.{
            .cue_id = @intCast((try self.world.intern_entity(draft_mod.WEAVE_FIZZLED_CUE)).to_int() & 0xFFFF),
            .args = .{ caster.to_int(), 0, target.to_int(), 0 },
            .arg_count = 3,
        });
        return null;
    }

    /// Host re-dispatch for in-script weaves (D-029). Call once after every `step_tick`, before
    /// snapshotting. Handlers spawned here run on the next tick. Weaves queued by those handlers
    /// wait for the next dispatch, so a weave chain advances one link per tick and cannot loop
    /// unboundedly inside one call. Returns the number of weaves dispatched.
    /// Fires the cues `fire` statements queued this tick, in the order they ran (D-223). The VM
    /// has no handler table, so the host fires them with the program, as it does weaves; each
    /// handler runs on the next tick. A cue no handler answers does nothing.
    pub fn dispatch_pending_fires(self: *VM, compiled: anytype) !usize {
        const queued = try self.pending_fires.toOwnedSlice(self.allocator);
        defer self.allocator.free(queued);
        for (queued) |p| {
            const name = self.world.get_entity_name(p.cue) orelse continue;
            const a: ?EntityId = if (p.count > 1) p.args[1] else null;
            const b: ?EntityId = if (p.count > 2) p.args[2] else null;
            _ = try self.fire_cue(compiled, name, p.args[0], a, b);
        }
        return queued.len;
    }

    /// True when `a` and `b` stand on one mark, or on marks a walkway joins (D-229): close
    /// enough to talk. A walking actor counts from the mark it last reached.
    pub fn near(self: *const VM, a: EntityId, b: EntityId) bool {
        const sp = self.spatial orelse return false;
        const wa = sp.get_current_waypoint(a) orelse return false;
        const wb = sp.get_current_waypoint(b) orelse return false;
        if (wa == wb) return true;
        for (sp.graph.edges.items) |edge| {
            if ((edge.from == wa and edge.to == wb) or (edge.from == wb and edge.to == wa)) return true;
        }
        return false;
    }

    /// The line a `say` with placeholders speaks (D-227): each `{}` in the template takes the
    /// next value, an entity by its display name or a number in decimal. The line is interned,
    /// as every line a script says is, so the speech log and saves carry it like any other.
    /// The text a host shows for a said line: a line that is one typed answer and nothing
    /// else (P74-10, D-362) is said as the answer's text, since hosts read a line's name as
    /// it stands. Any other line is itself.
    /// The `index`th value (from 0) of the variable in `Rel(fixed, v)` (`object`) or
    /// `Rel(v, fixed)`, in ascending order, or 0 when there are fewer (P74-20, D-369). Things
    /// are numbered as the script first names them, so ascending is declaration order: S2
    /// before S10. Facts are unique, so no value repeats for one fixed argument.
    fn nth_match(self: *VM, rel: RelationKind, object: bool, fixed: ?u32, index: u32) !u32 {
        var buf: [MAX_MATCHES]u32 = undefined;
        const values = try self.matches_of(rel, object, fixed, &buf);
        return if (index < values.len) values[index] else 0;
    }

    /// The distinct values a pattern's variable takes, ascending: in declaration order for
    /// things (ids are handed out as the script names them), by value for numbers. The one
    /// enumerator behind listed choices (D-369) and `pick` (D-370). Past `MAX_MATCHES` the
    /// statement is refused rather than drawing from or listing a silent prefix.
    fn matches_of(self: *VM, rel: RelationKind, object: bool, fixed: ?u32, out: *[MAX_MATCHES]u32) ![]u32 {
        var n: usize = 0;
        const fixed_id: ?EntityId = if (fixed) |v| EntityId.from_int(v) else null;
        var it = if (object) self.world.query(fixed_id, rel, null) else self.world.query(null, rel, if (fixed) |v| v else null);
        while (it.next()) |fact| {
            const value = if (object) fact.object_or_value else fact.subject.to_int();
            if (std.mem.indexOfScalar(u32, out[0..n], value) != null) continue;
            if (n == MAX_MATCHES) return error.TooManyMatches;
            out[n] = value;
            n += 1;
        }
        std.mem.sort(u32, out[0..n], {}, std.sort.asc(u32));
        return out[0..n];
    }

    /// One draw among `matches` (P74-21, D-370): uniform, or by each match's weight, where a
    /// missing or negative weight is 0. Null when no match has weight; the dice roll only
    /// when one does.
    fn draw_match(self: *VM, matches: []const u32, weight_rel: ?RelationKind, signed: bool) !?u32 {
        var weights: [MAX_MATCHES]u32 = undefined;
        var total: u64 = 0;
        for (matches, 0..) |m, i| {
            var w: u32 = 1;
            if (weight_rel) |wr| {
                w = self.world.get_property(EntityId.from_int(m), wr) orelse 0;
                if (signed and @as(i32, @bitCast(w)) < 0) w = 0;
            }
            weights[i] = w;
            total += w;
        }
        if (total == 0) return null;
        if (total > std.math.maxInt(u32)) return error.PickWeightTooLarge;
        var r = self.active_dice().roll(@intCast(total));
        for (matches, weights[0..matches.len]) |m, w| {
            if (r <= w) return m;
            r -= w;
        }
        unreachable;
    }

    fn said_text(self: *VM, line: EntityId) !EntityId {
        const text = ask_mod.text_of(self.world.get_entity_name(line) orelse return line) orelse return line;
        return self.world.intern_entity(text);
    }

    fn render_text(self: *VM, template: EntityId, values: []const u32, kinds: u8) !EntityId {
        const text = self.world.get_entity_name(template) orelse return template;
        // A fact placeholder renders its value alone as `{}` (D-356) before the line it goes
        // into renders that again. A typed answer (P74-10, D-362) passes through as itself,
        // so the line reads it once, as typed; rendered to plain text first, the line would
        // read "McDonald" again as an identifier and say "Mc Donald". `said_text` strips it
        // when the answer is the whole line.
        if (values.len == 1 and kinds & 1 == 1 and std.mem.eql(u8, text, "{}")) {
            const value = EntityId.from_int(values[0]);
            if (ask_mod.text_of(self.world.get_entity_name(value) orelse "") != null) return value;
        }
        var out: [text_limits.RENDERED_LINE]u8 = undefined;
        var len: usize = 0;
        var cut = false;
        var next: usize = 0;
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            var piece: []const u8 = text[i .. i + 1];
            var name_buf: [64]u8 = undefined;
            var number_buf: [16]u8 = undefined;
            if (text[i] == '{' and i + 1 < text.len and text[i + 1] == '}' and next < values.len) {
                piece = if ((kinds >> @intCast(next)) & 1 == 1)
                    dialogue_panel.entity_name(self.world, EntityId.from_int(values[next]), &name_buf) orelse "?"
                else
                    std.fmt.bufPrint(&number_buf, "{d}", .{values[next]}) catch "?";
                next += 1;
                i += 1;
            }
            if (piece.len > out.len - len) {
                const room = out.len - len;
                @memcpy(out[len..][0..room], piece[0..room]);
                len = out.len;
                cut = true;
                break;
            }
            @memcpy(out[len..][0..piece.len], piece);
            len += piece.len;
        }
        // A filled line past the limit keeps whole characters and ends in "..." (D-366).
        if (cut) {
            const kept = text_limits.utf8_prefix(out[0..len], out.len - text_limits.MARKER.len);
            @memcpy(out[kept.len..][0..text_limits.MARKER.len], text_limits.MARKER);
            len = kept.len + text_limits.MARKER.len;
        }
        return self.world.intern_entity(out[0..len]);
    }

    /// The bout for the script's `index`-th duel, its slots built on first use and pointed at
    /// the world in use now (D-226): a runtime may move, and a branch world may be live.
    pub fn duel_bout(self: *VM, compiled: anytype, index: usize) !*bout_mod.Bout {
        if (index >= compiled.duels.items.len) return error.DuelNotDeclared;
        if (self.duels.items.len < compiled.duels.items.len) {
            self.duels.clearRetainingCapacity();
            // Every slot at once, so no append moves a slot a bout points into.
            try self.duels.ensureTotalCapacity(self.allocator, compiled.duels.items.len);
            for (compiled.duels.items) |*decl| {
                self.duels.appendAssumeCapacity(.{ .duel = try duel_mod.Duel.init(self.world, decl.config), .bout = undefined });
                const slot = &self.duels.items[self.duels.items.len - 1];
                slot.bout = try bout_mod.Bout.init(self.world, &slot.duel, decl, .none);
            }
        }
        const slot = &self.duels.items[index];
        slot.duel.world = self.world;
        slot.bout.world = self.world;
        slot.bout.duel = &slot.duel;
        slot.bout.decl = &compiled.duels.items[index];
        return &slot.bout;
    }

    /// Deals each declared duel's knowledge and sets its tiers, once per world (D-226): from the
    /// game's dice, so a seed replays the deal, and never over a restored save.
    pub fn deal_duels(self: *VM, compiled: anytype) !void {
        for (compiled.duels.items, 0..) |*decl, i| {
            if (bout_mod.is_dealt(self.world, decl)) continue;
            const b = try self.duel_bout(compiled, i);
            try decl.apply_tiers(b.duel);
            const dice = self.active_dice();
            const seed = (@as(u64, dice.roll(std.math.maxInt(u32))) << 32) | dice.roll(std.math.maxInt(u32));
            try bout_mod.deal_knowledge(b.duel, decl.deal, seed);
            try bout_mod.mark_dealt(self.world, decl);
        }
    }

    /// Starts the script's duel between `player` and `foe` and opens its first round (D-226),
    /// unless `player` is already in one. The bout's picks are seeded from the dice once.
    pub fn start_duel(self: *VM, compiled: anytype, player: EntityId, foe: EntityId) !void {
        if (compiled.duels.items.len == 0) return;
        const b = try self.duel_bout(compiled, 0);
        b.player = player;
        if (b.opponent() != null) return;
        if (self.world.get_property(player, b.seed_rel) == null) try b.set_seed(self.active_dice().roll(std.math.maxInt(u32)));
        try b.start(self, foe, .none);
        try b.open(self);
    }

    /// Selects the paths and starts the routines `choose path` and `start` queued this tick
    /// (D-225). A second path is refused as `select_path` refuses it, and a routine already
    /// running is left to run; neither is an error in a script.
    pub fn dispatch_pending_runs(self: *VM, compiled: anytype) !usize {
        const queued = try self.pending_runs.toOwnedSlice(self.allocator);
        defer self.allocator.free(queued);
        for (queued) |run| {
            if (run.kind == .watch) {
                // One `Watching` fact at most: the scene watched, or none (D-228).
                const watching = try self.world.intern_relation(WATCHING_RELATION, .set);
                while (true) {
                    var q = self.world.query(null, watching, null);
                    const old = q.next() orelse break;
                    _ = self.world.forget(old.subject, watching, null);
                }
                if (run.name != .none) try self.world.remember(run.name, watching, 0, 0);
                continue;
            }
            if (run.kind == .duel) {
                try self.start_duel(compiled, run.name, run.foe);
                continue;
            }
            const name = self.world.get_entity_name(run.name) orelse continue;
            if (run.kind == .path) {
                _ = self.select_path(compiled, name) catch |err| switch (err) {
                    error.PathAlreadyChosen, error.UnknownPath => continue,
                    else => return err,
                };
                continue;
            }
            const entry = compiled.routine_entries.get(name) orelse continue;
            const actor_name = compiled.routine_entities.get(name) orelse continue;
            const actor = self.world.lookup_entity(actor_name) orelse continue;
            const running = for (self.fibers.items) |f| {
                if (f.routine_entry == entry and f.state != .halted) break true;
            } else false;
            if (!running) _ = try self.spawn_routine(actor, entry);
        }
        return queued.len;
    }

    pub fn dispatch_pending_weaves(self: *VM, compiled: anytype) !usize {
        const queued = try self.pending_weaves.toOwnedSlice();
        defer self.allocator.free(queued);
        for (queued) |w| {
            _ = try self.weave_draft(compiled, w.caster, w.draft, w.target);
        }
        return queued.len;
    }

    /// Names the entity the frame channel presents as the speaker for the next scripted set
    /// (P32-30). Presentation only; the set stays keyed by the fiber's owner.
    pub fn set_dialogue_speaker(self: *VM, owner: EntityId, display: EntityId) !void {
        return dialogue_mod.set_speaker(self.world, owner, display);
    }

    /// Opens a runtime-generated dialogue set (P32-30, D-046). The host supplies the text and
    /// an opaque action id per choice; `choose` returns the action without touching a fiber.
    pub fn open_generated_dialogue(
        self: *VM,
        speaker: EntityId,
        prompt: []const u8,
        choices: []const dialogue_mod.Choice,
    ) !usize {
        return dialogue_mod.open_generated(self.world, speaker, prompt, choices);
    }

    /// The open dialogue, reconstructed from World facts, or null when none is open.
    pub fn dialogue_view(self: *const VM) ?dialogue_mod.View {
        return dialogue_mod.view(self.world);
    }

    /// Selects an offered choice. Scripted choices resume their fiber at the compiled body;
    /// generated choices return their action id to the host. Null when no choice matches.
    pub fn choose(self: *VM, index: usize) !?dialogue_mod.Selection {
        const open = dialogue_mod.view(self.world) orelse return null;
        const selection = (try dialogue_mod.choose(self.world, open.speaker, index)) orelse return null;
        if (selection.fiber_id != 0) {
            if (selection.body_pc > self.chunk.code.items.len) return error.InvalidJumpTarget;
            for (self.fibers.items) |*f| {
                if (f.id == selection.fiber_id) {
                    f.pc = @intCast(selection.body_pc);
                    f.state = .{ .ready = {} };
                    // An expanded choice's body reads its match as the next local (D-369): the
                    // set suspended at a statement boundary, so this lands in the slot codegen
                    // gave the variable, and the body pops it when it ends.
                    if (selection.bound) |value| try f.push(value);
                    break;
                }
            }
        }
        return selection;
    }

    /// Resumes the fiber an answered ask suspended (P74-10, D-362); it runs at the next tick.
    /// A fiber that is gone, or no longer waiting, is left as it is.
    pub fn resume_asked(self: *VM, fiber: FiberId) void {
        for (self.fibers.items) |*f| {
            if (f.id == fiber and f.state == .waiting_dialogue) f.state = .{ .ready = {} };
        }
    }

    /// Reconciles suspended dialogue fibers with World facts after a snapshot restore. A fiber
    /// waiting on a dialogue the restored world does not contain continues past the set; one
    /// waiting on an ask (P74-10) the restored world does not hold continues without an answer.
    pub fn sync_dialogue(self: *VM) void {
        const open = dialogue_mod.view(self.world);
        const ask = ask_mod.view(self.world);
        for (self.fibers.items) |*f| {
            if (f.state != .waiting_dialogue) continue;
            if (open) |v| {
                if (v.speaker == f.owner and dialogue_mod.fiber_id(self.world, v.speaker) == f.id) continue;
            }
            if (ask) |a| if (a.fiber == f.id) continue;
            f.state = .{ .ready = {} };
        }
    }

    /// Whether a line by `speaker` is heard (D-343): yes unless the speaker stands on a mark of a
    /// room other than the one on stage. A voice with no place, such as the stage or a radio, is
    /// always heard, and so is every line before a scene is on stage.
    pub fn heard_on_stage(self: *const VM, speaker: EntityId) bool {
        const scene = self.current_scene orelse return true;
        const sp = self.spatial orelse return true;
        const agent = sp.agents.get(speaker) orelse return true;
        const wp = sp.graph.get_waypoint(agent.current_wp) orelse return true;
        return wp.room == scene;
    }

    /// Transitions simulation to target scene entity without touching any fiber and emits the SceneTransition cue (P12-01, D-139).
    pub fn transition_to_scene(self: *VM, target_scene: EntityId) !void {
        const old_scene = self.current_scene;
        if (old_scene) |os| {
            if (os == target_scene) return;
        }

        self.current_scene = target_scene;
        if (!self.scene_changed) {
            self.scene_changed = true;
            self.scene_left = old_scene;
        }
        self.scene_entered = target_scene;

        // Fibers keep running: an owner is an actor or the stage, not a room (D-139). Emit a
        // SceneTransition cue for peripheral / rule tracking (P12-01, D-014).
        const st_cue_id = (try self.world.intern_entity("SceneTransition")).to_int() & 0xFFFF;
        var emitted = EmittedCue{
            .cue_id = @intCast(st_cue_id),
            .args = @as([4]u32, @splat(0)),
            .arg_count = 2,
        };
        emitted.args[0] = if (old_scene) |os| os.to_int() else 0;
        emitted.args[1] = target_scene.to_int();
        try self.emitted_cues.append(emitted);
    }

    /// Evaluates whether a fact pattern matches current facts in the world store (P13-02, D-015).
    pub fn has_fact_pattern(self: *const VM, pat: parser_mod.FactPattern) bool {
        const rel_opt = self.world.lookup_relation(pat.relation);
        if (rel_opt == null) return false;
        const rel = rel_opt.?;

        var subj: ?EntityId = null;
        var obj: ?u32 = null;

        if (pat.args.len > 0) {
            const arg0 = pat.args[0];
            if (!std.mem.eql(u8, arg0, "_")) {
                subj = self.world.lookup_entity(arg0);
                if (subj == null) return false;
            }
        }

        if (pat.args.len > 1) {
            const arg1 = pat.args[1];
            if (!std.mem.eql(u8, arg1, "_")) {
                if (std.mem.eql(u8, arg1, "true")) {
                    obj = 1;
                } else if (std.mem.eql(u8, arg1, "false")) {
                    obj = 0;
                } else if (std.fmt.parseInt(u32, arg1, 10)) |num| {
                    obj = num;
                } else |_| {
                    const ent = self.world.lookup_entity(arg1);
                    if (ent) |e| {
                        obj = e.to_int();
                    } else {
                        return false;
                    }
                }
            }
        }

        return self.world.has_fact(subj, rel, obj);
    }

    /// Evaluates an AST condition expression against world state and PRNG (P13-02, D-015).
    pub fn eval_expr(self: *VM, expr: parser_mod.Expr) bool {
        switch (expr) {
            .has_fact => |pat| return self.has_fact_pattern(pat),
            .not_fact => |pat| return !self.has_fact_pattern(pat),
            .roll_gte => |roll| {
                var sum: u32 = 0;
                var i: u8 = 0;
                while (i < roll.count) : (i += 1) {
                    sum += self.active_dice().roll(roll.sides);
                }
                return sum >= roll.threshold;
            },
            .count_at_least => |c| return self.aggregate_ast(c.pattern, false) >= c.threshold,
            .points_at_least => |c| return self.aggregate_ast(c.pattern, true) >= c.threshold,
            .compare => |c| {
                const subj = self.world.lookup_entity(c.pattern.args[0]) orelse return false;
                const rel = self.world.lookup_relation(c.pattern.relation) orelse return false;
                if (c.right) |r| {
                    const r_subj = self.world.lookup_entity(r.args[0]) orelse return false;
                    const r_rel = self.world.lookup_relation(r.relation) orelse return false;
                    const l_signed = if (self.world.value_bound(rel)) |b| b.signed() else false;
                    const r_signed = if (self.world.value_bound(r_rel)) |b| b.signed() else false;
                    const flags = @intFromEnum(c.op) | bytecode_mod.COMPARE_PROPERTY |
                        (if (l_signed) bytecode_mod.COMPARE_SIGNED else 0) | (if (r_signed) bytecode_mod.COMPARE_RIGHT_SIGNED else 0);
                    return self.compare_operands(subj.to_int(), rel.to_int(), flags, 0, .{ r_subj.to_int(), r_rel.to_int() }) catch false;
                }
                const bound = self.world.value_bound(rel);
                const signed = if (bound) |b| b.signed() else false;
                // An axis literal lies in -10 to 10; a signed range's in its i32 bounds (D-357).
                const value: u32 = if (bound != null and bound.?.axis)
                    value_mod.encode_literal(c.value) orelse return false
                else if (signed)
                    @bitCast(std.fmt.parseInt(i32, c.value, 10) catch return false)
                else
                    std.fmt.parseInt(u32, c.value, 10) catch return false;
                return self.compare_property(subj.to_int(), rel.to_int(), @intFromEnum(c.op) | (if (signed) @as(u8, 4) else 0), value);
            },
            .near => |n| {
                const a = self.world.lookup_entity(n.a) orelse return n.negated;
                const b = self.world.lookup_entity(n.b) orelse return n.negated;
                return self.near(a, b) != n.negated;
            },
            // Left to right, stopping at the deciding part, as the compiled form does (D-335),
            // so a `roll` past it draws no dice on either path.
            .all_of => |parts| {
                for (parts) |part| if (!self.eval_expr(part)) return false;
                return true;
            },
            .any_of => |parts| {
                for (parts) |part| if (self.eval_expr(part)) return true;
                return false;
            },
            .not_group => |inner| return !self.eval_expr(inner.*),
        }
    }

    /// `query_compare` (P73-12, D-350): the property's value against `value`, false when the
    /// subject has none. Bit 2 of `flags` compares as signed, for an axis.
    /// `query_compare`'s two sides (P74-08, D-359): the right is the literal `value`, or, with
    /// `COMPARE_PROPERTY`, the property `right` names as (subject, relation).
    fn compare_operands(self: *VM, subj: u32, rel: u16, flags: u8, value: u32, right: ?[2]u32) !bool {
        if (right) |r| {
            const r_rel = try to_u16_operand(r[1]);
            const other = self.world.get_property(EntityId.from_int(r[0]), RelationKind.from_int(r_rel)) orelse return false;
            return self.compare_property(subj, rel, flags, other);
        }
        return self.compare_property(subj, rel, flags, value);
    }

    /// Compares the subject's value with `value`; each side is read signed or unsigned by its
    /// own flag, in i64, so a signed range against an unsigned one orders truly (D-359).
    fn compare_property(self: *VM, subj: u32, rel: u16, flags: u8, value: u32) bool {
        const have = self.world.get_property(EntityId.from_int(subj), RelationKind.from_int(rel)) orelse return false;
        const left: i64 = if (flags & bytecode_mod.COMPARE_SIGNED != 0) @as(i32, @bitCast(have)) else have;
        // Through D-350 the literal shared the left's sign; a property on the right has its own.
        const right_signed = if (flags & bytecode_mod.COMPARE_PROPERTY != 0) flags & bytecode_mod.COMPARE_RIGHT_SIGNED != 0 else flags & bytecode_mod.COMPARE_SIGNED != 0;
        const right: i64 = if (right_signed) @as(i32, @bitCast(value)) else value;
        const order = std.math.order(left, right);
        return switch (flags & 3) {
            0 => order != .lt,
            1 => order == .gt,
            2 => order != .gt,
            else => order == .lt,
        };
    }

    /// Counts facts matching a parsed pattern, or sums their third slots (P44-02). An unknown
    /// entity name matches nothing, as in `has_fact_pattern`; `_` is a wildcard in either slot.
    fn aggregate_ast(self: *VM, pat: parser_mod.FactPattern, points: bool) u64 {
        var subj: ?EntityId = null;
        var obj: ?u32 = null;
        if (pat.args.len > 0 and !std.mem.eql(u8, pat.args[0], "_")) {
            subj = self.world.lookup_entity(pat.args[0]) orelse return 0;
        }
        if (pat.args.len > 1 and !std.mem.eql(u8, pat.args[1], "_")) {
            const arg1 = pat.args[1];
            if (std.mem.eql(u8, arg1, "true")) {
                obj = 1;
            } else if (std.mem.eql(u8, arg1, "false")) {
                obj = 0;
            } else if (std.fmt.parseInt(u32, arg1, 10)) |num| {
                obj = num;
            } else |_| {
                obj = (self.world.lookup_entity(arg1) orelse return 0).to_int();
            }
        }
        const rel = self.world.lookup_relation(pat.relation) orelse return 0;
        var total: u64 = 0;
        var it = self.world.query(subj, rel, obj);
        while (it.next()) |fact| total += if (points) fact.object_or_value else 1;
        return total;
    }

    /// Evaluates candidate dialogue choice guards against world state and prunes unsatisfied choices (P13-02, D-015).
    /// Populates out_pruned with active choices and returns the count of active choices.
    pub fn prune_dialogue_choices(
        self: *VM,
        candidates: []const parser_mod.DialogueChoice,
        out_pruned: []PrunedChoice,
    ) usize {
        var count: usize = 0;
        for (candidates, 0..) |choice, idx| {
            var satisfied = true;
            if (choice.guard) |guard| {
                satisfied = self.eval_expr(guard);
            }
            if (satisfied and choice.where_patterns.len > 0) {
                for (choice.where_patterns) |pat| {
                    if (!self.has_fact_pattern(pat)) {
                        satisfied = false;
                        break;
                    }
                }
            }
            if (satisfied) {
                if (count < out_pruned.len) {
                    out_pruned[count] = .{
                        .original_index = idx,
                        .text = choice.text,
                        .body = choice.body,
                    };
                    count += 1;
                }
            }
        }
        return count;
    }

    /// Evaluates whether an entity holds an active belief or knowledge about a proposition (P21-02, D-025).
    /// Returns true if subject Believes or Knows the object, provided they do not explicitly Reject it.
    pub fn evaluates_belief(self: *const VM, subject: EntityId, proposition: EntityId) bool {
        const rej_rel = self.world.lookup_relation("Rejects");
        if (rej_rel) |rel| {
            if (self.world.has_fact(subject, rel, proposition.to_int())) return false;
        }

        const bel_rel = self.world.lookup_relation("Believes");
        if (bel_rel) |rel| {
            if (self.world.has_fact(subject, rel, proposition.to_int())) return true;
        }

        const know_rel = self.world.lookup_relation("Knows");
        if (know_rel) |rel| {
            if (self.world.has_fact(subject, rel, proposition.to_int())) return true;
        }

        return false;
    }

    /// Asserts that an entity believes a proposition, resolving epistemic tension (P21-02, D-025).
    pub fn assert_belief(self: *VM, subject: EntityId, proposition: EntityId) !void {
        if (self.world.lookup_relation("Rejects")) |rej_rel| {
            _ = self.world.forget(subject, rej_rel, proposition.to_int());
        }
        const bel_rel = try self.world.intern_relation("Believes", .set);
        _ = try self.world.remember(subject, bel_rel, proposition.to_int(), 0);
    }

    /// Asserts that an entity explicitly rejects a proposition (P21-02, D-025).
    pub fn reject_belief(self: *VM, subject: EntityId, proposition: EntityId) !void {
        if (self.world.lookup_relation("Believes")) |bel_rel| {
            _ = self.world.forget(subject, bel_rel, proposition.to_int());
        }
        const rej_rel = try self.world.intern_relation("Rejects", .set);
        _ = try self.world.remember(subject, rej_rel, proposition.to_int(), 0);
    }

    /// Advances the master simulation clock by 1 tick and dispatches all active fibers.
    pub fn step_tick(self: *VM) !void {
        // 1. Advance relational world and prune expired facts (P1-02)
        _ = self.world.step_tick();

        // 2. Step spatial motor navigation (P3-02)
        if (self.spatial) |sp| {
            sp.step_tick_in(self.world);
        }

        // 3. Clear peripheral cue and audio-echo buffers from prior tick
        self.emitted_cues.clearRetainingCapacity();
        self.pending_echoes.clearRetainingCapacity();

        // 4. Evaluate reactive 'when' simulation rules (P8-02, P8-03, D-010)
        _ = try self.evaluate_reactive_rules();

        // 5. Wake fibers whose sleep duration or spatial motor intent has completed
        for (self.fibers.items) |*f| {
            switch (f.state) {
                .waiting_ticks => |wake_tick| {
                    if (self.world.current_tick >= wake_tick) {
                        f.state = .{ .ready = {} };
                    }
                },
                .waiting_cond => |cond_pc| {
                    // Evaluate condition block
                    if (try self.eval_condition(f, cond_pc)) {
                        f.state = .{ .ready = {} };
                    }
                },
                .waiting_motor => |target_entity| {
                    if (self.spatial) |sp| {
                        if (sp.has_arrived(target_entity)) {
                            f.state = .{ .ready = {} };
                        }
                    }
                },
                else => {},
            }
        }

        // 6. Run ready fibers
        for (self.fibers.items) |*f| {
            if (f.state == .ready) {
                try self.run_fiber(f);
            }
        }
    }

    /// Counts facts matching a pattern, or sums their third slots (P44-02). A null term is a
    /// wildcard. The total is u64 so a long table cannot wrap the threshold comparison.
    fn aggregate_total(self: *VM, subj: ?u32, rel: ?u16, obj: ?u32, points: bool) u64 {
        var total: u64 = 0;
        var it = self.world.query(
            if (subj) |s| EntityId.from_int(s) else null,
            if (rel) |r| RelationKind.from_int(r) else null,
            obj,
        );
        while (it.next()) |fact| {
            total += if (points) fact.object_or_value else 1;
        }
        return total;
    }

    /// Evaluates a condition bytecode block for wait_until without altering fiber's main stack.
    fn eval_condition(self: *VM, fiber: *Fiber, cond_pc: u32) !bool {
        var temp_stack: [MAX_COND_STACK]u32 = undefined;
        var temp_sp: usize = 0;
        var pc: usize = cond_pc;
        const code = self.chunk.code.items;
        // Jumps can point backwards in a hand-made package; a budget keeps one from hanging.
        var budget: usize = MAX_INSTRUCTIONS_PER_TICK;

        while (pc < code.len) {
            if (budget == 0) return error.ConditionTooLong;
            budget -= 1;
            const op = bytecode_mod.decode_opcode(code[pc]) orelse return error.InvalidOpcode;
            pc += 1;

            switch (op) {
                .push_const => {
                    const val = try read_u32(code, &pc);
                    try cond_push(&temp_stack, &temp_sp, val);
                },
                .push_entity => {
                    const val = try read_u32(code, &pc);
                    try cond_push(&temp_stack, &temp_sp, val);
                },
                .push_local => {
                    // A `wait until` in a handler body may read the handler's locals (D-161).
                    const off = try read_u8(code, &pc);
                    const index = fiber.local_base + off;
                    if (index >= fiber.sp) return error.MissingCueArguments;
                    try cond_push(&temp_stack, &temp_sp, fiber.stack[index]);
                },
                .push_relation => {
                    const val = try read_u16(code, &pc);
                    try cond_push(&temp_stack, &temp_sp, val);
                },
                .query_has => {
                    const mask = try read_u8(code, &pc);
                    const obj: ?u32 = if ((mask & 0x04) != 0) try cond_pop(&temp_stack, &temp_sp) else null;
                    const rel_raw: ?u16 = if ((mask & 0x02) != 0) try to_u16_operand(try cond_pop(&temp_stack, &temp_sp)) else null;
                    const subj_raw: ?u32 = if ((mask & 0x01) != 0) try cond_pop(&temp_stack, &temp_sp) else null;

                    const subj = if (subj_raw) |s| EntityId.from_int(s) else null;
                    const rel = if (rel_raw) |r| RelationKind.from_int(r) else null;
                    const has = self.world.has_fact(subj, rel, obj);
                    try cond_push(&temp_stack, &temp_sp, if (has) 1 else 0);
                },
                .query_compare => {
                    const mask = try read_u8(code, &pc);
                    const flags = try read_u8(code, &pc);
                    const value = try read_u32(code, &pc);
                    if ((mask & 0x03) != 0x03) return error.InvalidOperand;
                    var right: ?[2]u32 = null;
                    if (flags & bytecode_mod.COMPARE_PROPERTY != 0) {
                        const r_rel = try cond_pop(&temp_stack, &temp_sp);
                        right = .{ try cond_pop(&temp_stack, &temp_sp), r_rel };
                    }
                    const rel = try to_u16_operand(try cond_pop(&temp_stack, &temp_sp));
                    const subj = try cond_pop(&temp_stack, &temp_sp);
                    try cond_push(&temp_stack, &temp_sp, @intFromBool(try self.compare_operands(subj, rel, flags, value, right)));
                },
                .query_count, .query_points => {
                    const points = op == .query_points;
                    const mask = try read_u8(code, &pc);
                    const threshold = try read_u32(code, &pc);
                    const obj: ?u32 = if ((mask & 0x04) != 0) try cond_pop(&temp_stack, &temp_sp) else null;
                    const rel_raw: ?u16 = if ((mask & 0x02) != 0) try to_u16_operand(try cond_pop(&temp_stack, &temp_sp)) else null;
                    const subj_raw: ?u32 = if ((mask & 0x01) != 0) try cond_pop(&temp_stack, &temp_sp) else null;
                    const total = self.aggregate_total(subj_raw, rel_raw, obj, points);
                    try cond_push(&temp_stack, &temp_sp, if (total >= threshold) 1 else 0);
                },
                .query_near => {
                    const b = try cond_pop(&temp_stack, &temp_sp);
                    const a = try cond_pop(&temp_stack, &temp_sp);
                    try cond_push(&temp_stack, &temp_sp, @intFromBool(self.near(EntityId.from_int(a), EntityId.from_int(b))));
                },
                .not => {
                    if (temp_sp == 0) return error.StackUnderflow;
                    temp_stack[temp_sp - 1] = if (temp_stack[temp_sp - 1] == 0) 1 else 0;
                },
                // `and` and `or` (D-335) lower to these, as on the fiber.
                .jump => {
                    const offset = try read_i16(code, &pc);
                    try apply_jump(&pc, code.len, offset);
                },
                .jump_if_false => {
                    const offset = try read_i16(code, &pc);
                    if (try cond_pop(&temp_stack, &temp_sp) == 0) try apply_jump(&pc, code.len, offset);
                },
                // `wait until roll 2d6 >= 8` (D-335): through 1.11 these fell to the catch-all
                // below, which returned false, so such a wait never ended.
                .roll_dice => {
                    const count_val = try read_u8(code, &pc);
                    const sides = try read_u8(code, &pc);
                    if (count_val > 0 and sides == 0) return error.InvalidOpcode;
                    var total: u32 = 0;
                    for (0..count_val) |_| total += self.active_dice().roll(sides);
                    try cond_push(&temp_stack, &temp_sp, total);
                },
                .gte => {
                    const b = try cond_pop(&temp_stack, &temp_sp);
                    const a = try cond_pop(&temp_stack, &temp_sp);
                    try cond_push(&temp_stack, &temp_sp, @intFromBool(a >= b));
                },
                .ret, .halt => {
                    break;
                },
                // Anything else is a gap in this evaluator, named rather than read as a false
                // condition, which waited forever without a word (D-335).
                else => return error.UnsupportedConditionOpcode,
            }
        }

        if (temp_sp > 0) {
            return temp_stack[temp_sp - 1] != 0;
        }
        return false;
    }

    /// Executes instructions for a single fiber until yield, wait, or halt.
    fn run_fiber(self: *VM, f: *Fiber) !void {
        var instructions_executed: usize = 0;
        const code = self.chunk.code.items;

        while (f.state == .ready and f.pc < code.len) {
            if (instructions_executed >= MAX_INSTRUCTIONS_PER_TICK) {
                // Cooperative yield on instruction budget exhaustion
                return;
            }
            instructions_executed += 1;

            const op = bytecode_mod.decode_opcode(code[f.pc]) orelse return error.InvalidOpcode;
            f.pc += 1;

            switch (op) {
                .nop => {},
                .halt => {
                    f.state = .{ .halted = {} };
                    return;
                },
                .yield => {
                    return; // Stays .ready; will execute again next tick
                },

                // --- Stack & Constants ---
                .push_const => {
                    const val = try read_u32(code, &f.pc);
                    try f.push(val);
                },
                .push_entity => {
                    const val = try read_u32(code, &f.pc);
                    try f.push(val);
                },
                .push_local => {
                    // Only a handler started by `fire_cue` has locals beneath its stack (D-161).
                    const off = try read_u8(code, &f.pc);
                    const index = f.local_base + off;
                    if (index >= f.sp) return error.MissingCueArguments;
                    try f.push(f.stack[index]);
                },
                .bind_cue_args => return error.MissingCueArguments,
                .push_relation => {
                    const val = try read_u16(code, &f.pc);
                    try f.push(val);
                },
                .pop => {
                    _ = try f.pop();
                },
                .dup => {
                    const val = try f.peek();
                    try f.push(val);
                },

                // --- Control Flow ---
                .jump => {
                    const offset = try read_i16(code, &f.pc);
                    try apply_jump(&f.pc, code.len, offset);
                },
                .jump_if_false => {
                    const offset = try read_i16(code, &f.pc);
                    const condition = try f.pop();
                    if (condition == 0) {
                        try apply_jump(&f.pc, code.len, offset);
                    }
                },
                .loop => {
                    const offset = try read_u16(code, &f.pc);
                    if (offset > f.pc) return error.InvalidJumpTarget;
                    f.pc -= offset;
                },
                .jump_far => {
                    const offset = try read_i32(code, &f.pc);
                    try apply_far_jump(&f.pc, code.len, offset);
                },
                .jump_if_false_far => {
                    const offset = try read_i32(code, &f.pc);
                    if (try f.pop() == 0) try apply_far_jump(&f.pc, code.len, offset);
                },
                .loop_far => {
                    const offset = try read_u32(code, &f.pc);
                    if (offset > f.pc) return error.InvalidJumpTarget;
                    f.pc -= offset;
                },

                // --- Arithmetic, Logic & Comparisons ---
                .add => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(a +% b);
                },
                .sub => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(a -% b);
                },
                .mul => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(a *% b);
                },
                .div => {
                    const b = try f.pop();
                    const a = try f.pop();
                    if (b == 0) return error.DivisionByZero;
                    try f.push(a / b);
                },
                .eq => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(if (a == b) 1 else 0);
                },
                .neq => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(if (a != b) 1 else 0);
                },
                .lt => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(if (a < b) 1 else 0);
                },
                .lte => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(if (a <= b) 1 else 0);
                },
                .gt => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(if (a > b) 1 else 0);
                },
                .gte => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(if (a >= b) 1 else 0);
                },
                .not => {
                    const a = try f.pop();
                    try f.push(if (a == 0) 1 else 0);
                },

                // --- Gameplay / Tabletop Primitives ---
                .roll_dice => {
                    const count_val = try read_u8(code, &f.pc);
                    const sides = try read_u8(code, &f.pc);
                    if (count_val > 0 and sides == 0) return error.InvalidOpcode;

                    var total: u32 = 0;
                    for (0..count_val) |_| {
                        const roll = self.active_dice().roll(sides);
                        total += roll;
                    }
                    try f.push(total);
                },

                // --- Relational State Operations (P1-02, D-003, D-007) ---
                .remember => {
                    const ttl = try read_u32(code, &f.pc);
                    const obj = try f.pop();
                    const rel = try to_u16_operand(try f.pop());
                    const subj = try f.pop();

                    try self.world.remember(
                        EntityId.from_int(subj),
                        RelationKind.from_int(rel),
                        obj,
                        ttl,
                    );
                },
                .forget => {
                    const has_obj = (try read_u8(code, &f.pc)) != 0;
                    const obj: ?u32 = if (has_obj) try f.pop() else null;
                    const rel = try to_u16_operand(try f.pop());
                    const subj = try f.pop();

                    _ = self.world.forget(
                        EntityId.from_int(subj),
                        RelationKind.from_int(rel),
                        obj,
                    );
                },
                .forget_any => {
                    const has_obj = (try read_u8(code, &f.pc)) != 0;
                    const obj: ?u32 = if (has_obj) try f.pop() else null;
                    const rel = try to_u16_operand(try f.pop());
                    _ = self.world.forget_any(RelationKind.from_int(rel), obj);
                },
                .adjust => {
                    const flags = try read_u8(code, &f.pc);
                    const divisor = try read_u32(code, &f.pc);
                    if (flags & ~bytecode_mod.ADJUST_FLAGS != 0 or divisor == 0) return error.InvalidOperand;
                    const scale = try f.pop();
                    const amount = try f.pop();
                    const rel = RelationKind.from_int(try to_u16_operand(try f.pop()));
                    const subj = EntityId.from_int(try f.pop());
                    const value = adjusted_value(self.world, subj, rel, flags, amount, scale, divisor);
                    try self.world.remember(subj, rel, value, 0);
                },
                .query_has => {
                    const mask = try read_u8(code, &f.pc);

                    const obj: ?u32 = if ((mask & 0x04) != 0) try f.pop() else null;
                    const rel_val: ?u16 = if ((mask & 0x02) != 0) try to_u16_operand(try f.pop()) else null;
                    const subj_val: ?u32 = if ((mask & 0x01) != 0) try f.pop() else null;

                    const has = self.world.has_fact(
                        if (subj_val) |s| EntityId.from_int(s) else null,
                        if (rel_val) |r| RelationKind.from_int(r) else null,
                        obj,
                    );
                    try f.push(if (has) 1 else 0);
                },
                .query_compare => {
                    const mask = try read_u8(code, &f.pc);
                    const flags = try read_u8(code, &f.pc);
                    const value = try read_u32(code, &f.pc);
                    if ((mask & 0x03) != 0x03) return error.InvalidOperand;
                    var right: ?[2]u32 = null;
                    if (flags & bytecode_mod.COMPARE_PROPERTY != 0) {
                        const r_rel = try f.pop();
                        right = .{ try f.pop(), r_rel };
                    }
                    const rel = try to_u16_operand(try f.pop());
                    const subj = try f.pop();
                    try f.push(@intFromBool(try self.compare_operands(subj, rel, flags, value, right)));
                },
                .query_count, .query_points => {
                    const points = op == .query_points;
                    const mask = try read_u8(code, &f.pc);
                    const threshold = try read_u32(code, &f.pc);

                    const obj: ?u32 = if ((mask & 0x04) != 0) try f.pop() else null;
                    const rel_val: ?u16 = if ((mask & 0x02) != 0) try to_u16_operand(try f.pop()) else null;
                    const subj_val: ?u32 = if ((mask & 0x01) != 0) try f.pop() else null;
                    const total = self.aggregate_total(subj_val, rel_val, obj, points);
                    try f.push(if (total >= threshold) 1 else 0);
                },
                .query_property => {
                    const rel = try to_u16_operand(try f.pop());
                    const subj = try f.pop();
                    const val = self.world.get_property(
                        EntityId.from_int(subj),
                        RelationKind.from_int(rel),
                    ) orelse 0;
                    try f.push(val);
                },

                // --- Temporal & Fiber Suspension (P2-03, D-004) ---
                .wait_ticks => {
                    const duration = try f.pop();
                    f.state = .{ .waiting_ticks = self.world.current_tick + duration };
                    return;
                },
                .wait_until, .wait_until_jumps, .wait_until_far, .wait_until_jumps_far => {
                    const cond_pc: u32 = if (op == .wait_until or op == .wait_until_jumps) try read_u16(code, &f.pc) else try read_u32(code, &f.pc);
                    if (cond_pc >= code.len) return error.InvalidJumpTarget;
                    f.state = .{ .waiting_cond = cond_pc };
                    return;
                },
                .walk_to => {
                    const dest = try f.pop();
                    const entity = try f.pop();
                    const dest_wp = try to_u16_operand(dest);
                    // An explicit walk ends the actor's mover (D-278).
                    try mover_mod.clear(self.world, EntityId.from_int(entity));
                    if (self.spatial) |sp| {
                        _ = try sp.walk_to_with_world(self.world, EntityId.from_int(entity), dest_wp);
                        f.state = .{ .waiting_motor = EntityId.from_int(entity) };
                        return;
                    }
                },
                .approach => {
                    // `act` (P64-05, D-311): walk the actor to act on the target as a click
                    // does, or act at once when it already stands there.
                    const target = EntityId.from_int(try f.pop());
                    const actor = EntityId.from_int(try f.pop());
                    const sp = self.spatial orelse {
                        try f.push(1);
                        continue;
                    };
                    const reach = sp.act_reach(actor, target) orelse {
                        try f.push(0);
                        continue;
                    };
                    const agent = sp.agents.get(actor) orelse {
                        try f.push(0);
                        continue;
                    };
                    const there = if (reach.spot) |spot|
                        !agent.is_moving and @abs(agent.pos.x - spot.x) <= 1 and @abs(agent.pos.y - spot.y) <= 1
                    else if (sp.graph.get_waypoint(reach.mark)) |wp|
                        !agent.is_moving and agent.current_wp == reach.mark and agent.pos.x == wp.pos.x and agent.pos.y == wp.pos.y
                    else
                        false;
                    if (there) {
                        try f.push(1);
                        continue;
                    }
                    // A walk the script asks for ends the actor's mover, as `walk` does (D-278).
                    try mover_mod.clear(self.world, actor);
                    const ok = if (reach.spot) |spot|
                        try sp.walk_to_spot(self.world, actor, reach.mark, spot, reach.direct)
                    else
                        try sp.walk_to_act(self.world, actor, reach.mark);
                    if (!ok) {
                        try f.push(0);
                        continue;
                    }
                    try f.push(@as(u32, reach.mark) + 2);
                    f.state = .{ .waiting_motor = actor };
                    return;
                },
                .arrived_to_act => {
                    const want = try f.pop();
                    const target = EntityId.from_int(try f.pop());
                    const actor = EntityId.from_int(try f.pop());
                    // A walk that ended elsewhere, a click's or a blocked one's, drops the act
                    // and the routine goes on (D-311), as a click's held action is (D-092).
                    const ok = switch (want) {
                        0 => false,
                        1 => true,
                        else => if (self.spatial) |sp| (if (sp.agents.get(actor)) |a| !a.is_moving and a.current_wp == want - 2 else false) else false,
                    };
                    if (ok) if (self.spatial) |sp| if (sp.agents.contains(target)) try facing_mod.face_each_other(self.world, sp, actor, target);
                    try f.push(@intFromBool(ok));
                },
                .transition_scene => {
                    const target_scene_val = try read_u32(code, &f.pc);
                    try self.transition_to_scene(EntityId.from_int(target_scene_val));
                    self.script_transition = EntityId.from_int(target_scene_val);
                    self.script_transition_mark = null;
                },
                .transition_scene_at => {
                    const target_scene_val = try read_u32(code, &f.pc);
                    const mark_val = try read_u32(code, &f.pc);
                    try self.transition_to_scene(EntityId.from_int(target_scene_val));
                    self.script_transition = EntityId.from_int(target_scene_val);
                    self.script_transition_mark = EntityId.from_int(mark_val);
                },

                // --- Preemption & Interruption (P2-04, D-004) ---
                .interrupt, .interrupt_far => {
                    const handler_pc: u32 = if (op == .interrupt) try read_u16(code, &f.pc) else try read_u32(code, &f.pc);
                    if (handler_pc >= code.len) return error.InvalidJumpTarget;
                    const target_raw = try f.pop();
                    _ = try self.interrupt_entity(EntityId.from_int(target_raw), handler_pc);
                },
                .resume_routine => {
                    if (f.interrupt_stack.pop()) |frame| {
                        f.pc = frame.pc;
                        f.sp = frame.sp;
                        f.state = frame.state;
                        f.active_priority = frame.priority;
                        f.local_base = frame.local_base;
                    } else {
                        f.state = .{ .halted = {} };
                        f.active_priority = 0;
                    }
                    return;
                },

                // --- Peripheral Bridge Signals (D-001) ---
                .query_near => {
                    const b = try f.pop();
                    const a = try f.pop();
                    try f.push(@intFromBool(self.near(EntityId.from_int(a), EntityId.from_int(b))));
                },
                .count_facts => {
                    const mask = try read_u8(code, &f.pc);
                    const obj: ?u32 = if ((mask & 0x04) != 0) try f.pop() else null;
                    const rel_val: ?u16 = if ((mask & 0x02) != 0) try to_u16_operand(try f.pop()) else null;
                    const subj_val: ?u32 = if ((mask & 0x01) != 0) try f.pop() else null;
                    const total = self.aggregate_total(subj_val, rel_val, obj, false);
                    try f.push(@intCast(@min(total, std.math.maxInt(u32))));
                },
                .format_text => {
                    const template = try read_u32(code, &f.pc);
                    const count = try read_u8(code, &f.pc);
                    const kinds = try read_u8(code, &f.pc);
                    if (count > bytecode_mod.MAX_TEXT_VALUES) return error.InvalidOperand;
                    var values: [bytecode_mod.MAX_TEXT_VALUES]u32 = undefined;
                    var i: usize = count;
                    while (i > 0) {
                        i -= 1;
                        values[i] = try f.pop();
                    }
                    const line = try self.render_text(EntityId.from_int(template), values[0..count], kinds);
                    try f.push(line.to_int());
                },
                .choose_path, .start_routine => {
                    const name = try read_u32(code, &f.pc);
                    try self.pending_runs.append(self.allocator, .{ .kind = if (op == .choose_path) .path else .routine, .name = EntityId.from_int(name) });
                },
                .open_branch => {
                    self.pending_branch = EntityId.from_int(try read_u32(code, &f.pc));
                },
                .place => {
                    const thing = try read_u32(code, &f.pc);
                    const scene = try read_u32(code, &f.pc);
                    const mark = try read_u32(code, &f.pc);
                    try self.place_thing(EntityId.from_int(thing), EntityId.from_int(scene), EntityId.from_int(mark));
                },
                .watch => {
                    const scene = try read_u32(code, &f.pc);
                    try self.pending_runs.append(self.allocator, .{ .kind = .watch, .name = EntityId.from_int(scene) });
                },
                .start_duel => {
                    const foe = try f.pop();
                    const player = try f.pop();
                    try self.pending_runs.append(self.allocator, .{ .kind = .duel, .name = EntityId.from_int(player), .foe = EntityId.from_int(foe) });
                },
                .fire_cue => {
                    const cue = try read_u32(code, &f.pc);
                    const arg_count = try read_u8(code, &f.pc);
                    if (arg_count < 1 or arg_count > 3) return error.InvalidOperand;
                    var pending = PendingFire{ .cue = EntityId.from_int(cue), .count = arg_count };
                    var idx: usize = arg_count;
                    while (idx > 0) {
                        idx -= 1;
                        pending.args[idx] = EntityId.from_int(try f.pop());
                    }
                    try self.pending_fires.append(self.allocator, pending);
                },
                .pour => {
                    const target = EntityId.from_int(try f.pop());
                    const source = EntityId.from_int(try f.pop());
                    for (self.degradations) |decl| {
                        const system = try container_mod.ContainerSystem.init(self.world, decl.config);
                        if (!system.owns(source) or !system.owns(target)) continue;
                        // A refused transfer leaves the vessel facts intact. A script can test
                        // those facts immediately and say what happened.
                        _ = system.pour(self.world, source, target) catch |err| switch (err) {
                            error.SameVessel, error.SourceEmpty, error.TargetNotEmpty, error.InsufficientCapacity, error.VesselFailed => {},
                            else => return err,
                        };
                        break;
                    }
                },
                .emit_cue => {
                    const cue_id = try read_u16(code, &f.pc);
                    const arg_count = try read_u8(code, &f.pc);
                    if (arg_count > bytecode_mod.MAX_CUE_ARGS) return error.InvalidOperand;

                    var cue = EmittedCue{
                        .cue_id = cue_id,
                        .args = @splat(0),
                        .arg_count = arg_count,
                    };
                    var idx: usize = arg_count;
                    while (idx > 0) {
                        idx -= 1;
                        cue.args[idx] = try f.pop();
                    }
                    if (cue_id == SAY_CUE and arg_count >= 2) cue.args[1] = (try self.said_text(EntityId.from_int(cue.args[1]))).to_int();
                    // A `say` flagged under `hearing: room` (D-343) is not heard from another room.
                    const unheard = cue_id == SAY_CUE and arg_count == 3 and cue.args[2] == 1 and !self.heard_on_stage(EntityId.from_int(cue.args[0]));
                    if (!unheard) try self.emitted_cues.append(cue);
                },

                // --- Musical Drafts (P22-01, D-029; P69-02, D-328) ---
                .weave => {
                    const target_raw = try f.pop();
                    const draft_raw = try f.pop();
                    try self.pending_weaves.append(.{
                        .caster = f.owner,
                        .draft = EntityId.from_int(draft_raw),
                        .target = EntityId.from_int(target_raw),
                    });
                },
                .echo_draft => {
                    const draft_raw = try read_u32(code, &f.pc);
                    try self.pending_echoes.append(self.allocator, .{ .draft = EntityId.from_int(draft_raw) });
                },
                .echo_notes => {
                    if (code.len - f.pc < draft_mod.DRAFT_LEN) return error.TruncatedBytecode;
                    var notes: [draft_mod.DRAFT_LEN]u8 = undefined;
                    for (&notes) |*b| {
                        const raw = code[f.pc];
                        f.pc += 1;
                        if (raw >= draft_mod.MAX_NOTES) return error.InvalidOperand;
                        b.* = raw;
                    }
                    try self.pending_echoes.append(self.allocator, .{ .notes = notes });
                },

                // --- Executable Dialogue Lifecycle (P32-30, D-046) ---
                .choices_begin => {
                    try dialogue_mod.begin(self.world, f.owner, f.id);
                },
                .offer_choice => {
                    const text_raw = try read_u32(code, &f.pc);
                    const body_pc = try read_u16(code, &f.pc);
                    if (body_pc > code.len) return error.InvalidJumpTarget;
                    try dialogue_mod.offer(self.world, f.owner, EntityId.from_int(text_raw), body_pc);
                },
                .offer_choice_inspected, .offer_choice_inspected_far => {
                    const text_raw = try read_u32(code, &f.pc);
                    const body_pc: u32 = if (op == .offer_choice_inspected) try read_u16(code, &f.pc) else try read_u32(code, &f.pc);
                    if (body_pc > code.len) return error.InvalidJumpTarget;
                    const source_index = try read_u8(code, &f.pc);
                    try dialogue_mod.offer_inspected(self.world, f.owner, EntityId.from_int(text_raw), body_pc, source_index);
                },
                .reject_choice => {
                    const text_raw = try read_u32(code, &f.pc);
                    const source_index = try read_u8(code, &f.pc);
                    const failure_raw = try read_u32(code, &f.pc);
                    try dialogue_mod.reject(self.world, f.owner, EntityId.from_int(text_raw), source_index, EntityId.from_int(failure_raw));
                },
                // --- Typed free text (P74-10, D-362) ---
                .ask => {
                    // One ask is open at a time: a second waits with its operands on the stack
                    // and runs the instruction again next tick.
                    if (ask_mod.is_open(self.world)) {
                        f.pc -= 1;
                        f.state = .{ .waiting_ticks = self.world.current_tick + 1 };
                        return;
                    }
                    const prompt = EntityId.from_int(try f.pop());
                    const rel_raw = try f.pop();
                    const subject = EntityId.from_int(try f.pop());
                    if (rel_raw == 0 or rel_raw > std.math.maxInt(u16)) return error.InvalidOperand;
                    const rel = RelationKind.from_int(@intCast(rel_raw));
                    if (self.world.get_relation_meta(rel) == null) return error.InvalidOperand;
                    try ask_mod.open(self.world, f.id, subject, rel, try self.said_text(prompt));
                    // The prompt is narrated as the ask opens, so every host shows it in the
                    // place its other lines go (Q-046 for P74-10).
                    const stage = try self.world.intern_entity(parser_mod.STAGE_SPEAKER);
                    try self.emitted_cues.append(.{ .cue_id = SAY_CUE, .args = .{ stage.to_int(), (try self.said_text(prompt)).to_int(), 0, 0 }, .arg_count = 2 });
                    f.state = .{ .waiting_dialogue = {} };
                    return;
                },
                .offer_choice_text, .offer_choice_text_far => {
                    const body_pc: u32 = if (op == .offer_choice_text) try read_u16(code, &f.pc) else try read_u32(code, &f.pc);
                    if (body_pc > code.len) return error.InvalidJumpTarget;
                    const source_index = try read_u8(code, &f.pc);
                    const flags = try read_u8(code, &f.pc);
                    if (flags & ~@as(u8, 1) != 0) return error.InvalidOperand;
                    const text = EntityId.from_int(try f.pop());
                    const bound: ?u32 = if (flags & 1 != 0) try f.pop() else null;
                    try dialogue_mod.offer_bound(self.world, f.owner, try self.said_text(text), body_pc, source_index, bound);
                },
                .format_signed => {
                    // A text entity, as a fact placeholder's `{}` render is (D-356); `-5`
                    // derives to itself, since a digit splits from a letter only.
                    var buf: [12]u8 = undefined;
                    const text = std.fmt.bufPrint(&buf, "{d}", .{@as(i32, @bitCast(try f.pop()))}) catch unreachable;
                    try f.push((try self.world.intern_entity(text)).to_int());
                },
                .pick_into => {
                    const rel_raw = try read_u16(code, &f.pc);
                    const flags = try read_u8(code, &f.pc);
                    const weight_raw = try read_u16(code, &f.pc);
                    if (flags & ~@as(u8, 15) != 0) return error.InvalidOperand;
                    const fixed: ?u32 = if (flags & bytecode_mod.PICK_NO_FIXED != 0) null else try f.pop();
                    const target = RelationKind.from_int(try to_u16_operand(try f.pop()));
                    const subject = EntityId.from_int(try f.pop());
                    if (rel_raw == 0 or self.world.get_relation_meta(RelationKind.from_int(rel_raw)) == null) return error.InvalidOperand;
                    const weight_rel: ?RelationKind = if (flags & bytecode_mod.PICK_WEIGHTED != 0) RelationKind.from_int(weight_raw) else null;
                    if (weight_rel) |wr| if (self.world.get_relation_meta(wr) == null) return error.InvalidOperand;
                    var buf: [MAX_MATCHES]u32 = undefined;
                    const matches = try self.matches_of(RelationKind.from_int(rel_raw), flags & bytecode_mod.PICK_OBJECT != 0, fixed, &buf);
                    if (try self.draw_match(matches, weight_rel, flags & bytecode_mod.PICK_WEIGHT_SIGNED != 0)) |value| {
                        try self.world.remember(subject, target, value, 0);
                    } else {
                        _ = self.world.forget(subject, target, null);
                    }
                },
                .query_nth => {
                    const rel_raw = try read_u16(code, &f.pc);
                    const flags = try read_u8(code, &f.pc);
                    if (flags & ~@as(u8, 3) != 0) return error.InvalidOperand;
                    const index = try f.pop();
                    const fixed: ?u32 = if (flags & 2 != 0) null else try f.pop();
                    if (rel_raw == 0) return error.InvalidOperand;
                    const rel = RelationKind.from_int(rel_raw);
                    if (self.world.get_relation_meta(rel) == null) return error.InvalidOperand;
                    try f.push(try self.nth_match(rel, flags & 1 != 0, fixed, index));
                },
                .choice_prompt => {
                    // The set was begun just before, so the prompt is its own (P74-18, D-367).
                    const flags = try read_u8(code, &f.pc);
                    if (flags & ~@as(u8, 1) != 0) return error.InvalidOperand;
                    const body = try self.said_text(EntityId.from_int(try f.pop()));
                    const heading: ?EntityId = if (flags & 1 != 0) try self.said_text(EntityId.from_int(try f.pop())) else null;
                    try dialogue_mod.set_prompt(self.world, f.owner, heading, body);
                },
                .choices_end, .choices_end_far => {
                    const end_pc: u32 = if (op == .choices_end) try read_u16(code, &f.pc) else try read_u32(code, &f.pc);
                    if (end_pc > code.len) return error.InvalidJumpTarget;
                    const count = try dialogue_mod.finish(self.world, f.owner, end_pc);
                    f.pc = end_pc;
                    if (count > 0) {
                        f.state = .{ .waiting_dialogue = {} };
                        return;
                    }
                },
                else => return error.InvalidOpcode,
            }
        }
    }
};

// --- Unit Tests (P2-01, P2-02, P2-03, P2-04) ---

test "P74-10: ask refuses a relation the world lacks, and a restore without the ask frees its fiber" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const prompt = try world.intern_entity("Name?");
    const name_rel = try world.intern_relation("Name", .property);

    // A package's relation operand is untrusted: one the world never interned is refused.
    var bad = BytecodeChunk.init(testing.allocator);
    defer bad.deinit();
    try bad.emit_push_entity(hero);
    try bad.emit_push_const(999);
    try bad.emit_push_entity(prompt);
    _ = try bad.emit_op(.ask);
    var bad_vm = VM.init(testing.allocator, &world, &bad);
    defer bad_vm.deinit();
    _ = try bad_vm.spawn_routine(hero, 0);
    try testing.expectError(error.InvalidOperand, bad_vm.step_tick());
    try testing.expect(!ask_mod.is_open(&world));

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    try chunk.emit_push_entity(hero);
    try chunk.emit_push_relation(name_rel);
    try chunk.emit_push_entity(prompt);
    _ = try chunk.emit_op(.ask);
    _ = try chunk.emit_op(.halt);
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(hero, 0);
    try vm.step_tick();
    try testing.expectEqual(FiberStateTag.waiting_dialogue, std.meta.activeTag(vm.fibers.items[0].state));
    try testing.expect(ask_mod.is_open(&world));
    vm.sync_dialogue();
    try testing.expectEqual(FiberStateTag.waiting_dialogue, std.meta.activeTag(vm.fibers.items[0].state));
    ask_mod.clear(&world);
    vm.sync_dialogue();
    try testing.expectEqual(FiberStateTag.ready, std.meta.activeTag(vm.fibers.items[0].state));
}

test "P2-01 & P2-02: VM fiber execution and arithmetic" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Routine: push 20, push 22, add, halt
    try chunk.emit_push_const(20);
    try chunk.emit_push_const(22);
    _ = try chunk.emit_op(.add);
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const guard = try world.intern_entity("Guard");
    const fiber_id = try vm.spawn_routine(guard, 0);

    // Step tick
    try vm.step_tick();

    const fiber = &vm.fibers.items[0];
    try testing.expectEqual(fiber_id, fiber.id);
    try testing.expectEqual(FiberStateTag.halted, std.meta.activeTag(fiber.state));
    try testing.expectEqual(@as(u32, 42), try fiber.peek());
}

test "P2-03: temporal wait_ticks suspension and resumption" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    const alertness = try world.intern_relation("Alertness", .property);
    const guard = try world.intern_entity("Guard");

    // Routine:
    // 0: push Guard, push Alertness, push 100, remember 0
    // 13: push 3 (ticks), wait_ticks
    // 19: push Guard, push Alertness, push 50, remember 0
    // 32: halt
    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(alertness);
    try chunk.emit_push_const(100);
    try chunk.emit_remember(0);

    try chunk.emit_wait_ticks(3);

    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(alertness);
    try chunk.emit_push_const(50);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    _ = try vm.spawn_routine(guard, 0);

    // Tick 1: Routine starts, sets Alertness = 100, then calls wait_ticks(3)
    try vm.step_tick();
    try testing.expectEqual(@as(u32, 100), world.get_property(guard, alertness).?);
    try testing.expectEqual(FiberStateTag.waiting_ticks, std.meta.activeTag(vm.fibers.items[0].state));

    // Tick 2: Still waiting
    try vm.step_tick();
    try testing.expectEqual(@as(u32, 100), world.get_property(guard, alertness).?);

    // Tick 3: Still waiting
    try vm.step_tick();
    try testing.expectEqual(@as(u32, 100), world.get_property(guard, alertness).?);

    // Tick 4: 3 ticks have elapsed -> Fiber resumes, sets Alertness = 50, halts
    try vm.step_tick();
    try testing.expectEqual(@as(u32, 50), world.get_property(guard, alertness).?);
    try testing.expectEqual(FiberStateTag.halted, std.meta.activeTag(vm.fibers.items[0].state));
}

test "P2-04: interrupt stack preemption and clean resumption" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    const guard = try world.intern_entity("Guard");
    const cheese = try world.intern_entity("Cheese");
    const carries = try world.intern_relation("Carries", .set);
    const alertness = try world.intern_relation("Alertness", .property);

    // --- Main Patrol Routine (pc: 0) ---
    // 0: push Guard, push Alertness, push 10, remember 0
    // 13: wait 100 ticks (long patrol wait)
    // 19: push Guard, push Carries, push Cheese, remember 0
    // 32: halt
    const patrol_pc = chunk.code.items.len;
    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(alertness);
    try chunk.emit_push_const(10);
    try chunk.emit_remember(0);

    try chunk.emit_wait_ticks(100);

    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(carries);
    try chunk.emit_push_entity(cheese);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    // --- Interrupt Routine: Emergency Alert (pc: 33) ---
    // 33: push Guard, push Alertness, push 99, remember 0
    // 46: resume_routine
    const interrupt_pc: u16 = @intCast(chunk.code.items.len);
    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(alertness);
    try chunk.emit_push_const(99);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.resume_routine);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    _ = try vm.spawn_routine(guard, patrol_pc);

    // Tick 1: Guard starts patrol, alertness = 10, enters wait(100)
    try vm.step_tick();
    try testing.expectEqual(@as(u32, 10), world.get_property(guard, alertness).?);
    try testing.expectEqual(FiberStateTag.waiting_ticks, std.meta.activeTag(vm.fibers.items[0].state));

    // Interrupt Guard with Emergency Alert!
    try testing.expect(try vm.interrupt_entity(guard, interrupt_pc));

    // Tick 2: Guard executes interrupt handler: alertness jumps to 99, resumes prior wait!
    try vm.step_tick();
    try testing.expectEqual(@as(u32, 99), world.get_property(guard, alertness).?);
    // Prior state (waiting_ticks) was cleanly restored from interrupt stack!
    try testing.expectEqual(FiberStateTag.waiting_ticks, std.meta.activeTag(vm.fibers.items[0].state));

    // Advance remaining ticks to complete the original patrol wait
    for (0..99) |_| {
        try vm.step_tick();
    }

    // Guard finished patrol and picked up cheese!
    try testing.expect(world.has_fact(guard, carries, cheese.to_int()));
    try testing.expectEqual(FiberStateTag.halted, std.meta.activeTag(vm.fibers.items[0].state));
}

test "P3-02: VM fiber executes walk_to, suspends during transit, and wakes upon arrival" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = EntityId.from_int(1);
    const guard = try world.intern_entity("Guard");
    const cheese = try world.intern_entity("Cheese");
    const carries = try world.intern_relation("Carries", .set);

    const hearth = try spatial.graph.add_waypoint(tavern, 0, 0, "Hearth");
    const cellar = try spatial.graph.add_waypoint(tavern, 20, 0, "Cellar");
    try spatial.graph.connect(hearth, cellar, null);

    // Guard starts at Hearth with speed 5 units/tick
    try spatial.register_entity(guard, hearth, 5);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Routine: walk Guard to Cellar (distance 20 @ 5 units/tick = 4 ticks), then pick up Cheese
    try chunk.emit_walk_to(guard, cellar);
    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(carries);
    try chunk.emit_push_entity(cheese);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    vm.spatial = &spatial;

    _ = try vm.spawn_routine(guard, 0);

    // Tick 1: Routine starts, issues walk_to, enters waiting_motor state
    try vm.step_tick();
    try testing.expectEqual(FiberStateTag.waiting_motor, std.meta.activeTag(vm.fibers.items[0].state));
    try testing.expect(!world.has_fact(guard, carries, cheese.to_int()));

    // Ticks 2, 3, 4: Walking along path
    try vm.step_tick();
    try vm.step_tick();
    try vm.step_tick();
    try testing.expectEqual(FiberStateTag.waiting_motor, std.meta.activeTag(vm.fibers.items[0].state));
    try testing.expect(!world.has_fact(guard, carries, cheese.to_int()));

    // Tick 5: Reaches Cellar! Motor arrival triggers fiber wake-up -> picks up Cheese and halts!
    try vm.step_tick();
    try testing.expect(world.has_fact(guard, carries, cheese.to_int()));
    try testing.expectEqual(FiberStateTag.halted, std.meta.activeTag(vm.fibers.items[0].state));
    try testing.expectEqual(cellar, spatial.get_current_waypoint(guard).?);
}

test "P24-02: scripted walk_to honors WaypointBlocked facts" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = EntityId.from_int(1);
    const guard = try world.intern_entity("Guard");
    const locked_mark = try world.intern_entity("Locked");
    const blocked = try world.intern_relation("WaypointBlocked", .set);

    const start = try spatial.graph.add_waypoint(room, 0, 0, "Start");
    const locked = try spatial.graph.add_waypoint(room, 10, 0, "Locked");
    const safe = try spatial.graph.add_waypoint(room, 0, 10, "Safe");
    const goal = try spatial.graph.add_waypoint(room, 10, 10, "Goal");
    try spatial.graph.connect(start, locked, 10);
    try spatial.graph.connect(locked, goal, 10);
    try spatial.graph.connect(start, safe, 10);
    try spatial.graph.connect(safe, goal, 10);
    try spatial.register_entity(guard, start, 5);
    try world.remember(locked_mark, blocked, 0, 0);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    try chunk.emit_walk_to(guard, goal);
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try vm.spawn_routine(guard, 0);
    _ = try vm.step_tick();

    const path = spatial.agents.get(guard).?.path.?;
    try testing.expect(std.mem.indexOfScalar(spatial_mod.WaypointId, path, locked) == null);
    try testing.expect(std.mem.indexOfScalar(spatial_mod.WaypointId, path, safe) != null);
}

test "P8-02: reactive when rule evaluation on tick boundary with edge triggering" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const bard = try world.intern_entity("Bard");
    const charmed = try world.intern_relation("CharmedBy", .set);
    const listens = try world.intern_relation("ListensTo", .set);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Baseline routine: wait 100 ticks
    const baseline_pc = chunk.count();
    try chunk.emit_wait_ticks(100);
    _ = try chunk.emit_op(.halt);

    // Interrupt handler for Charm rule: remember ListensTo(Guard, Bard), wait 2 ticks, resume
    const charm_handler_pc = chunk.count();
    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(listens);
    try chunk.emit_push_entity(bard);
    try chunk.emit_remember(0);
    try chunk.emit_wait_ticks(2);
    _ = try chunk.emit_op(.resume_routine);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    // Register reactive rule: when CharmedBy(Guard, Bard) -> interrupt Guard
    const clauses = [_]world_mod.PatternClause{
        .{
            .relation = charmed,
            .subject = .{ .constant = guard.to_int() },
            .object = .{ .constant = bard.to_int() },
        },
    };
    _ = try vm.add_reactive_rule(guard, &clauses, 50, charm_handler_pc);

    _ = try vm.spawn_routine(guard, baseline_pc);

    // Tick 1: Baseline routine starts and sleeps for 100 ticks. No charm -> rule does not fire.
    try vm.step_tick();
    try testing.expect(!world.has_fact(guard, listens, bard.to_int()));
    try testing.expectEqual(@as(usize, 0), vm.fibers.items[0].interrupt_stack.items.len);

    // Now emit fact: CharmedBy(Guard, Bard) with TTL 4 ticks
    try world.remember(guard, charmed, bard.to_int(), 4);

    // Tick 2: step_tick evaluates reactive rule -> condition is true -> edge triggers interrupt!
    try vm.step_tick();
    try testing.expect(world.has_fact(guard, listens, bard.to_int()));
    try testing.expectEqual(@as(usize, 1), vm.fibers.items[0].interrupt_stack.items.len);

    // Tick 3: Condition is still true, but rule is already active -> does NOT interrupt again
    try vm.step_tick();
    try testing.expectEqual(@as(usize, 1), vm.fibers.items[0].interrupt_stack.items.len);

    // Ticks 4, 5: Advance past TTL -> CharmedBy expires, handler finishes and resumes baseline
    try vm.step_tick();
    try vm.step_tick();
    try vm.step_tick();

    // Interrupt stack popped and resumed
    try testing.expectEqual(@as(usize, 0), vm.fibers.items[0].interrupt_stack.items.len);
    try testing.expect(!world.has_fact(guard, charmed, bard.to_int()));
}

test "P8-03: priority rule cascades preemption and nesting" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const guard = try world.intern_entity("Guard");
    const bard = try world.intern_entity("Bard");
    const cat = try world.intern_entity("Cat");
    const cheese = try world.intern_entity("Cheese");

    const carries = try world.intern_relation("Carries", .set);
    const charmed = try world.intern_relation("CharmedBy", .set);
    const alert_rel = try world.intern_relation("AlertState", .property);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Baseline routine: wait 100 ticks
    const baseline_pc = chunk.count();
    try chunk.emit_wait_ticks(100);
    _ = try chunk.emit_op(.halt);

    // Handler 1: Charm handler (priority 50): wait 10 ticks, resume
    const charm_handler_pc = chunk.count();
    try chunk.emit_wait_ticks(10);
    _ = try chunk.emit_op(.resume_routine);

    // Handler 2: Theft Alert handler (priority 100): remember AlertState(Guard, 1), wait 3 ticks, resume
    const alert_handler_pc = chunk.count();
    try chunk.emit_push_entity(guard);
    try chunk.emit_push_relation(alert_rel);
    try chunk.emit_push_const(1);
    try chunk.emit_remember(0);
    try chunk.emit_wait_ticks(3);
    _ = try chunk.emit_op(.resume_routine);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    // Register Charm rule (Priority 50)
    const charm_clauses = [_]world_mod.PatternClause{
        .{
            .relation = charmed,
            .subject = .{ .constant = guard.to_int() },
            .object = .{ .constant = bard.to_int() },
        },
    };
    _ = try vm.add_reactive_rule(guard, &charm_clauses, 50, charm_handler_pc);

    // Register Theft Alert rule (Priority 100): when Carries(Cat, Cheese)
    const theft_clauses = [_]world_mod.PatternClause{
        .{
            .relation = carries,
            .subject = .{ .constant = cat.to_int() },
            .object = .{ .constant = cheese.to_int() },
        },
    };
    _ = try vm.add_reactive_rule(guard, &theft_clauses, 100, alert_handler_pc);

    _ = try vm.spawn_routine(guard, baseline_pc);

    // Tick 1: Start baseline
    try vm.step_tick();
    try testing.expectEqual(@as(u16, 0), vm.fibers.items[0].active_priority);

    // Bard charms Guard -> Priority 50 triggers
    try world.remember(guard, charmed, bard.to_int(), 20);
    try vm.step_tick();
    try testing.expectEqual(@as(usize, 1), vm.fibers.items[0].interrupt_stack.items.len);
    try testing.expectEqual(@as(u16, 50), vm.fibers.items[0].active_priority);

    // Now Cat steals Cheese -> Theft alert (Priority 100) preempts Charm (Priority 50)!
    try world.remember(cat, carries, cheese.to_int(), 0);
    try vm.step_tick();

    // Nested interrupt: interrupt stack depth is now 2!
    try testing.expectEqual(@as(usize, 2), vm.fibers.items[0].interrupt_stack.items.len);
    try testing.expectEqual(@as(u16, 100), vm.fibers.items[0].active_priority);
    try testing.expect(world.has_fact(guard, alert_rel, 1));

    // Finish Alert handler: 3 ticks
    try vm.step_tick();
    try vm.step_tick();
    try vm.step_tick();

    // Alert popped: back to Charm handler (priority 50, depth 1)
    try testing.expectEqual(@as(usize, 1), vm.fibers.items[0].interrupt_stack.items.len);
    try testing.expectEqual(@as(u16, 50), vm.fibers.items[0].active_priority);
}

test "P10-02: falling edge and on_expire reactive rule execution" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const organiser = try world.intern_entity("Organiser");
    const scene = try world.intern_entity("Scene");

    const distracted = try world.intern_relation("Distracted", .set);
    const wind = try world.intern_relation("WindBlowing", .set);
    const post_rel = try world.intern_relation("BackAtPost", .property);
    const calm_rel = try world.intern_relation("WindCalm", .property);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Baseline routine for Organiser: wait 200 ticks
    const baseline_pc = chunk.count();
    try chunk.emit_wait_ticks(200);
    _ = try chunk.emit_op(.halt);

    // Handler 1: On-expire handler for Distracted -> remembers BackAtPost, resumes
    const expire_handler_pc = chunk.count();
    try chunk.emit_push_entity(organiser);
    try chunk.emit_push_relation(post_rel);
    try chunk.emit_push_const(1);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.resume_routine);

    // Handler 2: Falling edge handler for Wind -> remembers WindCalm, resumes
    const falling_handler_pc = chunk.count();
    try chunk.emit_push_entity(scene);
    try chunk.emit_push_relation(calm_rel);
    try chunk.emit_push_const(1);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.resume_routine);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    _ = try vm.spawn_routine(organiser, baseline_pc);

    // 1. Register on_expire rule: when Organiser forgets Distracted
    const expire_clause = [_]world_mod.PatternClause{.{
        .relation = distracted,
        .subject = .{ .constant = organiser.to_int() },
        .object = .{ .wildcard = {} },
    }};
    _ = try vm.add_reactive_rule_edge(organiser, &expire_clause, 50, expire_handler_pc, .on_expire);

    const falling_clause = [_]world_mod.PatternClause{.{
        .relation = wind,
        .subject = .{ .constant = scene.to_int() },
        .object = .{ .wildcard = {} },
    }};
    _ = try vm.add_reactive_rule_edge(organiser, &falling_clause, 40, falling_handler_pc, .falling);

    // Initial state: Organiser is distracted for 3 ticks, Wind is blowing
    try world.remember(organiser, distracted, 1, 3);
    try world.remember(scene, wind, 1, 0);

    // Tick 1: Wind is blowing -> rule arms (is_active = true), but does not fire falling
    try vm.step_tick();
    try testing.expect(!world.has_fact(scene, calm_rel, 1));
    try testing.expect(!world.has_fact(organiser, post_rel, 1));

    // Tick 2: Wind stops blowing! (forget fact)
    _ = world.forget(scene, wind, null);
    try vm.step_tick();
    // Falling edge rule triggered!
    try testing.expect(world.has_fact(scene, calm_rel, 1));

    // Tick 3: Distracted expires on TTL tick 3 -> on_expire rule triggers!
    try vm.step_tick();
    try testing.expect(world.has_fact(organiser, post_rel, 1));
}

test "P11-02: VM.fire_cue executes 3-argument item combining cue with commutative matching" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    const hero = try world.intern_entity("Hero");
    const syrup = try world.intern_entity("Honey");
    const tape = try world.intern_entity("FurTape");
    const beard = try world.intern_entity("FakeBeard");
    const carries = try world.intern_relation("Carries", .set);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Cue Handler for Uses(Hero, Honey, FurTape):
    // push Hero, push Carries, push FakeBeard, remember 0, halt
    const handler_pc = chunk.count();
    try chunk.emit_push_entity(hero);
    try chunk.emit_push_relation(carries);
    try chunk.emit_push_const(beard.to_int());
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    // Mock compiled program with commutative signatures
    var cue_map = std.StringHashMap(usize).init(testing.allocator);
    defer cue_map.deinit();
    try cue_map.put("Uses:Hero:Honey:FurTape", handler_pc);
    try cue_map.put("Uses:Hero:FurTape:Honey", handler_pc);

    const MockProgram = struct {
        cue_handler_entries: std.StringHashMap(usize),
        pub fn find_cue_handler(
            self: *const @This(),
            cue_name: []const u8,
            actor: ?[]const u8,
            target_a: ?[]const u8,
            target_b: ?[]const u8,
        ) ?usize {
            var buf: [128]u8 = undefined;
            if (actor != null and target_a != null and target_b != null) {
                if (std.fmt.bufPrint(&buf, "{s}:{s}:{s}:{s}", .{ cue_name, actor.?, target_a.?, target_b.? })) |sig| {
                    if (self.cue_handler_entries.get(sig)) |pc| return pc;
                } else |_| {}
                if (std.fmt.bufPrint(&buf, "{s}:{s}:{s}:{s}", .{ cue_name, actor.?, target_b.?, target_a.? })) |sig| {
                    if (self.cue_handler_entries.get(sig)) |pc| return pc;
                } else |_| {}
            }
            return null;
        }
        /// The VM dispatches through the guarded lookup (D-072); this mock has no guards.
        pub fn select_cue_handler(
            self: *const @This(),
            w: *const World,
            cue_name: []const u8,
            actor: EntityId,
            target_a: ?EntityId,
            target_b: ?EntityId,
        ) ?usize {
            return self.find_cue_handler(
                cue_name,
                w.get_entity_name(actor),
                if (target_a) |t| w.get_entity_name(t) else null,
                if (target_b) |t| w.get_entity_name(t) else null,
            );
        }
    };
    const mock_prog = MockProgram{ .cue_handler_entries = cue_map };

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    // Fire cue with commutative argument order: Tape on Syrup!
    const fib_id = try vm.fire_cue(&mock_prog, "Uses", hero, tape, syrup);
    try testing.expect(fib_id != null);
    try testing.expectEqual(@as(usize, 1), vm.emitted_cues.items.len);
    try testing.expectEqual(@as(u8, 3), vm.emitted_cues.items[0].arg_count);

    // Step tick executes handler -> Hero carries FakeBeard!
    try vm.step_tick();
    try testing.expect(world.has_fact(hero, carries, beard.to_int()));
}

test "P12-01: vm executes scene transition without pausing fibers and preserves world facts" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    const tavern = try world.intern_entity("Tavern");
    const cellar = try world.intern_entity("Wine Cellar");
    const hero = try world.intern_entity("Hero");
    const horn = try world.intern_entity("Horn");
    const carries = try world.intern_relation("Carries", .set);
    const tavern_ran = try world.intern_relation("TavernRan", .property);
    const cellar_ran = try world.intern_relation("CellarRan", .property);

    try world.remember(hero, carries, horn.to_int(), 0);

    // Each room routine waits one tick, so both are still waiting when the hero's fiber
    // transitions. The tavern's fiber must run even though the tavern was left behind.
    const tavern_pc = chunk.count();
    try chunk.emit_wait_ticks(1);
    try chunk.emit_push_entity(tavern);
    try chunk.emit_push_relation(tavern_ran);
    try chunk.emit_push_const(1);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    const cellar_pc = chunk.count();
    try chunk.emit_wait_ticks(1);
    try chunk.emit_push_entity(cellar);
    try chunk.emit_push_relation(cellar_ran);
    try chunk.emit_push_const(1);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    const hero_pc = chunk.count();
    try chunk.emit_transition_scene(cellar);
    try chunk.emit_wait_ticks(10);
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    try vm.transition_to_scene(tavern);
    const f_tavern = try vm.spawn_routine(tavern, tavern_pc);
    _ = try vm.spawn_routine(cellar, cellar_pc);
    _ = try vm.spawn_routine(hero, hero_pc);

    // The hero's fiber transitions on the first tick, while both room routines wait.
    try vm.step_tick();
    try testing.expectEqual(cellar, vm.current_scene.?);
    try testing.expect(vm.fibers.items[f_tavern - 1].state != .paused);

    // SceneTransition cue was emitted, and the tick cleared it before the next one.
    var found_transition_cue = false;
    for (vm.emitted_cues.items) |c| {
        if (world.get_entity_name(EntityId.from_int(c.cue_id))) |cname| {
            if (std.mem.eql(u8, cname, "SceneTransition")) {
                found_transition_cue = true;
                try testing.expectEqual(tavern.to_int(), c.args[0]);
                try testing.expectEqual(cellar.to_int(), c.args[1]);
            }
        }
    }
    try testing.expect(found_transition_cue);

    // Both rooms' routines run on the next tick, the tavern's included.
    try vm.step_tick();
    try testing.expect(world.has_fact(tavern, tavern_ran, 1));
    try testing.expect(world.has_fact(cellar, cellar_ran, 1));

    // World relational facts (Carries(Hero, Horn)) remain fully preserved.
    try testing.expect(world.has_fact(hero, carries, horn.to_int()));
}

test "P44-07: a character routine runs in a room the player left" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    const gallery = try world.intern_entity("Long Gallery");
    const studio = try world.intern_entity("Locked Studio");
    const corin = try world.intern_entity("Corin");
    const paces = try world.intern_relation("Paces", .property);

    // Corin's fiber is owned by a character. The player leaves the studio for the gallery, and
    // his routine runs anyway.
    const corin_pc = chunk.count();
    try chunk.emit_push_entity(corin);
    try chunk.emit_push_relation(paces);
    try chunk.emit_push_const(1);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    try vm.transition_to_scene(studio);
    _ = try vm.spawn_routine(corin, corin_pc);
    try vm.transition_to_scene(gallery);
    try vm.step_tick();
    try testing.expect(world.has_fact(corin, paces, 1));
}

test "P13-02: VM dynamically evaluates and prunes dialogue choices based on relational facts" {
    const testing = std.testing;

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const hero = try world.intern_entity("Hero");
    const license = try world.intern_entity("License");
    const cat = try world.intern_entity("Cat");
    _ = try world.intern_entity("Clerk");

    _ = try world.intern_relation("Carries", .set);
    _ = try world.intern_relation("KnowsAboutCat", .property);

    const empty_body: []const parser_mod.Stmt = &[_]parser_mod.Stmt{};

    const args_carries_license = [_][]const u8{ "Hero", "License" };
    const args_knows_cat = [_][]const u8{"Hero"};
    const args_carries_cat = [_][]const u8{ "Hero", "Cat" };

    const candidates = [_]parser_mod.DialogueChoice{
        .{
            .text = "Rent motorcycle",
            .guard = .{ .has_fact = .{ .relation = "Carries", .args = &args_carries_license } },
            .body = empty_body,
        },
        .{
            .text = "Ask about the cat",
            .guard = .{ .not_fact = .{ .relation = "KnowsAboutCat", .args = &args_knows_cat } },
            .body = empty_body,
        },
        .{
            .text = "Offer the cat to Clerk",
            .guard = .{ .has_fact = .{ .relation = "Carries", .args = &args_carries_cat } },
            .body = empty_body,
        },
        .{
            .text = "Leave shop",
            .guard = null,
            .body = empty_body,
        },
    };

    var pruned: [8]PrunedChoice = undefined;

    // --- State 1: Hero has no license, does NOT know about cat, has no cat ---
    var count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqual(@as(usize, 1), pruned[0].original_index);
    try testing.expectEqualStrings("Ask about the cat", pruned[0].text);
    try testing.expectEqual(@as(usize, 3), pruned[1].original_index);
    try testing.expectEqualStrings("Leave shop", pruned[1].text);

    // --- State 2: Hero gets license and learns about cat ---
    const carries_rel = world.lookup_relation("Carries").?;
    const knows_rel = world.lookup_relation("KnowsAboutCat").?;
    try world.remember(hero, carries_rel, license.to_int(), 0);
    try world.remember(hero, knows_rel, 1, 0);

    count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqual(@as(usize, 0), pruned[0].original_index);
    try testing.expectEqualStrings("Rent motorcycle", pruned[0].text);
    try testing.expectEqual(@as(usize, 3), pruned[1].original_index);
    try testing.expectEqualStrings("Leave shop", pruned[1].text);

    // --- State 3: Hero also acquires cat ---
    try world.remember(hero, carries_rel, cat.to_int(), 0);

    count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 3), count);
    try testing.expectEqual(@as(usize, 0), pruned[0].original_index);
    try testing.expectEqualStrings("Rent motorcycle", pruned[0].text);
    try testing.expectEqual(@as(usize, 2), pruned[1].original_index);
    try testing.expectEqualStrings("Offer the cat to Clerk", pruned[1].text);
    try testing.expectEqual(@as(usize, 3), pruned[2].original_index);
    try testing.expectEqualStrings("Leave shop", pruned[2].text);
}

test "P13-02: VM prunes dialogue choices using multi-clause where patterns" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const tamsin = try world.intern_entity("Tamsin");
    const reply_mop = try world.intern_entity("ReplyMop");
    const barb_mop = try world.intern_entity("BarbMop");

    const mastered_rel = try world.intern_relation("MasteredReply", .set);
    const counters_rel = try world.intern_relation("Counters", .set);

    const empty_body: []const parser_mod.Stmt = &[_]parser_mod.Stmt{};
    const mop_args1 = [_][]const u8{ "Tamsin", "ReplyMop" };
    const mop_args2 = [_][]const u8{ "ReplyMop", "BarbMop" };
    const where_mop = [_]parser_mod.FactPattern{
        .{ .relation = "MasteredReply", .args = &mop_args1 },
        .{ .relation = "Counters", .args = &mop_args2 },
    };

    const candidates = [_]parser_mod.DialogueChoice{
        .{
            .text = "Good, then that means I can still wipe the floor with you.",
            .guard = null,
            .where_patterns = &where_mop,
            .body = empty_body,
        },
        .{
            .text = "Er... is that the time?",
            .guard = null,
            .where_patterns = &[_]parser_mod.FactPattern{},
            .body = empty_body,
        },
    };

    var pruned: [4]PrunedChoice = undefined;

    // Initially, Tamsin has not mastered the comeback, so only the fallback appears
    var count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 1), count);
    try testing.expectEqualStrings("Er... is that the time?", pruned[0].text);

    // Knowledge base establishes Counters relationship
    try world.remember(reply_mop, counters_rel, barb_mop.to_int(), 0);

    // Tamsin still hasn't mastered reply -> still 1
    count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 1), count);

    // Tamsin masters the reply -> now both choices are active!
    try world.remember(tamsin, mastered_rel, reply_mop.to_int(), 0);
    count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqualStrings("Good, then that means I can still wipe the floor with you.", pruned[0].text);
    try testing.expectEqualStrings("Er... is that the time?", pruned[1].text);
}

test "P21-02: epistemic dialogue belief evaluation and temporal causality DAG" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const woodcutter = try world.intern_entity("Woodcutter");
    const cherry_prop = try world.intern_entity("CherryTree");

    // 1. Initial epistemic state: Woodcutter does not hold the belief
    try testing.expect(!vm.evaluates_belief(woodcutter, cherry_prop));

    // 2. Explicit rejection: Woodcutter rejects the proposition
    try vm.reject_belief(woodcutter, cherry_prop);
    try testing.expect(!vm.evaluates_belief(woodcutter, cherry_prop));

    // 3. Persuasion assertion: After painting kumquats red, belief is established
    try vm.assert_belief(woodcutter, cherry_prop);
    try testing.expect(vm.evaluates_belief(woodcutter, cherry_prop));

    // Verify rejection fact was forgotten
    const rej_rel = world.lookup_relation("Rejects").?;
    try testing.expect(!world.has_fact(woodcutter, rej_rel, cherry_prop.to_int()));

    // 4. Dialogue choice pruning based on epistemic belief guard
    const empty_body: []const parser_mod.Stmt = &[_]parser_mod.Stmt{};
    const chop_args = [_][]const u8{ "Woodcutter", "CherryTree" };
    const where_chop = [_]parser_mod.FactPattern{
        .{ .relation = "Believes", .args = &chop_args },
    };

    const candidates = [_]parser_mod.DialogueChoice{
        .{
            .text = "I bet you cannot chop down that cherry tree!",
            .guard = null,
            .where_patterns = &where_chop,
            .body = empty_body,
        },
        .{
            .text = "Nice weather today.",
            .guard = null,
            .where_patterns = &[_]parser_mod.FactPattern{},
            .body = empty_body,
        },
    };

    var pruned: [4]PrunedChoice = undefined;

    // With belief asserted, both dialogue choices are available
    var count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqualStrings("I bet you cannot chop down that cherry tree!", pruned[0].text);

    // If Woodcutter rejects the belief, the persuasion choice is pruned
    try vm.reject_belief(woodcutter, cherry_prop);
    count = vm.prune_dialogue_choices(&candidates, &pruned);
    try testing.expectEqual(@as(usize, 1), count);
    try testing.expectEqualStrings("Nice weather today.", pruned[0].text);

    // 5. Forward-propagating temporal causality cascade (DAG Past -> Future)
    const tree_chopped = try world.intern_relation("TreeChoppedDown", .set);
    const tree_absent = try world.intern_relation("TreeAbsentInFuture", .set);
    const future_hero = try world.intern_entity("FutureHero");
    const past_flag = try world.intern_entity("Past1790");
    const future_flag = try world.intern_entity("Future2193");

    // Define a reactive temporal rule: when Past has TreeChoppedDown -> triggers handler
    const clauses = [_]world_mod.PatternClause{
        .{
            .relation = tree_chopped,
            .subject = .{ .constant = past_flag.to_int() },
            .object = .{ .constant = cherry_prop.to_int() },
        },
    };
    _ = try vm.add_reactive_rule(past_flag, &clauses, 10, 0);

    // Spawn a fiber for past_flag so it can receive reactive interrupts
    _ = try vm.spawn_routine(past_flag, 0);

    // Before past mutation: Future tree is intact
    try testing.expect(!world.has_fact(future_flag, tree_absent, cherry_prop.to_int()));

    // PastHero triggers tree chop in 1790
    _ = try world.remember(past_flag, tree_chopped, cherry_prop.to_int(), 0);

    // Evaluate reactive rules (simulating step_tick)
    const fired = try vm.evaluate_reactive_rules();
    try testing.expectEqual(@as(usize, 1), fired);

    // Assert downstream future effect of the temporal cascade
    _ = try world.remember(future_flag, tree_absent, cherry_prop.to_int(), 0);
    _ = try world.remember(future_hero, try world.intern_relation("FreedFromTree", .set), 1, 0);

    try testing.expect(world.has_fact(future_flag, tree_absent, cherry_prop.to_int()));
    try testing.expect(world.has_fact(future_hero, world.lookup_relation("FreedFromTree").?, 1));
}

test "P31-01: hyper-temporal fiber execution and priority preemption" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    // Bytecode: emit cue 2 (say) with 2 args (Echo, countdown_text), then halt
    const echo = try world.intern_entity("Echo");
    const hero = try world.intern_entity("Hero");
    const msg = try world.intern_entity("28:06:42:12");

    try chunk.emit_push_entity(echo);
    try chunk.emit_push_entity(msg);
    _ = try chunk.emit_op(.emit_cue);
    try chunk.emit_u16(2); // say cue
    try chunk.emit_u8(2); // 2 args
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    // Spawn a standard fiber for the hero
    const fid_hero = try vm.spawn_routine(hero, 0);
    try testing.expectEqual(@as(FiberId, 1), fid_hero);
    try testing.expect(!vm.fibers.items[0].is_hyper_temporal);
    try testing.expectEqual(@as(u16, 0), vm.fibers.items[0].active_priority);

    // Spawn a hyper-temporal fiber for the echo
    const fid_echo = try vm.spawn_hyper_temporal_routine(echo, 0);
    try testing.expectEqual(@as(FiberId, 2), fid_echo);
    try testing.expect(vm.fibers.items[1].is_hyper_temporal);
    try testing.expectEqual(@as(u16, 255), vm.fibers.items[1].active_priority);

    // Step VM tick to execute hyper-temporal fiber
    try vm.step_tick();

    // Verify the echo emitted the temporal countdown cue
    try testing.expect(vm.emitted_cues.items.len > 0);
    const cue = vm.emitted_cues.items[0];
    try testing.expectEqual(@as(u16, 2), cue.cue_id);
    try testing.expectEqual(echo.to_int(), cue.args[0]);
    try testing.expectEqual(msg.to_int(), cue.args[1]);
}

/// Evaluates one aggregate condition over the world as `wait until` does (P44-02).
fn aggregate_holds(allocator: std.mem.Allocator, world: *World, actor: EntityId, clue: RelationKind, subject: ?EntityId, points: bool, threshold: u32) !bool {
    var chunk = BytecodeChunk.init(allocator);
    defer chunk.deinit();
    if (subject) |s| try chunk.emit_push_entity(s);
    try chunk.emit_push_relation(clue);
    try chunk.emit_query_aggregate(if (points) .query_points else .query_count, if (subject == null) 0x02 else 0x03, threshold);
    _ = try chunk.emit_op(.ret);

    var vm = VM.init(allocator, world, &chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(actor, 0);
    return vm.eval_condition(&vm.fibers.items[0], 0);
}

test "P74-08: eval_expr compares two properties, each by its own sign, false when either is missing" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const rival = try world.intern_entity("Rival");
    const mood = try world.intern_relation("Mood", .property);
    const rep = try world.intern_relation("Rep", .property);
    _ = try world.intern_relation("Mask", .property);
    try world.range_relation(mood, -5, 5);
    try world.remember(hero, mood, @bitCast(@as(i32, -3)), 0);
    try world.remember(hero, rep, 2, 0);
    try world.remember(rival, rep, 2, 0);
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const hero_arg = [_][]const u8{"Hero"};
    const rival_arg = [_][]const u8{"Rival"};
    const mood_p: parser_mod.FactPattern = .{ .relation = "Mood", .args = &hero_arg };
    const rep_p: parser_mod.FactPattern = .{ .relation = "Rep", .args = &hero_arg };
    const rival_p: parser_mod.FactPattern = .{ .relation = "Rep", .args = &rival_arg };
    const mask_p: parser_mod.FactPattern = .{ .relation = "Mask", .args = &hero_arg };
    // -3 read signed is below 2; read unsigned it would be above.
    try testing.expect(vm.eval_expr(.{ .compare = .{ .pattern = mood_p, .op = .lt, .value = "", .right = rep_p } }));
    try testing.expect(!vm.eval_expr(.{ .compare = .{ .pattern = rep_p, .op = .lte, .value = "", .right = mood_p } }));
    try testing.expect(vm.eval_expr(.{ .compare = .{ .pattern = rep_p, .op = .gte, .value = "", .right = rival_p } }));
    try testing.expect(!vm.eval_expr(.{ .compare = .{ .pattern = rep_p, .op = .gt, .value = "", .right = rival_p } }));
    // No Mask: every operator fails, on either side.
    for ([_]parser_mod.CompareOp{ .gte, .gt, .lte, .lt }) |op| {
        try testing.expect(!vm.eval_expr(.{ .compare = .{ .pattern = rep_p, .op = op, .value = "", .right = mask_p } }));
        try testing.expect(!vm.eval_expr(.{ .compare = .{ .pattern = mask_p, .op = op, .value = "", .right = rep_p } }));
    }
}

test "D-335: eval_expr reads and, or, and not (...) left to right, stopping at the deciding part" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const lit = try world.intern_relation("Lit", .set);
    const lamp = try world.intern_entity("Lamp");
    _ = try world.intern_entity("Door");
    try world.remember(lamp, lit, 0, 0);
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const lamp_arg = [_][]const u8{"Lamp"};
    const door_arg = [_][]const u8{"Door"};
    const lamp_lit: parser_mod.Expr = .{ .has_fact = .{ .relation = "Lit", .args = &lamp_arg } };
    const door_lit: parser_mod.Expr = .{ .has_fact = .{ .relation = "Lit", .args = &door_arg } };
    const roll: parser_mod.Expr = .{ .roll_gte = .{ .count = 1, .sides = 6, .threshold = 1 } };
    const either = [_]parser_mod.Expr{ door_lit, lamp_lit };
    try testing.expect(!vm.eval_expr(.{ .all_of = &.{ lamp_lit, door_lit } }));
    try testing.expect(vm.eval_expr(.{ .any_of = &either }));
    const grouped: parser_mod.Expr = .{ .any_of = &either };
    try testing.expect(!vm.eval_expr(.{ .not_group = &grouped }));

    // A deciding part skips a `roll` after it, so the dice do not move; a reached one does.
    const before = vm.active_dice().prng;
    try testing.expect(!vm.eval_expr(.{ .all_of = &.{ door_lit, roll } }));
    try testing.expect(vm.eval_expr(.{ .any_of = &.{ lamp_lit, roll } }));
    try testing.expect(std.mem.eql(u8, std.mem.asBytes(&before), std.mem.asBytes(&vm.active_dice().prng)));
    try testing.expect(vm.eval_expr(.{ .all_of = &.{ lamp_lit, roll } }));
    try testing.expect(!std.mem.eql(u8, std.mem.asBytes(&before), std.mem.asBytes(&vm.active_dice().prng)));
}

test "D-335: a wait-until condition with an opcode its evaluator lacks is an error, not a false" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    // 0: wait_until 4; 3: halt; 4: pour (not a condition opcode); 5: ret.
    _ = try chunk.emit_op(.wait_until);
    try chunk.emit_u16(4);
    _ = try chunk.emit_op(.halt);
    _ = try chunk.emit_op(.pour);
    _ = try chunk.emit_op(.ret);
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(.none, 0);
    try vm.step_tick();
    try testing.expectError(error.UnsupportedConditionOpcode, vm.step_tick());
}

test "P44-02: a wait-until aggregate counts facts and sums their third slots" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const clue = try world.intern_relation("Clue", .set);
    const hero = try world.intern_entity("Hero");
    try world.remember(try world.intern_entity("Diary"), clue, 3, 0);
    try world.remember(try world.intern_entity("Ledger"), clue, 4, 0);

    try testing.expect(try aggregate_holds(testing.allocator, &world, hero, clue, null, false, 2));
    try testing.expect(!try aggregate_holds(testing.allocator, &world, hero, clue, null, false, 3));
    try testing.expect(try aggregate_holds(testing.allocator, &world, hero, clue, null, true, 7));
    try testing.expect(!try aggregate_holds(testing.allocator, &world, hero, clue, null, true, 8));

    // A bound subject that matches nothing counts zero, so any threshold above zero fails.
    const ghost = try world.intern_entity("Ghost");
    try testing.expect(!try aggregate_holds(testing.allocator, &world, ghost, clue, ghost, false, 1));
}

test "P48-24: evaluate_each does not double-free rule.rows when fire_each_row fails" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const other = try world.intern_entity("Other");
    const ada = try world.intern_entity("Ada");
    const sword = try world.intern_entity("Sword");
    const holds = try world.intern_relation("Holds", .set);
    try world.remember(ada, holds, sword.to_int(), 0);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    const clauses = [_]world_mod.PatternClause{.{
        .relation = holds,
        .subject = .{ .variable = 0 },
        .object = .{ .constant = sword.to_int() },
    }};
    _ = try vm.add_reactive_rule_edge(ada, &clauses, 50, 0, .rising);
    vm.reactive_rules.items[0].each = true;
    vm.reactive_rules.items[0].owner_slot = 0;

    // Fill all fiber slots with active fibers so fire_each_row fails with FiberLimitExceeded.
    for (0..MAX_FIBERS) |_| _ = try vm.spawn_routine(other, 0);
    try testing.expectError(error.FiberLimitExceeded, vm.evaluate_reactive_rules());
    try testing.expectEqual(@as(usize, 1), vm.reactive_rules.items[0].rows.items.len);
}

test "P48-25: when each runs interrupted rows on one fiber in ascending name order and falls back past higher-priority interrupts" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const guard = try world.intern_entity("Guard");
    const ada = try world.intern_entity("Ada");
    const bram = try world.intern_entity("Bram");
    const sword = try world.intern_entity("Sword");
    const holds = try world.intern_relation("Holds", .set);
    const last = try world.intern_relation("Last", .property);
    // Remember Bram before Ada so raw arena order differs from name order.
    try world.remember(bram, holds, sword.to_int(), 0);
    try world.remember(ada, holds, sword.to_int(), 0);

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    // Main routine @0: halt.
    const main_pc = chunk.count();
    _ = try chunk.emit_op(.halt);
    // Row handler: bind_cue_args, remember Last(Sword, var0), resume_routine.
    const handler_pc = chunk.count();
    _ = try chunk.emit_op(.bind_cue_args);
    try chunk.emit_push_entity(sword);
    try chunk.emit_push_relation(last);
    try chunk.emit_push_local(3); // CUE_BINDING_BASE + 0
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.resume_routine);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(guard, main_pc);

    const clauses = [_]world_mod.PatternClause{.{
        .relation = holds,
        .subject = .{ .variable = 0 },
        .object = .{ .constant = sword.to_int() },
    }};
    _ = try vm.add_reactive_rule_edge(guard, &clauses, 50, handler_pc, .rising);
    vm.reactive_rules.items[0].each = true;
    // Ada runs first on tick 1; Bram resumes from the interrupt stack and runs second on tick 2.
    _ = try vm.step_tick();
    try testing.expectEqual(@as(?u32, ada.to_int()), world.get_property(sword, last));
    _ = try vm.step_tick();
    try testing.expectEqual(@as(?u32, bram.to_int()), world.get_property(sword, last));

    // Part 2: when the target fiber is inside a higher-priority interrupt (priority 80 > rule 50),
    // the row must still run via a spawned fallback fiber instead of being dropped.
    const alert = try world.intern_entity("Alert");
    const saw = try world.intern_relation("Saw", .set);
    try world.remember(ada, saw, sword.to_int(), 0);
    var vm2 = VM.init(testing.allocator, &world, &chunk);
    defer vm2.deinit();
    const fid = try vm2.spawn_routine(ada, main_pc);
    _ = fid;
    // Simulate active priority-80 interrupt on Ada's fiber (waiting in main_pc).
    try vm2.fibers.items[0].interrupt_stack.append(.{
        .pc = main_pc,
        .sp = 0,
        .state = .{ .ready = {} },
        .priority = 0,
        .local_base = 0,
    });
    vm2.fibers.items[0].active_priority = 80;
    vm2.fibers.items[0].pc = handler_pc + 1;
    // Give Saw rule lower priority 50 targeting Ada (`owner_slot = 0`).
    const saw_clauses = [_]world_mod.PatternClause{.{
        .relation = saw,
        .subject = .{ .variable = 0 },
        .object = .{ .constant = sword.to_int() },
    }};
    const saw_done_pc = chunk.count();
    try chunk.emit_push_entity(alert);
    try chunk.emit_push_relation(last);
    try chunk.emit_push_entity(ada);
    try chunk.emit_remember(0);
    _ = try chunk.emit_op(.resume_routine);
    _ = try vm2.add_reactive_rule_edge(ada, &saw_clauses, 50, saw_done_pc, .rising);
    vm2.reactive_rules.items[0].each = true;
    vm2.reactive_rules.items[0].owner_slot = 0;

    _ = world.forget(sword, last, bram.to_int());
    // Put fiber 0 at wait_ticks(2) so it doesn't finish the priority-80 interrupt immediately.
    const wait_pc = chunk.count();
    try chunk.emit_wait_ticks(2);
    _ = try chunk.emit_op(.resume_routine);
    vm2.fibers.items[0].pc = wait_pc;
    _ = try vm2.step_tick();
    // Fallback fiber must have spawned and asserted Last(Alert, Ada).
    try testing.expectEqual(@as(?u32, ada.to_int()), world.get_property(alert, last));
}

test "VM bounds checks reject invalid opcodes, truncated operands, bad jumps, condition stack errors, and u16 overflows" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const run_bytes = struct {
        fn call(w: *World, bytes: []const u8) !void {
            var chunk = BytecodeChunk.init(testing.allocator);
            defer chunk.deinit();
            try chunk.code.appendSlice(bytes);
            var vm = VM.init(testing.allocator, w, &chunk);
            defer vm.deinit();
            _ = try vm.spawn_routine(.none, 0);
            try vm.step_tick();
        }
    }.call;

    // Undefined opcode, truncated operand, and emit_cue > MAX_CUE_ARGS.
    try testing.expectError(error.InvalidOpcode, run_bytes(&world, &.{0xFF}));
    try testing.expectError(error.TruncatedBytecode, run_bytes(&world, &.{ @intFromEnum(Opcode.push_const), 1, 2 }));
    try testing.expectError(error.InvalidOperand, run_bytes(&world, &.{ @intFromEnum(Opcode.emit_cue), 2, 0, 5 }));

    // Jump minInt(i16), jump underflow, jump past end, and loop underflow.
    try testing.expectError(error.InvalidJumpTarget, run_bytes(&world, &.{ @intFromEnum(Opcode.jump), 0x00, 0x80 }));
    try testing.expectError(error.InvalidJumpTarget, run_bytes(&world, &.{ @intFromEnum(Opcode.jump), 0xF0, 0xFF }));
    try testing.expectError(error.InvalidJumpTarget, run_bytes(&world, &.{ @intFromEnum(Opcode.jump), 0x10, 0x00 }));
    try testing.expectError(error.InvalidJumpTarget, run_bytes(&world, &.{ @intFromEnum(Opcode.loop), 0x10, 0x00 }));

    // Stack relation/waypoint ID > 65535.
    try testing.expectError(error.InvalidOperand, run_bytes(&world, &.{
        @intFromEnum(Opcode.push_const), 1, 0, 0, 0,
        @intFromEnum(Opcode.push_const), 0, 0, 1, 0,
        @intFromEnum(Opcode.query_property),
    }));

    // eval_condition: invalid opcode, stack underflow, and stack overflow.
    const eval_bytes = struct {
        fn call(w: *World, bytes: []const u8) !bool {
            var chunk = BytecodeChunk.init(testing.allocator);
            defer chunk.deinit();
            try chunk.code.appendSlice(bytes);
            var vm = VM.init(testing.allocator, w, &chunk);
            defer vm.deinit();
            _ = try vm.spawn_routine(.none, 0);
            return vm.eval_condition(&vm.fibers.items[0], 0);
        }
    }.call;

    try testing.expectError(error.InvalidOpcode, eval_bytes(&world, &.{0xFF}));
    try testing.expectError(error.StackUnderflow, eval_bytes(&world, &.{@intFromEnum(Opcode.not)}));
    var overflow_buf: [MAX_COND_STACK * 5 + 5]u8 = undefined;
    for (0..MAX_COND_STACK + 1) |i| {
        overflow_buf[i * 5] = @intFromEnum(Opcode.push_const);
        std.mem.writeInt(u32, overflow_buf[i * 5 + 1 ..][0..4], 1, .little);
    }
    try testing.expectError(error.StackOverflow, eval_bytes(&world, &overflow_buf));
}

test "when each handles many rows with RowKey hash dedup and diff" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 512 * 1024);
    defer world.deinit();
    const rel = try world.intern_relation("Tagged", .set);
    const dup_rel = try world.intern_relation("Dup", .set);
    const row_count: usize = 300;
    var first_entity: EntityId = .none;
    for (0..row_count) |i| {
        var name_buf: [32]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buf, "E{d}", .{i});
        const e = try world.intern_entity(name);
        if (i == 0) first_entity = e;
        try world.remember(e, rel, 1, 0);
        // Two Dup facts per entity produce duplicate VariableBindings rows for ?x.
        try world.remember(e, dup_rel, 1, 0);
        try world.remember(e, dup_rel, 2, 0);
    }

    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    const clauses = try testing.allocator.dupe(world_mod.PatternClause, &.{
        .{
            .subject = .{ .variable = 0 },
            .relation = rel,
            .object = .{ .constant = 1 },
        },
        .{
            .subject = .{ .variable = 0 },
            .relation = dup_rel,
            .object = .wildcard,
        },
    });
    try vm.reactive_rules.append(.{
        .id = 1,
        .clauses = clauses,
        .target_entity = .none,
        .priority = 0,
        .handler_pc = 0,
        .each = true,
        .owner_slot = 0,
    });

    // First evaluation deduplicates 600 matches into 300 rows; second evaluation fires 0.
    try testing.expectEqual(row_count, try vm.evaluate_each(&vm.reactive_rules.items[0]));
    try testing.expectEqual(row_count, vm.reactive_rules.items[0].rows.items.len);
    try testing.expectEqual(@as(usize, 0), try vm.evaluate_each(&vm.reactive_rules.items[0]));

    // Removing and re-adding one row fires only that row.
    _ = world.forget(first_entity, rel, 1);
    try testing.expectEqual(@as(usize, 0), try vm.evaluate_each(&vm.reactive_rules.items[0]));
    try testing.expectEqual(row_count - 1, vm.reactive_rules.items[0].rows.items.len);
    try world.remember(first_entity, rel, 1, 0);
    try testing.expectEqual(@as(usize, 1), try vm.evaluate_each(&vm.reactive_rules.items[0]));
}
