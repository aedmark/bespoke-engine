const std = @import("std");
const dice_mod = @import("dice.zig");
const world_mod = @import("world.zig");
const spatial_mod = @import("spatial.zig");
const World = world_mod.World;
const EntityId = world_mod.EntityId;
const RelationKind = world_mod.RelationKind;
const WaypointId = spatial_mod.WaypointId;
const SpatialSystem = spatial_mod.SpatialSystem;

/// The most `carry` and `keep` lines a script's branch takes (D-235).
pub const MAX_BRANCH_FACTS: usize = 8;

/// One `carry` fact, or one `keep` pattern, of a script's branch (D-235). A `keep` argument
/// written `_` matches anything.
pub const BranchFact = struct {
    subject: u32 = 0,
    relation: u16 = 0,
    object: u32 = 0,
    any_subject: bool = false,
    any_object: bool = false,
};

/// A script's `branch` block, compiled (P50-13, D-235): who lives through it, its keystone,
/// the scene and mark (by name) it converges at, its tick budget, the facts written to the real
/// world when the loop closes (`carry`), and the patterns copied back from the branch then
/// (`keep`). Ids are the program's; the struct holds no pointers, so a package stores it whole.
pub const Branch = struct {
    name: EntityId,
    receiver: EntityId,
    keystone: EntityId,
    scene: EntityId,
    mark: EntityId,
    ticks: u32,
    carry: [MAX_BRANCH_FACTS]BranchFact = @as([MAX_BRANCH_FACTS]BranchFact, @splat(.{})),
    carry_len: u8 = 0,
    keep: [MAX_BRANCH_FACTS]BranchFact = @as([MAX_BRANCH_FACTS]BranchFact, @splat(.{})),
    keep_len: u8 = 0,
};

/// Universe branch classification in the branching causal model (P31-01, P32-21, D-027, D-044).
pub const UniverseBranchKind = enum {
    primary,
    branch,
};

/// Lifecycle state of a branch universe (P31-01, P32-21, D-027, D-044).
pub const BranchCollapseState = enum(u8) {
    dormant = 0,
    active = 1,
    budget_expired = 2,
    // Value 3 belonged to the removed D-044 `.collapsed_singularity` alias. Do not reuse it;
    // temporal snapshot version 1 wrote enum values directly (D-106).
    resolved_and_merged = 4,
};

/// Residual memory or emotional impression that survives branch collapse (P31-01, P32-21, D-027, D-044).
pub const DreamFact = struct {
    subject: EntityId,
    relation: RelationKind,
    object_or_value: u32,
};

/// Teleological prerequisite dependency edge for backward-chaining goal resolution (P31-01, D-027).
pub const TeleologicalDependency = struct {
    prerequisite_relation: RelationKind,
    target_goal_relation: RelationKind,
};

/// True when `from` is `to` or reaches it through `dependencies` (D-073). A simple path uses
/// each edge at most once, so the search stops at `dependencies.len` steps: a cycle in the
/// declared dependencies cannot recurse forever.
pub fn leads_to(dependencies: []const TeleologicalDependency, from: RelationKind, to: RelationKind) bool {
    return reaches(dependencies, from, to, dependencies.len);
}

fn reaches(dependencies: []const TeleologicalDependency, from: RelationKind, to: RelationKind, steps_left: usize) bool {
    if (from == to) return true;
    if (steps_left == 0) return false;
    for (dependencies) |dep| {
        if (dep.prerequisite_relation == from and reaches(dependencies, dep.target_goal_relation, to, steps_left - 1)) return true;
    }
    return false;
}

/// Novikov self-consistency (P31-02, D-027, D-073): history is fixed, so an action that would
/// bring about a paradox cannot happen. `candidate_action` is inconsistent when the actor
/// already holds `paradox_relation`, when the action is the paradox, or when the declared
/// cause-to-effect `consequences` lead from the action to the paradox. Hosts pass a
/// hypervisor's teleological dependencies, or call `TemporalHypervisor.is_novikov_consistent`.
pub fn validate_novikov_consistency(
    world: *const World,
    actor: EntityId,
    candidate_action: RelationKind,
    paradox_relation: RelationKind,
    consequences: []const TeleologicalDependency,
) bool {
    if (world.has_fact(actor, paradox_relation, null)) return false;
    return !leads_to(consequences, candidate_action, paradox_relation);
}

/// Outcome of advancing the temporal hypervisor by one discrete simulation tick (P31-01, P32-21, D-027, D-044).
pub const HypervisorStepResult = enum {
    running,
    budget_expired,
    loop_resolved,
};

/// Temporal Hypervisor orchestrating Primary and Branch World fact arenas (P31-01, P32-21, D-027, D-044).
/// Manages ephemeral copy-on-write branching, collapse countdown budgets, teleological Horn clauses,
/// and dream-residue memory merges upon causal loop closure.
pub const TemporalHypervisor = struct {
    allocator: std.mem.Allocator,
    primary_world: *World,
    branch_world: ?World,
    branch_active: bool,

    receiver_entity: ?EntityId,
    keystone_entity: ?EntityId,
    convergence_waypoint: ?WaypointId,

    collapse_budget_ticks: u64,
    ticks_elapsed: u64,
    collapse_state: BranchCollapseState,

    teleological_dependencies: std.array_list.Managed(TeleologicalDependency),
    dream_residue_facts: std.array_list.Managed(DreamFact),

    /// The run's seed, which a branch's seed is mixed from; hosts copy it from the VM when a
    /// run starts (D-184). `branch_dice` lives while a branch does.
    run_seed: u64 = dice_mod.DEFAULT_SEED,
    branch_dice: ?dice_mod.Dice = null,

    pub fn init(allocator: std.mem.Allocator, primary_world: *World) TemporalHypervisor {
        return TemporalHypervisor{
            .allocator = allocator,
            .primary_world = primary_world,
            .branch_world = null,
            .branch_active = false,
            .receiver_entity = null,
            .keystone_entity = null,
            .convergence_waypoint = null,
            .collapse_budget_ticks = 0,
            .ticks_elapsed = 0,
            .collapse_state = .dormant,
            .teleological_dependencies = std.array_list.Managed(TeleologicalDependency).init(allocator),
            .dream_residue_facts = std.array_list.Managed(DreamFact).init(allocator),
        };
    }

    pub fn deinit(self: *TemporalHypervisor) void {
        if (self.branch_world) |*bw| {
            bw.deinit();
            self.branch_world = null;
        }
        self.teleological_dependencies.deinit();
        self.dream_residue_facts.deinit();
    }

    /// The generator a VM bound to the active world should roll from: the branch's while one
    /// is live, else null for the run's own.
    pub fn active_dice(self: *TemporalHypervisor) ?*dice_mod.Dice {
        if (self.branch_active and self.branch_world != null) {
            if (self.branch_dice) |*d| return d;
        }
        return null;
    }

    /// Returns the world that currently receives simulation actions. A live branch is the
    /// authoritative arena until it resolves or expires; outside a branch the primary world is
    /// authoritative. Hosts use this boundary instead of choosing an arena from proof state.
    pub fn active_world(self: *TemporalHypervisor) *World {
        if (self.branch_active) {
            if (self.branch_world) |*branch| return branch;
        }
        return self.primary_world;
    }

    /// Forks the Primary World into an ephemeral branch arena with a strict tick budget (P31-01, P32-21, D-027, D-044).
    pub fn fork_branch(
        self: *TemporalHypervisor,
        budget_ticks: u64,
        receiver: EntityId,
        keystone: EntityId,
    ) !*World {
        if (self.branch_world) |*bw| {
            bw.deinit();
            self.branch_world = null;
        }

        self.branch_world = try self.primary_world.clone(self.allocator);
        self.branch_active = true;
        // Seeded from the run and the tick, not drawn from the present's dice (D-184).
        self.branch_dice = dice_mod.Dice.init(dice_mod.branch_seed(self.run_seed, self.primary_world.current_tick));
        self.collapse_budget_ticks = budget_ticks;
        self.ticks_elapsed = 0;
        self.receiver_entity = receiver;
        self.keystone_entity = keystone;
        self.collapse_state = .active;

        return &self.branch_world.?;
    }

    /// Sets the designated spatial convergence waypoint for keystone resolution (P31-01, P32-21, D-027, D-044).
    pub fn set_convergence_target(self: *TemporalHypervisor, waypoint: WaypointId) void {
        self.convergence_waypoint = waypoint;
    }

    /// Registers a teleological Horn clause dependency: prerequisite must precede goal (P31-01, D-027).
    pub fn register_teleological_dependency(
        self: *TemporalHypervisor,
        prerequisite: RelationKind,
        goal: RelationKind,
    ) !void {
        try self.teleological_dependencies.append(.{
            .prerequisite_relation = prerequisite,
            .target_goal_relation = goal,
        });
    }

    /// True when `candidate_relation` is the goal or reaches it through registered
    /// prerequisite-to-goal edges (P31-01, D-027, D-073). Each edge is a one-premise rule
    /// ("a prerequisite advances its goal"), so this is backward chaining over those rules.
    pub fn is_teleologically_justified(
        self: *const TemporalHypervisor,
        candidate_relation: RelationKind,
        target_goal_relation: RelationKind,
    ) bool {
        return leads_to(self.teleological_dependencies.items, candidate_relation, target_goal_relation);
    }

    /// Novikov self-consistency against this hypervisor's registered dependencies, in the
    /// world the player is acting in (D-049, D-073). See `validate_novikov_consistency`.
    pub fn is_novikov_consistent(
        self: *TemporalHypervisor,
        actor: EntityId,
        candidate_action: RelationKind,
        paradox_relation: RelationKind,
    ) bool {
        return validate_novikov_consistency(self.active_world(), actor, candidate_action, paradox_relation, self.teleological_dependencies.items);
    }

    /// Evaluates whether causal loop closure invariants are satisfied (P31-01, P32-21, D-027, D-044).
    pub fn check_loop_closure(
        self: *const TemporalHypervisor,
        spatial: ?*const SpatialSystem,
    ) bool {
        if (!self.branch_active or self.branch_world == null) return false;
        const bw = &self.branch_world.?;

        // 1. The Keystone must be positioned at the designated convergence waypoint
        const target_keystone = self.keystone_entity;
        const target_waypoint = self.convergence_waypoint;

        if (target_keystone) |keystone| {
            if (target_waypoint) |conv_wp| {
                if (spatial) |sp| {
                    if (sp.agents.get(keystone)) |agent| {
                        if (agent.current_wp != conv_wp) return false;
                    } else if (hotspot_on(sp, keystone, conv_wp)) |on| {
                        // A prop is on the mark when its hotspot stands there (D-235).
                        if (!on) return false;
                    } else {
                        // Check if keystone has InRoom or AtWaypoint relational fact
                        if (bw.lookup_relation("AtWaypoint")) |at_rel| {
                            if (!bw.has_fact(keystone, at_rel, conv_wp)) return false;
                        } else return false;
                    }
                }
            }
        }

        // 2. A `ConvergenceReady` or `LoopClosed` fact must hold. Both names are the engine's
        // neutral vocabulary (D-044); the proof-specific `VortexReady` alias was removed (D-073).
        // Each is asked on its own: a script that interns `ConvergenceReady` (any rule that
        // mentions it does) may still close on `LoopClosed` (P48-03).
        for ([_][]const u8{ "ConvergenceReady", "LoopClosed" }) |name| {
            const rel = bw.lookup_relation(name) orelse continue;
            if (bw.has_fact(null, rel, null)) return true;
        }
        return false;
    }

    /// Whether a prop's hotspot stands on `wp` (its room and position), or null when the
    /// thing has no hotspot (D-235).
    fn hotspot_on(sp: *const SpatialSystem, thing: EntityId, wp_id: WaypointId) ?bool {
        const wp = sp.graph.get_waypoint(wp_id) orelse return false;
        for (sp.hotspots.items) |hs| {
            if (hs.entity != thing) continue;
            return hs.room == wp.room and hs.pos.x == wp.pos.x and hs.pos.y == wp.pos.y;
        }
        return null;
    }

    /// Records a dream residue fact to be committed to the Primary World upon loop resolution (P31-01, D-027).
    pub fn add_dream_residue(self: *TemporalHypervisor, fact: DreamFact) !void {
        try self.dream_residue_facts.append(fact);
    }

    /// Steps the branch world by one tick, enforcing countdown budget and expiration (P31-01, P32-21, D-027, D-044).
    pub fn step_tick(
        self: *TemporalHypervisor,
        spatial: ?*const SpatialSystem,
    ) !HypervisorStepResult {
        if (!self.branch_active or self.branch_world == null) {
            return .running;
        }

        self.ticks_elapsed += 1;
        _ = self.branch_world.?.step_tick();
        return self.settle(spatial);
    }

    /// Settles the branch after a tick whose world the VM already advanced (D-235). While a
    /// script's branch is open, `VM.world` is the branch arena, so `VM.step_tick` has stepped it;
    /// stepping it here as well would move its clock and expire its facts twice per host tick.
    /// Counts the tick and checks closure and the budget exactly as `step_tick` does.
    pub fn step_tick_after_world(
        self: *TemporalHypervisor,
        spatial: ?*const SpatialSystem,
    ) !HypervisorStepResult {
        if (!self.branch_active or self.branch_world == null) {
            return .running;
        }

        self.ticks_elapsed += 1;
        return self.settle(spatial);
    }

    /// Closes the branch when its loop holds, or tears it when the countdown runs out (D-044).
    fn settle(self: *TemporalHypervisor, spatial: ?*const SpatialSystem) !HypervisorStepResult {
        // Check if loop closure invariants have been achieved
        if (self.check_loop_closure(spatial)) {
            try self.collapse_branch(true);
            self.collapse_state = .resolved_and_merged;
            return .loop_resolved;
        }

        // Check if countdown budget has expired
        if (self.ticks_elapsed >= self.collapse_budget_ticks) {
            self.collapse_state = .budget_expired;
            try self.collapse_branch(false);
            return .budget_expired;
        }

        return .running;
    }

    /// Collapses the branch world, either committing the keystone and dream residue or purging (P31-01, P32-21, D-027, D-044).
    pub fn collapse_branch(self: *TemporalHypervisor, commit_keystone: bool) !void {
        if (self.branch_world) |*bw| {
            if (commit_keystone) {
                // 1. Commit the Keystone Entity to the Primary World
                const target_keystone = self.keystone_entity;
                if (target_keystone) |keystone| {
                    const primary_key_rel = try self.primary_world.intern_relation_kind("KeystoneMaterialized", .set, .number);
                    _ = try self.primary_world.remember(keystone, primary_key_rel, 1, 0);
                    // Released scripts can observe this fact. The D-044 Zig alias cleanup
                    // preserves the facts produced by a branch merge.
                    const primary_art_rel = try self.primary_world.intern_relation_kind("ArtifactMaterialized", .set, .number);
                    _ = try self.primary_world.remember(keystone, primary_art_rel, 1, 0);
                }

                // 2. Commit dream residue facts into the Primary World
                for (self.dream_residue_facts.items) |df| {
                    _ = try self.primary_world.remember(df.subject, df.relation, df.object_or_value, 0);
                }
            }

            bw.deinit();
            self.branch_world = null;
        }
        self.branch_active = false;
        self.branch_dice = null;
        if (self.collapse_state == .active) {
            self.collapse_state = if (commit_keystone) .resolved_and_merged else .budget_expired;
        }
    }

    /// Returns remaining simulation ticks before countdown budget expiration (P31-01, P32-21, D-027, D-044).
    pub fn ticks_remaining(self: *const TemporalHypervisor) u64 {
        if (!self.branch_active) return 0;
        if (self.ticks_elapsed >= self.collapse_budget_ticks) return 0;
        return self.collapse_budget_ticks - self.ticks_elapsed;
    }

    /// Formats remaining ticks into DD:HH:MM:SS countdown format (P31-01, D-027).
    pub fn format_countdown(self: *const TemporalHypervisor, buf: []u8) []const u8 {
        return format_countdown_ticks(self.ticks_remaining(), buf);
    }
};

/// Freestanding formatter converting discrete ticks into DD:HH:MM:SS countdown format (P31-01, D-027).
pub fn format_countdown_ticks(rem: u64, buf: []u8) []const u8 {
    const total_seconds = rem * 60;
    const days = total_seconds / 86400;
    const hours = (total_seconds % 86400) / 3600;
    const minutes = (total_seconds % 3600) / 60;
    const seconds = total_seconds % 60;

    return std.fmt.bufPrint(buf, "{d:0>2}:{d:0>2}:{d:0>2}:{d:0>2}", .{
        days,
        hours,
        minutes,
        seconds,
    }) catch "00:00:00:00";
}

pub const format_countdown = format_countdown_ticks;

// --- Unit Tests (P31-01, D-027) ---

test "P31-01: TemporalHypervisor forks branch world, counts ticks, and expires its budget" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();

    const hero = try primary.intern_entity("Hero");
    const keystone = try primary.intern_entity("Keystone");
    const bedroom = try primary.intern_entity("Bedroom");
    const in_room = try primary.intern_relation("InRoom", .property);
    _ = try primary.remember(hero, in_room, bedroom.to_int(), 0);

    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();

    // 1. Fork a branch world with a 10-tick collapse countdown budget
    const branch = try hypervisor.fork_branch(10, hero, keystone);
    try testing.expect(hypervisor.branch_active);
    try testing.expectEqual(@as(u64, 10), hypervisor.ticks_remaining());

    var count_buf: [32]u8 = undefined;
    const initial_str = hypervisor.format_countdown(&count_buf);
    try testing.expect(initial_str.len > 0);

    // The hero wanders elsewhere in the branch
    const elsewhere = try branch.intern_entity("Elsewhere");
    _ = try branch.remember(hero, in_room, elsewhere.to_int(), 0);

    // Step 9 ticks -> still running
    for (0..9) |_| {
        const res = try hypervisor.step_tick(null);
        try testing.expectEqual(HypervisorStepResult.running, res);
    }
    try testing.expectEqual(@as(u64, 1), hypervisor.ticks_remaining());

    // 10th tick -> countdown expires without loop closure -> budget expired!
    const collapse_res = try hypervisor.step_tick(null);
    try testing.expectEqual(HypervisorStepResult.budget_expired, collapse_res);
    try testing.expectEqual(BranchCollapseState.budget_expired, hypervisor.collapse_state);
    try testing.expect(!hypervisor.branch_active);

    // The primary world is unharmed and the hero is still in the bedroom
    try testing.expect(primary.has_fact(hero, in_room, bedroom.to_int()));
}

test "P31-05: active world follows the branch lifecycle" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();

    const actor = try primary.intern_entity("Actor");
    const keystone = try primary.intern_entity("Keystone");
    const changed = try primary.intern_relation("Changed", .set);

    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();
    try testing.expect(hypervisor.active_world() == &primary);

    const branch = try hypervisor.fork_branch(2, actor, keystone);
    try testing.expect(hypervisor.active_world() == branch);
    _ = try hypervisor.active_world().remember(actor, changed, 1, 0);
    try testing.expect(branch.has_fact(actor, changed, 1));
    try testing.expect(!primary.has_fact(actor, changed, 1));

    _ = try hypervisor.step_tick(null);
    _ = try hypervisor.step_tick(null);
    try testing.expect(!hypervisor.branch_active);
    try testing.expect(hypervisor.active_world() == &primary);
}

test "P48-03: the loop closes on LoopClosed even when ConvergenceReady is interned and false" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();
    const hero = try primary.intern_entity("Hero");
    const keystone = try primary.intern_entity("Keystone");
    // A rule that mentions `ConvergenceReady` interns it without making it hold.
    _ = try primary.intern_relation("ConvergenceReady", .set);
    const closed = try primary.intern_relation("LoopClosed", .set);

    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();
    const branch = try hypervisor.fork_branch(50, hero, keystone);
    try testing.expect(!hypervisor.check_loop_closure(null));
    _ = try branch.remember(keystone, closed, 0, 0);
    try testing.expect(hypervisor.check_loop_closure(null));
}

test "P31-01: TemporalHypervisor resolves loop closure, commits keystone and dream residue" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();

    const hero = try primary.intern_entity("Hero");
    const keystone = try primary.intern_entity("Keystone");
    const vortex_rel = try primary.intern_relation("LoopClosed", .set);
    const dream_rel = try primary.intern_relation("DreamPrecognition", .set);

    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();

    const branch = try hypervisor.fork_branch(50, hero, keystone);

    // Record dream residue fact that will survive loop resolution
    try hypervisor.add_dream_residue(.{
        .subject = hero,
        .relation = dream_rel,
        .object_or_value = 1,
    });

    // In the branch, the hero completes the goals and closes the loop
    _ = try branch.remember(keystone, vortex_rel, 1, 0);

    // Step tick detects loop closure
    const res = try hypervisor.step_tick(null);
    try testing.expectEqual(HypervisorStepResult.loop_resolved, res);
    try testing.expectEqual(BranchCollapseState.resolved_and_merged, hypervisor.collapse_state);
    try testing.expect(!hypervisor.branch_active);

    // Artifact and dream residue successfully committed to Primary Universe!
    const keystone_mat_rel = primary.lookup_relation("KeystoneMaterialized").?;
    try testing.expect(primary.has_fact(keystone, keystone_mat_rel, 1));
    try testing.expect(primary.has_fact(hero, dream_rel, 1));
}

test "P31-01: backward-chaining teleological Horn clause solver verifies prerequisite chains" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();

    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();

    // Define teleological chain: AxeWaterPipe -> SchoolFlooded -> SchoolClosed -> MovieDate -> RidgeVortex
    const axe_pipe = try primary.intern_relation("AxeWaterPipe", .set);
    const school_flooded = try primary.intern_relation("SchoolFlooded", .set);
    const school_closed = try primary.intern_relation("SchoolClosed", .set);
    const movie_date = try primary.intern_relation("MovieDate", .set);
    const ridge_vortex = try primary.intern_relation("RidgeVortex", .set);
    const unrelated_action = try primary.intern_relation("BuyCandy", .set);

    try hypervisor.register_teleological_dependency(axe_pipe, school_flooded);
    try hypervisor.register_teleological_dependency(school_flooded, school_closed);
    try hypervisor.register_teleological_dependency(school_closed, movie_date);
    try hypervisor.register_teleological_dependency(movie_date, ridge_vortex);

    // AxeWaterPipe teleologically advances RidgeVortex through 4-hop Horn clause chain
    try testing.expect(hypervisor.is_teleologically_justified(axe_pipe, ridge_vortex));
    try testing.expect(hypervisor.is_teleologically_justified(school_flooded, ridge_vortex));
    try testing.expect(hypervisor.is_teleologically_justified(movie_date, ridge_vortex));

    // Unrelated action does not advance the terminal vortex goal
    try testing.expect(!hypervisor.is_teleologically_justified(unrelated_action, ridge_vortex));
}

test "P32-21: TemporalHypervisor neutral vocabulary (fork_branch, convergence target, budget_expired)" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();

    const actor = try primary.intern_entity("Hero");
    const keystone = try primary.intern_entity("KeystoneKey");
    const room = try primary.intern_entity("Sanctuary");
    const in_room = try primary.intern_relation("InRoom", .property);
    _ = try primary.remember(actor, in_room, room.to_int(), 0);

    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();

    // 1. fork_branch with budget ticks
    _ = try hypervisor.fork_branch(10, actor, keystone);
    try testing.expect(hypervisor.branch_active);
    try testing.expectEqual(@as(u64, 10), hypervisor.ticks_remaining());

    // 2. Set convergence target waypoint
    hypervisor.set_convergence_target(42);
    try testing.expectEqual(@as(?u16, 42), hypervisor.convergence_waypoint);

    // 3. Step until budget expired
    for (0..9) |_| {
        const res = try hypervisor.step_tick(null);
        try testing.expectEqual(HypervisorStepResult.running, res);
    }
    const final_res = try hypervisor.step_tick(null);
    try testing.expectEqual(HypervisorStepResult.budget_expired, final_res);
    try testing.expectEqual(BranchCollapseState.budget_expired, hypervisor.collapse_state);
    try testing.expect(!hypervisor.branch_active);

    // 4. Test loop resolution and keystone commit via fork_branch
    const branch2 = try hypervisor.fork_branch(20, actor, keystone);
    const conv_rel = try branch2.intern_relation("ConvergenceReady", .set);
    const at_wp = try branch2.intern_relation("AtWaypoint", .property);
    _ = try branch2.remember(keystone, at_wp, 42, 0);
    _ = try branch2.remember(keystone, conv_rel, 1, 0);

    const res_resolve = try hypervisor.step_tick(null);
    try testing.expectEqual(HypervisorStepResult.loop_resolved, res_resolve);
    try testing.expectEqual(BranchCollapseState.resolved_and_merged, hypervisor.collapse_state);

    const key_mat_rel = primary.lookup_relation("KeystoneMaterialized").?;
    try testing.expect(primary.has_fact(keystone, key_mat_rel, 1));
}

test "D-073: the Novikov check reads the candidate action's consequences, and chains stop on cycles" {
    const testing = std.testing;
    var primary = try World.init(testing.allocator, 1024 * 1024);
    defer primary.deinit();
    var hypervisor = TemporalHypervisor.init(testing.allocator, &primary);
    defer hypervisor.deinit();

    const traveler = try primary.intern_entity("Traveler");
    const warn_rel = try primary.intern_relation("WarnsInventor", .set);
    const abandon_rel = try primary.intern_relation("InventorAbandonsMachine", .set);
    const paradox_rel = try primary.intern_relation("MachineNeverBuilt", .set);
    const fetch_rel = try primary.intern_relation("FetchesPart", .set);
    try hypervisor.register_teleological_dependency(warn_rel, abandon_rel);
    try hypervisor.register_teleological_dependency(abandon_rel, paradox_rel);

    // Warning the inventor leads to the paradox; fetching a part does not.
    try testing.expect(!hypervisor.is_novikov_consistent(traveler, warn_rel, paradox_rel));
    try testing.expect(hypervisor.is_novikov_consistent(traveler, fetch_rel, paradox_rel));
    try testing.expect(!hypervisor.is_novikov_consistent(traveler, paradox_rel, paradox_rel));
    // A held paradox rejects every action.
    _ = try primary.remember(traveler, paradox_rel, 0, 0);
    try testing.expect(!hypervisor.is_novikov_consistent(traveler, fetch_rel, paradox_rel));

    // A cycle in the declared dependencies terminates with an answer.
    try hypervisor.register_teleological_dependency(abandon_rel, warn_rel);
    try testing.expect(!hypervisor.is_teleologically_justified(abandon_rel, fetch_rel));
    try testing.expect(hypervisor.is_teleologically_justified(abandon_rel, paradox_rel));
}

test "P48-25: direct collapse_branch sets collapse_state so snapshots remain valid" {
    const testing = std.testing;
    const snap_mod = @import("temporal_snapshot.zig");
    var primary = try World.init(testing.allocator, 256 * 1024);
    defer primary.deinit();
    const hero = try primary.intern_entity("Hero");
    const engine = try primary.intern_entity("Engine");

    var hv = TemporalHypervisor.init(testing.allocator, &primary);
    defer hv.deinit();

    _ = try hv.fork_branch(10, hero, engine);
    try hv.collapse_branch(false);
    try testing.expectEqual(BranchCollapseState.budget_expired, hv.collapse_state);
    var buf1 = std.array_list.Managed(u8).init(testing.allocator);
    defer buf1.deinit();
    var lw1 = @import("list_writer.zig").ListWriter.init(&buf1);
    try snap_mod.TemporalSnapshot.write(&hv, &lw1.writer);
    var r1: std.Io.Reader = .fixed(buf1.items);
    var s1 = try snap_mod.TemporalSnapshot.read(testing.allocator, &primary, &r1);
    defer s1.deinit();
    try testing.expectEqual(BranchCollapseState.budget_expired, s1.collapse_state);

    _ = try hv.fork_branch(10, hero, engine);
    try hv.collapse_branch(true);
    try testing.expectEqual(BranchCollapseState.resolved_and_merged, hv.collapse_state);
}
